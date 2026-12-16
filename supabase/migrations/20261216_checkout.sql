create table public.tmk_checkout_requests(
 owner_id uuid not null, request_id uuid not null, result jsonb not null,
 created_at timestamptz default now(), primary key(owner_id,request_id));
alter table public.tmk_checkout_requests enable row level security;
revoke all on public.tmk_checkout_requests from public, anon, authenticated;
create function public.tmk_checkout(p_id uuid,p_order jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare u uuid:=auth.uid(); r jsonb; item jsonb; price numeric; cash numeric; total numeric; mode text; qty numeric;
begin
 if u is null or p_id is null then raise exception 'Sesi tidak valid'; end if;
 perform pg_advisory_xact_lock(hashtextextended(u::text||p_id::text,0));
 select result into r from public.tmk_checkout_requests where owner_id=u and request_id=p_id;
 if found then return r; end if;
 if p_order is null then
  r:='{"cancelled":true}'::jsonb;
 else
  cash:=(p_order->>'cash')::numeric; total:=(p_order->>'total')::numeric; mode:=p_order->>'mode';
  if cash is null or total is null or cash<0 or cash>999999999999.99 or total<=0 or total>999999999999.99 or cash<>round(cash,2) or total<>round(total,2) then
   raise exception 'Nominal pembayaran atau total tidak valid.';
  end if;
  if mode is null or mode not in ('paid','partial','credit') or
     (mode='paid' and cash<total) or
     (mode='partial' and (cash<=0 or cash>=total)) or
     (mode='credit' and cash<>0) then
   raise exception 'Nominal tidak sesuai status pembayaran.';
  end if;
  if jsonb_typeof(p_order->'items') is distinct from 'array' or jsonb_array_length(p_order->'items')=0 then
   raise exception 'Keranjang kosong atau tidak valid.';
  end if;
  if (select count(*) from jsonb_array_elements(p_order->'items')) <>
     (select count(distinct (v->>'product_id')::uuid) from jsonb_array_elements(p_order->'items') v) then
   raise exception 'Produk ganda dalam keranjang.';
  end if;
  for item in select value from jsonb_array_elements(p_order->'items') order by (value->>'product_id')::uuid loop
   qty:=(item->>'quantity')::numeric;
   if qty is null or qty<=0 or qty>99999999999999.9999 or qty<>round(qty,4) then
    raise exception 'Jumlah barang tidak valid.';
   end if;
   select selling_price into price from public.products where owner_id=u and id=(item->>'product_id')::uuid for update;
   if not found or price is distinct from (item->>'unit_price')::numeric then raise exception 'Harga produk berubah. Muat ulang dan periksa keranjang.'; end if;
  end loop;
  r:=public.complete_sale(p_order->'items',p_order->>'customer',cash,p_order->>'notes');
  if (r->>'total_amount')::numeric is distinct from (p_order->>'total')::numeric then raise exception 'Total berubah. Muat ulang dan periksa harga stok.'; end if;
 end if;
 insert into public.tmk_checkout_requests(owner_id,request_id,result) values(u,p_id,r);
 return r;
end; $$;
revoke all on function public.tmk_checkout(uuid,jsonb) from public, anon;
grant execute on function public.tmk_checkout(uuid,jsonb) to authenticated;
-- Idempotent debt collection: retries only return the original result.
-- A null payload checks and cancels an unexecuted request under the same lock.
create table public.tmk_debt_payment_requests(
 owner_id uuid not null, request_id uuid not null, result jsonb not null,
 created_at timestamptz not null default now(), primary key(owner_id,request_id));
alter table public.tmk_debt_payment_requests enable row level security;
revoke all on public.tmk_debt_payment_requests from public, anon, authenticated;

create function public.tmk_debt_payment(p_id uuid,p_payment jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare
 u uuid:=auth.uid(); r jsonb;
 v_sale_id uuid; sale public.sales%rowtype;
 received numeric; expected numeric; balance numeric; returned_value numeric;
begin
 if u is null or p_id is null then raise exception 'Sesi tidak valid.'; end if;
 perform pg_advisory_xact_lock(hashtextextended('debt:'||u::text||p_id::text,0));
 select result into r from public.tmk_debt_payment_requests where owner_id=u and request_id=p_id;
 if found then return r; end if;
 if p_payment is null then
  r:='{"cancelled":true}'::jsonb;
 else
  v_sale_id:=(p_payment->>'sale_id')::uuid;
  received:=(p_payment->>'cash')::numeric;
  expected:=(p_payment->>'expected_balance')::numeric;
  if received is null or received<=0 or received>999999999999.99 or received<>round(received,2)
     or expected is null or expected<=0 or expected>999999999999.99 or expected<>round(expected,2) then
   raise exception 'Nominal pembayaran tidak valid.';
  end if;
  select * into sale from public.sales s where s.owner_id=u and s.id=v_sale_id for update;
  if not found or sale.sale_status in ('cancelled','returned') then raise exception 'Transaksi tidak tersedia.'; end if;
  select coalesce(sum(ri.line_refund_amount),0) into returned_value
   from public.sale_return_items ri join public.sale_returns sr on sr.id=ri.return_id
   where sr.owner_id=u and sr.sale_id=v_sale_id;
  balance:=greatest(0,greatest(0,sale.total_amount-returned_value)-greatest(0,sale.paid_amount-sale.refunded_amount));
  if balance<=0 or balance is distinct from expected then
   raise exception 'Sisa tagihan berubah. Muat ulang daftar piutang sebelum mencatat pembayaran.';
  end if;
  r:=public.record_sale_payment(v_sale_id,received,p_payment->>'notes');
 end if;
 insert into public.tmk_debt_payment_requests(owner_id,request_id,result) values(u,p_id,r);
 return r;
end; $$;
revoke all on function public.tmk_debt_payment(uuid,jsonb) from public, anon;
grant execute on function public.tmk_debt_payment(uuid,jsonb) to authenticated;


-- Safe inventory operations; each request can commit only once.
create table public.tmk_stock_operation_requests(
 owner_id uuid not null, request_id uuid not null, result jsonb not null,
 created_at timestamptz not null default now(), primary key(owner_id,request_id));
alter table public.tmk_stock_operation_requests enable row level security;
revoke all on public.tmk_stock_operation_requests from public, anon, authenticated;
create function public.tmk_stock_operation(p_id uuid,p_operation jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare
 u uuid:=auth.uid(); r jsonb; result_data jsonb; k text;
 pid uuid; sid uuid; item jsonb; returned_qty numeric; returned_value numeric;
 inv public.product_inventory%rowtype; prod public.products%rowtype; sale public.sales%rowtype;
 actual_batches jsonb; expected_batches jsonb; fraction_allowed boolean; qty numeric; buy_cost numeric; sell_price numeric;
begin
 if u is null or p_id is null then raise exception 'Sesi tidak valid.'; end if;
 perform pg_advisory_xact_lock(hashtextextended('stock-operation:'||u::text||p_id::text,0));
 select result into r from public.tmk_stock_operation_requests where owner_id=u and request_id=p_id;
 if found then return r; end if;
 if p_operation is null then r:='{"cancelled":true}'::jsonb;
 else
  k:=p_operation->>'kind';
  if k in ('adjust','purchase') then
   pid:=(p_operation->>'product_id')::uuid;
   select * into prod from public.products where owner_id=u and id=pid for update;
   if not found then raise exception 'Produk tidak ditemukan.'; end if;
   select * into inv from public.product_inventory where owner_id=u and product_id=pid and stock_enabled for update;
   if not found or inv.current_quantity is distinct from (p_operation->>'expected_stock')::numeric then
    raise exception 'Stok berubah. Muat ulang sebelum menyimpan.';
   end if;
   fraction_allowed:=lower(btrim(prod.unit)) ~ '^(kg|kilogram|gram|g|liter|litre|l|ml|mililiter|meter|m|cm|ons|kuintal)$';
   if k='purchase' then
    qty:=(p_operation->>'purchase_quantity')::numeric;
    buy_cost:=(p_operation->>'unit_cost')::numeric;
    sell_price:=(p_operation->>'selling_unit_price')::numeric;
    if qty is null or qty<=0 or qty>99999999999999.9999 or qty<>round(qty,4)
       or buy_cost is null or buy_cost<0 or buy_cost>999999999999.99 or buy_cost<>round(buy_cost,2)
       or sell_price is null or sell_price<=0 or sell_price>999999999999.99 or sell_price<>round(sell_price,2) then
     raise exception 'Jumlah atau harga pembelian tidak valid.';
    end if;
    if prod.selling_price is distinct from (p_operation->>'expected_price')::numeric or prod.unit is distinct from (p_operation->>'purchase_unit') then
     raise exception 'Harga atau satuan produk berubah. Muat ulang pembelian.';
    end if;
    select coalesce(jsonb_agg(jsonb_build_object('id',b.id,'quantity',b.remaining_quantity,'price',b.selling_unit_price) order by b.id),'[]'::jsonb)
     into actual_batches from public.inventory_batches b where b.owner_id=u and b.product_id=pid and b.remaining_quantity>0;
    select coalesce(jsonb_agg(v order by v->>'id'),'[]'::jsonb) into expected_batches
     from jsonb_array_elements(p_operation->'expected_batches') v;
    if actual_batches is distinct from expected_batches then raise exception 'Rincian atau harga stok berubah. Muat ulang pembelian.'; end if;
   end if;
   if k='adjust' then
    qty:=(p_operation->>'quantity')::numeric;
    if qty is null or qty<=0 or qty>99999999999999.9999 or qty<>round(qty,4)
      or (p_operation->>'direction') is null or (p_operation->>'direction') not in ('increase','decrease') then
     raise exception 'Jumlah atau arah penyesuaian tidak valid.';
    end if;
   end if;
   if not fraction_allowed and qty<>trunc(qty) then raise exception 'Jumlah harus bilangan utuh.'; end if;
   if inv.allow_fraction is distinct from fraction_allowed then
    update public.product_inventory set allow_fraction=fraction_allowed,
     minimum_quantity=case when fraction_allowed then minimum_quantity else ceil(minimum_quantity) end
     where owner_id=u and product_id=pid;
   end if;
   if k='purchase' then
    result_data:=to_jsonb(public.record_inventory_purchase(pid,
     (p_operation->>'purchase_quantity')::numeric,p_operation->>'purchase_unit',(p_operation->>'unit_cost')::numeric,
     nullif(p_operation->>'purchase_date','')::date,p_operation->>'supplier_name',p_operation->>'notes',
     (p_operation->>'selling_unit_price')::numeric,coalesce((p_operation->>'sync_existing_prices')::boolean,false)));
   else
    perform public.adjust_inventory_stock(pid,p_operation->>'direction',(p_operation->>'quantity')::numeric,p_operation->>'note');
    result_data:='{}'::jsonb;
   end if;
  elsif k='return' then
   sid:=(p_operation->>'sale_id')::uuid;
   select * into sale from public.sales where id=sid and owner_id=u for update;
   if not found or sale.sale_status in ('cancelled','returned') or sale.paid_amount is distinct from (p_operation->>'expected_paid')::numeric
    or sale.refunded_amount is distinct from (p_operation->>'expected_refunded')::numeric then
    raise exception 'Transaksi berubah. Muat ulang sebelum retur.';
   end if;
   select coalesce(sum(ri.line_refund_amount),0) into returned_value from public.sale_return_items ri join public.sale_returns sr on sr.id=ri.return_id where sr.owner_id=u and sr.sale_id=sid and ri.owner_id=u;
   if returned_value is distinct from (p_operation->>'expected_return_value')::numeric then raise exception 'Riwayat retur berubah. Muat ulang transaksi.'; end if;
   if jsonb_typeof(p_operation->'items') is distinct from 'array' or jsonb_array_length(p_operation->'items')=0 then raise exception 'Pilih barang retur.'; end if;
   if (select count(*) from jsonb_array_elements(p_operation->'items')) <>
      (select count(distinct (v->>'sale_item_id')::uuid) from jsonb_array_elements(p_operation->'items') v) then raise exception 'Barang retur ganda.'; end if;
   for item in select value from jsonb_array_elements(p_operation->'items') loop
    qty:=(item->>'quantity')::numeric;
    if qty is null or qty<=0 or qty>99999999999999.9999 or qty<>round(qty,4)
       or (item->>'condition') is null or (item->>'condition') not in ('resellable','damaged') then
     raise exception 'Jumlah atau kondisi retur tidak valid.';
    end if;
    if not exists(select 1 from public.sale_items si where si.id=(item->>'sale_item_id')::uuid and si.sale_id=sid and si.owner_id=u) then raise exception 'Barang transaksi tidak tersedia.'; end if;
    select coalesce(sum(ri.quantity),0) into returned_qty
     from public.sale_return_items ri join public.sale_returns sr on sr.id=ri.return_id
     where sr.owner_id=u and sr.sale_id=sid and ri.owner_id=u and ri.sale_item_id=(item->>'sale_item_id')::uuid;
    if returned_qty is distinct from (item->>'expected_returned')::numeric then raise exception 'Jumlah retur sudah berubah. Muat ulang transaksi.'; end if;
   end loop;
   perform p.id from public.products p where p.owner_id=u and p.id in
    (select si.product_id from public.sale_items si where si.owner_id=u and si.sale_id=sid) order by p.id for update;
   result_data:=public.process_sale_return(sid,p_operation->'items',p_operation->>'reason',p_operation->>'notes');
  else raise exception 'Jenis perubahan tidak valid.';
  end if;
  r:=jsonb_build_object('ok',true,'data',result_data);
 end if;
 insert into public.tmk_stock_operation_requests(owner_id,request_id,result) values(u,p_id,r);
 return r;
end; $$;
revoke all on function public.tmk_stock_operation(uuid,jsonb) from public, anon;
grant execute on function public.tmk_stock_operation(uuid,jsonb) to authenticated;

-- Freeze historical loss cost; old records without a snapshot stay unknown.
alter table public.inventory_movements add column unit_cost_snapshot numeric(18,4);
create function public.tmk_capture_movement_cost() returns trigger
language plpgsql security invoker set search_path='' as $$
begin
 if TG_OP='UPDATE' then
  if new.unit_cost_snapshot is distinct from old.unit_cost_snapshot then raise exception 'Catatan modal historis tidak dapat diubah.'; end if;
  return new;
 end if;
 new.unit_cost_snapshot:=null;
 if new.movement_type='adjustment_out' and new.quantity_delta<0 then
  select case when b.cost_known then b.base_unit_cost else null end into new.unit_cost_snapshot
   from public.inventory_batches b where b.id=new.batch_id and b.owner_id=new.owner_id and b.product_id=new.product_id;
 end if;
 return new;
end; $$;
revoke all on function public.tmk_capture_movement_cost() from public, anon, authenticated;
create trigger tmk_movement_cost_snapshot before insert or update of unit_cost_snapshot on public.inventory_movements
 for each row execute function public.tmk_capture_movement_cost();

-- Owner-only logical backup, one SQL snapshot; not a full infrastructure backup.
create function public.tmk_export_backup() returns jsonb
language sql stable security invoker set search_path='' as $$
 select jsonb_build_object('format','tmk-owner-data-v1','owner_id',auth.uid(),'exported_at',now(),'tables',jsonb_build_object(
 'products',(select coalesce(jsonb_agg(to_jsonb(x)),'[]'::jsonb) from public.products x where x.owner_id=auth.uid()),
 'product_codes',(select coalesce(jsonb_agg(to_jsonb(x)),'[]'::jsonb) from public.product_codes x where x.owner_id=auth.uid()),
 'price_history',(select coalesce(jsonb_agg(to_jsonb(x)),'[]'::jsonb) from public.price_history x where x.owner_id=auth.uid()),
 'product_inventory',(select coalesce(jsonb_agg(to_jsonb(x)),'[]'::jsonb) from public.product_inventory x where x.owner_id=auth.uid()),
 'product_unit_conversions',(select coalesce(jsonb_agg(to_jsonb(x)),'[]'::jsonb) from public.product_unit_conversions x where x.owner_id=auth.uid()),
 'inventory_batches',(select coalesce(jsonb_agg(to_jsonb(x)),'[]'::jsonb) from public.inventory_batches x where x.owner_id=auth.uid()),
 'inventory_movements',(select coalesce(jsonb_agg(to_jsonb(x)),'[]'::jsonb) from public.inventory_movements x where x.owner_id=auth.uid()),
 'inventory_batch_cost_history',(select coalesce(jsonb_agg(to_jsonb(x)),'[]'::jsonb) from public.inventory_batch_cost_history x where x.owner_id=auth.uid()),
 'inventory_batch_price_history',(select coalesce(jsonb_agg(to_jsonb(x)),'[]'::jsonb) from public.inventory_batch_price_history x where x.owner_id=auth.uid()),
 'sales',(select coalesce(jsonb_agg(to_jsonb(x)),'[]'::jsonb) from public.sales x where x.owner_id=auth.uid()),
 'sale_items',(select coalesce(jsonb_agg(to_jsonb(x)),'[]'::jsonb) from public.sale_items x where x.owner_id=auth.uid()),
 'sale_payments',(select coalesce(jsonb_agg(to_jsonb(x)),'[]'::jsonb) from public.sale_payments x where x.owner_id=auth.uid()),
 'sale_returns',(select coalesce(jsonb_agg(to_jsonb(x)),'[]'::jsonb) from public.sale_returns x where x.owner_id=auth.uid()),
 'sale_return_items',(select coalesce(jsonb_agg(to_jsonb(x)),'[]'::jsonb) from public.sale_return_items x where x.owner_id=auth.uid()),
 'operating_expenses',(select coalesce(jsonb_agg(to_jsonb(x)),'[]'::jsonb) from public.operating_expenses x where x.owner_id=auth.uid())
 )) where auth.uid() is not null;
$$;
revoke all on function public.tmk_export_backup() from public, anon;
grant execute on function public.tmk_export_backup() to authenticated;

-- Production cutover: apply only with the matching frontend, after backup and staging tests.
-- Old RPCs must not be accessible to clients once the idempotent wrappers are active.
revoke execute on function public.complete_sale(jsonb,text,numeric,text) from public, anon, authenticated;
revoke execute on function public.record_sale_payment(uuid,numeric,text) from public, anon, authenticated;
revoke execute on function public.adjust_inventory_stock(uuid,text,numeric,text) from public, anon, authenticated;
revoke execute on function public.record_inventory_purchase(uuid,numeric,text,numeric,date,text,text,numeric,boolean) from public, anon, authenticated;
revoke execute on function public.process_sale_return(uuid,jsonb,text,text) from public, anon, authenticated;

-- Trigger-only functions are not client RPCs.
revoke execute on function public.log_product_price_change() from public, anon, authenticated;
revoke execute on function public.rls_auto_enable() from public, anon, authenticated;

-- Keep the original RLS authorization semantics; compute auth.uid once per statement.
-- Only policies on the known application tables are considered, not Storage/Auth schemas.
do $$
declare pol record; using_expr text; check_expr text;
begin
 for pol in select * from pg_policies where schemaname='public'
  and tablename in ('products','product_codes','price_history','product_inventory',
    'product_unit_conversions','inventory_batches','inventory_movements','inventory_batch_cost_history',
    'inventory_batch_price_history','sales','sale_items','sale_payments','sale_returns',
    'sale_return_items','operating_expenses')
 loop
  using_expr:=case when pol.qual is not null then replace(pol.qual,'auth.uid()','(select auth.uid())') end;
  check_expr:=case when pol.with_check is not null then replace(pol.with_check,'auth.uid()','(select auth.uid())') end;
  if using_expr is distinct from pol.qual or check_expr is distinct from pol.with_check then
   execute format('alter policy %I on %I.%I%s%s',pol.policyname,pol.schemaname,pol.tablename,
    case when using_expr is not null then ' using ('||using_expr||')' else '' end,
    case when check_expr is not null then ' with check ('||check_expr||')' else '' end);
  end if;
 end loop;
end $$;

-- Targeted indexes for frequently joined stock and sales history. Keep existing indexes.
create index if not exists tmk_inventory_movements_batch_idx on public.inventory_movements(batch_id);
create index if not exists tmk_sale_return_items_return_idx on public.sale_return_items(return_id);
create index if not exists tmk_sale_items_product_idx on public.sale_items(product_id);

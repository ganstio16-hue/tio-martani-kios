-- Preserve historical rows; a NULL purchase method is unclassified.
alter table public.products add column archived_at timestamptz;
alter table public.sale_payments drop constraint sale_payments_payment_method_check,
 add constraint sale_payments_payment_method_check check (payment_method in ('cash','transfer','qris') and (payment_method='cash' or change_amount=0));
alter table public.sale_returns add column refund_method text not null default 'cash' check (refund_method in ('cash','transfer','qris'));
alter table public.inventory_batches add column purchase_method text check (purchase_method in ('cash','transfer','qris'));
create table public.shop_contacts (
 id uuid primary key default gen_random_uuid(), owner_id uuid not null default auth.uid() references auth.users(id),
 kind text not null check (kind in ('customer','supplier')), name text not null check (length(btrim(name)) between 1 and 120),
 phone text not null default '' check (length(phone)<=40), created_at timestamptz not null default now(), unique(owner_id,id)
);
alter table public.sales add column customer_id uuid, add foreign key(owner_id,customer_id) references public.shop_contacts(owner_id,id);
alter table public.inventory_batches add column supplier_id uuid, add foreign key(owner_id,supplier_id) references public.shop_contacts(owner_id,id);
create table public.cash_counts (
 id uuid primary key default gen_random_uuid(),owner_id uuid not null default auth.uid() references auth.users(id),
 business_day date not null,opening numeric(14,2) not null check (opening>=0),expected numeric(14,2) not null,
 actual numeric(14,2) not null check(actual>=0),note text not null default '' check(length(note)<=300),created_at timestamptz not null default now()
);
alter table public.shop_contacts enable row level security;
alter table public.cash_counts enable row level security;
revoke all on public.shop_contacts,public.cash_counts from public,anon,authenticated;
grant select,insert on public.shop_contacts,public.cash_counts to authenticated;
grant update(name,phone) on public.shop_contacts to authenticated;
create policy shop_contact_access on public.shop_contacts for all to authenticated using(owner_id=(select auth.uid())) with check(owner_id=(select auth.uid()));
create policy count_read on public.cash_counts for select to authenticated using(owner_id=(select auth.uid()));
create policy count_record on public.cash_counts for insert to authenticated with check(owner_id=(select auth.uid()));
create index shop_contact_lookup on public.shop_contacts(owner_id,kind,name);
create index shop_count_history on public.cash_counts(owner_id,business_day,created_at desc);
create index shop_customer_sales on public.sales(owner_id,customer_id);
create index shop_supplier_batches on public.inventory_batches(owner_id,supplier_id);
create index shop_purchase_day on public.inventory_batches(owner_id,purchase_date) where batch_type='purchase';
create index shop_payments_day on public.sale_payments(owner_id,received_at,id);
create index shop_sales_page on public.sales(owner_id,created_at desc,id);
create index shop_unpaid on public.sales(owner_id,created_at desc,id) where payment_status in ('partial','unpaid');
create or replace function public.shop_check_archive() returns trigger language plpgsql security invoker set search_path='' as $$
begin
 if new.archived_at is not null and exists(select 1 from public.product_inventory where product_id=new.id and owner_id=new.owner_id and current_quantity>0) then
 raise exception 'Masih ada stok. Periksa jumlah fisik sebelum mengarsipkan.'; end if;
 return new;
end $$;
revoke execute on function public.shop_check_archive() from public,anon,authenticated;
create trigger shop_archive_check before update of archived_at on public.products for each row execute function public.shop_check_archive();
create or replace function public.shop_restore_stock() returns trigger language plpgsql security invoker set search_path='' as $$
begin
 update public.products set archived_at=null where id=new.product_id and owner_id=new.owner_id and archived_at is not null;
 return new;
end $$;
revoke execute on function public.shop_restore_stock() from public,anon,authenticated;
create trigger shop_restore_on_stock after insert or update of current_quantity on public.product_inventory for each row when(new.current_quantity>0) execute function public.shop_restore_stock();
CREATE OR REPLACE FUNCTION public.tmk_checkout(p_id uuid, p_order jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare u uuid:=auth.uid(); r jsonb; item jsonb; price numeric; cash numeric; total numeric; mode text; qty numeric; method text; contact uuid;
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
   select selling_price into price from public.products where owner_id=u and id=(item->>'product_id')::uuid and archived_at is null for update;
   if not found or price is distinct from (item->>'unit_price')::numeric then raise exception 'Harga produk berubah. Muat ulang dan periksa keranjang.'; end if;
  end loop;
  method:=coalesce(p_order->>'payment_method','cash');
  contact:=nullif(p_order->>'customer_id','')::uuid;
  if method not in ('cash','transfer','qris') or (method<>'cash' and (cash=0 or cash>total)) then raise exception 'Periksa nominal nontunai.'; end if;
  if contact is not null and not exists(select 1 from public.shop_contacts where owner_id=u and id=contact and kind='customer' and name=p_order->>'customer') then raise exception 'Pilih kembali pelanggan.'; end if;
  r:=public.complete_sale(p_order->'items',p_order->>'customer',cash,p_order->>'notes');
  if contact is not null then update public.sales set customer_id=contact where owner_id=u and id=(r->>'sale_id')::uuid; end if;
  if method<>'cash' then
   update public.sale_payments set payment_method=method where owner_id=u and sale_id=(r->>'sale_id')::uuid;
   if not found then raise exception 'Pembayaran belum tersimpan.'; end if;
  end if;
  r:=r||jsonb_build_object('payment_method',method,'customer_id',contact);
  if (r->>'total_amount')::numeric is distinct from (p_order->>'total')::numeric then raise exception 'Total berubah. Muat ulang dan periksa harga stok.'; end if;
 end if;
 insert into public.tmk_checkout_requests(owner_id,request_id,result) values(u,p_id,r);
 return r;
end; $function$
;

CREATE OR REPLACE FUNCTION public.record_sale_payment(p_sale_id uuid, p_cash_received numeric, p_notes text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_owner uuid := auth.uid();
  v_sale public.sales%rowtype;
  v_returned numeric(14,2) := 0;
  v_net_total numeric(14,2);
  v_net_paid numeric(14,2);
  v_balance numeric(14,2);
  v_applied numeric(14,2);
  v_change numeric(14,2);
  v_status text; v_payment_id uuid;
begin
  if v_owner is null then raise exception 'Silakan login terlebih dahulu.'; end if;
  if p_cash_received is null or p_cash_received <= 0 then raise exception 'Jumlah pembayaran harus lebih dari nol.'; end if;
  select * into v_sale from public.sales where id=p_sale_id and owner_id=v_owner for update;
  if not found then raise exception 'Transaksi tidak ditemukan.'; end if;
  if v_sale.sale_status in ('returned','cancelled') then raise exception 'Transaksi ini sudah dibatalkan atau dikembalikan seluruhnya.'; end if;
  select coalesce(sum(line_refund_amount),0) into v_returned from public.sale_return_items ri
    join public.sale_returns r on r.id=ri.return_id where r.sale_id=p_sale_id and r.owner_id=v_owner;
  v_net_total := greatest(v_sale.total_amount-v_returned,0);
  v_net_paid := greatest(v_sale.paid_amount-v_sale.refunded_amount,0);
  v_balance := greatest(v_net_total-v_net_paid,0);
  if v_balance <= 0 then raise exception 'Transaksi ini sudah tidak memiliki sisa tagihan.'; end if;
  v_applied := least(p_cash_received,v_balance);
  v_change := greatest(p_cash_received-v_balance,0);
  insert into public.sale_payments(owner_id,sale_id,amount_received,amount_applied,change_amount,payment_method,notes,created_by)
  values(v_owner,p_sale_id,p_cash_received,v_applied,v_change,'cash',nullif(btrim(p_notes),''),v_owner) returning id into v_payment_id;
  v_status := case when v_net_paid+v_applied>=v_net_total then 'paid' else 'partial' end;
  update public.sales set paid_amount=paid_amount+v_applied,payment_status=v_status,updated_at=now()
    where id=p_sale_id and owner_id=v_owner;
  return jsonb_build_object('payment_id',v_payment_id,'sale_id',p_sale_id,'amount_applied',v_applied,'change_amount',v_change,'balance_due',greatest(v_balance-v_applied,0),'payment_status',v_status);
end;
$function$
;

CREATE OR REPLACE FUNCTION public.tmk_debt_payment(p_id uuid, p_payment jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 u uuid:=auth.uid(); r jsonb;
 v_sale_id uuid; sale public.sales%rowtype;
 method text; received numeric; expected numeric; balance numeric; returned_value numeric;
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
  method:=coalesce(p_payment->>'payment_method','cash');
  if method not in ('cash','transfer','qris') or (method<>'cash' and received>balance) then raise exception 'Nominal nontunai melebihi piutang.'; end if;
  r:=public.record_sale_payment(v_sale_id,received,p_payment->>'notes');
  update public.sale_payments set payment_method=method where id=(r->>'payment_id')::uuid and owner_id=u and sale_id=v_sale_id;
  if not found then raise exception 'Pembayaran belum tersimpan.'; end if;
  r:=r||jsonb_build_object('payment_method',method);
 end if;
 insert into public.tmk_debt_payment_requests(owner_id,request_id,result) values(u,p_id,r);
 return r;
end; $function$
;

CREATE OR REPLACE FUNCTION public.tmk_stock_operation(p_id uuid, p_operation jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 u uuid:=auth.uid(); r jsonb; result_data jsonb; k text;
 pid uuid; sid uuid; item jsonb; returned_qty numeric; returned_value numeric;
 inv public.product_inventory%rowtype; prod public.products%rowtype; sale public.sales%rowtype;
 actual_batches jsonb; expected_batches jsonb; fraction_allowed boolean; qty numeric; buy_cost numeric; sell_price numeric; pack text; factor numeric; contact uuid; method text;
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
   select * into prod from public.products where owner_id=u and id=pid and archived_at is null for update;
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
    factor:=coalesce((p_operation->>'conversion_factor')::numeric,1);
    pack:=prod.unit;
    if factor<>1 then
      pack:=btrim(p_operation->>'pack_unit');
      if pack is null or length(pack) not between 1 and 30 or lower(pack)=lower(btrim(prod.unit)) or factor<=1 or factor>1000000 or factor<>trunc(factor) or qty<>trunc(qty) then raise exception 'Periksa jumlah dan isi kemasan.'; end if;
      perform public.add_product_unit_conversion(pid,pack,factor,false);
    end if;
    method:=p_operation->>'purchase_method';
    if method not in ('cash','transfer','qris') then raise exception 'Metode pembelian tidak valid.'; end if;
    contact:=nullif(p_operation->>'supplier_id','')::uuid;
    if contact is not null and not exists(select 1 from public.shop_contacts where owner_id=u and id=contact and kind='supplier' and name=p_operation->>'supplier_name') then raise exception 'Pilih kembali pemasok.'; end if;
    result_data:=to_jsonb(public.record_inventory_purchase(pid,
     (p_operation->>'purchase_quantity')::numeric,pack,(p_operation->>'unit_cost')::numeric,
     nullif(p_operation->>'purchase_date','')::date,p_operation->>'supplier_name',p_operation->>'notes',
     (p_operation->>'selling_unit_price')::numeric,coalesce((p_operation->>'sync_existing_prices')::boolean,false)));
    update public.inventory_batches set purchase_method=method,supplier_id=contact where id=(result_data#>>'{}')::uuid and owner_id=u and product_id=pid;
    if not found then raise exception 'Pembelian belum tersimpan.'; end if;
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
   method:=coalesce(p_operation->>'refund_method','cash');
   if method not in ('cash','transfer','qris') then raise exception 'Metode retur tidak valid.';end if;
   result_data:=public.process_sale_return(sid,p_operation->'items',p_operation->>'reason',p_operation->>'notes');
   update public.sale_returns set refund_method=method where id=(result_data->>'return_id')::uuid and owner_id=u;
   if not found then raise exception 'Retur belum tersimpan.'; end if;
  else raise exception 'Jenis perubahan tidak valid.';
  end if;
  r:=jsonb_build_object('ok',true,'data',result_data);
 end if;
 insert into public.tmk_stock_operation_requests(owner_id,request_id,result) values(u,p_id,r);
 return r;
end; $function$
;

CREATE OR REPLACE FUNCTION public.tmk_export_backup()
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 select jsonb_build_object('format','tmk-owner-data-v1','owner_id',auth.uid(),'exported_at',now(),'tables',jsonb_build_object(
 'cash_counts',(select coalesce(jsonb_agg(to_jsonb(x)),'[]'::jsonb) from public.cash_counts x where x.owner_id=auth.uid()),
 'shop_contacts',(select coalesce(jsonb_agg(to_jsonb(x)),'[]'::jsonb) from public.shop_contacts x where x.owner_id=auth.uid()),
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
$function$
;

create or replace function public.shop_history(search_text text,from_time timestamptz,to_time timestamptz)
returns setof public.sales language sql stable security invoker set search_path='' as $$
 select s.* from public.sales s where s.owner_id=(select auth.uid())
 and (from_time is null or s.created_at>=from_time) and (to_time is null or s.created_at<to_time)
 and (coalesce(search_text,'')='' or strpos(lower(s.invoice_number||' '||coalesce(s.customer_name,'')),lower(search_text))>0)
 order by s.created_at desc,s.id
$$;
revoke all on function public.shop_history(text,timestamptz,timestamptz) from public,anon;
grant execute on function public.shop_history(text,timestamptz,timestamptz) to authenticated;
-- Transactional smoke test. The inner subtransaction rolls back all synthetic data.
do $test$
declare
 u uuid:=gen_random_uuid(); pid uuid; cid uuid; sid uuid; iid uuid;
 req uuid:=gen_random_uuid(); r jsonb; payload jsonb; batches jsonb;
begin
 begin
  insert into auth.users(id,aud,role,email) values(u,'authenticated','authenticated',u::text||'@example.invalid');
  perform set_config('request.jwt.claim.sub',u::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated')::text,true);
  if auth.uid() is distinct from u then raise exception 'Test auth context invalid';end if;
  pid:=public.tmk_create_stocked_product('{"name":"Synthetic smoke test","category":"Test","unit":"pcs","selling_price":10000}'::jsonb,4,6000,false);
  insert into public.shop_contacts(owner_id,kind,name) values(u,'customer','Synthetic') returning id into cid;
  select coalesce(jsonb_agg(jsonb_build_object('id',b.id,'quantity',b.remaining_quantity,'price',b.selling_unit_price) order by b.id),'[]') into batches from public.inventory_batches b where b.owner_id=u and b.product_id=pid and b.remaining_quantity>0;
  payload:=jsonb_build_object('kind','purchase','product_id',pid,'purchase_quantity',2,'purchase_unit','pcs','pack_unit','dus','conversion_factor',12,'unit_cost',72000,'selling_unit_price',10000,'expected_stock',4,'expected_price',10000,'expected_batches',batches,'purchase_method','transfer','purchase_date',current_date,'sync_existing_prices',false);
  r:=public.tmk_stock_operation(gen_random_uuid(),payload);
  if (select current_quantity from public.product_inventory where product_id=pid)<>28 or not exists(select 1 from public.inventory_batches where product_id=pid and base_quantity=24 and total_cost=144000 and base_unit_cost=6000 and purchase_method='transfer') then raise exception 'Test purchase conversion failed';end if;
  payload:=jsonb_build_object('cash',10000,'total',20000,'mode','partial','customer','Synthetic','customer_id',cid,'payment_method','qris','items',jsonb_build_array(jsonb_build_object('product_id',pid,'unit_price',10000,'quantity',2)));
  r:=public.tmk_checkout(req,payload);sid:=(r->>'sale_id')::uuid;
  if r is distinct from public.tmk_checkout(req,payload) or (select current_quantity from public.product_inventory where product_id=pid)<>26 or not exists(select 1 from public.sale_payments where sale_id=sid and payment_method='qris' and amount_applied=10000) or not exists(select 1 from public.sales where id=sid and customer_id=cid) then raise exception 'Test checkout failed';end if;
  r:=public.tmk_debt_payment(gen_random_uuid(),jsonb_build_object('sale_id',sid,'expected_balance',10000,'cash',10000,'payment_method','transfer'));
  if (r->>'balance_due')::numeric<>0 or not exists(select 1 from public.sale_payments where sale_id=sid and payment_method='transfer' and amount_applied=10000) then raise exception 'Test debt failed';end if;
  select id into strict iid from public.sale_items where sale_id=sid;
  r:=public.tmk_stock_operation(gen_random_uuid(),jsonb_build_object('kind','return','sale_id',sid,'expected_paid',20000,'expected_refunded',0,'expected_return_value',0,'items',jsonb_build_array(jsonb_build_object('sale_item_id',iid,'quantity',1,'expected_returned',0,'condition','resellable')),'reason','Synthetic test','refund_method','transfer'));
  if (select current_quantity from public.product_inventory where product_id=pid)<>27 or not exists(select 1 from public.sale_returns where sale_id=sid and refund_amount=10000 and refund_method='transfer') then raise exception 'Test return failed';end if;
  begin
   update public.products set archived_at=now() where id=pid;
   raise exception 'Archive allowed with positive stock' using errcode='XX000';
  exception when raise_exception then
   if sqlerrm not like 'Masih ada stok%' then raise;end if;
  end;
  if (select count(*) from public.shop_history('synthetic',null,null))<>1 then raise exception 'Test filtered history failed';end if;
  if jsonb_typeof(public.tmk_export_backup()->'tables'->'shop_contacts') is distinct from 'array' then raise exception 'Test backup failed';end if;
  raise exception using errcode='ZV250',message='Synthetic verification successful; roll back test data';
 exception when sqlstate 'ZV250' then null;
 end;
end $test$;

-- Tio Martani Kios V1.7.0 — Transaksi, pembayaran, piutang, dan retur.
-- Jalankan SETELAH migrasi V1.6.0 (inventory) pada Supabase.
-- Backup database sebelum menerapkan. File ini tidak dijalankan otomatis oleh aplikasi.

begin;

create table if not exists public.sales (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users(id) on delete cascade,
  invoice_number text not null,
  customer_name text,
  subtotal numeric(14,2) not null default 0 check (subtotal >= 0),
  total_amount numeric(14,2) not null default 0 check (total_amount >= 0),
  paid_amount numeric(14,2) not null default 0 check (paid_amount >= 0),
  refunded_amount numeric(14,2) not null default 0 check (refunded_amount >= 0),
  payment_status text not null default 'unpaid' check (payment_status in ('paid','partial','unpaid')),
  sale_status text not null default 'completed' check (sale_status in ('completed','partially_returned','returned','cancelled')),
  notes text,
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique(owner_id, invoice_number)
);

create table if not exists public.sale_items (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users(id) on delete cascade,
  sale_id uuid not null references public.sales(id) on delete cascade,
  product_id uuid references public.products(id) on delete set null,
  product_name text not null,
  category text,
  quantity numeric(18,4) not null check (quantity > 0),
  unit text not null,
  standard_unit_price numeric(14,2) not null check (standard_unit_price >= 0),
  sold_unit_price numeric(14,2) not null check (sold_unit_price >= 0),
  unit_cost_snapshot numeric(14,2) check (unit_cost_snapshot is null or unit_cost_snapshot >= 0),
  line_total numeric(14,2) not null check (line_total >= 0),
  created_at timestamptz not null default now()
);

create table if not exists public.sale_payments (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users(id) on delete cascade,
  sale_id uuid not null references public.sales(id) on delete cascade,
  amount_received numeric(14,2) not null check (amount_received > 0),
  amount_applied numeric(14,2) not null check (amount_applied > 0),
  change_amount numeric(14,2) not null default 0 check (change_amount >= 0),
  payment_method text not null default 'cash' check (payment_method = 'cash'),
  notes text,
  received_at timestamptz not null default now(),
  created_by uuid references auth.users(id) on delete set null
);

create table if not exists public.sale_returns (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users(id) on delete cascade,
  sale_id uuid not null references public.sales(id) on delete cascade,
  return_code text not null,
  reason text not null,
  notes text,
  refund_amount numeric(14,2) not null default 0 check (refund_amount >= 0),
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  unique(owner_id, return_code)
);

create table if not exists public.sale_return_items (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users(id) on delete cascade,
  return_id uuid not null references public.sale_returns(id) on delete cascade,
  sale_item_id uuid references public.sale_items(id) on delete set null,
  product_id uuid references public.products(id) on delete set null,
  product_name text not null,
  quantity numeric(18,4) not null check (quantity > 0),
  unit text not null,
  unit_price_snapshot numeric(14,2) not null check (unit_price_snapshot >= 0),
  line_refund_amount numeric(14,2) not null check (line_refund_amount >= 0),
  condition text not null check (condition in ('resellable','damaged')),
  notes text,
  created_at timestamptz not null default now()
);

create index if not exists sales_owner_created_idx on public.sales(owner_id, created_at desc);
create index if not exists sales_owner_customer_idx on public.sales(owner_id, lower(customer_name));
create index if not exists sale_items_sale_idx on public.sale_items(sale_id, created_at);
create index if not exists sale_payments_sale_idx on public.sale_payments(sale_id, received_at desc);
create index if not exists sale_returns_sale_idx on public.sale_returns(sale_id, created_at desc);
create index if not exists sale_return_items_item_idx on public.sale_return_items(sale_item_id);

alter table public.sales enable row level security;
alter table public.sale_items enable row level security;
alter table public.sale_payments enable row level security;
alter table public.sale_returns enable row level security;
alter table public.sale_return_items enable row level security;

drop policy if exists "Owner can read own sales" on public.sales;
create policy "Owner can read own sales" on public.sales for select to authenticated using (auth.uid() = owner_id);
drop policy if exists "Owner can read own sale items" on public.sale_items;
create policy "Owner can read own sale items" on public.sale_items for select to authenticated using (auth.uid() = owner_id);
drop policy if exists "Owner can read own sale payments" on public.sale_payments;
create policy "Owner can read own sale payments" on public.sale_payments for select to authenticated using (auth.uid() = owner_id);
drop policy if exists "Owner can read own sale returns" on public.sale_returns;
create policy "Owner can read own sale returns" on public.sale_returns for select to authenticated using (auth.uid() = owner_id);
drop policy if exists "Owner can read own sale return items" on public.sale_return_items;
create policy "Owner can read own sale return items" on public.sale_return_items for select to authenticated using (auth.uid() = owner_id);

revoke insert, update, delete on public.sales, public.sale_items, public.sale_payments, public.sale_returns, public.sale_return_items from authenticated;
grant select on public.sales, public.sale_items, public.sale_payments, public.sale_returns, public.sale_return_items to authenticated;

create or replace function public.complete_sale(
  p_items jsonb,
  p_customer_name text default null,
  p_cash_received numeric default 0,
  p_notes text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_owner uuid := auth.uid();
  v_sale_id uuid;
  v_invoice text;
  v_item jsonb;
  v_product public.products%rowtype;
  v_inventory public.product_inventory%rowtype;
  v_product_id uuid;
  v_quantity numeric(18,4);
  v_unit_price numeric(14,2);
  v_line_total numeric(14,2);
  v_subtotal numeric(14,2) := 0;
  v_paid numeric(14,2);
  v_change numeric(14,2);
  v_balance numeric(14,2);
  v_payment_status text;
begin
  if v_owner is null then raise exception 'Silakan login terlebih dahulu.'; end if;
  if jsonb_typeof(p_items) is distinct from 'array' then raise exception 'Keranjang belanja masih kosong.'; end if;
  if jsonb_array_length(p_items)=0 then raise exception 'Keranjang belanja masih kosong.'; end if;
  if p_cash_received is null or p_cash_received < 0 then raise exception 'Jumlah uang diterima tidak valid.'; end if;

  v_invoice := 'TMK-' || to_char(now() at time zone 'Asia/Jakarta','YYMMDD') || '-' || upper(substr(replace(gen_random_uuid()::text,'-',''),1,6));
  insert into public.sales(owner_id,invoice_number,customer_name,notes,created_by)
  values(v_owner,v_invoice,nullif(btrim(p_customer_name),''),nullif(btrim(p_notes),''),v_owner)
  returning id into v_sale_id;

  for v_item in select value from jsonb_array_elements(p_items) loop
    begin
      v_product_id := (v_item->>'product_id')::uuid;
      v_quantity := (v_item->>'quantity')::numeric;
      v_unit_price := (v_item->>'unit_price')::numeric;
    exception when others then
      raise exception 'Rincian barang tidak valid.';
    end;
    if v_quantity is null or v_quantity <= 0 then raise exception 'Jumlah barang harus lebih dari nol.'; end if;
    if v_unit_price is null or v_unit_price < 0 then raise exception 'Harga jual tidak valid.'; end if;

    select * into v_product from public.products where id=v_product_id and owner_id=v_owner for update;
    if not found then raise exception 'Salah satu produk tidak ditemukan. Muat ulang daftar produk.'; end if;

    if lower(btrim(coalesce(v_product.unit,'pcs'))) not in ('kg','kilogram','gram','g','liter','litre','l','ml','mililiter','meter','m','cm','ons','kuintal')
       and v_quantity <> trunc(v_quantity) then
      raise exception 'Jumlah % harus menggunakan bilangan utuh.',v_product.unit;
    end if;

    select * into v_inventory from public.product_inventory
      where product_id=v_product_id and owner_id=v_owner and stock_enabled for update;
    if found then
      if v_inventory.current_quantity < v_quantity then
        raise exception 'Stok % tidak cukup. Tersedia % %.',v_product.name,v_inventory.current_quantity,v_product.unit;
      end if;
      update public.product_inventory set current_quantity=round(current_quantity-v_quantity,4),updated_at=now()
        where product_id=v_product_id and owner_id=v_owner;
      insert into public.inventory_movements(owner_id,product_id,movement_type,quantity_delta,quantity_before,quantity_after,entered_quantity,entered_unit,conversion_factor,note,created_by)
      values(v_owner,v_product_id,'sale',-v_quantity,v_inventory.current_quantity,round(v_inventory.current_quantity-v_quantity,4),v_quantity,v_product.unit,1,'Penjualan '||v_invoice,v_owner);
    end if;

    v_line_total := round(v_quantity*v_unit_price,2);
    v_subtotal := v_subtotal + v_line_total;
    insert into public.sale_items(owner_id,sale_id,product_id,product_name,category,quantity,unit,standard_unit_price,sold_unit_price,unit_cost_snapshot,line_total)
    values(v_owner,v_sale_id,v_product_id,v_product.name,v_product.category,v_quantity,v_product.unit,v_product.selling_price,v_unit_price,v_product.cost_price,v_line_total);
  end loop;

  v_paid := least(p_cash_received,v_subtotal);
  v_change := greatest(p_cash_received-v_subtotal,0);
  v_balance := greatest(v_subtotal-v_paid,0);
  if v_balance > 0 and nullif(btrim(p_customer_name),'') is null then
    raise exception 'Nama pelanggan wajib diisi jika transaksi belum lunas.';
  end if;
  v_payment_status := case when v_balance=0 then 'paid' when v_paid>0 then 'partial' else 'unpaid' end;

  update public.sales set subtotal=v_subtotal,total_amount=v_subtotal,paid_amount=v_paid,payment_status=v_payment_status,updated_at=now()
    where id=v_sale_id and owner_id=v_owner;
  if v_paid > 0 then
    insert into public.sale_payments(owner_id,sale_id,amount_received,amount_applied,change_amount,payment_method,created_by)
    values(v_owner,v_sale_id,p_cash_received,v_paid,v_change,'cash',v_owner);
  end if;

  return jsonb_build_object('sale_id',v_sale_id,'invoice_number',v_invoice,'total_amount',v_subtotal,'paid_amount',v_paid,'balance_due',v_balance,'change_amount',v_change,'payment_status',v_payment_status);
end;
$$;

create or replace function public.record_sale_payment(
  p_sale_id uuid,
  p_cash_received numeric,
  p_notes text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_owner uuid := auth.uid();
  v_sale public.sales%rowtype;
  v_returned numeric(14,2) := 0;
  v_net_total numeric(14,2);
  v_net_paid numeric(14,2);
  v_balance numeric(14,2);
  v_applied numeric(14,2);
  v_change numeric(14,2);
  v_status text;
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
  values(v_owner,p_sale_id,p_cash_received,v_applied,v_change,'cash',nullif(btrim(p_notes),''),v_owner);
  v_status := case when v_net_paid+v_applied>=v_net_total then 'paid' else 'partial' end;
  update public.sales set paid_amount=paid_amount+v_applied,payment_status=v_status,updated_at=now()
    where id=p_sale_id and owner_id=v_owner;
  return jsonb_build_object('sale_id',p_sale_id,'amount_applied',v_applied,'change_amount',v_change,'balance_due',greatest(v_balance-v_applied,0),'payment_status',v_status);
end;
$$;

create or replace function public.process_sale_return(
  p_sale_id uuid,
  p_items jsonb,
  p_reason text,
  p_notes text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_owner uuid := auth.uid();
  v_sale public.sales%rowtype;
  v_sale_item public.sale_items%rowtype;
  v_inventory public.product_inventory%rowtype;
  v_item jsonb;
  v_return_id uuid;
  v_return_code text;
  v_sale_item_id uuid;
  v_quantity numeric(18,4);
  v_returned_before numeric(18,4);
  v_available numeric(18,4);
  v_line_refund numeric(14,2);
  v_new_return_total numeric(14,2) := 0;
  v_return_item_count integer := 0;
  v_returned_before_value numeric(14,2) := 0;
  v_net_total_after numeric(14,2);
  v_net_paid_before numeric(14,2);
  v_cash_refund numeric(14,2);
  v_total_qty numeric(18,4);
  v_returned_qty numeric(18,4);
  v_condition text;
  v_stock_before numeric(18,4);
  v_stock_after numeric(18,4);
  v_status text;
  v_payment_status text;
begin
  if v_owner is null then raise exception 'Silakan login terlebih dahulu.'; end if;
  if nullif(btrim(p_reason),'') is null then raise exception 'Alasan retur wajib diisi.'; end if;
  if jsonb_typeof(p_items) is distinct from 'array' then raise exception 'Pilih barang yang dikembalikan.'; end if;
  if jsonb_array_length(p_items)=0 then raise exception 'Pilih barang yang dikembalikan.'; end if;
  select * into v_sale from public.sales where id=p_sale_id and owner_id=v_owner for update;
  if not found then raise exception 'Transaksi tidak ditemukan.'; end if;
  if v_sale.sale_status in ('returned','cancelled') then raise exception 'Transaksi sudah dikembalikan seluruhnya.'; end if;

  v_return_code := 'RET-' || to_char(now() at time zone 'Asia/Jakarta','YYMMDD') || '-' || upper(substr(replace(gen_random_uuid()::text,'-',''),1,6));
  insert into public.sale_returns(owner_id,sale_id,return_code,reason,notes,created_by)
  values(v_owner,p_sale_id,v_return_code,btrim(p_reason),nullif(btrim(p_notes),''),v_owner)
  returning id into v_return_id;

  for v_item in select value from jsonb_array_elements(p_items) loop
    begin
      v_sale_item_id := (v_item->>'sale_item_id')::uuid;
      v_quantity := (v_item->>'quantity')::numeric;
      v_condition := coalesce(v_item->>'condition','resellable');
    exception when others then
      raise exception 'Rincian retur tidak valid.';
    end;
    if v_quantity is null or v_quantity <= 0 then raise exception 'Jumlah barang retur harus lebih dari nol.'; end if;
    if v_condition not in ('resellable','damaged') then raise exception 'Kondisi barang retur tidak valid.'; end if;
    select * into v_sale_item from public.sale_items where id=v_sale_item_id and sale_id=p_sale_id and owner_id=v_owner for update;
    if not found then raise exception 'Barang transaksi tidak ditemukan.'; end if;
    if lower(btrim(v_sale_item.unit)) not in ('kg','kilogram','gram','g','liter','litre','l','ml','mililiter','meter','m','cm','ons','kuintal')
       and v_quantity <> trunc(v_quantity) then raise exception 'Jumlah % harus menggunakan bilangan utuh.',v_sale_item.unit; end if;
    select coalesce(sum(ri.quantity),0) into v_returned_before from public.sale_return_items ri
      join public.sale_returns r on r.id=ri.return_id where r.sale_id=p_sale_id and ri.sale_item_id=v_sale_item_id and r.owner_id=v_owner;
    v_available := v_sale_item.quantity-v_returned_before;
    if v_quantity > v_available then raise exception 'Jumlah retur % melebihi sisa barang yang dapat dikembalikan (% %).',v_sale_item.product_name,v_available,v_sale_item.unit; end if;
    v_line_refund := round(v_quantity*v_sale_item.sold_unit_price,2);
    v_new_return_total := v_new_return_total+v_line_refund;
    v_return_item_count := v_return_item_count+1;
    insert into public.sale_return_items(owner_id,return_id,sale_item_id,product_id,product_name,quantity,unit,unit_price_snapshot,line_refund_amount,condition,notes)
    values(v_owner,v_return_id,v_sale_item.id,v_sale_item.product_id,v_sale_item.product_name,v_quantity,v_sale_item.unit,v_sale_item.sold_unit_price,v_line_refund,v_condition,nullif(btrim(v_item->>'notes'),''));

    if v_condition='resellable' and v_sale_item.product_id is not null then
      select * into v_inventory from public.product_inventory where product_id=v_sale_item.product_id and owner_id=v_owner and stock_enabled for update;
      if found then
        v_stock_before := v_inventory.current_quantity;
        v_stock_after := round(v_stock_before+v_quantity,4);
        update public.product_inventory set current_quantity=v_stock_after,updated_at=now() where product_id=v_sale_item.product_id and owner_id=v_owner;
        insert into public.inventory_movements(owner_id,product_id,movement_type,quantity_delta,quantity_before,quantity_after,entered_quantity,entered_unit,conversion_factor,note,created_by)
        values(v_owner,v_sale_item.product_id,'return',v_quantity,v_stock_before,v_stock_after,v_quantity,v_sale_item.unit,1,'Retur dari '||v_sale.invoice_number,v_owner);
      end if;
    end if;
  end loop;

  if v_return_item_count=0 then raise exception 'Tidak ada barang yang dipilih untuk diretur.'; end if;
  select coalesce(sum(line_refund_amount),0) into v_returned_before_value from public.sale_return_items ri
    join public.sale_returns r on r.id=ri.return_id where r.sale_id=p_sale_id and r.id<>v_return_id and r.owner_id=v_owner;
  v_net_total_after := greatest(v_sale.total_amount-v_returned_before_value-v_new_return_total,0);
  v_net_paid_before := greatest(v_sale.paid_amount-v_sale.refunded_amount,0);
  v_cash_refund := greatest(v_net_paid_before-v_net_total_after,0);
  update public.sale_returns set refund_amount=v_cash_refund where id=v_return_id and owner_id=v_owner;

  select coalesce(sum(quantity),0) into v_total_qty from public.sale_items where sale_id=p_sale_id and owner_id=v_owner;
  select coalesce(sum(ri.quantity),0) into v_returned_qty from public.sale_return_items ri
    join public.sale_returns r on r.id=ri.return_id where r.sale_id=p_sale_id and r.owner_id=v_owner;
  if v_returned_qty>=v_total_qty then
    v_status := case when v_sale.paid_amount>0 then 'returned' else 'cancelled' end;
  else
    v_status := 'partially_returned';
  end if;
  v_payment_status := case
    when v_net_total_after=0 then 'paid'
    when v_net_paid_before-v_cash_refund<=0 then 'unpaid'
    when v_net_paid_before-v_cash_refund>=v_net_total_after then 'paid'
    else 'partial' end;
  update public.sales set refunded_amount=refunded_amount+v_cash_refund,sale_status=v_status,payment_status=v_payment_status,updated_at=now()
    where id=p_sale_id and owner_id=v_owner;

  return jsonb_build_object('return_id',v_return_id,'return_code',v_return_code,'returned_value',v_new_return_total,'refund_amount',v_cash_refund,'remaining_balance',greatest(v_net_total_after-(v_net_paid_before-v_cash_refund),0),'sale_status',v_status,'payment_status',v_payment_status);
end;
$$;

revoke all on function public.complete_sale(jsonb,text,numeric,text) from public, anon;
revoke all on function public.record_sale_payment(uuid,numeric,text) from public, anon;
revoke all on function public.process_sale_return(uuid,jsonb,text,text) from public, anon;
grant execute on function public.complete_sale(jsonb,text,numeric,text) to authenticated;
grant execute on function public.record_sale_payment(uuid,numeric,text) to authenticated;
grant execute on function public.process_sale_return(uuid,jsonb,text,text) to authenticated;

commit;

-- Pemeriksaan pascamigrasi:
-- select count(*) from public.sales where owner_id=auth.uid();
-- select count(*) from public.sale_items where owner_id=auth.uid();

-- Tio Martani Kios V1.6.0
-- Modul persediaan opsional per produk, batch pembelian, konversi satuan, dan kartu stok.
-- Jalankan setelah migrasi V1.5.0, R2, dan R3. Backup database terlebih dahulu.
-- Paket ini tidak menjalankan migrasi secara otomatis.

begin;

create table if not exists public.product_inventory (
  product_id uuid primary key references public.products(id) on delete cascade,
  owner_id uuid not null references auth.users(id) on delete cascade,
  stock_enabled boolean not null default true,
  current_quantity numeric(18,4) not null default 0 check (current_quantity >= 0),
  minimum_quantity numeric(18,4) not null default 0 check (minimum_quantity >= 0),
  allow_fraction boolean not null default false,
  cost_basis_complete boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.product_unit_conversions (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users(id) on delete cascade,
  product_id uuid not null references public.products(id) on delete cascade,
  unit_name text not null check (length(btrim(unit_name)) between 1 and 30),
  conversion_factor numeric(18,6) not null check (conversion_factor > 0),
  allow_fraction boolean not null default false,
  created_at timestamptz not null default now(),
  unique(product_id, unit_name)
);

create table if not exists public.inventory_batches (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users(id) on delete cascade,
  product_id uuid not null references public.products(id) on delete cascade,
  purchase_date date not null default current_date,
  purchase_quantity numeric(18,4) not null check (purchase_quantity > 0),
  purchase_unit text not null,
  conversion_factor numeric(18,6) not null check (conversion_factor > 0),
  base_quantity numeric(18,4) not null check (base_quantity > 0),
  base_unit text not null,
  unit_cost numeric(14,2) not null check (unit_cost >= 0),
  total_cost numeric(14,2) not null check (total_cost >= 0),
  base_unit_cost numeric(14,4) not null check (base_unit_cost >= 0),
  supplier_name text,
  notes text,
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now()
);

create table if not exists public.inventory_movements (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users(id) on delete cascade,
  product_id uuid not null references public.products(id) on delete cascade,
  batch_id uuid references public.inventory_batches(id) on delete set null,
  movement_type text not null check (movement_type in ('opening','purchase','adjustment_in','adjustment_out','sale','return','damage','loss')),
  quantity_delta numeric(18,4) not null check (quantity_delta <> 0),
  quantity_before numeric(18,4) not null check (quantity_before >= 0),
  quantity_after numeric(18,4) not null check (quantity_after >= 0),
  entered_quantity numeric(18,4),
  entered_unit text,
  conversion_factor numeric(18,6) not null default 1 check (conversion_factor > 0),
  note text,
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now()
);

create index if not exists product_inventory_owner_enabled_idx
  on public.product_inventory(owner_id, stock_enabled);
create index if not exists product_unit_conversions_product_idx
  on public.product_unit_conversions(product_id);
create index if not exists inventory_batches_product_date_idx
  on public.inventory_batches(product_id, created_at desc);
create index if not exists inventory_movements_product_date_idx
  on public.inventory_movements(product_id, created_at desc);

alter table public.product_inventory enable row level security;
alter table public.product_unit_conversions enable row level security;
alter table public.inventory_batches enable row level security;
alter table public.inventory_movements enable row level security;

drop policy if exists "Owner can read own product inventory" on public.product_inventory;
create policy "Owner can read own product inventory" on public.product_inventory
  for select to authenticated using (auth.uid() = owner_id);
drop policy if exists "Owner can read own unit conversions" on public.product_unit_conversions;
create policy "Owner can read own unit conversions" on public.product_unit_conversions
  for select to authenticated using (auth.uid() = owner_id);
drop policy if exists "Owner can read own inventory batches" on public.inventory_batches;
create policy "Owner can read own inventory batches" on public.inventory_batches
  for select to authenticated using (auth.uid() = owner_id);
drop policy if exists "Owner can read own inventory movements" on public.inventory_movements;
create policy "Owner can read own inventory movements" on public.inventory_movements
  for select to authenticated using (auth.uid() = owner_id);

revoke insert, update, delete on public.product_inventory from authenticated;
revoke insert, update, delete on public.inventory_batches from authenticated;
revoke insert, update, delete on public.inventory_movements from authenticated;
revoke insert, update, delete on public.product_unit_conversions from authenticated;

create or replace function public.set_product_inventory(
  p_product_id uuid,
  p_initial_quantity numeric,
  p_minimum_quantity numeric default 0,
  p_allow_fraction boolean default false,
  p_initial_unit_cost numeric default null
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_product public.products%rowtype;
  v_inventory public.product_inventory%rowtype;
  v_exists boolean;
begin
  if auth.uid() is null then raise exception 'Silakan login terlebih dahulu.'; end if;
  if p_initial_quantity is null or p_initial_quantity < 0 then raise exception 'Stok awal tidak valid.'; end if;
  if p_minimum_quantity is null or p_minimum_quantity < 0 then raise exception 'Batas stok minimum tidak valid.'; end if;
  if p_initial_unit_cost is not null and p_initial_unit_cost < 0 then raise exception 'Modal stok awal tidak valid.'; end if;
  if not coalesce(p_allow_fraction,false) and (p_initial_quantity <> trunc(p_initial_quantity) or p_minimum_quantity <> trunc(p_minimum_quantity)) then
    raise exception 'Satuan produk ini harus menggunakan jumlah utuh.';
  end if;

  select * into v_product from public.products
  where id = p_product_id and owner_id = auth.uid() for update;
  if not found then raise exception 'Produk tidak ditemukan atau bukan milik akun ini.'; end if;

  select * into v_inventory from public.product_inventory
  where product_id = p_product_id for update;
  v_exists := found;

  if v_exists then
    update public.product_inventory
      set stock_enabled = true, minimum_quantity = p_minimum_quantity,
          allow_fraction = p_allow_fraction, updated_at = now()
      where product_id = p_product_id;
    return;
  end if;

  insert into public.product_inventory
    (product_id, owner_id, stock_enabled, current_quantity, minimum_quantity, allow_fraction, cost_basis_complete)
  values
    (p_product_id, auth.uid(), true, p_initial_quantity, p_minimum_quantity, p_allow_fraction,
     (p_initial_quantity = 0 or p_initial_unit_cost is not null or v_product.cost_price is not null));

  if p_initial_quantity > 0 then
    insert into public.inventory_movements
      (owner_id, product_id, movement_type, quantity_delta, quantity_before, quantity_after,
       entered_quantity, entered_unit, conversion_factor, note, created_by)
    values
      (auth.uid(), p_product_id, 'opening', p_initial_quantity, 0, p_initial_quantity,
       p_initial_quantity, v_product.unit, 1, 'Stok awal saat pengaktifan persediaan', auth.uid());
  end if;

  if p_initial_unit_cost is not null then
    update public.products set cost_price = p_initial_unit_cost, updated_at = now()
    where id = p_product_id and owner_id = auth.uid();
  end if;
end;
$$;

create or replace function public.add_product_unit_conversion(
  p_product_id uuid,
  p_unit_name text,
  p_conversion_factor numeric,
  p_allow_fraction boolean default false
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_product public.products%rowtype;
  v_id uuid;
begin
  if auth.uid() is null then raise exception 'Silakan login terlebih dahulu.'; end if;
  if p_unit_name is null or length(btrim(p_unit_name)) = 0 or length(btrim(p_unit_name)) > 30 then
    raise exception 'Nama satuan tidak valid.';
  end if;
  if p_conversion_factor is null or p_conversion_factor <= 0 then raise exception 'Nilai konversi harus lebih dari nol.'; end if;

  select * into v_product from public.products
  where id = p_product_id and owner_id = auth.uid();
  if not found then raise exception 'Produk tidak ditemukan.'; end if;
  if lower(btrim(p_unit_name)) = lower(btrim(v_product.unit)) then raise exception 'Satuan tambahan harus berbeda dari satuan dasar.'; end if;
  if not exists(select 1 from public.product_inventory where product_id=p_product_id and owner_id=auth.uid() and stock_enabled) then
    raise exception 'Aktifkan pengelolaan stok terlebih dahulu.';
  end if;

  insert into public.product_unit_conversions(owner_id,product_id,unit_name,conversion_factor,allow_fraction)
  values(auth.uid(),p_product_id,btrim(p_unit_name),p_conversion_factor,p_allow_fraction)
  on conflict(product_id,unit_name) do update
    set conversion_factor=excluded.conversion_factor,allow_fraction=excluded.allow_fraction
  returning id into v_id;
  return v_id;
end;
$$;

create or replace function public.record_inventory_purchase(
  p_product_id uuid,
  p_purchase_quantity numeric,
  p_purchase_unit text,
  p_unit_cost numeric,
  p_purchase_date date default current_date,
  p_supplier_name text default null,
  p_notes text default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_product public.products%rowtype;
  v_inventory public.product_inventory%rowtype;
  v_conversion public.product_unit_conversions%rowtype;
  v_factor numeric(18,6) := 1;
  v_allow_fraction boolean;
  v_base_quantity numeric(18,4);
  v_total_cost numeric(14,2);
  v_base_unit_cost numeric(14,4);
  v_before numeric(18,4);
  v_after numeric(18,4);
  v_new_average numeric(14,2);
  v_batch_id uuid;
begin
  if auth.uid() is null then raise exception 'Silakan login terlebih dahulu.'; end if;
  if p_purchase_quantity is null or p_purchase_quantity <= 0 then raise exception 'Jumlah pembelian harus lebih dari nol.'; end if;
  if p_unit_cost is null or p_unit_cost < 0 then raise exception 'Harga beli tidak valid.'; end if;

  select * into v_product from public.products
  where id=p_product_id and owner_id=auth.uid() for update;
  if not found then raise exception 'Produk tidak ditemukan.'; end if;
  select * into v_inventory from public.product_inventory
  where product_id=p_product_id and owner_id=auth.uid() and stock_enabled for update;
  if not found then raise exception 'Pengelolaan stok produk belum aktif.'; end if;

  if lower(btrim(p_purchase_unit))=lower(btrim(v_product.unit)) then
    v_factor:=1;
    v_allow_fraction:=v_inventory.allow_fraction;
  else
    select * into v_conversion from public.product_unit_conversions
    where product_id=p_product_id and owner_id=auth.uid()
      and lower(btrim(unit_name))=lower(btrim(p_purchase_unit));
    if not found then raise exception 'Satuan pembelian belum terdaftar untuk produk ini.'; end if;
    v_factor:=v_conversion.conversion_factor;
    v_allow_fraction:=v_conversion.allow_fraction;
  end if;

  if not v_allow_fraction and p_purchase_quantity<>trunc(p_purchase_quantity) then
    raise exception 'Satuan % harus menggunakan jumlah utuh.',p_purchase_unit;
  end if;

  v_base_quantity:=round(p_purchase_quantity*v_factor,4);
  v_total_cost:=round(p_purchase_quantity*p_unit_cost,2);
  v_base_unit_cost:=case when v_base_quantity>0 then round(v_total_cost/v_base_quantity,4) else 0 end;
  v_before:=v_inventory.current_quantity;
  v_after:=round(v_before+v_base_quantity,4);

  if v_before<=0 then
    v_new_average:=round(v_base_unit_cost,2);
  elsif v_inventory.cost_basis_complete and v_product.cost_price is not null then
    v_new_average:=round(((v_before*v_product.cost_price)+v_total_cost)/v_after,2);
  else
    v_new_average:=null;
  end if;

  insert into public.inventory_batches
    (owner_id,product_id,purchase_date,purchase_quantity,purchase_unit,conversion_factor,
     base_quantity,base_unit,unit_cost,total_cost,base_unit_cost,supplier_name,notes,created_by)
  values
    (auth.uid(),p_product_id,coalesce(p_purchase_date,current_date),p_purchase_quantity,btrim(p_purchase_unit),v_factor,
     v_base_quantity,v_product.unit,p_unit_cost,v_total_cost,v_base_unit_cost,nullif(btrim(p_supplier_name),''),nullif(btrim(p_notes),''),auth.uid())
  returning id into v_batch_id;

  update public.product_inventory
    set current_quantity=v_after,updated_at=now(),
        cost_basis_complete=case when v_before<=0 then true else cost_basis_complete end
    where product_id=p_product_id;

  insert into public.inventory_movements
    (owner_id,product_id,batch_id,movement_type,quantity_delta,quantity_before,quantity_after,
     entered_quantity,entered_unit,conversion_factor,note,created_by)
  values
    (auth.uid(),p_product_id,v_batch_id,'purchase',v_base_quantity,v_before,v_after,
     p_purchase_quantity,btrim(p_purchase_unit),v_factor,coalesce(nullif(btrim(p_notes),''),'Pembelian barang'),auth.uid());

  if v_new_average is not null then
    update public.products set cost_price=v_new_average,updated_at=now()
    where id=p_product_id and owner_id=auth.uid();
  end if;
  return v_batch_id;
end;
$$;

create or replace function public.adjust_inventory_stock(
  p_product_id uuid,
  p_direction text,
  p_quantity numeric,
  p_note text
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_inventory public.product_inventory%rowtype;
  v_product public.products%rowtype;
  v_delta numeric(18,4);
  v_after numeric(18,4);
begin
  if auth.uid() is null then raise exception 'Silakan login terlebih dahulu.'; end if;
  if p_direction not in ('increase','decrease') then raise exception 'Jenis penyesuaian tidak valid.'; end if;
  if p_quantity is null or p_quantity<=0 then raise exception 'Jumlah penyesuaian harus lebih dari nol.'; end if;
  if p_note is null or length(btrim(p_note))=0 then raise exception 'Alasan perubahan stok wajib diisi.'; end if;

  select * into v_product from public.products where id=p_product_id and owner_id=auth.uid();
  if not found then raise exception 'Produk tidak ditemukan.'; end if;
  select * into v_inventory from public.product_inventory
  where product_id=p_product_id and owner_id=auth.uid() and stock_enabled for update;
  if not found then raise exception 'Pengelolaan stok produk belum aktif.'; end if;
  if not v_inventory.allow_fraction and p_quantity<>trunc(p_quantity) then raise exception 'Satuan produk ini harus menggunakan jumlah utuh.'; end if;

  v_delta:=case when p_direction='increase' then p_quantity else -p_quantity end;
  v_after:=round(v_inventory.current_quantity+v_delta,4);
  if v_after<0 then raise exception 'Stok tidak boleh menjadi negatif.'; end if;

  update public.product_inventory
    set current_quantity=v_after,updated_at=now(),
        cost_basis_complete=case when v_after=0 then true else cost_basis_complete end
    where product_id=p_product_id;

  insert into public.inventory_movements
    (owner_id,product_id,movement_type,quantity_delta,quantity_before,quantity_after,
     entered_quantity,entered_unit,conversion_factor,note,created_by)
  values
    (auth.uid(),p_product_id,case when p_direction='increase' then 'adjustment_in' else 'adjustment_out' end,
     v_delta,v_inventory.current_quantity,v_after,p_quantity,v_product.unit,1,btrim(p_note),auth.uid());
end;
$$;

revoke all on function public.set_product_inventory(uuid,numeric,numeric,boolean,numeric) from public, anon;
revoke all on function public.add_product_unit_conversion(uuid,text,numeric,boolean) from public, anon;
revoke all on function public.record_inventory_purchase(uuid,numeric,text,numeric,date,text,text) from public, anon;
revoke all on function public.adjust_inventory_stock(uuid,text,numeric,text) from public, anon;

grant select on public.product_inventory, public.product_unit_conversions, public.inventory_batches, public.inventory_movements to authenticated;
grant execute on function public.set_product_inventory(uuid,numeric,numeric,boolean,numeric) to authenticated;
grant execute on function public.add_product_unit_conversion(uuid,text,numeric,boolean) to authenticated;
grant execute on function public.record_inventory_purchase(uuid,numeric,text,numeric,date,text,text) to authenticated;
grant execute on function public.adjust_inventory_stock(uuid,text,numeric,text) to authenticated;

commit;

-- Setelah migrasi:
-- SELECT p.name, i.current_quantity, p.unit, i.minimum_quantity
-- FROM public.product_inventory i JOIN public.products p ON p.id=i.product_id
-- WHERE i.owner_id=auth.uid() AND i.stock_enabled;

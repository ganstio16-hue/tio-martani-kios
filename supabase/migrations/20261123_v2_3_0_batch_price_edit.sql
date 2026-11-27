-- Tio Martani Kios V2.3.0
-- Edit harga beli/jual per kelompok stok yang masih tersedia.
-- Mencatat riwayat perubahan harga dan memastikan transaksi lama tetap memakai snapshot-nya.
-- Jalankan SETELAH migrasi V2.0.0 dan V2.1.0. Backup database terlebih dahulu.

begin;

create table if not exists public.inventory_batch_price_history (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users(id) on delete cascade,
  product_id uuid not null references public.products(id) on delete cascade,
  batch_id uuid not null references public.inventory_batches(id) on delete cascade,
  old_base_unit_cost numeric(14,4),
  new_base_unit_cost numeric(14,4),
  old_cost_known boolean not null default false,
  new_cost_known boolean not null default false,
  old_selling_unit_price numeric(14,2) not null check (old_selling_unit_price >= 0),
  new_selling_unit_price numeric(14,2) not null check (new_selling_unit_price >= 0),
  note text not null check (length(btrim(note)) between 1 and 180),
  changed_by uuid references auth.users(id) on delete set null,
  changed_at timestamptz not null default now()
);

create index if not exists inventory_batch_price_history_product_date_idx
  on public.inventory_batch_price_history(product_id, changed_at desc);
create index if not exists inventory_batch_price_history_batch_date_idx
  on public.inventory_batch_price_history(batch_id, changed_at desc);

alter table public.inventory_batch_price_history enable row level security;
drop policy if exists "Owner can read own inventory batch price history" on public.inventory_batch_price_history;
create policy "Owner can read own inventory batch price history"
  on public.inventory_batch_price_history
  for select to authenticated
  using (auth.uid() = owner_id);
revoke insert, update, delete on public.inventory_batch_price_history from anon, authenticated;
grant select on public.inventory_batch_price_history to authenticated;

-- Pembelian tetap membuat batch baru. Jika pemilik memilih menyamakan harga,
-- perubahan pada setiap batch lama yang masih tersisa dicatat ke riwayat.
create or replace function public.record_inventory_purchase(
  p_product_id uuid,
  p_purchase_quantity numeric,
  p_purchase_unit text,
  p_unit_cost numeric,
  p_purchase_date date default current_date,
  p_supplier_name text default null,
  p_notes text default null,
  p_selling_unit_price numeric default null,
  p_sync_existing_prices boolean default false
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
  v_factor numeric(18,6):=1;
  v_allow_fraction boolean;
  v_base_quantity numeric(18,4);
  v_total_cost numeric(14,2);
  v_base_unit_cost numeric(14,4);
  v_selling_price numeric(14,2);
  v_before numeric(18,4);
  v_after numeric(18,4);
  v_batch_stock numeric(18,4);
  v_batch_id uuid;
begin
  if auth.uid() is null then raise exception 'Silakan login terlebih dahulu.'; end if;
  if p_purchase_quantity is null or p_purchase_quantity<=0 then raise exception 'Jumlah pembelian harus lebih dari nol.'; end if;
  if p_unit_cost is null or p_unit_cost<0 then raise exception 'Harga beli tidak valid.'; end if;
  select * into v_product from public.products
    where id=p_product_id and owner_id=auth.uid() for update;
  if not found then raise exception 'Produk tidak ditemukan.'; end if;
  select * into v_inventory from public.product_inventory
    where product_id=p_product_id and owner_id=auth.uid() and stock_enabled for update;
  if not found then raise exception 'Pengelolaan stok produk belum aktif.'; end if;

  if lower(btrim(p_purchase_unit))=lower(btrim(v_product.unit)) then
    v_factor:=1; v_allow_fraction:=v_inventory.allow_fraction;
  else
    select * into v_conversion from public.product_unit_conversions
      where product_id=p_product_id and owner_id=auth.uid()
        and lower(btrim(unit_name))=lower(btrim(p_purchase_unit));
    if not found then raise exception 'Satuan pembelian belum terdaftar untuk produk ini.'; end if;
    v_factor:=v_conversion.conversion_factor; v_allow_fraction:=v_conversion.allow_fraction;
  end if;
  if not v_allow_fraction and p_purchase_quantity<>trunc(p_purchase_quantity) then
    raise exception 'Satuan % harus menggunakan jumlah utuh.',p_purchase_unit;
  end if;

  v_base_quantity:=round(p_purchase_quantity*v_factor,4);
  v_total_cost:=round(p_purchase_quantity*p_unit_cost,2);
  v_base_unit_cost:=case when v_base_quantity>0 then round(v_total_cost/v_base_quantity,4) else 0 end;
  v_selling_price:=coalesce(p_selling_unit_price,v_product.selling_price,0);
  if v_selling_price<0 then raise exception 'Harga jual tidak valid.'; end if;
  v_before:=v_inventory.current_quantity;
  select coalesce(sum(remaining_quantity),0) into v_batch_stock
    from public.inventory_batches where product_id=p_product_id and owner_id=auth.uid();
  if abs(v_batch_stock-v_before)>0.0001 then
    raise exception 'Jumlah stok dan rincian batch tidak cocok. Periksa riwayat stok sebelum mencatat pembelian.';
  end if;
  v_after:=round(v_before+v_base_quantity,4);

  if coalesce(p_sync_existing_prices,false) then
    insert into public.inventory_batch_price_history
      (owner_id,product_id,batch_id,old_base_unit_cost,new_base_unit_cost,
       old_cost_known,new_cost_known,old_selling_unit_price,new_selling_unit_price,note,changed_by)
    select auth.uid(),b.product_id,b.id,
      case when b.cost_known then b.base_unit_cost else null end,
      case when b.cost_known then b.base_unit_cost else null end,
      b.cost_known,b.cost_known,b.selling_unit_price,v_selling_price,
      'Harga jual disamakan saat barang masuk',auth.uid()
    from public.inventory_batches b
    where b.product_id=p_product_id and b.owner_id=auth.uid()
      and b.remaining_quantity>0 and b.selling_unit_price is distinct from v_selling_price;

    update public.inventory_batches
      set selling_unit_price=v_selling_price
      where product_id=p_product_id and owner_id=auth.uid()
        and remaining_quantity>0 and selling_unit_price is distinct from v_selling_price;
  end if;

  insert into public.inventory_batches
    (owner_id,product_id,purchase_date,purchase_quantity,purchase_unit,conversion_factor,
     base_quantity,base_unit,unit_cost,total_cost,base_unit_cost,supplier_name,notes,created_by,
     remaining_quantity,selling_unit_price,cost_known,batch_type)
  values
    (auth.uid(),p_product_id,coalesce(p_purchase_date,current_date),p_purchase_quantity,btrim(p_purchase_unit),v_factor,
     v_base_quantity,v_product.unit,p_unit_cost,v_total_cost,v_base_unit_cost,
     nullif(btrim(p_supplier_name),''),nullif(btrim(p_notes),''),auth.uid(),
     v_base_quantity,v_selling_price,true,'purchase')
  returning id into v_batch_id;

  update public.product_inventory
    set current_quantity=v_after,updated_at=now(),cost_basis_complete=true
    where product_id=p_product_id and owner_id=auth.uid();
  update public.products set selling_price=v_selling_price,updated_at=now()
    where id=p_product_id and owner_id=auth.uid();

  insert into public.inventory_movements
    (owner_id,product_id,batch_id,movement_type,quantity_delta,quantity_before,quantity_after,
     entered_quantity,entered_unit,conversion_factor,note,created_by)
  values
    (auth.uid(),p_product_id,v_batch_id,'purchase',v_base_quantity,v_before,v_after,
     p_purchase_quantity,btrim(p_purchase_unit),v_factor,
     coalesce(nullif(btrim(p_notes),''),'Pembelian barang'),auth.uid());
  return v_batch_id;
end;
$$;

-- Mengubah harga hanya untuk sisa stok pada batch yang dipilih.
-- Snapshot harga jual dan HPP di sale_items tidak disentuh.
create or replace function public.update_inventory_batch_prices(
  p_batch_id uuid,
  p_update_cost boolean,
  p_base_unit_cost numeric default null,
  p_update_selling boolean default false,
  p_selling_unit_price numeric default null,
  p_note text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_batch public.inventory_batches%rowtype;
  v_old_cost_known boolean;
  v_new_cost_known boolean;
  v_old_base_cost numeric(14,4);
  v_new_base_cost numeric(14,4);
  v_old_selling numeric(14,2);
  v_new_selling numeric(14,2);
  v_cost_changed boolean:=false;
  v_selling_changed boolean:=false;
begin
  if auth.uid() is null then raise exception 'Silakan login terlebih dahulu.'; end if;
  if coalesce(p_update_cost,false)=false and coalesce(p_update_selling,false)=false then
    raise exception 'Pilih harga beli atau harga jual yang ingin diubah.';
  end if;
  if coalesce(p_update_cost,false) and (p_base_unit_cost is null or p_base_unit_cost<0) then
    raise exception 'Harga beli per satuan stok tidak valid.';
  end if;
  if coalesce(p_update_selling,false) and (p_selling_unit_price is null or p_selling_unit_price<0) then
    raise exception 'Harga jual tidak valid.';
  end if;
  if nullif(btrim(p_note),'') is null or length(btrim(p_note))>180 then
    raise exception 'Alasan perubahan wajib diisi (maksimal 180 karakter).';
  end if;

  select b.* into v_batch
  from public.inventory_batches b
  join public.products p on p.id=b.product_id and p.owner_id=auth.uid()
  join public.product_inventory i on i.product_id=b.product_id and i.owner_id=auth.uid() and i.stock_enabled=true
  where b.id=p_batch_id and b.owner_id=auth.uid() and b.remaining_quantity>0
  for update of b;
  if not found then raise exception 'Kelompok stok tidak ditemukan, stok sudah habis, atau pemantauan stok tidak aktif.'; end if;

  v_old_cost_known:=coalesce(v_batch.cost_known,false);
  v_old_base_cost:=case when v_old_cost_known then v_batch.base_unit_cost else null end;
  v_new_cost_known:=v_old_cost_known;
  v_new_base_cost:=v_old_base_cost;
  v_old_selling:=v_batch.selling_unit_price;
  v_new_selling:=v_old_selling;

  if coalesce(p_update_cost,false) then
    v_cost_changed:=not v_old_cost_known or v_batch.base_unit_cost is distinct from p_base_unit_cost;
    if v_cost_changed then
      v_new_cost_known:=true;
      v_new_base_cost:=p_base_unit_cost;
    end if;
  end if;
  if coalesce(p_update_selling,false) then
    v_selling_changed:=v_batch.selling_unit_price is distinct from p_selling_unit_price;
    if v_selling_changed then v_new_selling:=p_selling_unit_price; end if;
  end if;
  if not v_cost_changed and not v_selling_changed then
    return jsonb_build_object('updated',false,'message','Tidak ada perubahan harga.');
  end if;

  insert into public.inventory_batch_price_history
    (owner_id,product_id,batch_id,old_base_unit_cost,new_base_unit_cost,
     old_cost_known,new_cost_known,old_selling_unit_price,new_selling_unit_price,note,changed_by)
  values
    (auth.uid(),v_batch.product_id,v_batch.id,v_old_base_cost,v_new_base_cost,
     v_old_cost_known,v_new_cost_known,v_old_selling,v_new_selling,btrim(p_note),auth.uid());

  update public.inventory_batches
  set base_unit_cost=case when v_cost_changed then v_new_base_cost else base_unit_cost end,
      cost_known=case when v_cost_changed then true else cost_known end,
      selling_unit_price=case when v_selling_changed then v_new_selling else selling_unit_price end
  where id=v_batch.id and owner_id=auth.uid();

  if v_cost_changed then
    update public.product_inventory i
    set cost_basis_complete = not exists (
      select 1 from public.inventory_batches b
      where b.product_id=v_batch.product_id and b.owner_id=auth.uid()
        and b.remaining_quantity>0 and coalesce(b.cost_known,false)=false
    ), updated_at=now()
    where i.product_id=v_batch.product_id and i.owner_id=auth.uid();
  end if;

  -- Harga produk dipakai sebagai nilai awal untuk pembelian berikutnya.
  -- Hanya ubah default tersebut bila batch yang diedit adalah batch terakhir.
  if v_selling_changed and v_batch.id=(
    select b2.id from public.inventory_batches b2
    where b2.product_id=v_batch.product_id and b2.owner_id=auth.uid()
    order by b2.created_at desc,b2.id desc limit 1
  ) then
    update public.products set selling_price=v_new_selling,updated_at=now()
    where id=v_batch.product_id and owner_id=auth.uid();
  end if;

  return jsonb_build_object('updated',true,'batch_id',v_batch.id,
    'remaining_quantity',v_batch.remaining_quantity,
    'cost_changed',v_cost_changed,'selling_changed',v_selling_changed);
end;
$$;

revoke all on function public.record_inventory_purchase(uuid,numeric,text,numeric,date,text,text,numeric,boolean) from public, anon;
revoke all on function public.update_inventory_batch_prices(uuid,boolean,numeric,boolean,numeric,text) from public, anon;
grant execute on function public.record_inventory_purchase(uuid,numeric,text,numeric,date,text,text,numeric,boolean) to authenticated;
grant execute on function public.update_inventory_batch_prices(uuid,boolean,numeric,boolean,numeric,text) to authenticated;

notify pgrst, 'reload schema';
commit;

-- Uji setelah migrasi:
-- 1. Catat dua pembelian dengan harga jual berbeda; pilih Batal pada konfirmasi.
-- 2. Pastikan batch lama dan batch baru tetap memiliki harga masing-masing.
-- 3. Ubah harga beli/jual pada batch yang masih tersisa.
-- 4. Pastikan hanya sisa batch yang berubah; sale_items lama tetap sama.
-- 5. Jual melewati dua batch dan cocokkan harga jual serta HPP FIFO.

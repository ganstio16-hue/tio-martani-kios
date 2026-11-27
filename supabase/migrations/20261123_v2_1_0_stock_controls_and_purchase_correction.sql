-- Tio Martani Kios V2.1.0
-- Pengaturan stok aktif/nonaktif, pengaktifan ulang dengan jumlah fisik terbaru,
-- dan koreksi harga beli per batch. Jalankan SETELAH migrasi V2.0.0.
-- Backup database sebelum menjalankan migrasi. Tidak dijalankan otomatis.

begin;

-- Riwayat koreksi harga beli agar perubahan modal dapat ditelusuri.
create table if not exists public.inventory_batch_cost_history (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users(id) on delete cascade,
  product_id uuid not null references public.products(id) on delete cascade,
  batch_id uuid not null references public.inventory_batches(id) on delete cascade,
  old_unit_cost numeric(14,2) not null check (old_unit_cost >= 0),
  new_unit_cost numeric(14,2) not null check (new_unit_cost >= 0),
  old_base_unit_cost numeric(14,4) not null check (old_base_unit_cost >= 0),
  new_base_unit_cost numeric(14,4) not null check (new_base_unit_cost >= 0),
  purchase_unit text not null,
  note text not null check (length(btrim(note)) between 1 and 180),
  changed_by uuid references auth.users(id) on delete set null,
  changed_at timestamptz not null default now()
);

create index if not exists inventory_batch_cost_history_product_date_idx
  on public.inventory_batch_cost_history(product_id, changed_at desc);

alter table public.inventory_batch_cost_history enable row level security;
drop policy if exists "Owner can read own inventory batch cost history" on public.inventory_batch_cost_history;
create policy "Owner can read own inventory batch cost history"
  on public.inventory_batch_cost_history
  for select to authenticated
  using (auth.uid() = owner_id);
revoke insert, update, delete on public.inventory_batch_cost_history from authenticated;
grant select on public.inventory_batch_cost_history to authenticated;

-- Mengaktifkan stok baru atau mengaktifkan kembali stok yang sebelumnya nonaktif.
-- Jika stok sebelumnya nonaktif, batch lama tetap disimpan sebagai riwayat,
-- tetapi sisa batch lama ditutup dan pemantauan dimulai dari jumlah fisik baru.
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
  v_reactivating boolean := false;
  v_unit_cost numeric(14,2);
  v_cost_known boolean;
  v_previous_quantity numeric(18,4) := 0;
  v_batch_id uuid;
begin
  if auth.uid() is null then raise exception 'Silakan login terlebih dahulu.'; end if;
  if p_initial_quantity is null or p_initial_quantity < 0 then raise exception 'Jumlah stok fisik tidak valid.'; end if;
  if p_minimum_quantity is null or p_minimum_quantity < 0 then raise exception 'Batas stok minimum tidak valid.'; end if;
  if p_initial_unit_cost is not null and p_initial_unit_cost < 0 then raise exception 'Harga modal stok awal tidak valid.'; end if;
  if not coalesce(p_allow_fraction,false)
     and (p_initial_quantity <> trunc(p_initial_quantity) or p_minimum_quantity <> trunc(p_minimum_quantity)) then
    raise exception 'Satuan produk ini harus menggunakan jumlah utuh.';
  end if;

  select * into v_product
  from public.products
  where id = p_product_id and owner_id = auth.uid()
  for update;
  if not found then raise exception 'Produk tidak ditemukan atau bukan milik akun ini.'; end if;

  select * into v_inventory
  from public.product_inventory
  where product_id = p_product_id and owner_id = auth.uid()
  for update;
  v_exists := found;

  -- Pengaturan batas minimum untuk stok yang sudah aktif tidak mengubah jumlah/batch.
  if v_exists and v_inventory.stock_enabled then
    update public.product_inventory
      set minimum_quantity = p_minimum_quantity,
          allow_fraction = p_allow_fraction,
          updated_at = now()
      where product_id = p_product_id and owner_id = auth.uid();
    return;
  end if;

  v_reactivating := v_exists and not v_inventory.stock_enabled;
  v_previous_quantity := case when v_reactivating then v_inventory.current_quantity else 0 end;
  v_cost_known := p_initial_unit_cost is not null or v_product.cost_price is not null;
  v_unit_cost := coalesce(p_initial_unit_cost, v_product.cost_price, 0);

  if v_reactivating then
    -- Tutup sisa batch lama. Data batch dan pergerakan lama tetap tersimpan.
    update public.inventory_batches
      set remaining_quantity = 0
      where product_id = p_product_id and owner_id = auth.uid() and remaining_quantity > 0;

    update public.product_inventory
      set stock_enabled = true,
          current_quantity = 0,
          minimum_quantity = p_minimum_quantity,
          allow_fraction = p_allow_fraction,
          cost_basis_complete = true,
          updated_at = now()
      where product_id = p_product_id and owner_id = auth.uid();

    if v_previous_quantity > 0 then
      insert into public.inventory_movements
        (owner_id, product_id, movement_type, quantity_delta, quantity_before, quantity_after,
         entered_quantity, entered_unit, conversion_factor, note, created_by)
      values
        (auth.uid(), p_product_id, 'adjustment_out', -v_previous_quantity,
         v_previous_quantity, 0, v_previous_quantity, v_product.unit, 1,
         'Penyesuaian saat stok diaktifkan kembali; jumlah fisik dihitung ulang.', auth.uid());
    end if;
  else
    insert into public.product_inventory
      (product_id, owner_id, stock_enabled, current_quantity, minimum_quantity,
       allow_fraction, cost_basis_complete)
    values
      (p_product_id, auth.uid(), true, 0, p_minimum_quantity, p_allow_fraction, true);
  end if;

  if p_initial_quantity > 0 then
    insert into public.inventory_batches
      (owner_id, product_id, purchase_date, purchase_quantity, purchase_unit, conversion_factor,
       base_quantity, base_unit, unit_cost, total_cost, base_unit_cost, supplier_name, notes,
       created_by, remaining_quantity, selling_unit_price, cost_known, batch_type)
    values
      (auth.uid(), p_product_id, current_date, p_initial_quantity, coalesce(v_product.unit, 'pcs'), 1,
       p_initial_quantity, coalesce(v_product.unit, 'pcs'), v_unit_cost,
       round(p_initial_quantity * v_unit_cost, 2), v_unit_cost,
       case when v_reactivating then 'Stok saat diaktifkan kembali' else 'Stok awal' end,
       case when v_reactivating then 'Jumlah fisik saat pemantauan stok diaktifkan kembali'
            else 'Stok awal saat pengaktifan persediaan' end,
       auth.uid(), p_initial_quantity, coalesce(v_product.selling_price, 0), v_cost_known, 'opening')
    returning id into v_batch_id;

    insert into public.inventory_movements
      (owner_id, product_id, batch_id, movement_type, quantity_delta, quantity_before, quantity_after,
       entered_quantity, entered_unit, conversion_factor, note, created_by)
    values
      (auth.uid(), p_product_id, v_batch_id, 'opening', p_initial_quantity, 0, p_initial_quantity,
       p_initial_quantity, v_product.unit, 1,
       case when v_reactivating then 'Jumlah fisik saat stok diaktifkan kembali'
            else 'Stok awal saat pengaktifan persediaan' end,
       auth.uid());
  end if;

  update public.product_inventory
    set current_quantity = p_initial_quantity,
        cost_basis_complete = (p_initial_quantity = 0 or v_cost_known),
        updated_at = now()
    where product_id = p_product_id and owner_id = auth.uid();

  -- Untuk stok terpantau, modal hanya disimpan pada batch, bukan products.cost_price.
  update public.products
    set cost_price = null, updated_at = now()
    where id = p_product_id and owner_id = auth.uid() and cost_price is not null;
end;
$$;

-- Menonaktifkan pemantauan stok tanpa menghapus jumlah terakhir, batch, atau riwayat.
-- Produk tetap dapat dijual menggunakan harga jual produk seperti produk non-stok.
create or replace function public.disable_product_inventory(p_product_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_inventory public.product_inventory%rowtype;
begin
  if auth.uid() is null then raise exception 'Silakan login terlebih dahulu.'; end if;

  perform 1 from public.products
    where id = p_product_id and owner_id = auth.uid()
    for update;
  if not found then raise exception 'Produk tidak ditemukan atau bukan milik akun ini.'; end if;

  select * into v_inventory
    from public.product_inventory
    where product_id = p_product_id and owner_id = auth.uid()
    for update;
  if not found or not v_inventory.stock_enabled then
    raise exception 'Pengelolaan stok produk sudah nonaktif.';
  end if;

  update public.product_inventory
    set stock_enabled = false, updated_at = now()
    where product_id = p_product_id and owner_id = auth.uid();
end;
$$;

-- Koreksi harga beli pada satu batch. Snapshot HPP transaksi yang sudah terjadi tidak diubah.
create or replace function public.correct_inventory_purchase(
  p_batch_id uuid,
  p_unit_cost numeric,
  p_note text
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_batch public.inventory_batches%rowtype;
  v_new_base_unit_cost numeric(14,4);
begin
  if auth.uid() is null then raise exception 'Silakan login terlebih dahulu.'; end if;
  if p_unit_cost is null or p_unit_cost < 0 then raise exception 'Harga beli per unit tidak valid.'; end if;
  if p_note is null or length(btrim(p_note)) = 0 or length(btrim(p_note)) > 180 then
    raise exception 'Alasan koreksi wajib diisi (maksimal 180 karakter).';
  end if;

  select b.* into v_batch
  from public.inventory_batches b
  join public.products p on p.id = b.product_id and p.owner_id = auth.uid()
  where b.id = p_batch_id
    and b.owner_id = auth.uid()
    and b.batch_type = 'purchase'
  for update of b;
  if not found then raise exception 'Batch pembelian tidak ditemukan.'; end if;

  v_new_base_unit_cost := round(p_unit_cost / nullif(v_batch.conversion_factor, 0), 4);

  if round(v_batch.unit_cost, 2) = round(p_unit_cost, 2) then
    return;
  end if;

  insert into public.inventory_batch_cost_history
    (owner_id, product_id, batch_id, old_unit_cost, new_unit_cost,
     old_base_unit_cost, new_base_unit_cost, purchase_unit, note, changed_by)
  values
    (auth.uid(), v_batch.product_id, v_batch.id, v_batch.unit_cost, p_unit_cost,
     v_batch.base_unit_cost, v_new_base_unit_cost, v_batch.purchase_unit, btrim(p_note), auth.uid());

  update public.inventory_batches
    set unit_cost = p_unit_cost,
        total_cost = round(v_batch.purchase_quantity * p_unit_cost, 2),
        base_unit_cost = v_new_base_unit_cost,
        cost_known = true
    where id = v_batch.id and owner_id = auth.uid();
end;
$$;

revoke all on function public.set_product_inventory(uuid,numeric,numeric,boolean,numeric) from public, anon;
revoke all on function public.disable_product_inventory(uuid) from public, anon;
revoke all on function public.correct_inventory_purchase(uuid,numeric,text) from public, anon;
grant execute on function public.set_product_inventory(uuid,numeric,numeric,boolean,numeric) to authenticated;
grant execute on function public.disable_product_inventory(uuid) to authenticated;
grant execute on function public.correct_inventory_purchase(uuid,numeric,text) to authenticated;

notify pgrst, 'reload schema';
commit;

-- Uji singkat setelah migrasi:
-- 1. Aktifkan stok, nonaktifkan, lalu aktifkan lagi dengan jumlah fisik baru.
-- 2. Pastikan batch lama tetap terlihat di riwayat, tetapi sisa batch lama ditutup.
-- 3. Koreksi harga beli pada batch pembelian dan pastikan transaksi lama tidak berubah.

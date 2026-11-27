-- Tio Martani Kios V2.3.1
-- Mempercepat pencarian batch FIFO dan menyinkronkan stok/harga antarperangkat.
-- Jalankan setelah migrasi V1.6.0, V2.0.0, V2.1.0, dan V2.3.0.
-- Backup database terlebih dahulu. Migrasi ini tidak mengubah jumlah stok atau transaksi.

begin;

-- Mendukung pemeriksaan jumlah batch pada pembelian serta alokasi FIFO saat penjualan.
create index if not exists inventory_batches_owner_product_qty_idx
  on public.inventory_batches(owner_id, product_id)
  include (remaining_quantity);

create index if not exists inventory_batches_fifo_owner_idx
  on public.inventory_batches(
    owner_id, product_id,
    (case when batch_type = 'opening' then 0 else 1 end),
    purchase_date, created_at, id
  )
  include (remaining_quantity, selling_unit_price, base_unit_cost, cost_known)
  where remaining_quantity > 0;

create index if not exists inventory_movements_owner_product_created_idx
  on public.inventory_movements(owner_id, product_id, created_at desc);

-- Aktifkan Realtime untuk perubahan jumlah stok, batch, dan riwayat pergerakan.
do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    if not exists (select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='product_inventory') then
      execute 'alter publication supabase_realtime add table public.product_inventory';
    end if;
    if not exists (select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='inventory_batches') then
      execute 'alter publication supabase_realtime add table public.inventory_batches';
    end if;
    if not exists (select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='inventory_movements') then
      execute 'alter publication supabase_realtime add table public.inventory_movements';
    end if;
  else
    raise notice 'Publication supabase_realtime belum tersedia. Aktifkan Realtime pada proyek Supabase.';
  end if;
end;
$$;

commit;

-- Catatan: RPC tetap menjadi sumber kebenaran transaksi. Tampilan lokal diperbarui
-- setelah commit berhasil; perangkat lain menerima perubahan melalui Realtime.

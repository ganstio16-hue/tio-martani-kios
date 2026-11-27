-- Tio Martani Kios V1.5.0-R2
-- Migrasi tambahan untuk riwayat harga yang dapat dipilah dan catatan perubahan opsional.
-- Jalankan setelah migrasi V1.5.0. Backup database sebelum menerapkan pada produksi.

begin;

alter table public.price_history
  alter column old_price drop not null,
  alter column new_price drop not null;

alter table public.price_history
  add column if not exists change_note text;

-- Pastikan setiap perubahan harga jual/modal tercatat terpisah, termasuk saat modal
-- pertama kali diisi atau dikosongkan. Nilai NULL berarti belum dicatat/dikosongkan.
create or replace function public.log_product_price_change()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  new.updated_at := now();

  if old.selling_price is distinct from new.selling_price then
    insert into public.price_history(owner_id, product_id, old_price, new_price, price_type, changed_by, change_note)
    values (new.owner_id, new.id, old.selling_price, new.selling_price, 'selling', auth.uid(), null);
  end if;

  if old.cost_price is distinct from new.cost_price then
    insert into public.price_history(owner_id, product_id, old_price, new_price, price_type, changed_by, change_note)
    values (new.owner_id, new.id, old.cost_price, new.cost_price, 'cost', auth.uid(), null);
  end if;

  return new;
end;
$$;

drop trigger if exists products_price_change_trigger on public.products;
create trigger products_price_change_trigger
before update on public.products
for each row execute function public.log_product_price_change();

-- Pemilik hanya dapat menambahkan/memperbarui catatan pada riwayat miliknya sendiri.
drop policy if exists "Owner can update own price history notes" on public.price_history;
create policy "Owner can update own price history notes" on public.price_history
  for update to authenticated
  using (auth.uid() = owner_id)
  with check (auth.uid() = owner_id);

grant update (change_note) on table public.price_history to authenticated;

commit;

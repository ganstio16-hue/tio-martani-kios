-- Tio Martani Kios V1.5.0-R3
-- Perbaikan riwayat harga beli/modal:
-- mencatat semua perubahan termasuk modal yang pertama kali diisi (NULL -> angka)
-- dan modal yang dikosongkan (angka -> NULL).
-- Jalankan setelah migrasi V1.5.0 dan R2. Backup database sebelum menerapkan.

begin;

alter table public.price_history
  alter column old_price drop not null,
  alter column new_price drop not null;

alter table public.price_history
  add column if not exists price_type text not null default 'selling',
  add column if not exists changed_by uuid references auth.users(id) on delete set null,
  add column if not exists change_note text,
  add column if not exists changed_at timestamptz not null default now();

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conname = 'price_history_price_type_check'
      and conrelid = 'public.price_history'::regclass
  ) then
    alter table public.price_history
      add constraint price_history_price_type_check
      check (price_type in ('selling','cost'));
  end if;
end $$;

create index if not exists price_history_product_type_changed_idx
  on public.price_history(product_id, price_type, changed_at desc);

create or replace function public.log_product_price_change()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  new.updated_at := now();

  if old.selling_price is distinct from new.selling_price then
    insert into public.price_history
      (owner_id, product_id, old_price, new_price, price_type, changed_by)
    values
      (new.owner_id, new.id, old.selling_price, new.selling_price, 'selling', auth.uid());
  end if;

  -- IS DISTINCT FROM membandingkan NULL dengan angka secara aman.
  -- Dengan demikian pengisian modal pertama kali tetap dicatat.
  if old.cost_price is distinct from new.cost_price then
    insert into public.price_history
      (owner_id, product_id, old_price, new_price, price_type, changed_by)
    values
      (new.owner_id, new.id, old.cost_price, new.cost_price, 'cost', auth.uid());
  end if;

  return new;
end;
$$;

drop trigger if exists products_price_change_trigger on public.products;
create trigger products_price_change_trigger
before update of selling_price, cost_price on public.products
for each row execute function public.log_product_price_change();

commit;

-- Pemeriksaan setelah migrasi:
-- select price_type, old_price, new_price, changed_at, changed_by
-- from public.price_history
-- where product_id = 'GANTI_DENGAN_ID_PRODUK'
-- order by changed_at desc;

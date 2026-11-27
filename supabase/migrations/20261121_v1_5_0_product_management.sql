-- Tio Martani Kios V1.5.0
-- MIGRASI TAMBAHAN (IDEMPOTEN). JANGAN JALANKAN PADA DATABASE PRODUKSI SAAT UJI LOKAL.
-- Terapkan hanya setelah backup dan setelah diputuskan untuk memperbarui database.

begin;

-- 1. Satu produk dapat memiliki beberapa kode QR/barcode.
create table if not exists public.product_codes (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users(id) on delete cascade,
  product_id uuid not null references public.products(id) on delete cascade,
  code_type text not null check (code_type in ('barcode','qr')),
  code_value text not null check (length(btrim(code_value)) between 1 and 512),
  created_at timestamptz not null default now()
);

create unique index if not exists product_codes_owner_value_unique_idx
  on public.product_codes(owner_id, code_value);
create index if not exists product_codes_product_idx
  on public.product_codes(product_id, created_at);

alter table public.product_codes enable row level security;

drop policy if exists "Owner can read own product codes" on public.product_codes;
create policy "Owner can read own product codes" on public.product_codes
  for select to authenticated using (auth.uid() = owner_id and exists (select 1 from public.products p where p.id = product_id and p.owner_id = auth.uid()));
drop policy if exists "Owner can add own product codes" on public.product_codes;
drop policy if exists "Owner can update own product codes" on public.product_codes;
drop policy if exists "Owner can delete own product codes" on public.product_codes;
-- Penulisan hanya melalui RPC security-definer agar validasi dan penggantian kode atomik.
revoke insert, update, delete on table public.product_codes from authenticated;
grant select on table public.product_codes to authenticated;

-- 2. Periksa benturan barcode lama sebelum backfill agar tidak ada kode yang diam-diam hilang.
do $$
begin
  if exists (
    select owner_id, upper(regexp_replace(btrim(barcode), '\s+', '', 'g')) as normalized_code
    from public.products
    where barcode is not null and btrim(barcode) <> ''
    group by owner_id, normalized_code
    having count(*) > 1
  ) then
    raise exception 'Ada barcode lama yang duplikat setelah normalisasi. Periksa produk dengan barcode sama sebelum menjalankan migrasi V1.5.0.';
  end if;
end $$;

-- Migrasikan barcode lama menjadi identitas kode produk tanpa menghapus kolom lama.
insert into public.product_codes(owner_id, product_id, code_type, code_value)
select owner_id, id, 'barcode', upper(regexp_replace(btrim(barcode), '\s+', '', 'g'))
from public.products
where barcode is not null and btrim(barcode) <> ''
on conflict (owner_id, code_value) do nothing;

-- 3. Tandai jenis perubahan harga. Data riwayat lama dianggap sebagai riwayat harga jual.
alter table public.price_history
  add column if not exists price_type text not null default 'selling';
alter table public.price_history
  add column if not exists changed_by uuid references auth.users(id) on delete set null;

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

-- 4. Catat perubahan harga jual DAN harga beli/modal.
create or replace function public.log_product_price_change()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  new.updated_at := now();

  if old.selling_price is distinct from new.selling_price then
    insert into public.price_history(owner_id, product_id, old_price, new_price, price_type, changed_by)
    values (new.owner_id, new.id, old.selling_price, new.selling_price, 'selling', auth.uid());
  end if;

  if old.cost_price is not null and new.cost_price is not null
     and old.cost_price is distinct from new.cost_price then
    insert into public.price_history(owner_id, product_id, old_price, new_price, price_type, changed_by)
    values (new.owner_id, new.id, old.cost_price, new.cost_price, 'cost', auth.uid());
  end if;

  return new;
end;
$$;

drop trigger if exists products_price_change_trigger on public.products;
create trigger products_price_change_trigger
before update on public.products
for each row execute function public.log_product_price_change();

-- 5. RPC untuk mengganti seluruh kode satu produk secara atomik dan memeriksa duplikasi.
create or replace function public.replace_product_codes(p_product_id uuid, p_codes jsonb)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_owner uuid := auth.uid();
begin
  if v_owner is null then
    raise exception 'Sesi login tidak valid.';
  end if;

  if not exists (
    select 1 from public.products
    where id = p_product_id and owner_id = v_owner
  ) then
    raise exception 'Produk tidak ditemukan atau bukan milik akun ini.';
  end if;

  if jsonb_typeof(p_codes) is distinct from 'array' then
    raise exception 'Daftar kode harus berupa array.';
  end if;

  if jsonb_array_length(p_codes) > 20 then
    raise exception 'Satu produk maksimal memiliki 20 kode.';
  end if;

  if exists (
    select 1
    from jsonb_to_recordset(p_codes) as item(code_type text, code_value text)
    where item.code_type is null
       or item.code_type not in ('barcode','qr')
       or item.code_value is null
       or length(btrim(item.code_value)) = 0
       or length(btrim(item.code_value)) > 512
  ) then
    raise exception 'Jenis atau isi kode produk tidak valid.';
  end if;

  if exists (
    select normalized_value
    from (
      select case when item.code_type = 'barcode'
        then upper(regexp_replace(btrim(item.code_value), '\s+', '', 'g'))
        else btrim(item.code_value) end as normalized_value
      from jsonb_to_recordset(p_codes) as item(code_type text, code_value text)
    ) normalized
    group by normalized_value having count(*) > 1
  ) then
    raise exception 'Ada kode yang dimasukkan lebih dari sekali.';
  end if;

  if exists (
    select 1
    from public.product_codes existing
    join (
      select case when item.code_type = 'barcode'
        then upper(regexp_replace(btrim(item.code_value), '\s+', '', 'g'))
        else btrim(item.code_value) end as normalized_value
      from jsonb_to_recordset(p_codes) as item(code_type text, code_value text)
    ) incoming on incoming.normalized_value = existing.code_value
    where existing.owner_id = v_owner and existing.product_id <> p_product_id
  ) then
    raise exception 'Kode sudah digunakan oleh produk lain.';
  end if;

  delete from public.product_codes
  where owner_id = v_owner and product_id = p_product_id;

  insert into public.product_codes(owner_id, product_id, code_type, code_value)
  select v_owner, p_product_id, item.code_type,
    case when item.code_type = 'barcode'
      then upper(regexp_replace(btrim(item.code_value), '\s+', '', 'g'))
      else btrim(item.code_value) end
  from jsonb_to_recordset(p_codes) as item(code_type text, code_value text);
end;
$$;

revoke all on function public.replace_product_codes(uuid, jsonb) from public;
grant execute on function public.replace_product_codes(uuid, jsonb) to authenticated;

commit;

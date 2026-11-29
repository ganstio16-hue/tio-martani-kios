-- Tio Martani Kios V2.4.0
-- Modul pencatatan pengeluaran operasional dan jejak pembatalan.
-- Jalankan SATU KALI pada Supabase setelah backup database.
-- Migrasi ini tidak mengubah produk, stok, batch FIFO, transaksi, atau foto yang sudah ada.

begin;

create table if not exists public.operating_expenses (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users(id) on delete cascade,
  expense_date date not null default current_date,
  category text not null check (length(btrim(category)) between 1 and 80),
  amount numeric(14,2) not null check (amount > 0),
  payment_method text not null default 'cash'
    check (payment_method in ('cash','qris','transfer','other')),
  description text,
  reference_number text,
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  voided_at timestamptz,
  voided_by uuid references auth.users(id) on delete set null,
  void_reason text,
  constraint operating_expenses_void_fields_check check (
    (voided_at is null and voided_by is null and void_reason is null)
    or
    (voided_at is not null and void_reason is not null and length(btrim(void_reason)) > 0)
  )
);

create index if not exists operating_expenses_owner_date_idx
  on public.operating_expenses(owner_id, expense_date desc, created_at desc);

create index if not exists operating_expenses_owner_active_date_idx
  on public.operating_expenses(owner_id, expense_date desc)
  where voided_at is null;

alter table public.operating_expenses enable row level security;

drop policy if exists "Owner can read own operating expenses" on public.operating_expenses;
create policy "Owner can read own operating expenses"
  on public.operating_expenses
  for select to authenticated
  using (auth.uid() = owner_id);

-- Penulisan hanya melalui RPC agar owner_id, pencatat, dan jejak pembatalan tervalidasi.
revoke all on public.operating_expenses from public, anon, authenticated;
grant select on public.operating_expenses to authenticated;

create or replace function public.create_operating_expense(
  p_expense_date date,
  p_category text,
  p_amount numeric,
  p_payment_method text default 'cash',
  p_description text default null,
  p_reference_number text default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_owner uuid := auth.uid();
  v_id uuid;
  v_method text := lower(coalesce(nullif(btrim(p_payment_method),''),'cash'));
begin
  if v_owner is null then raise exception 'Silakan login terlebih dahulu.'; end if;
  if p_expense_date is null then raise exception 'Tanggal pengeluaran wajib diisi.'; end if;
  if p_category is null or length(btrim(p_category)) not between 1 and 80 then
    raise exception 'Kategori pengeluaran wajib diisi (maksimal 80 karakter).';
  end if;
  if p_amount is null or p_amount <= 0 then raise exception 'Nominal pengeluaran harus lebih dari nol.'; end if;
  if v_method not in ('cash','qris','transfer','other') then raise exception 'Metode pembayaran tidak valid.'; end if;

  insert into public.operating_expenses(
    owner_id, expense_date, category, amount, payment_method,
    description, reference_number, created_by
  ) values (
    v_owner, p_expense_date, btrim(p_category), round(p_amount,2), v_method,
    nullif(btrim(p_description),''), nullif(btrim(p_reference_number),''), v_owner
  ) returning id into v_id;

  return v_id;
end;
$$;

create or replace function public.void_operating_expense(
  p_expense_id uuid,
  p_reason text
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_owner uuid := auth.uid();
begin
  if v_owner is null then raise exception 'Silakan login terlebih dahulu.'; end if;
  if p_reason is null or length(btrim(p_reason)) not between 1 and 240 then
    raise exception 'Alasan pembatalan wajib diisi (maksimal 240 karakter).';
  end if;

  update public.operating_expenses
  set voided_at = now(),
      voided_by = v_owner,
      void_reason = btrim(p_reason)
  where id = p_expense_id
    and owner_id = v_owner
    and voided_at is null;

  if not found then raise exception 'Catatan pengeluaran tidak ditemukan atau sudah dibatalkan.'; end if;
end;
$$;

revoke all on function public.create_operating_expense(date,text,numeric,text,text,text) from public, anon;
revoke all on function public.void_operating_expense(uuid,text) from public, anon;
grant execute on function public.create_operating_expense(date,text,numeric,text,text,text) to authenticated;
grant execute on function public.void_operating_expense(uuid,text) to authenticated;

commit;

-- Pemeriksaan read-only setelah migrasi:
-- select count(*) from public.operating_expenses where owner_id = auth.uid();
-- select proname from pg_proc where pronamespace = 'public'::regnamespace
--   and proname in ('create_operating_expense','void_operating_expense');

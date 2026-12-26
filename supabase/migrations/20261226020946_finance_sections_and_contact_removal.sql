-- Contact removal clears the phone number while historical references remain valid.
alter table public.shop_contacts add column archived_at timestamptz;
alter table public.shop_contacts add constraint shop_contacts_archived_phone_empty check (archived_at is null or phone='');
grant update(archived_at) on public.shop_contacts to authenticated;

-- Owner contributions and withdrawals affect cash flow, never profit.
create table public.owner_cash_movements (
 id uuid primary key default gen_random_uuid(),
 owner_id uuid not null default auth.uid() references auth.users(id),
 movement_date date not null,
 kind text not null check (kind in ('deposit','withdrawal')),
 payment_method text not null check (payment_method in ('cash','transfer')),
 amount numeric(14,2) not null check (amount>0),
 note text not null default '' check (length(note)<=300),
 created_at timestamptz not null default now(),
 voided_at timestamptz,
 void_reason text check (length(void_reason)<=300),
 constraint owner_cash_void_pair check ((voided_at is null and void_reason is null) or (voided_at is not null and length(btrim(void_reason))>0))
);
alter table public.owner_cash_movements enable row level security;
revoke all on public.owner_cash_movements from public,anon,authenticated;
grant select on public.owner_cash_movements to authenticated;
grant insert(id,owner_id,movement_date,kind,payment_method,amount,note) on public.owner_cash_movements to authenticated;
grant update(voided_at,void_reason) on public.owner_cash_movements to authenticated;
create policy owner_cash_read on public.owner_cash_movements for select to authenticated using (owner_id=(select auth.uid()));
create policy owner_cash_insert on public.owner_cash_movements for insert to authenticated with check (owner_id=(select auth.uid()));
create policy owner_cash_void on public.owner_cash_movements for update to authenticated using (owner_id=(select auth.uid()) and voided_at is null) with check (owner_id=(select auth.uid()) and voided_at is not null);
create index owner_cash_date_idx on public.owner_cash_movements(owner_id,movement_date);
alter table public.cash_counts add column bank_actual numeric(14,2) check (bank_actual>=0);

CREATE OR REPLACE FUNCTION public.tmk_export_backup()
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 select jsonb_build_object('format','tmk-owner-data-v1','owner_id',auth.uid(),'exported_at',now(),'tables',jsonb_build_object(
 'owner_cash_movements',(select coalesce(jsonb_agg(to_jsonb(x)),'[]'::jsonb) from public.owner_cash_movements x where x.owner_id=auth.uid()),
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

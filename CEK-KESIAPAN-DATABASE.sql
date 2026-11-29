-- TIO MARTANI KIOS V2.4.0 — PEMERIKSAAN KESIAPAN DATABASE
-- READ ONLY: query ini hanya membaca metadata PostgreSQL/Supabase.
-- Jalankan di Supabase SQL Editor sebelum publikasi.
-- Tidak membuat, mengubah, atau menghapus tabel, fungsi, policy, bucket, maupun data.

with expected_tables(name) as (
  values
    ('products'),
    ('price_history'),
    ('product_codes'),
    ('product_inventory'),
    ('product_unit_conversions'),
    ('inventory_batches'),
    ('inventory_movements'),
    ('inventory_batch_cost_history'),
    ('inventory_batch_price_history'),
    ('sales'),
    ('sale_items'),
    ('sale_payments'),
    ('sale_returns'),
    ('sale_return_items'),
    ('operating_expenses')
),
table_status as (
  select
    'TABLE'::text as object_type,
    e.name::text as object_name,
    case
      when c.oid is null then 'MISSING'
      when c.relrowsecurity then 'OK - RLS ON'
      else 'CHECK - RLS OFF'
    end::text as status
  from expected_tables e
  left join pg_class c
    on c.oid = to_regclass('public.' || e.name)
),
expected_functions(signature) as (
  values
    ('public.replace_product_codes(uuid,jsonb)'),
    ('public.set_product_inventory(uuid,numeric,numeric,boolean,numeric)'),
    ('public.add_product_unit_conversion(uuid,text,numeric,boolean)'),
    ('public.record_inventory_purchase(uuid,numeric,text,numeric,date,text,text,numeric,boolean)'),
    ('public.adjust_inventory_stock(uuid,text,numeric,text)'),
    ('public.disable_product_inventory(uuid)'),
    ('public.correct_inventory_purchase(uuid,numeric,text)'),
    ('public.update_inventory_batch_prices(uuid,boolean,numeric,boolean,numeric,text)'),
    ('public.complete_sale(jsonb,text,numeric,text)'),
    ('public.record_sale_payment(uuid,numeric,text)'),
    ('public.process_sale_return(uuid,jsonb,text,text)'),
    ('public.create_operating_expense(date,text,numeric,text,text,text)'),
    ('public.void_operating_expense(uuid,text)')
),
function_status as (
  select
    'FUNCTION'::text as object_type,
    f.signature::text as object_name,
    case
      when to_regprocedure(f.signature) is not null then 'OK'
      else 'MISSING'
    end::text as status
  from expected_functions f
),
bucket_status as (
  select
    'STORAGE BUCKET'::text as object_type,
    'product-photos'::text as object_name,
    case
      when b.id is null then 'MISSING'
      when b.public then 'CHECK - BUCKET PUBLIC'
      else 'OK - PRIVATE'
    end::text as status
  from (select 1) seed
  left join storage.buckets b on b.id = 'product-photos'
),
expected_realtime(table_name) as (
  values
    ('product_inventory'),
    ('inventory_batches'),
    ('inventory_movements')
),
realtime_status as (
  select
    'REALTIME'::text as object_type,
    e.table_name::text as object_name,
    case
      when exists (
        select 1
        from pg_publication_tables p
        where p.pubname = 'supabase_realtime'
          and p.schemaname = 'public'
          and p.tablename = e.table_name
      ) then 'OK'
      else 'MISSING'
    end::text as status
  from expected_realtime e
)
select * from table_status
union all
select * from function_status
union all
select * from bucket_status
union all
select * from realtime_status
order by object_type, object_name;

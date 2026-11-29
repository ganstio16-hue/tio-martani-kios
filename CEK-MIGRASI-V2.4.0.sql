-- PEMERIKSAAN READ ONLY V2.4.0 — tidak mengubah database.
select 'operating_expenses' as object_name,
       case when to_regclass('public.operating_expenses') is not null then 'OK' else 'MISSING' end as status
union all
select 'create_operating_expense',
       case when to_regprocedure('public.create_operating_expense(date,text,numeric,text,text,text)') is not null then 'OK' else 'MISSING' end
union all
select 'void_operating_expense',
       case when to_regprocedure('public.void_operating_expense(uuid,text)') is not null then 'OK' else 'MISSING' end
order by object_name;

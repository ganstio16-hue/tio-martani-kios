create table public.tmk_checkout_requests(
 owner_id uuid not null, request_id uuid not null, result jsonb not null,
 created_at timestamptz default now(), primary key(owner_id,request_id));
alter table public.tmk_checkout_requests enable row level security;
revoke all on public.tmk_checkout_requests from public, anon, authenticated;
create function public.tmk_checkout(p_id uuid,p_order jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare u uuid:=auth.uid(); r jsonb; item jsonb; price numeric;
begin
 if u is null or p_id is null then raise exception 'Sesi tidak valid'; end if;
 perform pg_advisory_xact_lock(hashtextextended(u::text||p_id::text,0));
 select result into r from public.tmk_checkout_requests where owner_id=u and request_id=p_id;
 if found then return r; end if;
 if p_order is null then
  r:='{"cancelled":true}'::jsonb;
 else
  for item in select value from jsonb_array_elements(p_order->'items') order by value->>'product_id' loop
   select selling_price into price from public.products where owner_id=u and id=(item->>'product_id')::uuid for update;
   if not found or price is distinct from (item->>'unit_price')::numeric then raise exception 'Harga produk berubah. Muat ulang dan periksa keranjang.'; end if;
  end loop;
  r:=public.complete_sale(p_order->'items',p_order->>'customer',(p_order->>'cash')::numeric,p_order->>'notes');
  if (r->>'total_amount')::numeric is distinct from (p_order->>'total')::numeric then raise exception 'Total berubah. Muat ulang dan periksa harga stok.'; end if;
 end if;
 insert into public.tmk_checkout_requests(owner_id,request_id,result) values(u,p_id,r);
 return r;
end; $$;
revoke all on function public.tmk_checkout(uuid,jsonb) from public, anon;
grant execute on function public.tmk_checkout(uuid,jsonb) to authenticated;
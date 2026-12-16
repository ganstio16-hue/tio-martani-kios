create table public.tmk_checkout_requests(
 owner_id uuid not null, request_id uuid not null, result jsonb not null,
 created_at timestamptz default now(), primary key(owner_id,request_id));
alter table public.tmk_checkout_requests enable row level security;
revoke all on public.tmk_checkout_requests from public, anon, authenticated;
create function public.tmk_checkout(p_id uuid,p_order jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare u uuid:=auth.uid(); r jsonb; item jsonb; price numeric; cash numeric; total numeric; mode text;
begin
 if u is null or p_id is null then raise exception 'Sesi tidak valid'; end if;
 perform pg_advisory_xact_lock(hashtextextended(u::text||p_id::text,0));
 select result into r from public.tmk_checkout_requests where owner_id=u and request_id=p_id;
 if found then return r; end if;
 if p_order is null then
  r:='{"cancelled":true}'::jsonb;
 else
  cash:=(p_order->>'cash')::numeric; total:=(p_order->>'total')::numeric; mode:=p_order->>'mode';
  if cash is null or total is null or cash<0 or cash>999999999999.99 or total<=0 or total>999999999999.99 or cash<>round(cash,2) or total<>round(total,2) then
   raise exception 'Nominal pembayaran atau total tidak valid.';
  end if;
  if mode is null or mode not in ('paid','partial','credit') or
     (mode='paid' and cash<total) or
     (mode='partial' and (cash<=0 or cash>=total)) or
     (mode='credit' and cash<>0) then
   raise exception 'Nominal tidak sesuai status pembayaran.';
  end if;
  for item in select value from jsonb_array_elements(p_order->'items') order by value->>'product_id' loop
   select selling_price into price from public.products where owner_id=u and id=(item->>'product_id')::uuid for update;
   if not found or price is distinct from (item->>'unit_price')::numeric then raise exception 'Harga produk berubah. Muat ulang dan periksa keranjang.'; end if;
  end loop;
  r:=public.complete_sale(p_order->'items',p_order->>'customer',cash,p_order->>'notes');
  if (r->>'total_amount')::numeric is distinct from (p_order->>'total')::numeric then raise exception 'Total berubah. Muat ulang dan periksa harga stok.'; end if;
 end if;
 insert into public.tmk_checkout_requests(owner_id,request_id,result) values(u,p_id,r);
 return r;
end; $$;
revoke all on function public.tmk_checkout(uuid,jsonb) from public, anon;
grant execute on function public.tmk_checkout(uuid,jsonb) to authenticated;
-- Idempotent debt collection: retries only return the original result.
-- A null payload checks and cancels an unexecuted request under the same lock.
create table public.tmk_debt_payment_requests(
 owner_id uuid not null, request_id uuid not null, result jsonb not null,
 created_at timestamptz not null default now(), primary key(owner_id,request_id));
alter table public.tmk_debt_payment_requests enable row level security;
revoke all on public.tmk_debt_payment_requests from public, anon, authenticated;

create function public.tmk_debt_payment(p_id uuid,p_payment jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare
 u uuid:=auth.uid(); r jsonb;
 v_sale_id uuid; sale public.sales%rowtype;
 received numeric; expected numeric; balance numeric; returned_value numeric;
begin
 if u is null or p_id is null then raise exception 'Sesi tidak valid.'; end if;
 perform pg_advisory_xact_lock(hashtextextended('debt:'||u::text||p_id::text,0));
 select result into r from public.tmk_debt_payment_requests where owner_id=u and request_id=p_id;
 if found then return r; end if;
 if p_payment is null then
  r:='{"cancelled":true}'::jsonb;
 else
  v_sale_id:=(p_payment->>'sale_id')::uuid;
  received:=(p_payment->>'cash')::numeric;
  expected:=(p_payment->>'expected_balance')::numeric;
  if received is null or received<=0 or received>999999999999.99 or received<>round(received,2)
     or expected is null or expected<=0 or expected>999999999999.99 or expected<>round(expected,2) then
   raise exception 'Nominal pembayaran tidak valid.';
  end if;
  select * into sale from public.sales s where s.owner_id=u and s.id=v_sale_id for update;
  if not found or sale.sale_status in ('cancelled','returned') then raise exception 'Transaksi tidak tersedia.'; end if;
  select coalesce(sum(ri.line_refund_amount),0) into returned_value
   from public.sale_return_items ri join public.sale_returns sr on sr.id=ri.return_id
   where sr.owner_id=u and sr.sale_id=v_sale_id;
  balance:=greatest(0,greatest(0,sale.total_amount-returned_value)-greatest(0,sale.paid_amount-sale.refunded_amount));
  if balance<=0 or balance is distinct from expected then
   raise exception 'Sisa tagihan berubah. Muat ulang daftar piutang sebelum mencatat pembayaran.';
  end if;
  r:=public.record_sale_payment(v_sale_id,received,p_payment->>'notes');
 end if;
 insert into public.tmk_debt_payment_requests(owner_id,request_id,result) values(u,p_id,r);
 return r;
end; $$;
revoke all on function public.tmk_debt_payment(uuid,jsonb) from public, anon;
grant execute on function public.tmk_debt_payment(uuid,jsonb) to authenticated;

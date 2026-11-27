-- Tio Martani Kios V1.7.1
-- Harga transaksi dikunci mengikuti harga jual katalog; form kasir tidak lagi menyediakan harga kesepakatan.
-- Indeks tambahan mempercepat pencarian transaksi belum lunas pada menu Piutang.
-- Jalankan SETELAH migrasi V1.7.0. Backup database sebelum menerapkan.

begin;

create index if not exists sales_owner_open_receivables_idx
  on public.sales(owner_id, created_at asc)
  where payment_status in ('partial','unpaid') and sale_status not in ('cancelled','returned');

create or replace function public.complete_sale(
  p_items jsonb,
  p_customer_name text default null,
  p_cash_received numeric default 0,
  p_notes text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_owner uuid := auth.uid();
  v_sale_id uuid;
  v_invoice text;
  v_item jsonb;
  v_product public.products%rowtype;
  v_inventory public.product_inventory%rowtype;
  v_product_id uuid;
  v_quantity numeric(18,4);
  v_unit_price numeric(14,2);
  v_line_total numeric(14,2);
  v_subtotal numeric(14,2) := 0;
  v_paid numeric(14,2);
  v_change numeric(14,2);
  v_balance numeric(14,2);
  v_payment_status text;
begin
  if v_owner is null then raise exception 'Silakan login terlebih dahulu.'; end if;
  if jsonb_typeof(p_items) is distinct from 'array' then raise exception 'Keranjang belanja masih kosong.'; end if;
  if jsonb_array_length(p_items)=0 then raise exception 'Keranjang belanja masih kosong.'; end if;
  if p_cash_received is null or p_cash_received < 0 then raise exception 'Jumlah uang diterima tidak valid.'; end if;

  v_invoice := 'TMK-' || to_char(now() at time zone 'Asia/Jakarta','YYMMDD') || '-' || upper(substr(replace(gen_random_uuid()::text,'-',''),1,6));
  insert into public.sales(owner_id,invoice_number,customer_name,notes,created_by)
  values(v_owner,v_invoice,nullif(btrim(p_customer_name),''),nullif(btrim(p_notes),''),v_owner)
  returning id into v_sale_id;

  for v_item in select value from jsonb_array_elements(p_items) loop
    begin
      v_product_id := (v_item->>'product_id')::uuid;
      v_quantity := (v_item->>'quantity')::numeric;
      -- Harga jual tidak diterima dari form kasir; gunakan harga katalog yang terkunci saat transaksi.
    exception when others then
      raise exception 'Rincian barang tidak valid.';
    end;
    if v_quantity is null or v_quantity <= 0 then raise exception 'Jumlah barang harus lebih dari nol.'; end if;
    select * into v_product from public.products where id=v_product_id and owner_id=v_owner for update;
    if not found then raise exception 'Salah satu produk tidak ditemukan. Muat ulang daftar produk.'; end if;
    v_unit_price := coalesce(v_product.selling_price,0);
    if v_unit_price < 0 then raise exception 'Harga jual katalog tidak valid.'; end if;

    if lower(btrim(coalesce(v_product.unit,'pcs'))) not in ('kg','kilogram','gram','g','liter','litre','l','ml','mililiter','meter','m','cm','ons','kuintal')
       and v_quantity <> trunc(v_quantity) then
      raise exception 'Jumlah % harus menggunakan bilangan utuh.',v_product.unit;
    end if;

    select * into v_inventory from public.product_inventory
      where product_id=v_product_id and owner_id=v_owner and stock_enabled for update;
    if found then
      if v_inventory.current_quantity < v_quantity then
        raise exception 'Stok % tidak cukup. Tersedia % %.',v_product.name,v_inventory.current_quantity,v_product.unit;
      end if;
      update public.product_inventory set current_quantity=round(current_quantity-v_quantity,4),updated_at=now()
        where product_id=v_product_id and owner_id=v_owner;
      insert into public.inventory_movements(owner_id,product_id,movement_type,quantity_delta,quantity_before,quantity_after,entered_quantity,entered_unit,conversion_factor,note,created_by)
      values(v_owner,v_product_id,'sale',-v_quantity,v_inventory.current_quantity,round(v_inventory.current_quantity-v_quantity,4),v_quantity,v_product.unit,1,'Penjualan '||v_invoice,v_owner);
    end if;

    v_line_total := round(v_quantity*v_unit_price,2);
    v_subtotal := v_subtotal + v_line_total;
    insert into public.sale_items(owner_id,sale_id,product_id,product_name,category,quantity,unit,standard_unit_price,sold_unit_price,unit_cost_snapshot,line_total)
    values(v_owner,v_sale_id,v_product_id,v_product.name,v_product.category,v_quantity,v_product.unit,v_product.selling_price,v_unit_price,v_product.cost_price,v_line_total);
  end loop;

  v_paid := least(p_cash_received,v_subtotal);
  v_change := greatest(p_cash_received-v_subtotal,0);
  v_balance := greatest(v_subtotal-v_paid,0);
  if v_balance > 0 and nullif(btrim(p_customer_name),'') is null then
    raise exception 'Nama pelanggan wajib diisi jika transaksi belum lunas.';
  end if;
  v_payment_status := case when v_balance=0 then 'paid' when v_paid>0 then 'partial' else 'unpaid' end;

  update public.sales set subtotal=v_subtotal,total_amount=v_subtotal,paid_amount=v_paid,payment_status=v_payment_status,updated_at=now()
    where id=v_sale_id and owner_id=v_owner;
  if v_paid > 0 then
    insert into public.sale_payments(owner_id,sale_id,amount_received,amount_applied,change_amount,payment_method,created_by)
    values(v_owner,v_sale_id,p_cash_received,v_paid,v_change,'cash',v_owner);
  end if;

  return jsonb_build_object('sale_id',v_sale_id,'invoice_number',v_invoice,'total_amount',v_subtotal,'paid_amount',v_paid,'balance_due',v_balance,'change_amount',v_change,'payment_status',v_payment_status);
end;
$$;


revoke all on function public.complete_sale(jsonb,text,numeric,text) from public, anon;
grant execute on function public.complete_sale(jsonb,text,numeric,text) to authenticated;

commit;

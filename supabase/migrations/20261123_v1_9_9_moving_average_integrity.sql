-- Tio Martani Kios V1.9.9
-- Penyempurnaan Moving Weighted Average: harga beli terakhir, reset saat stok nol,
-- dan pengembalian HPP saat retur barang layak jual.
-- Jalankan setelah migrasi V1.6.0 dan V1.7.0. Uji paket lokal terlebih dahulu.
-- Tidak dijalankan otomatis oleh aplikasi.

begin;

alter table public.product_inventory
  add column if not exists last_purchase_unit_cost numeric(14,4),
  add column if not exists last_purchase_at timestamptz;

-- Isi harga pembelian terakhir dari batch terbaru yang sudah tercatat.
update public.product_inventory pi
set last_purchase_unit_cost = (
      select b.base_unit_cost from public.inventory_batches b
      where b.product_id=pi.product_id and b.owner_id=pi.owner_id
      order by b.created_at desc, b.id desc limit 1
    ),
    last_purchase_at = (
      select b.created_at from public.inventory_batches b
      where b.product_id=pi.product_id and b.owner_id=pi.owner_id
      order by b.created_at desc, b.id desc limit 1
    )
where exists (
  select 1 from public.inventory_batches b
  where b.product_id=pi.product_id and b.owner_id=pi.owner_id
);

-- Stok yang sudah nol tidak lagi membawa basis modal aktif ke pembelian berikutnya.
update public.product_inventory
set cost_basis_complete=true,updated_at=now()
where stock_enabled=true and current_quantity=0;

update public.products p
set cost_price=null,updated_at=now()
from public.product_inventory i
where i.product_id=p.id and i.owner_id=p.owner_id
  and i.stock_enabled=true and i.current_quantity=0
  and p.cost_price is not null;

create or replace function public.record_inventory_purchase(
  p_product_id uuid,
  p_purchase_quantity numeric,
  p_purchase_unit text,
  p_unit_cost numeric,
  p_purchase_date date default current_date,
  p_supplier_name text default null,
  p_notes text default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_product public.products%rowtype;
  v_inventory public.product_inventory%rowtype;
  v_conversion public.product_unit_conversions%rowtype;
  v_factor numeric(18,6) := 1;
  v_allow_fraction boolean;
  v_base_quantity numeric(18,4);
  v_total_cost numeric(14,2);
  v_base_unit_cost numeric(14,4);
  v_before numeric(18,4);
  v_after numeric(18,4);
  v_new_average numeric(14,2);
  v_batch_id uuid;
begin
  if auth.uid() is null then raise exception 'Silakan login terlebih dahulu.'; end if;
  if p_purchase_quantity is null or p_purchase_quantity <= 0 then raise exception 'Jumlah pembelian harus lebih dari nol.'; end if;
  if p_unit_cost is null or p_unit_cost < 0 then raise exception 'Harga beli tidak valid.'; end if;

  select * into v_product from public.products
  where id=p_product_id and owner_id=auth.uid() for update;
  if not found then raise exception 'Produk tidak ditemukan.'; end if;
  select * into v_inventory from public.product_inventory
  where product_id=p_product_id and owner_id=auth.uid() and stock_enabled for update;
  if not found then raise exception 'Pengelolaan stok produk belum aktif.'; end if;

  if lower(btrim(p_purchase_unit))=lower(btrim(v_product.unit)) then
    v_factor:=1;
    v_allow_fraction:=v_inventory.allow_fraction;
  else
    select * into v_conversion from public.product_unit_conversions
    where product_id=p_product_id and owner_id=auth.uid()
      and lower(btrim(unit_name))=lower(btrim(p_purchase_unit));
    if not found then raise exception 'Satuan pembelian belum terdaftar untuk produk ini.'; end if;
    v_factor:=v_conversion.conversion_factor;
    v_allow_fraction:=v_conversion.allow_fraction;
  end if;

  if not v_allow_fraction and p_purchase_quantity<>trunc(p_purchase_quantity) then
    raise exception 'Satuan % harus menggunakan jumlah utuh.',p_purchase_unit;
  end if;

  v_base_quantity:=round(p_purchase_quantity*v_factor,4);
  v_total_cost:=round(p_purchase_quantity*p_unit_cost,2);
  v_base_unit_cost:=case when v_base_quantity>0 then round(v_total_cost/v_base_quantity,4) else 0 end;
  v_before:=v_inventory.current_quantity;
  v_after:=round(v_before+v_base_quantity,4);

  if v_before<=0 then
    v_new_average:=round(v_base_unit_cost,2);
  elsif v_inventory.cost_basis_complete and v_product.cost_price is not null then
    v_new_average:=round(((v_before*v_product.cost_price)+v_total_cost)/v_after,2);
  else
    v_new_average:=null;
  end if;

  insert into public.inventory_batches
    (owner_id,product_id,purchase_date,purchase_quantity,purchase_unit,conversion_factor,
     base_quantity,base_unit,unit_cost,total_cost,base_unit_cost,supplier_name,notes,created_by)
  values
    (auth.uid(),p_product_id,coalesce(p_purchase_date,current_date),p_purchase_quantity,btrim(p_purchase_unit),v_factor,
     v_base_quantity,v_product.unit,p_unit_cost,v_total_cost,v_base_unit_cost,nullif(btrim(p_supplier_name),''),nullif(btrim(p_notes),''),auth.uid())
  returning id into v_batch_id;

  update public.product_inventory
    set current_quantity=v_after,updated_at=now(),
        cost_basis_complete=case when v_before<=0 then true else cost_basis_complete end,
        last_purchase_unit_cost=v_base_unit_cost,last_purchase_at=now()
    where product_id=p_product_id;

  insert into public.inventory_movements
    (owner_id,product_id,batch_id,movement_type,quantity_delta,quantity_before,quantity_after,
     entered_quantity,entered_unit,conversion_factor,note,created_by)
  values
    (auth.uid(),p_product_id,v_batch_id,'purchase',v_base_quantity,v_before,v_after,
     p_purchase_quantity,btrim(p_purchase_unit),v_factor,coalesce(nullif(btrim(p_notes),''),'Pembelian barang'),auth.uid());

  if v_new_average is not null then
    update public.products set cost_price=v_new_average,updated_at=now()
    where id=p_product_id and owner_id=auth.uid();
  elsif v_before>0 then
    -- Jika modal stok lama tidak diketahui, jangan pertahankan angka modal lama yang berpotensi keliru.
    update public.products set cost_price=null,updated_at=now()
    where id=p_product_id and owner_id=auth.uid();
  end if;
  return v_batch_id;
end;
$$;

create or replace function public.adjust_inventory_stock(
  p_product_id uuid,
  p_direction text,
  p_quantity numeric,
  p_note text
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_inventory public.product_inventory%rowtype;
  v_product public.products%rowtype;
  v_delta numeric(18,4);
  v_after numeric(18,4);
begin
  if auth.uid() is null then raise exception 'Silakan login terlebih dahulu.'; end if;
  if p_direction not in ('increase','decrease') then raise exception 'Jenis penyesuaian tidak valid.'; end if;
  if p_quantity is null or p_quantity<=0 then raise exception 'Jumlah penyesuaian harus lebih dari nol.'; end if;
  if p_note is null or length(btrim(p_note))=0 then raise exception 'Alasan perubahan stok wajib diisi.'; end if;

  select * into v_product from public.products where id=p_product_id and owner_id=auth.uid() for update;
  if not found then raise exception 'Produk tidak ditemukan.'; end if;
  select * into v_inventory from public.product_inventory
  where product_id=p_product_id and owner_id=auth.uid() and stock_enabled for update;
  if not found then raise exception 'Pengelolaan stok produk belum aktif.'; end if;
  if not v_inventory.allow_fraction and p_quantity<>trunc(p_quantity) then raise exception 'Satuan produk ini harus menggunakan jumlah utuh.'; end if;

  v_delta:=case when p_direction='increase' then p_quantity else -p_quantity end;
  v_after:=round(v_inventory.current_quantity+v_delta,4);
  if v_after<0 then raise exception 'Stok tidak boleh menjadi negatif.'; end if;

  update public.product_inventory
    set current_quantity=v_after,updated_at=now(),
        cost_basis_complete=case when v_after=0 then true when p_direction='increase' then false else cost_basis_complete end
    where product_id=p_product_id;

  if v_after=0 or p_direction='increase' then
    update public.products set cost_price=null,updated_at=now()
    where id=p_product_id and owner_id=auth.uid();
  end if;

  insert into public.inventory_movements
    (owner_id,product_id,movement_type,quantity_delta,quantity_before,quantity_after,
     entered_quantity,entered_unit,conversion_factor,note,created_by)
  values
    (auth.uid(),p_product_id,case when p_direction='increase' then 'adjustment_in' else 'adjustment_out' end,
     v_delta,v_inventory.current_quantity,v_after,p_quantity,v_product.unit,1,btrim(p_note),auth.uid());
end;
$$;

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
  v_stock_after numeric(18,4);
  v_inventory_tracked boolean := false;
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
      v_unit_price := (v_item->>'unit_price')::numeric;
    exception when others then
      raise exception 'Rincian barang tidak valid.';
    end;
    if v_quantity is null or v_quantity <= 0 then raise exception 'Jumlah barang harus lebih dari nol.'; end if;
    if v_unit_price is null or v_unit_price < 0 then raise exception 'Harga jual tidak valid.'; end if;

    select * into v_product from public.products where id=v_product_id and owner_id=v_owner for update;
    if not found then raise exception 'Salah satu produk tidak ditemukan. Muat ulang daftar produk.'; end if;

    if lower(btrim(coalesce(v_product.unit,'pcs'))) not in ('kg','kilogram','gram','g','liter','litre','l','ml','mililiter','meter','m','cm','ons','kuintal')
       and v_quantity <> trunc(v_quantity) then
      raise exception 'Jumlah % harus menggunakan bilangan utuh.',v_product.unit;
    end if;

    v_inventory_tracked := false;
    v_stock_after := null;
    select * into v_inventory from public.product_inventory
      where product_id=v_product_id and owner_id=v_owner and stock_enabled for update;
    if found then
      v_inventory_tracked := true;
      if v_inventory.current_quantity < v_quantity then
        raise exception 'Stok % tidak cukup. Tersedia % %.',v_product.name,v_inventory.current_quantity,v_product.unit;
      end if;
      v_stock_after := round(v_inventory.current_quantity-v_quantity,4);
      update public.product_inventory
        set current_quantity=v_stock_after,
            cost_basis_complete=case when v_stock_after=0 then true else cost_basis_complete end,
            updated_at=now()
        where product_id=v_product_id and owner_id=v_owner;
      insert into public.inventory_movements(owner_id,product_id,movement_type,quantity_delta,quantity_before,quantity_after,entered_quantity,entered_unit,conversion_factor,note,created_by)
      values(v_owner,v_product_id,'sale',-v_quantity,v_inventory.current_quantity,v_stock_after,v_quantity,v_product.unit,1,'Penjualan '||v_invoice,v_owner);
    end if;

    v_line_total := round(v_quantity*v_unit_price,2);
    v_subtotal := v_subtotal + v_line_total;
    insert into public.sale_items(owner_id,sale_id,product_id,product_name,category,quantity,unit,standard_unit_price,sold_unit_price,unit_cost_snapshot,line_total)
    values(v_owner,v_sale_id,v_product_id,v_product.name,v_product.category,v_quantity,v_product.unit,v_product.selling_price,v_unit_price,v_product.cost_price,v_line_total);

    -- Simpan snapshot HPP penjualan terlebih dahulu, lalu kosongkan basis biaya saat stok fisik menjadi nol.
    if v_inventory_tracked and v_stock_after=0 then
      update public.products set cost_price=null,updated_at=now()
      where id=v_product_id and owner_id=v_owner;
    end if;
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

create or replace function public.process_sale_return(
  p_sale_id uuid,
  p_items jsonb,
  p_reason text,
  p_notes text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_owner uuid := auth.uid();
  v_sale public.sales%rowtype;
  v_sale_item public.sale_items%rowtype;
  v_product public.products%rowtype;
  v_inventory public.product_inventory%rowtype;
  v_item jsonb;
  v_return_id uuid;
  v_return_code text;
  v_sale_item_id uuid;
  v_quantity numeric(18,4);
  v_returned_before numeric(18,4);
  v_available numeric(18,4);
  v_line_refund numeric(14,2);
  v_new_return_total numeric(14,2) := 0;
  v_return_item_count integer := 0;
  v_returned_before_value numeric(14,2) := 0;
  v_net_total_after numeric(14,2);
  v_net_paid_before numeric(14,2);
  v_cash_refund numeric(14,2);
  v_total_qty numeric(18,4);
  v_returned_qty numeric(18,4);
  v_condition text;
  v_stock_before numeric(18,4);
  v_stock_after numeric(18,4);
  v_new_average numeric(14,2);
  v_cost_basis_complete boolean;
  v_status text;
  v_payment_status text;
begin
  if v_owner is null then raise exception 'Silakan login terlebih dahulu.'; end if;
  if nullif(btrim(p_reason),'') is null then raise exception 'Alasan retur wajib diisi.'; end if;
  if jsonb_typeof(p_items) is distinct from 'array' then raise exception 'Pilih barang yang dikembalikan.'; end if;
  if jsonb_array_length(p_items)=0 then raise exception 'Pilih barang yang dikembalikan.'; end if;
  select * into v_sale from public.sales where id=p_sale_id and owner_id=v_owner for update;
  if not found then raise exception 'Transaksi tidak ditemukan.'; end if;
  if v_sale.sale_status in ('returned','cancelled') then raise exception 'Transaksi sudah dikembalikan seluruhnya.'; end if;

  v_return_code := 'RET-' || to_char(now() at time zone 'Asia/Jakarta','YYMMDD') || '-' || upper(substr(replace(gen_random_uuid()::text,'-',''),1,6));
  insert into public.sale_returns(owner_id,sale_id,return_code,reason,notes,created_by)
  values(v_owner,p_sale_id,v_return_code,btrim(p_reason),nullif(btrim(p_notes),''),v_owner)
  returning id into v_return_id;

  for v_item in select value from jsonb_array_elements(p_items) loop
    begin
      v_sale_item_id := (v_item->>'sale_item_id')::uuid;
      v_quantity := (v_item->>'quantity')::numeric;
      v_condition := coalesce(v_item->>'condition','resellable');
    exception when others then
      raise exception 'Rincian retur tidak valid.';
    end;
    if v_quantity is null or v_quantity <= 0 then raise exception 'Jumlah barang retur harus lebih dari nol.'; end if;
    if v_condition not in ('resellable','damaged') then raise exception 'Kondisi barang retur tidak valid.'; end if;
    select * into v_sale_item from public.sale_items where id=v_sale_item_id and sale_id=p_sale_id and owner_id=v_owner for update;
    if not found then raise exception 'Barang transaksi tidak ditemukan.'; end if;
    if lower(btrim(v_sale_item.unit)) not in ('kg','kilogram','gram','g','liter','litre','l','ml','mililiter','meter','m','cm','ons','kuintal')
       and v_quantity <> trunc(v_quantity) then raise exception 'Jumlah % harus menggunakan bilangan utuh.',v_sale_item.unit; end if;
    select coalesce(sum(ri.quantity),0) into v_returned_before from public.sale_return_items ri
      join public.sale_returns r on r.id=ri.return_id where r.sale_id=p_sale_id and ri.sale_item_id=v_sale_item_id and r.owner_id=v_owner;
    v_available := v_sale_item.quantity-v_returned_before;
    if v_quantity > v_available then raise exception 'Jumlah retur % melebihi sisa barang yang dapat dikembalikan (% %).',v_sale_item.product_name,v_available,v_sale_item.unit; end if;
    v_line_refund := round(v_quantity*v_sale_item.sold_unit_price,2);
    v_new_return_total := v_new_return_total+v_line_refund;
    v_return_item_count := v_return_item_count+1;
    insert into public.sale_return_items(owner_id,return_id,sale_item_id,product_id,product_name,quantity,unit,unit_price_snapshot,line_refund_amount,condition,notes)
    values(v_owner,v_return_id,v_sale_item.id,v_sale_item.product_id,v_sale_item.product_name,v_quantity,v_sale_item.unit,v_sale_item.sold_unit_price,v_line_refund,v_condition,nullif(btrim(v_item->>'notes'),''));

    if v_condition='resellable' and v_sale_item.product_id is not null then
      -- Urutan kunci produk lalu persediaan dibuat sama dengan pembelian dan penjualan.
      select * into v_product from public.products
      where id=v_sale_item.product_id and owner_id=v_owner for update;
      if found then
        select * into v_inventory from public.product_inventory
        where product_id=v_sale_item.product_id and owner_id=v_owner and stock_enabled for update;
        if found then
          v_stock_before := v_inventory.current_quantity;
          v_stock_after := round(v_stock_before+v_quantity,4);
          v_new_average := null;
          v_cost_basis_complete := false;

          if v_sale_item.unit_cost_snapshot is not null then
            if v_stock_before<=0 then
              v_new_average := round(v_sale_item.unit_cost_snapshot,2);
              v_cost_basis_complete := true;
            elsif v_inventory.cost_basis_complete and v_product.cost_price is not null then
              v_new_average := round(((v_stock_before*v_product.cost_price)+(v_quantity*v_sale_item.unit_cost_snapshot))/v_stock_after,2);
              v_cost_basis_complete := true;
            end if;
          end if;

          update public.product_inventory
            set current_quantity=v_stock_after,cost_basis_complete=v_cost_basis_complete,updated_at=now()
            where product_id=v_sale_item.product_id and owner_id=v_owner;
          update public.products set cost_price=v_new_average,updated_at=now()
            where id=v_sale_item.product_id and owner_id=v_owner;
          insert into public.inventory_movements(owner_id,product_id,movement_type,quantity_delta,quantity_before,quantity_after,entered_quantity,entered_unit,conversion_factor,note,created_by)
          values(v_owner,v_sale_item.product_id,'return',v_quantity,v_stock_before,v_stock_after,v_quantity,v_sale_item.unit,1,'Retur dari '||v_sale.invoice_number,v_owner);
        end if;
      end if;
    end if;
  end loop;

  if v_return_item_count=0 then raise exception 'Tidak ada barang yang dipilih untuk diretur.'; end if;
  select coalesce(sum(line_refund_amount),0) into v_returned_before_value from public.sale_return_items ri
    join public.sale_returns r on r.id=ri.return_id where r.sale_id=p_sale_id and r.id<>v_return_id and r.owner_id=v_owner;
  v_net_total_after := greatest(v_sale.total_amount-v_returned_before_value-v_new_return_total,0);
  v_net_paid_before := greatest(v_sale.paid_amount-v_sale.refunded_amount,0);
  v_cash_refund := greatest(v_net_paid_before-v_net_total_after,0);
  update public.sale_returns set refund_amount=v_cash_refund where id=v_return_id and owner_id=v_owner;

  select coalesce(sum(quantity),0) into v_total_qty from public.sale_items where sale_id=p_sale_id and owner_id=v_owner;
  select coalesce(sum(ri.quantity),0) into v_returned_qty from public.sale_return_items ri
    join public.sale_returns r on r.id=ri.return_id where r.sale_id=p_sale_id and r.owner_id=v_owner;
  if v_returned_qty>=v_total_qty then
    v_status := case when v_sale.paid_amount>0 then 'returned' else 'cancelled' end;
  else
    v_status := 'partially_returned';
  end if;
  v_payment_status := case
    when v_net_total_after=0 then 'paid'
    when v_net_paid_before-v_cash_refund<=0 then 'unpaid'
    when v_net_paid_before-v_cash_refund>=v_net_total_after then 'paid'
    else 'partial' end;
  update public.sales set refunded_amount=refunded_amount+v_cash_refund,sale_status=v_status,payment_status=v_payment_status,updated_at=now()
    where id=p_sale_id and owner_id=v_owner;

  return jsonb_build_object('return_id',v_return_id,'return_code',v_return_code,'returned_value',v_new_return_total,'refund_amount',v_cash_refund,'remaining_balance',greatest(v_net_total_after-(v_net_paid_before-v_cash_refund),0),'sale_status',v_status,'payment_status',v_payment_status);
end;
$$;

commit;

-- Pemeriksaan setelah migrasi:
-- select p.name, i.current_quantity, p.cost_price as moving_average_hpp,
--        i.last_purchase_unit_cost, i.last_purchase_at, i.cost_basis_complete
-- from public.product_inventory i
-- join public.products p on p.id=i.product_id
-- where i.owner_id=auth.uid() and i.stock_enabled
-- order by p.name;

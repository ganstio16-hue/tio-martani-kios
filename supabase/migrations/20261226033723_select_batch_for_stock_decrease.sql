CREATE OR REPLACE FUNCTION public.tmk_stock_operation(p_id uuid, p_operation jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 u uuid:=auth.uid(); r jsonb; result_data jsonb; k text;
 pid uuid; sid uuid; item jsonb; returned_qty numeric; returned_value numeric;
 inv public.product_inventory%rowtype; prod public.products%rowtype; sale public.sales%rowtype;
 selected_batch public.inventory_batches%rowtype; actual_batches jsonb; expected_batches jsonb; fraction_allowed boolean; qty numeric; buy_cost numeric; sell_price numeric; pack text; factor numeric; contact uuid; method text;
begin
 if u is null or p_id is null then raise exception 'Sesi tidak valid.'; end if;
 perform pg_advisory_xact_lock(hashtextextended('stock-operation:'||u::text||p_id::text,0));
 select result into r from public.tmk_stock_operation_requests where owner_id=u and request_id=p_id;
 if found then return r; end if;
 if p_operation is null then r:='{"cancelled":true}'::jsonb;
 else
  k:=p_operation->>'kind';
  if k in ('adjust','purchase') then
   pid:=(p_operation->>'product_id')::uuid;
   select * into prod from public.products where owner_id=u and id=pid and archived_at is null for update;
   if not found then raise exception 'Produk tidak ditemukan.'; end if;
   select * into inv from public.product_inventory where owner_id=u and product_id=pid and stock_enabled for update;
   if not found or inv.current_quantity is distinct from (p_operation->>'expected_stock')::numeric then
    raise exception 'Stok berubah. Muat ulang sebelum menyimpan.';
   end if;
   fraction_allowed:=lower(btrim(prod.unit)) ~ '^(kg|kilogram|gram|g|liter|litre|l|ml|mililiter|meter|m|cm|ons|kuintal)$';
   if k='purchase' then
    qty:=(p_operation->>'purchase_quantity')::numeric;
    buy_cost:=(p_operation->>'unit_cost')::numeric;
    sell_price:=(p_operation->>'selling_unit_price')::numeric;
    if qty is null or qty<=0 or qty>99999999999999.9999 or qty<>round(qty,4)
       or buy_cost is null or buy_cost<0 or buy_cost>999999999999.99 or buy_cost<>round(buy_cost,2)
       or sell_price is null or sell_price<=0 or sell_price>999999999999.99 or sell_price<>round(sell_price,2) then
     raise exception 'Jumlah atau harga pembelian tidak valid.';
    end if;
    if prod.selling_price is distinct from (p_operation->>'expected_price')::numeric or prod.unit is distinct from (p_operation->>'purchase_unit') then
     raise exception 'Harga atau satuan produk berubah. Muat ulang pembelian.';
    end if;
    select coalesce(jsonb_agg(jsonb_build_object('id',b.id,'quantity',b.remaining_quantity,'price',b.selling_unit_price) order by b.id),'[]'::jsonb)
     into actual_batches from public.inventory_batches b where b.owner_id=u and b.product_id=pid and b.remaining_quantity>0;
    select coalesce(jsonb_agg(v order by v->>'id'),'[]'::jsonb) into expected_batches
     from jsonb_array_elements(p_operation->'expected_batches') v;
    if actual_batches is distinct from expected_batches then raise exception 'Rincian atau harga stok berubah. Muat ulang pembelian.'; end if;
   end if;
   if k='adjust' then
    qty:=(p_operation->>'quantity')::numeric;
    if qty is null or qty<=0 or qty>99999999999999.9999 or qty<>round(qty,4)
      or (p_operation->>'direction') is null or (p_operation->>'direction') not in ('increase','decrease') then
     raise exception 'Jumlah atau arah penyesuaian tidak valid.';
    end if;
   end if;
   if not fraction_allowed and qty<>trunc(qty) then raise exception 'Jumlah harus bilangan utuh.'; end if;
   if inv.allow_fraction is distinct from fraction_allowed then
    update public.product_inventory set allow_fraction=fraction_allowed,
     minimum_quantity=case when fraction_allowed then minimum_quantity else ceil(minimum_quantity) end
     where owner_id=u and product_id=pid;
   end if;
   if k='purchase' then
    factor:=coalesce((p_operation->>'conversion_factor')::numeric,1);
    pack:=prod.unit;
    if factor<>1 then
      pack:=btrim(p_operation->>'pack_unit');
      if pack is null or length(pack) not between 1 and 30 or lower(pack)=lower(btrim(prod.unit)) or factor<=1 or factor>1000000 or factor<>trunc(factor) or qty<>trunc(qty) then raise exception 'Periksa jumlah dan isi kemasan.'; end if;
      perform public.add_product_unit_conversion(pid,pack,factor,false);
    end if;
    method:=p_operation->>'purchase_method';
    if method not in ('cash','transfer','qris') then raise exception 'Metode pembelian tidak valid.'; end if;
    contact:=nullif(p_operation->>'supplier_id','')::uuid;
    if contact is not null and not exists(select 1 from public.shop_contacts where owner_id=u and id=contact and kind='supplier' and name=p_operation->>'supplier_name') then raise exception 'Pilih kembali pemasok.'; end if;
    result_data:=to_jsonb(public.record_inventory_purchase(pid,
     (p_operation->>'purchase_quantity')::numeric,pack,(p_operation->>'unit_cost')::numeric,
     nullif(p_operation->>'purchase_date','')::date,p_operation->>'supplier_name',p_operation->>'notes',
     (p_operation->>'selling_unit_price')::numeric,coalesce((p_operation->>'sync_existing_prices')::boolean,false)));
    update public.inventory_batches set purchase_method=method,supplier_id=contact where id=(result_data#>>'{}')::uuid and owner_id=u and product_id=pid;
    if not found then raise exception 'Pembelian belum tersimpan.'; end if;
   else
    if nullif(p_operation->>'batch_id','') is not null then
     if p_operation->>'direction'<>'decrease' or nullif(btrim(p_operation->>'note'),'') is null then raise exception 'Pilih alasan dan batch untuk pengurangan stok.'; end if;
     select * into selected_batch from public.inventory_batches where id=(p_operation->>'batch_id')::uuid and product_id=pid and owner_id=u for update;
     if not found or selected_batch.remaining_quantity is distinct from (p_operation->>'expected_batch_quantity')::numeric
       or selected_batch.base_unit_cost is distinct from (p_operation->>'expected_batch_cost')::numeric
       or selected_batch.cost_known is distinct from (p_operation->>'expected_batch_cost_known')::boolean
       or selected_batch.remaining_quantity<qty then raise exception 'Rincian stok pilihan berubah atau tidak cukup. Muat ulang stok.'; end if;
     if abs((select coalesce(sum(remaining_quantity),0) from public.inventory_batches where owner_id=u and product_id=pid)-inv.current_quantity)>0.0001 or qty>inv.current_quantity then raise exception 'Rincian stok tidak sesuai.'; end if;
     update public.inventory_batches set remaining_quantity=remaining_quantity-qty where id=selected_batch.id and owner_id=u and product_id=pid;
     insert into public.inventory_movements(owner_id,product_id,batch_id,movement_type,quantity_delta,quantity_before,quantity_after,entered_quantity,entered_unit,conversion_factor,note,created_by)
       values(u,pid,selected_batch.id,'adjustment_out',-qty,inv.current_quantity,inv.current_quantity-qty,qty,prod.unit,1,btrim(p_operation->>'note'),u);
     update public.product_inventory set current_quantity=inv.current_quantity-qty,updated_at=now() where owner_id=u and product_id=pid;
    else
     perform public.adjust_inventory_stock(pid,p_operation->>'direction',(p_operation->>'quantity')::numeric,p_operation->>'note');
    end if;
    result_data:='{}'::jsonb;
   end if;
  elsif k='return' then
   sid:=(p_operation->>'sale_id')::uuid;
   select * into sale from public.sales where id=sid and owner_id=u for update;
   if not found or sale.sale_status in ('cancelled','returned') or sale.paid_amount is distinct from (p_operation->>'expected_paid')::numeric
    or sale.refunded_amount is distinct from (p_operation->>'expected_refunded')::numeric then
    raise exception 'Transaksi berubah. Muat ulang sebelum retur.';
   end if;
   select coalesce(sum(ri.line_refund_amount),0) into returned_value from public.sale_return_items ri join public.sale_returns sr on sr.id=ri.return_id where sr.owner_id=u and sr.sale_id=sid and ri.owner_id=u;
   if returned_value is distinct from (p_operation->>'expected_return_value')::numeric then raise exception 'Riwayat retur berubah. Muat ulang transaksi.'; end if;
   if jsonb_typeof(p_operation->'items') is distinct from 'array' or jsonb_array_length(p_operation->'items')=0 then raise exception 'Pilih barang retur.'; end if;
   if (select count(*) from jsonb_array_elements(p_operation->'items')) <>
      (select count(distinct (v->>'sale_item_id')::uuid) from jsonb_array_elements(p_operation->'items') v) then raise exception 'Barang retur ganda.'; end if;
   for item in select value from jsonb_array_elements(p_operation->'items') loop
    qty:=(item->>'quantity')::numeric;
    if qty is null or qty<=0 or qty>99999999999999.9999 or qty<>round(qty,4)
       or (item->>'condition') is null or (item->>'condition') not in ('resellable','damaged') then
     raise exception 'Jumlah atau kondisi retur tidak valid.';
    end if;
    if not exists(select 1 from public.sale_items si where si.id=(item->>'sale_item_id')::uuid and si.sale_id=sid and si.owner_id=u) then raise exception 'Barang transaksi tidak tersedia.'; end if;
    select coalesce(sum(ri.quantity),0) into returned_qty
     from public.sale_return_items ri join public.sale_returns sr on sr.id=ri.return_id
     where sr.owner_id=u and sr.sale_id=sid and ri.owner_id=u and ri.sale_item_id=(item->>'sale_item_id')::uuid;
    if returned_qty is distinct from (item->>'expected_returned')::numeric then raise exception 'Jumlah retur sudah berubah. Muat ulang transaksi.'; end if;
   end loop;
   perform p.id from public.products p where p.owner_id=u and p.id in
    (select si.product_id from public.sale_items si where si.owner_id=u and si.sale_id=sid) order by p.id for update;
   method:=coalesce(p_operation->>'refund_method','cash');
   if method not in ('cash','transfer','qris') then raise exception 'Metode retur tidak valid.';end if;
   result_data:=public.process_sale_return(sid,p_operation->'items',p_operation->>'reason',p_operation->>'notes');
   update public.sale_returns set refund_method=method where id=(result_data->>'return_id')::uuid and owner_id=u;
   if not found then raise exception 'Retur belum tersimpan.'; end if;
  else raise exception 'Jenis perubahan tidak valid.';
  end if;
  r:=jsonb_build_object('ok',true,'data',result_data);
 end if;
 insert into public.tmk_stock_operation_requests(owner_id,request_id,result) values(u,p_id,r);
 return r;
end; $function$
;

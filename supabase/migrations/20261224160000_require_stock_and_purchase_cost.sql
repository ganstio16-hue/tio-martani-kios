-- Toko barang fisik: stok dan modal wajib pada produk baru; riwayat lama tidak diubah.
create or replace function public.tmk_create_stocked_product(p_product jsonb,p_initial numeric,p_cost numeric,p_fraction boolean)
returns uuid language plpgsql security invoker set search_path='' as $fn$
declare u uuid:=auth.uid(); pid uuid; sell numeric;
begin
 if u is null then raise exception 'Silakan login terlebih dahulu.'; end if;
 sell:=(p_product->>'selling_price')::numeric;
 if nullif(btrim(p_product->>'name'),'') is null or nullif(btrim(p_product->>'category'),'') is null or nullif(btrim(p_product->>'unit'),'') is null then raise exception 'Nama, kategori, dan satuan wajib diisi.'; end if;
 if p_cost is null or p_cost<0 or p_cost>999999999999.99 or p_cost<>round(p_cost,2) or sell is null or sell<0 or sell>999999999999.99 or sell<>round(sell,2) then raise exception 'Harga beli dan jual wajib valid.'; end if;
 if p_initial is null or p_initial<0 or p_initial>99999999999999.9999 or p_initial<>round(p_initial,4) or (not coalesce(p_fraction,false) and p_initial<>trunc(p_initial)) then raise exception 'Jumlah stok awal tidak valid.'; end if;
 insert into public.products(owner_id,name,category,unit,barcode,selling_price,cost_price,notes) values(u,btrim(p_product->>'name'),btrim(p_product->>'category'),btrim(p_product->>'unit'),nullif(p_product->>'barcode',''),sell,p_cost,p_product->>'notes') returning id into pid;
 perform public.set_product_inventory(pid,p_initial,0,coalesce(p_fraction,false),p_cost);
 -- Produk kosong tetap memiliki referensi harga beli; HPP aktual tetap dari batch saat dijual.
 if p_initial=0 then update public.products set cost_price=p_cost where id=pid and owner_id=u; end if;
 return pid;
end;
$fn$;
revoke all on function public.tmk_create_stocked_product(jsonb,numeric,numeric,boolean) from public,anon;
grant execute on function public.tmk_create_stocked_product(jsonb,numeric,numeric,boolean) to authenticated;
create or replace function public.tmk_require_sale_cost() returns trigger language plpgsql security invoker set search_path='' as $fn$
begin
 if new.product_id is null or new.batch_id is null or new.unit_cost_snapshot is null or new.unit_cost_snapshot<0 or not exists(select 1 from public.product_inventory i where i.owner_id=new.owner_id and i.product_id=new.product_id and i.stock_enabled) or not exists(select 1 from public.inventory_batches b where b.id=new.batch_id and b.owner_id=new.owner_id and b.product_id=new.product_id and b.cost_known and b.base_unit_cost=new.unit_cost_snapshot) then
 raise exception 'Stok atau modal produk belum lengkap. Periksa menu Stok sebelum menjual.';
 end if;
 return new;
end;
$fn$;
revoke all on function public.tmk_require_sale_cost() from public,anon,authenticated;
drop trigger if exists tmk_require_sale_cost on public.sale_items;
create trigger tmk_require_sale_cost before insert on public.sale_items for each row execute function public.tmk_require_sale_cost();
create or replace function public.tmk_keep_stock_enabled() returns trigger language plpgsql security invoker set search_path='' as $fn$
begin
 if not coalesce(new.stock_enabled,false) and (tg_op='INSERT' or old.stock_enabled is distinct from new.stock_enabled) then raise exception 'Pemantauan stok wajib untuk produk fisik.'; end if;
 return new;
end;
$fn$;
revoke all on function public.tmk_keep_stock_enabled() from public,anon,authenticated;
drop trigger if exists tmk_keep_stock_enabled on public.product_inventory;
create trigger tmk_keep_stock_enabled before insert or update of stock_enabled on public.product_inventory for each row execute function public.tmk_keep_stock_enabled();

CREATE OR REPLACE FUNCTION public.set_product_inventory(p_product_id uuid, p_initial_quantity numeric, p_minimum_quantity numeric DEFAULT 0, p_allow_fraction boolean DEFAULT false, p_initial_unit_cost numeric DEFAULT NULL::numeric)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_product public.products%rowtype;
  v_inventory public.product_inventory%rowtype;
  v_exists boolean;
  v_reactivating boolean := false;
  v_unit_cost numeric(14,2);
  v_cost_known boolean;
  v_previous_quantity numeric(18,4) := 0;
  v_batch_id uuid;
begin
  if auth.uid() is null then raise exception 'Silakan login terlebih dahulu.'; end if;
  if p_initial_quantity is null or p_initial_quantity < 0 then raise exception 'Jumlah stok fisik tidak valid.'; end if;
  if p_minimum_quantity is null or p_minimum_quantity < 0 then raise exception 'Batas stok minimum tidak valid.'; end if;
  if p_initial_unit_cost is not null and p_initial_unit_cost < 0 then raise exception 'Harga modal stok awal tidak valid.'; end if;
  if not coalesce(p_allow_fraction,false)
     and (p_initial_quantity <> trunc(p_initial_quantity) or p_minimum_quantity <> trunc(p_minimum_quantity)) then
    raise exception 'Satuan produk ini harus menggunakan jumlah utuh.';
  end if;

  select * into v_product
  from public.products
  where id = p_product_id and owner_id = auth.uid()
  for update;
  if not found then raise exception 'Produk tidak ditemukan atau bukan milik akun ini.'; end if;

  select * into v_inventory
  from public.product_inventory
  where product_id = p_product_id and owner_id = auth.uid()
  for update;
  v_exists := found;

  -- Pengaturan batas minimum untuk stok yang sudah aktif tidak mengubah jumlah/batch.
  if v_exists and v_inventory.stock_enabled then
    update public.product_inventory
      set minimum_quantity = p_minimum_quantity,
          allow_fraction = p_allow_fraction,
          updated_at = now()
      where product_id = p_product_id and owner_id = auth.uid();
    return;
  end if;

  if p_initial_unit_cost is null then raise exception 'Harga beli stok awal wajib diisi.'; end if;
  v_reactivating := v_exists and not v_inventory.stock_enabled;
  v_previous_quantity := case when v_reactivating then v_inventory.current_quantity else 0 end;
  v_cost_known := p_initial_unit_cost is not null or v_product.cost_price is not null;
  v_unit_cost := coalesce(p_initial_unit_cost, v_product.cost_price, 0);

  if v_reactivating then
    -- Tutup sisa batch lama. Data batch dan pergerakan lama tetap tersimpan.
    update public.inventory_batches
      set remaining_quantity = 0
      where product_id = p_product_id and owner_id = auth.uid() and remaining_quantity > 0;

    update public.product_inventory
      set stock_enabled = true,
          current_quantity = 0,
          minimum_quantity = p_minimum_quantity,
          allow_fraction = p_allow_fraction,
          cost_basis_complete = true,
          updated_at = now()
      where product_id = p_product_id and owner_id = auth.uid();

    if v_previous_quantity > 0 then
      insert into public.inventory_movements
        (owner_id, product_id, movement_type, quantity_delta, quantity_before, quantity_after,
         entered_quantity, entered_unit, conversion_factor, note, created_by)
      values
        (auth.uid(), p_product_id, 'adjustment_out', -v_previous_quantity,
         v_previous_quantity, 0, v_previous_quantity, v_product.unit, 1,
         'Penyesuaian saat stok diaktifkan kembali; jumlah fisik dihitung ulang.', auth.uid());
    end if;
  else
    insert into public.product_inventory
      (product_id, owner_id, stock_enabled, current_quantity, minimum_quantity,
       allow_fraction, cost_basis_complete)
    values
      (p_product_id, auth.uid(), true, 0, p_minimum_quantity, p_allow_fraction, true);
  end if;

  if p_initial_quantity > 0 then
    insert into public.inventory_batches
      (owner_id, product_id, purchase_date, purchase_quantity, purchase_unit, conversion_factor,
       base_quantity, base_unit, unit_cost, total_cost, base_unit_cost, supplier_name, notes,
       created_by, remaining_quantity, selling_unit_price, cost_known, batch_type)
    values
      (auth.uid(), p_product_id, current_date, p_initial_quantity, coalesce(v_product.unit, 'pcs'), 1,
       p_initial_quantity, coalesce(v_product.unit, 'pcs'), v_unit_cost,
       round(p_initial_quantity * v_unit_cost, 2), v_unit_cost,
       case when v_reactivating then 'Stok saat diaktifkan kembali' else 'Stok awal' end,
       case when v_reactivating then 'Jumlah fisik saat pemantauan stok diaktifkan kembali'
            else 'Stok awal saat pengaktifan persediaan' end,
       auth.uid(), p_initial_quantity, coalesce(v_product.selling_price, 0), v_cost_known, 'opening')
    returning id into v_batch_id;

    insert into public.inventory_movements
      (owner_id, product_id, batch_id, movement_type, quantity_delta, quantity_before, quantity_after,
       entered_quantity, entered_unit, conversion_factor, note, created_by)
    values
      (auth.uid(), p_product_id, v_batch_id, 'opening', p_initial_quantity, 0, p_initial_quantity,
       p_initial_quantity, v_product.unit, 1,
       case when v_reactivating then 'Jumlah fisik saat stok diaktifkan kembali'
            else 'Stok awal saat pengaktifan persediaan' end,
       auth.uid());
  end if;

  update public.product_inventory
    set current_quantity = p_initial_quantity,
        cost_basis_complete = (p_initial_quantity = 0 or v_cost_known),
        updated_at = now()
    where product_id = p_product_id and owner_id = auth.uid();

  -- Untuk stok terpantau, modal hanya disimpan pada batch, bukan products.cost_price.
  update public.products
    set cost_price = case when p_initial_quantity=0 then p_initial_unit_cost else null end, updated_at = now()
    where id = p_product_id and owner_id = auth.uid();
end;
$function$
;

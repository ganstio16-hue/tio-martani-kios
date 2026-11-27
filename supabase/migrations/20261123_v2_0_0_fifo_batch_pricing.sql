-- Tio Martani Kios V2.0.0
-- Mengganti Moving Weighted Average dengan FIFO dan harga jual per batch.
-- Jalankan setelah migrasi V1.6.0 dan V1.7.0 serta perbaikan V1.9.9.
-- WAJIB backup database sebelum migrasi. Tidak dijalankan otomatis oleh aplikasi.

begin;

-- 1. Kolom batch: sisa stok, harga jual, dan status modal.
alter table public.inventory_batches
  add column if not exists remaining_quantity numeric(18,4) not null default 0,
  add column if not exists selling_unit_price numeric(14,2) not null default 0,
  add column if not exists cost_known boolean not null default true,
  add column if not exists batch_type text not null default 'purchase';

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conname='inventory_batches_remaining_quantity_check'
      and conrelid='public.inventory_batches'::regclass
  ) then
    alter table public.inventory_batches
      add constraint inventory_batches_remaining_quantity_check
      check (remaining_quantity >= 0 and remaining_quantity <= base_quantity);
  end if;
  if not exists (
    select 1 from pg_constraint
    where conname='inventory_batches_batch_type_check'
      and conrelid='public.inventory_batches'::regclass
  ) then
    alter table public.inventory_batches
      add constraint inventory_batches_batch_type_check
      check (batch_type in ('opening','purchase','adjustment','return'));
  end if;
  if not exists (
    select 1 from pg_constraint
    where conname='inventory_batches_selling_unit_price_check'
      and conrelid='public.inventory_batches'::regclass
  ) then
    alter table public.inventory_batches
      add constraint inventory_batches_selling_unit_price_check
      check (selling_unit_price >= 0);
  end if;
end $$;

alter table public.sale_items
  add column if not exists batch_id uuid references public.inventory_batches(id) on delete set null;

create index if not exists inventory_batches_fifo_idx
  on public.inventory_batches(product_id, created_at, id)
  where remaining_quantity > 0;
create index if not exists sale_items_batch_idx
  on public.sale_items(batch_id) where batch_id is not null;

-- 2. Rekonstruksi stok tersisa dari riwayat pergerakan lama.
--    Pembelian lama tetap berada pada batch asal dengan modal beli aslinya.
--    Penjualan/pengurangan lama dialokasikan FIFO untuk memperkirakan sisa tiap batch.
--    Stok awal/penyesuaian/retur yang modal per batch-nya tidak tercatat diberi cost_known=false.
update public.inventory_batches b
set remaining_quantity=0,
    selling_unit_price=case when b.selling_unit_price=0 then coalesce(p.selling_price,0) else b.selling_unit_price end
from public.products p
where p.id=b.product_id;

do $$
declare
  v_inventory record;
  v_movement record;
  v_batch public.inventory_batches%rowtype;
  v_remaining numeric(18,4);
  v_take numeric(18,4);
  v_batch_total numeric(18,4);
  v_batch_id uuid;
  v_batch_type text;
  v_history_ok boolean;
begin
  for v_inventory in
    select i.owner_id,i.product_id,i.current_quantity,p.unit,p.selling_price
    from public.product_inventory i
    join public.products p on p.id=i.product_id and p.owner_id=i.owner_id
    where i.stock_enabled=true
    order by i.product_id
  loop
    v_history_ok:=true;
    for v_movement in
      select * from public.inventory_movements
      where owner_id=v_inventory.owner_id and product_id=v_inventory.product_id
      order by created_at asc,case when quantity_delta>0 then 0 else 1 end,id asc
    loop
      if v_movement.quantity_delta>0 then
        if v_movement.batch_id is not null then
          update public.inventory_batches
            set remaining_quantity=remaining_quantity+v_movement.quantity_delta
            where id=v_movement.batch_id and owner_id=v_inventory.owner_id and product_id=v_inventory.product_id
              and remaining_quantity+v_movement.quantity_delta<=base_quantity;
          if not found then v_history_ok:=false; exit; end if;
        else
          v_batch_type:=case
            when v_movement.movement_type='opening' then 'opening'
            when v_movement.movement_type='return' then 'return'
            else 'adjustment' end;
          insert into public.inventory_batches
            (owner_id,product_id,purchase_date,purchase_quantity,purchase_unit,conversion_factor,
             base_quantity,base_unit,unit_cost,total_cost,base_unit_cost,supplier_name,notes,created_by,
             remaining_quantity,selling_unit_price,cost_known,batch_type,created_at)
          values
            (v_inventory.owner_id,v_inventory.product_id,(v_movement.created_at at time zone 'Asia/Jakarta')::date,
             coalesce(v_movement.entered_quantity,abs(v_movement.quantity_delta)),
             coalesce(v_movement.entered_unit,v_inventory.unit,'pcs'),coalesce(v_movement.conversion_factor,1),
             v_movement.quantity_delta,coalesce(v_inventory.unit,'pcs'),0,0,0,
             'Migrasi stok lama',
             'Modal per batch tidak tercatat pada riwayat sebelum FIFO V2.0.0.',
             v_movement.created_by,v_movement.quantity_delta,coalesce(v_inventory.selling_price,0),false,
             v_batch_type,v_movement.created_at)
          returning id into v_batch_id;
          update public.inventory_movements set batch_id=v_batch_id where id=v_movement.id;
        end if;
      elsif v_movement.quantity_delta<0 then
        if v_movement.batch_id is not null then
          update public.inventory_batches
            set remaining_quantity=remaining_quantity+v_movement.quantity_delta
            where id=v_movement.batch_id and owner_id=v_inventory.owner_id
              and product_id=v_inventory.product_id
              and remaining_quantity>=abs(v_movement.quantity_delta);
          if not found then v_history_ok:=false; exit; end if;
        else
          v_remaining:=abs(v_movement.quantity_delta);
          for v_batch in
            select * from public.inventory_batches
            where owner_id=v_inventory.owner_id and product_id=v_inventory.product_id and remaining_quantity>0
            order by case when batch_type='opening' then 0 else 1 end,
                     purchase_date asc,created_at asc,id asc
            for update
          loop
            exit when v_remaining<=0;
            v_take:=least(v_remaining,v_batch.remaining_quantity);
            update public.inventory_batches set remaining_quantity=remaining_quantity-v_take where id=v_batch.id;
            v_remaining:=v_remaining-v_take;
          end loop;
          if v_remaining>0.0001 then v_history_ok:=false; exit; end if;
        end if;
      end if;
    end loop;

    select coalesce(sum(remaining_quantity),0) into v_batch_total
    from public.inventory_batches
    where owner_id=v_inventory.owner_id and product_id=v_inventory.product_id;

    if not v_history_ok or v_batch_total-v_inventory.current_quantity>0.0001 then
      -- Riwayat tidak lengkap atau hasilnya melebihi stok fisik: jangan menebak batch mana yang tersisa.
      update public.inventory_batches set remaining_quantity=0
      where owner_id=v_inventory.owner_id and product_id=v_inventory.product_id;
      if v_inventory.current_quantity>0 then
        insert into public.inventory_batches
          (owner_id,product_id,purchase_date,purchase_quantity,purchase_unit,conversion_factor,
           base_quantity,base_unit,unit_cost,total_cost,base_unit_cost,supplier_name,notes,created_by,
           remaining_quantity,selling_unit_price,cost_known,batch_type)
        values
          (v_inventory.owner_id,v_inventory.product_id,current_date,v_inventory.current_quantity,
           coalesce(v_inventory.unit,'pcs'),1,v_inventory.current_quantity,coalesce(v_inventory.unit,'pcs'),
           0,0,0,'Migrasi stok lama',
           'Riwayat pergerakan tidak cukup untuk memetakan sisa stok per pembelian. Modal batch belum diketahui.',
           v_inventory.owner_id,v_inventory.current_quantity,coalesce(v_inventory.selling_price,0),false,'opening');
      end if;
    elsif v_inventory.current_quantity-v_batch_total>0.0001 then
      -- Ada sebagian stok lama yang tidak punya catatan masuk. Pertahankan batch pembelian yang bisa direkonstruksi.
      v_remaining:=v_inventory.current_quantity-v_batch_total;
      insert into public.inventory_batches
        (owner_id,product_id,purchase_date,purchase_quantity,purchase_unit,conversion_factor,
         base_quantity,base_unit,unit_cost,total_cost,base_unit_cost,supplier_name,notes,created_by,
         remaining_quantity,selling_unit_price,cost_known,batch_type)
      values
        (v_inventory.owner_id,v_inventory.product_id,current_date,v_remaining,
         coalesce(v_inventory.unit,'pcs'),1,v_remaining,coalesce(v_inventory.unit,'pcs'),
         0,0,0,'Migrasi stok lama',
         'Sebagian stok lama tidak memiliki catatan masuk yang cukup. Modal batch belum diketahui.',
         v_inventory.owner_id,v_remaining,coalesce(v_inventory.selling_price,0),false,'opening');
    end if;
  end loop;
end $$;

-- products.cost_price V1.9.9 tidak lagi menjadi HPP aktif untuk stok terpantau.
-- HPP stok aktif selanjutnya hanya berasal dari batch, bukan kolom harga modal produk.
update public.products p
set cost_price=null,updated_at=now()
where p.cost_price is not null
  and exists (select 1 from public.product_inventory i where i.product_id=p.id and i.owner_id=p.owner_id and i.stock_enabled=true);

-- 3. Aktivasi stok baru membuat batch pembuka dengan harga modal dan harga jual saat itu.
create or replace function public.set_product_inventory(
  p_product_id uuid,
  p_initial_quantity numeric,
  p_minimum_quantity numeric default 0,
  p_allow_fraction boolean default false,
  p_initial_unit_cost numeric default null
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_product public.products%rowtype;
  v_inventory public.product_inventory%rowtype;
  v_exists boolean;
  v_unit_cost numeric(14,2);
  v_cost_known boolean;
  v_batch_id uuid;
begin
  if auth.uid() is null then raise exception 'Silakan login terlebih dahulu.'; end if;
  if p_initial_quantity is null or p_initial_quantity < 0 then raise exception 'Stok awal tidak valid.'; end if;
  if p_minimum_quantity is null or p_minimum_quantity < 0 then raise exception 'Batas stok minimum tidak valid.'; end if;
  if p_initial_unit_cost is not null and p_initial_unit_cost < 0 then raise exception 'Modal stok awal tidak valid.'; end if;
  if not coalesce(p_allow_fraction,false) and (p_initial_quantity <> trunc(p_initial_quantity) or p_minimum_quantity <> trunc(p_minimum_quantity)) then
    raise exception 'Satuan produk ini harus menggunakan jumlah utuh.';
  end if;

  select * into v_product from public.products
  where id=p_product_id and owner_id=auth.uid() for update;
  if not found then raise exception 'Produk tidak ditemukan atau bukan milik akun ini.'; end if;

  select * into v_inventory from public.product_inventory
  where product_id=p_product_id for update;
  v_exists := found;
  if v_exists then
    update public.product_inventory
      set stock_enabled=true,minimum_quantity=p_minimum_quantity,
          allow_fraction=p_allow_fraction,updated_at=now()
      where product_id=p_product_id;
    return;
  end if;

  v_cost_known := p_initial_unit_cost is not null or v_product.cost_price is not null;
  v_unit_cost := coalesce(p_initial_unit_cost,v_product.cost_price,0);
  insert into public.product_inventory
    (product_id,owner_id,stock_enabled,current_quantity,minimum_quantity,allow_fraction,cost_basis_complete)
  values
    (p_product_id,auth.uid(),true,p_initial_quantity,p_minimum_quantity,p_allow_fraction,
     (p_initial_quantity=0 or v_cost_known));

  if p_initial_quantity>0 then
    insert into public.inventory_batches
      (owner_id,product_id,purchase_date,purchase_quantity,purchase_unit,conversion_factor,
       base_quantity,base_unit,unit_cost,total_cost,base_unit_cost,supplier_name,notes,created_by,
       remaining_quantity,selling_unit_price,cost_known,batch_type)
    values
      (auth.uid(),p_product_id,current_date,p_initial_quantity,coalesce(v_product.unit,'pcs'),1,
       p_initial_quantity,coalesce(v_product.unit,'pcs'),v_unit_cost,
       round(p_initial_quantity*v_unit_cost,2),v_unit_cost,'Stok awal',
       'Stok awal saat pengaktifan persediaan',auth.uid(),p_initial_quantity,
       coalesce(v_product.selling_price,0),v_cost_known,'opening')
    returning id into v_batch_id;
    insert into public.inventory_movements
      (owner_id,product_id,batch_id,movement_type,quantity_delta,quantity_before,quantity_after,
       entered_quantity,entered_unit,conversion_factor,note,created_by)
    values
      (auth.uid(),p_product_id,v_batch_id,'opening',p_initial_quantity,0,p_initial_quantity,
       p_initial_quantity,v_product.unit,1,'Stok awal saat pengaktifan persediaan',auth.uid());
  end if;
  update public.products set cost_price=null,updated_at=now()
    where id=p_product_id and owner_id=auth.uid() and cost_price is not null;
end;
$$;

-- 4. Pembelian selalu menjadi batch baru. Harga jual batch baru diinput pemilik.
--    Jika p_sync_existing_prices=true, harga jual seluruh batch lama yang masih tersisa ikut berubah.
drop function if exists public.record_inventory_purchase(uuid,numeric,text,numeric,date,text,text);
create function public.record_inventory_purchase(
  p_product_id uuid,
  p_purchase_quantity numeric,
  p_purchase_unit text,
  p_unit_cost numeric,
  p_purchase_date date default current_date,
  p_supplier_name text default null,
  p_notes text default null,
  p_selling_unit_price numeric default null,
  p_sync_existing_prices boolean default false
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
  v_factor numeric(18,6):=1;
  v_allow_fraction boolean;
  v_base_quantity numeric(18,4);
  v_total_cost numeric(14,2);
  v_base_unit_cost numeric(14,4);
  v_selling_price numeric(14,2);
  v_before numeric(18,4);
  v_after numeric(18,4);
  v_batch_stock numeric(18,4);
  v_batch_id uuid;
begin
  if auth.uid() is null then raise exception 'Silakan login terlebih dahulu.'; end if;
  if p_purchase_quantity is null or p_purchase_quantity<=0 then raise exception 'Jumlah pembelian harus lebih dari nol.'; end if;
  if p_unit_cost is null or p_unit_cost<0 then raise exception 'Harga beli tidak valid.'; end if;
  select * into v_product from public.products
  where id=p_product_id and owner_id=auth.uid() for update;
  if not found then raise exception 'Produk tidak ditemukan.'; end if;
  select * into v_inventory from public.product_inventory
  where product_id=p_product_id and owner_id=auth.uid() and stock_enabled for update;
  if not found then raise exception 'Pengelolaan stok produk belum aktif.'; end if;

  if lower(btrim(p_purchase_unit))=lower(btrim(v_product.unit)) then
    v_factor:=1; v_allow_fraction:=v_inventory.allow_fraction;
  else
    select * into v_conversion from public.product_unit_conversions
    where product_id=p_product_id and owner_id=auth.uid()
      and lower(btrim(unit_name))=lower(btrim(p_purchase_unit));
    if not found then raise exception 'Satuan pembelian belum terdaftar untuk produk ini.'; end if;
    v_factor:=v_conversion.conversion_factor; v_allow_fraction:=v_conversion.allow_fraction;
  end if;
  if not v_allow_fraction and p_purchase_quantity<>trunc(p_purchase_quantity) then
    raise exception 'Satuan % harus menggunakan jumlah utuh.',p_purchase_unit;
  end if;

  v_base_quantity:=round(p_purchase_quantity*v_factor,4);
  v_total_cost:=round(p_purchase_quantity*p_unit_cost,2);
  v_base_unit_cost:=case when v_base_quantity>0 then round(v_total_cost/v_base_quantity,4) else 0 end;
  v_selling_price:=coalesce(p_selling_unit_price,v_product.selling_price,0);
  if v_selling_price<0 then raise exception 'Harga jual tidak valid.'; end if;
  v_before:=v_inventory.current_quantity;
  select coalesce(sum(remaining_quantity),0) into v_batch_stock from public.inventory_batches
    where product_id=p_product_id and owner_id=auth.uid();
  if abs(v_batch_stock-v_before)>0.0001 then raise exception 'Jumlah stok dan rincian batch tidak cocok. Periksa riwayat stok sebelum mencatat pembelian.'; end if;
  v_after:=round(v_before+v_base_quantity,4);

  if coalesce(p_sync_existing_prices,false) then
    update public.inventory_batches
      set selling_unit_price=v_selling_price
      where product_id=p_product_id and owner_id=auth.uid() and remaining_quantity>0;
  end if;

  insert into public.inventory_batches
    (owner_id,product_id,purchase_date,purchase_quantity,purchase_unit,conversion_factor,
     base_quantity,base_unit,unit_cost,total_cost,base_unit_cost,supplier_name,notes,created_by,
     remaining_quantity,selling_unit_price,cost_known,batch_type)
  values
    (auth.uid(),p_product_id,coalesce(p_purchase_date,current_date),p_purchase_quantity,btrim(p_purchase_unit),v_factor,
     v_base_quantity,v_product.unit,p_unit_cost,v_total_cost,v_base_unit_cost,
     nullif(btrim(p_supplier_name),''),nullif(btrim(p_notes),''),auth.uid(),
     v_base_quantity,v_selling_price,true,'purchase')
  returning id into v_batch_id;

  update public.product_inventory
    set current_quantity=v_after,updated_at=now(),cost_basis_complete=true
    where product_id=p_product_id and owner_id=auth.uid();
  update public.products set selling_price=v_selling_price,updated_at=now()
    where id=p_product_id and owner_id=auth.uid();

  insert into public.inventory_movements
    (owner_id,product_id,batch_id,movement_type,quantity_delta,quantity_before,quantity_after,
     entered_quantity,entered_unit,conversion_factor,note,created_by)
  values
    (auth.uid(),p_product_id,v_batch_id,'purchase',v_base_quantity,v_before,v_after,
     p_purchase_quantity,btrim(p_purchase_unit),v_factor,
     coalesce(nullif(btrim(p_notes),''),'Pembelian barang'),auth.uid());
  return v_batch_id;
end;
$$;

-- 5. Perubahan harga dari menu Edit Produk dapat disamakan ke seluruh batch yang masih ada.
create or replace function public.update_inventory_batch_selling_price(
  p_product_id uuid,
  p_selling_unit_price numeric
)
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_count integer;
  v_current_quantity numeric(18,4);
  v_batch_quantity numeric(18,4);
begin
  if auth.uid() is null then raise exception 'Silakan login terlebih dahulu.'; end if;
  if p_selling_unit_price is null or p_selling_unit_price<0 then raise exception 'Harga jual tidak valid.'; end if;
  perform 1 from public.products where id=p_product_id and owner_id=auth.uid() for update;
  if not found then raise exception 'Produk tidak ditemukan.'; end if;
  select current_quantity into v_current_quantity from public.product_inventory
    where product_id=p_product_id and owner_id=auth.uid() and stock_enabled for update;
  if found then
    select coalesce(sum(remaining_quantity),0) into v_batch_quantity from public.inventory_batches
      where product_id=p_product_id and owner_id=auth.uid();
    if abs(v_batch_quantity-v_current_quantity)>0.0001 then raise exception 'Jumlah stok dan rincian batch tidak cocok. Periksa stok sebelum mengubah harga.'; end if;
  end if;
  update public.inventory_batches
    set selling_unit_price=p_selling_unit_price
    where product_id=p_product_id and owner_id=auth.uid() and remaining_quantity>0;
  get diagnostics v_count=row_count;
  update public.products set selling_price=p_selling_unit_price,updated_at=now()
    where id=p_product_id and owner_id=auth.uid();
  return v_count;
end;
$$;

-- 6. Penyesuaian stok tidak lagi mengubah modal rata-rata. Pengurangan memakai FIFO.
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
  v_batch public.inventory_batches%rowtype;
  v_after numeric(18,4);
  v_remaining numeric(18,4);
  v_take numeric(18,4);
  v_cost numeric(14,2);
  v_cost_known boolean;
  v_batch_stock numeric(18,4);
  v_running_stock numeric(18,4);
  v_batch_id uuid;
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
  select coalesce(sum(remaining_quantity),0) into v_batch_stock from public.inventory_batches
    where product_id=p_product_id and owner_id=auth.uid();
  if abs(v_batch_stock-v_inventory.current_quantity)>0.0001 then raise exception 'Jumlah stok dan rincian batch tidak cocok. Periksa riwayat stok sebelum mengubah stok.'; end if;
  if not v_inventory.allow_fraction and p_quantity<>trunc(p_quantity) then raise exception 'Satuan produk ini harus menggunakan jumlah utuh.'; end if;
  v_running_stock:=v_inventory.current_quantity;
  v_after:=round(v_inventory.current_quantity+case when p_direction='increase' then p_quantity else -p_quantity end,4);
  if v_after<0 then raise exception 'Stok tidak boleh menjadi negatif.'; end if;

  if p_direction='decrease' then
    v_remaining:=p_quantity;
    for v_batch in
      select * from public.inventory_batches
      where product_id=p_product_id and owner_id=auth.uid() and remaining_quantity>0
      order by case when batch_type='opening' then 0 else 1 end, purchase_date asc, created_at asc, id asc for update
    loop
      exit when v_remaining<=0;
      v_take:=least(v_remaining,v_batch.remaining_quantity);
      update public.inventory_batches set remaining_quantity=remaining_quantity-v_take where id=v_batch.id;
      insert into public.inventory_movements
        (owner_id,product_id,batch_id,movement_type,quantity_delta,quantity_before,quantity_after,
         entered_quantity,entered_unit,conversion_factor,note,created_by)
      values
        (auth.uid(),p_product_id,v_batch.id,'adjustment_out',-v_take,v_running_stock,v_running_stock-v_take,
         v_take,v_product.unit,1,btrim(p_note),auth.uid());
      v_running_stock:=round(v_running_stock-v_take,4);
      v_remaining:=v_remaining-v_take;
    end loop;
    if v_remaining>0 then raise exception 'Rincian batch stok tidak sesuai. Muat ulang data stok atau periksa migrasi FIFO.'; end if;
  else
    v_cost_known:=false;
    v_cost:=0;
    insert into public.inventory_batches
      (owner_id,product_id,purchase_date,purchase_quantity,purchase_unit,conversion_factor,
       base_quantity,base_unit,unit_cost,total_cost,base_unit_cost,supplier_name,notes,created_by,
       remaining_quantity,selling_unit_price,cost_known,batch_type)
    values
      (auth.uid(),p_product_id,current_date,p_quantity,v_product.unit,1,p_quantity,v_product.unit,
       v_cost,round(v_cost*p_quantity,2),v_cost,'Penyesuaian stok',btrim(p_note),auth.uid(),
       p_quantity,coalesce(v_product.selling_price,0),v_cost_known,'adjustment')
    returning id into v_batch_id;
  end if;

  update public.product_inventory set current_quantity=v_after,updated_at=now()
    where product_id=p_product_id and owner_id=auth.uid();
  if p_direction='increase' then
    insert into public.inventory_movements
      (owner_id,product_id,batch_id,movement_type,quantity_delta,quantity_before,quantity_after,
       entered_quantity,entered_unit,conversion_factor,note,created_by)
    values
      (auth.uid(),p_product_id,v_batch_id,'adjustment_in',p_quantity,v_inventory.current_quantity,v_after,
       p_quantity,v_product.unit,1,btrim(p_note),auth.uid());
  end if;
end;
$$;

-- 7. Penjualan stok aktif memecah baris sesuai batch FIFO agar harga dan HPP tiap batch tetap tepat.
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
  v_owner uuid:=auth.uid();
  v_sale_id uuid;
  v_invoice text;
  v_item jsonb;
  v_product public.products%rowtype;
  v_inventory public.product_inventory%rowtype;
  v_batch public.inventory_batches%rowtype;
  v_product_id uuid;
  v_quantity numeric(18,4);
  v_remaining numeric(18,4);
  v_take numeric(18,4);
  v_unit_price numeric(14,2);
  v_line_total numeric(14,2);
  v_subtotal numeric(14,2):=0;
  v_paid numeric(14,2);
  v_change numeric(14,2);
  v_balance numeric(14,2);
  v_payment_status text;
  v_stock_after numeric(18,4);
  v_running_stock numeric(18,4);
  v_batch_stock numeric(18,4);
  v_inventory_tracked boolean;
begin
  if v_owner is null then raise exception 'Silakan login terlebih dahulu.'; end if;
  if jsonb_typeof(p_items) is distinct from 'array' or jsonb_array_length(p_items)=0 then raise exception 'Keranjang belanja masih kosong.'; end if;
  if p_cash_received is null or p_cash_received<0 then raise exception 'Jumlah uang diterima tidak valid.'; end if;

  v_invoice:='TMK-'||to_char(now() at time zone 'Asia/Jakarta','YYMMDD')||'-'||upper(substr(replace(gen_random_uuid()::text,'-',''),1,6));
  insert into public.sales(owner_id,invoice_number,customer_name,notes,created_by)
  values(v_owner,v_invoice,nullif(btrim(p_customer_name),''),nullif(btrim(p_notes),''),v_owner)
  returning id into v_sale_id;

  for v_item in select value from jsonb_array_elements(p_items) loop
    begin
      v_product_id:=(v_item->>'product_id')::uuid;
      v_quantity:=(v_item->>'quantity')::numeric;
      v_unit_price:=nullif(v_item->>'unit_price','')::numeric;
    exception when others then raise exception 'Rincian barang tidak valid.'; end;
    if v_quantity is null or v_quantity<=0 then raise exception 'Jumlah barang harus lebih dari nol.'; end if;
    select * into v_product from public.products where id=v_product_id and owner_id=v_owner for update;
    if not found then raise exception 'Salah satu produk tidak ditemukan. Muat ulang daftar produk.'; end if;
    if lower(btrim(coalesce(v_product.unit,'pcs'))) not in ('kg','kilogram','gram','g','liter','litre','l','ml','mililiter','meter','m','cm','ons','kuintal')
       and v_quantity<>trunc(v_quantity) then
      raise exception 'Jumlah % harus menggunakan bilangan utuh.',v_product.unit;
    end if;

    select * into v_inventory from public.product_inventory
      where product_id=v_product_id and owner_id=v_owner and stock_enabled for update;
    v_inventory_tracked:=found;
    if v_inventory_tracked then
      select coalesce(sum(remaining_quantity),0) into v_batch_stock from public.inventory_batches
        where product_id=v_product_id and owner_id=v_owner;
      if abs(v_batch_stock-v_inventory.current_quantity)>0.0001 then raise exception 'Jumlah stok dan rincian batch % tidak cocok. Periksa data stok sebelum transaksi.',v_product.name; end if;
      if v_inventory.current_quantity<v_quantity then
        raise exception 'Stok % tidak cukup. Tersedia % %.',v_product.name,v_inventory.current_quantity,v_product.unit;
      end if;
      v_remaining:=v_quantity;
      v_running_stock:=v_inventory.current_quantity;
      for v_batch in
        select * from public.inventory_batches
        where product_id=v_product_id and owner_id=v_owner and remaining_quantity>0
        order by case when batch_type='opening' then 0 else 1 end, purchase_date asc, created_at asc, id asc for update
      loop
        exit when v_remaining<=0;
        v_take:=least(v_remaining,v_batch.remaining_quantity);
        v_unit_price:=v_batch.selling_unit_price;
        v_line_total:=round(v_take*v_unit_price,2);
        insert into public.sale_items
          (owner_id,sale_id,product_id,product_name,category,quantity,unit,standard_unit_price,
           sold_unit_price,unit_cost_snapshot,line_total,batch_id)
        values
          (v_owner,v_sale_id,v_product_id,v_product.name,v_product.category,v_take,v_product.unit,
           v_product.selling_price,v_unit_price,
           case when v_batch.cost_known then v_batch.base_unit_cost else null end,
           v_line_total,v_batch.id);
        update public.inventory_batches set remaining_quantity=remaining_quantity-v_take where id=v_batch.id;
        insert into public.inventory_movements
          (owner_id,product_id,batch_id,movement_type,quantity_delta,quantity_before,quantity_after,
           entered_quantity,entered_unit,conversion_factor,note,created_by)
        values
          (v_owner,v_product_id,v_batch.id,'sale',-v_take,v_running_stock,v_running_stock-v_take,
           v_take,v_product.unit,1,'Penjualan '||v_invoice,v_owner);
        v_running_stock:=round(v_running_stock-v_take,4);
        v_subtotal:=v_subtotal+v_line_total;
        v_remaining:=v_remaining-v_take;
      end loop;
      if v_remaining>0 then raise exception 'Rincian batch stok % tidak sesuai. Muat ulang stok sebelum transaksi.',v_product.name; end if;
      v_stock_after:=v_running_stock;
      update public.product_inventory set current_quantity=v_stock_after,updated_at=now()
        where product_id=v_product_id and owner_id=v_owner;
    else
      v_unit_price:=coalesce(v_unit_price,v_product.selling_price,0);
      if v_unit_price<0 then raise exception 'Harga jual tidak valid.'; end if;
      v_line_total:=round(v_quantity*v_unit_price,2);
      insert into public.sale_items
        (owner_id,sale_id,product_id,product_name,category,quantity,unit,standard_unit_price,
         sold_unit_price,unit_cost_snapshot,line_total,batch_id)
      values
        (v_owner,v_sale_id,v_product_id,v_product.name,v_product.category,v_quantity,v_product.unit,
         v_product.selling_price,v_unit_price,v_product.cost_price,v_line_total,null);
      v_subtotal:=v_subtotal+v_line_total;
    end if;
  end loop;

  v_paid:=least(p_cash_received,v_subtotal);
  v_change:=greatest(p_cash_received-v_subtotal,0);
  v_balance:=greatest(v_subtotal-v_paid,0);
  if v_balance>0 and nullif(btrim(p_customer_name),'') is null then raise exception 'Nama pelanggan wajib diisi jika transaksi belum lunas.'; end if;
  v_payment_status:=case when v_balance=0 then 'paid' when v_paid>0 then 'partial' else 'unpaid' end;
  update public.sales set subtotal=v_subtotal,total_amount=v_subtotal,paid_amount=v_paid,
    payment_status=v_payment_status,updated_at=now() where id=v_sale_id and owner_id=v_owner;
  if v_paid>0 then
    insert into public.sale_payments(owner_id,sale_id,amount_received,amount_applied,change_amount,payment_method,created_by)
    values(v_owner,v_sale_id,p_cash_received,v_paid,v_change,'cash',v_owner);
  end if;
  return jsonb_build_object('sale_id',v_sale_id,'invoice_number',v_invoice,'total_amount',v_subtotal,
    'paid_amount',v_paid,'balance_due',v_balance,'change_amount',v_change,'payment_status',v_payment_status);
end;
$$;

-- 8. Retur layak jual dikembalikan ke batch asal. Penjualan lama tanpa batch dibuatkan batch retur.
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
  v_owner uuid:=auth.uid();
  v_sale public.sales%rowtype;
  v_sale_item public.sale_items%rowtype;
  v_product public.products%rowtype;
  v_inventory public.product_inventory%rowtype;
  v_batch public.inventory_batches%rowtype;
  v_item jsonb;
  v_return_id uuid;
  v_return_code text;
  v_sale_item_id uuid;
  v_quantity numeric(18,4);
  v_returned_before numeric(18,4);
  v_available numeric(18,4);
  v_line_refund numeric(14,2);
  v_new_return_total numeric(14,2):=0;
  v_return_item_count integer:=0;
  v_returned_before_value numeric(14,2):=0;
  v_net_total_after numeric(14,2);
  v_net_paid_before numeric(14,2);
  v_cash_refund numeric(14,2);
  v_total_qty numeric(18,4);
  v_returned_qty numeric(18,4);
  v_condition text;
  v_stock_before numeric(18,4);
  v_stock_after numeric(18,4);
  v_batch_id uuid;
  v_status text;
  v_payment_status text;
begin
  if v_owner is null then raise exception 'Silakan login terlebih dahulu.'; end if;
  if nullif(btrim(p_reason),'') is null then raise exception 'Alasan retur wajib diisi.'; end if;
  if jsonb_typeof(p_items) is distinct from 'array' or jsonb_array_length(p_items)=0 then raise exception 'Pilih barang yang dikembalikan.'; end if;
  select * into v_sale from public.sales where id=p_sale_id and owner_id=v_owner for update;
  if not found then raise exception 'Transaksi tidak ditemukan.'; end if;
  if v_sale.sale_status in ('returned','cancelled') then raise exception 'Transaksi sudah dikembalikan seluruhnya.'; end if;

  v_return_code:='RET-'||to_char(now() at time zone 'Asia/Jakarta','YYMMDD')||'-'||upper(substr(replace(gen_random_uuid()::text,'-',''),1,6));
  insert into public.sale_returns(owner_id,sale_id,return_code,reason,notes,created_by)
  values(v_owner,p_sale_id,v_return_code,btrim(p_reason),nullif(btrim(p_notes),''),v_owner)
  returning id into v_return_id;

  for v_item in select value from jsonb_array_elements(p_items) loop
    begin
      v_sale_item_id:=(v_item->>'sale_item_id')::uuid;
      v_quantity:=(v_item->>'quantity')::numeric;
      v_condition:=coalesce(v_item->>'condition','resellable');
    exception when others then raise exception 'Rincian retur tidak valid.'; end;
    if v_quantity is null or v_quantity<=0 then raise exception 'Jumlah barang retur harus lebih dari nol.'; end if;
    if v_condition not in ('resellable','damaged') then raise exception 'Kondisi barang retur tidak valid.'; end if;
    select * into v_sale_item from public.sale_items
      where id=v_sale_item_id and sale_id=p_sale_id and owner_id=v_owner for update;
    if not found then raise exception 'Barang transaksi tidak ditemukan.'; end if;
    if lower(btrim(v_sale_item.unit)) not in ('kg','kilogram','gram','g','liter','litre','l','ml','mililiter','meter','m','cm','ons','kuintal')
       and v_quantity<>trunc(v_quantity) then raise exception 'Jumlah % harus bilangan utuh.',v_sale_item.unit; end if;
    select coalesce(sum(ri.quantity),0) into v_returned_before
      from public.sale_return_items ri join public.sale_returns r on r.id=ri.return_id
      where r.sale_id=p_sale_id and ri.sale_item_id=v_sale_item_id and r.owner_id=v_owner;
    v_available:=v_sale_item.quantity-v_returned_before;
    if v_quantity>v_available then raise exception 'Jumlah retur % melebihi sisa barang yang dapat dikembalikan (% %).',v_sale_item.product_name,v_available,v_sale_item.unit; end if;

    v_line_refund:=round(v_quantity*v_sale_item.sold_unit_price,2);
    v_new_return_total:=v_new_return_total+v_line_refund;
    v_return_item_count:=v_return_item_count+1;
    insert into public.sale_return_items
      (owner_id,return_id,sale_item_id,product_id,product_name,quantity,unit,unit_price_snapshot,line_refund_amount,condition,notes)
    values
      (v_owner,v_return_id,v_sale_item.id,v_sale_item.product_id,v_sale_item.product_name,v_quantity,
       v_sale_item.unit,v_sale_item.sold_unit_price,v_line_refund,v_condition,nullif(btrim(v_item->>'notes'),''));

    if v_condition='resellable' and v_sale_item.product_id is not null then
      select * into v_product from public.products
        where id=v_sale_item.product_id and owner_id=v_owner for update;
      if found then
        select * into v_inventory from public.product_inventory
          where product_id=v_sale_item.product_id and owner_id=v_owner and stock_enabled for update;
        if found then
          v_stock_before:=v_inventory.current_quantity;
          v_stock_after:=round(v_stock_before+v_quantity,4);
          v_batch_id:=null;
          if v_sale_item.batch_id is not null then
            select * into v_batch from public.inventory_batches
              where id=v_sale_item.batch_id and product_id=v_sale_item.product_id and owner_id=v_owner for update;
            if found then
              update public.inventory_batches set remaining_quantity=remaining_quantity+v_quantity
                where id=v_batch.id;
              v_batch_id:=v_batch.id;
            end if;
          end if;
          if v_batch_id is null then
            insert into public.inventory_batches
              (owner_id,product_id,purchase_date,purchase_quantity,purchase_unit,conversion_factor,
               base_quantity,base_unit,unit_cost,total_cost,base_unit_cost,supplier_name,notes,created_by,
               remaining_quantity,selling_unit_price,cost_known,batch_type)
            values
              (v_owner,v_sale_item.product_id,current_date,v_quantity,v_sale_item.unit,1,
               v_quantity,v_sale_item.unit,coalesce(v_sale_item.unit_cost_snapshot,0),
               round(v_quantity*coalesce(v_sale_item.unit_cost_snapshot,0),2),
               coalesce(v_sale_item.unit_cost_snapshot,0),'Retur penjualan',
               'Retur dari '||v_sale.invoice_number,v_owner,v_quantity,v_sale_item.sold_unit_price,
               v_sale_item.unit_cost_snapshot is not null,'return')
            returning id into v_batch_id;
          end if;
          update public.product_inventory set current_quantity=v_stock_after,updated_at=now()
            where product_id=v_sale_item.product_id and owner_id=v_owner;
          insert into public.inventory_movements
            (owner_id,product_id,batch_id,movement_type,quantity_delta,quantity_before,quantity_after,
             entered_quantity,entered_unit,conversion_factor,note,created_by)
          values
            (v_owner,v_sale_item.product_id,v_batch_id,'return',v_quantity,v_stock_before,v_stock_after,
             v_quantity,v_sale_item.unit,1,'Retur dari '||v_sale.invoice_number,v_owner);
        end if;
      end if;
    end if;
  end loop;

  if v_return_item_count=0 then raise exception 'Tidak ada barang yang dipilih untuk diretur.'; end if;
  select coalesce(sum(line_refund_amount),0) into v_returned_before_value
    from public.sale_return_items ri join public.sale_returns r on r.id=ri.return_id
    where r.sale_id=p_sale_id and r.id<>v_return_id and r.owner_id=v_owner;
  v_net_total_after:=greatest(v_sale.total_amount-v_returned_before_value-v_new_return_total,0);
  v_net_paid_before:=greatest(v_sale.paid_amount-v_sale.refunded_amount,0);
  v_cash_refund:=greatest(v_net_paid_before-v_net_total_after,0);
  update public.sale_returns set refund_amount=v_cash_refund where id=v_return_id and owner_id=v_owner;

  select coalesce(sum(quantity),0) into v_total_qty from public.sale_items where sale_id=p_sale_id and owner_id=v_owner;
  select coalesce(sum(ri.quantity),0) into v_returned_qty
    from public.sale_return_items ri join public.sale_returns r on r.id=ri.return_id
    where r.sale_id=p_sale_id and r.owner_id=v_owner;
  if v_returned_qty>=v_total_qty then
    v_status:=case when v_sale.paid_amount>0 then 'returned' else 'cancelled' end;
  else v_status:='partially_returned'; end if;
  v_payment_status:=case
    when v_net_total_after=0 then 'paid'
    when v_net_paid_before-v_cash_refund<=0 then 'unpaid'
    when v_net_paid_before-v_cash_refund>=v_net_total_after then 'paid'
    else 'partial' end;
  update public.sales set refunded_amount=refunded_amount+v_cash_refund,
    sale_status=v_status,payment_status=v_payment_status,updated_at=now()
    where id=p_sale_id and owner_id=v_owner;
  return jsonb_build_object('return_id',v_return_id,'return_code',v_return_code,
    'refund_amount',v_cash_refund,'net_total',v_net_total_after,
    'balance_due',greatest(v_net_total_after-(v_net_paid_before-v_cash_refund),0));
end;
$$;

revoke all on function public.record_inventory_purchase(uuid,numeric,text,numeric,date,text,text,numeric,boolean) from public;
revoke all on function public.update_inventory_batch_selling_price(uuid,numeric) from public;
grant execute on function public.record_inventory_purchase(uuid,numeric,text,numeric,date,text,text,numeric,boolean) to authenticated;
grant execute on function public.update_inventory_batch_selling_price(uuid,numeric) to authenticated;
grant execute on function public.set_product_inventory(uuid,numeric,numeric,boolean,numeric) to authenticated;
grant execute on function public.adjust_inventory_stock(uuid,text,numeric,text) to authenticated;
grant execute on function public.complete_sale(jsonb,text,numeric,text) to authenticated;
grant execute on function public.process_sale_return(uuid,jsonb,text,text) to authenticated;

commit;

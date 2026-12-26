alter table public.products add column deleted_at timestamptz;
alter table public.products add constraint tmk_deleted_product_is_archived check (deleted_at is null or archived_at is not null);
create or replace function public.shop_restore_stock() returns trigger language plpgsql set search_path to '' as $$
begin
 update public.products set archived_at=null,deleted_at=null where id=new.product_id and owner_id=new.owner_id and archived_at is not null;
 return new;
end $$;
create function public.tmk_remove_archived_product(p_product_id uuid) returns boolean language plpgsql security invoker set search_path to '' as $$
declare u uuid:=auth.uid(); p public.products%rowtype; qty numeric;
begin
 if u is null then raise exception 'Silakan login terlebih dahulu.'; end if;
 select * into p from public.products where owner_id=u and id=p_product_id for update;
 if not found then raise exception 'Produk tidak ditemukan.'; end if;
 if p.deleted_at is not null then return true; end if;
 if p.archived_at is null then raise exception 'Arsipkan produk terlebih dahulu.'; end if;
 select current_quantity into qty from public.product_inventory where owner_id=u and product_id=p_product_id;
 if qty is distinct from 0::numeric or exists(select 1 from public.inventory_batches where owner_id=u and product_id=p_product_id and remaining_quantity>0) then raise exception 'Stok belum kosong atau rincian batch tidak sesuai.';end if;
 perform public.replace_product_codes(p_product_id,'[]'::jsonb);
 update public.products set deleted_at=now(),barcode=null where id=p_product_id and owner_id=u;
 return found;
end $$;
revoke execute on function public.tmk_remove_archived_product(uuid) from public,anon;
grant execute on function public.tmk_remove_archived_product(uuid) to authenticated;
revoke delete on public.products from authenticated,anon,public;

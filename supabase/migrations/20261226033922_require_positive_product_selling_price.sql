alter table public.products add constraint tmk_product_selling_price_positive check (selling_price > 0);

-- Each product row can represent one stock batch. The original row keeps
-- its product ID so sales recorded before batch tracking remain linked.
alter table public.products
    add column batch_group_id uuid references public.products(product_id),
    add column batch_code text,
    add column received_at timestamptz,
    add constraint products_batch_code_not_blank check (batch_code is null or btrim(batch_code) <> '');

create index products_batch_expiry_idx on public.products
    ((coalesce(batch_group_id, product_id)), expiry_date, received_at, product_id)
    where is_active and stock_quantity > 0;

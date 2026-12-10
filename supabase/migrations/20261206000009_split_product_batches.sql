-- Separate catalog identity from physical stock. Existing product UUIDs remain
-- stable for sale_items and report references. Apply only after a full backup.
begin;

lock table public.products in access exclusive mode;

create table public.product_batches (
  id uuid primary key default gen_random_uuid(),
  product_id uuid not null references public.products(product_id),
  batch_code text check (batch_code is null or btrim(batch_code) <> ''),
  expiry_date date,
  stock_quantity integer not null default 0 check (stock_quantity >= 0),
  received_at timestamptz not null default now(),
  unique (id, product_id)
);
create index product_batches_sale_order on public.product_batches
  (product_id, expiry_date asc nulls last, received_at, id)
  where stock_quantity > 0;
create index product_batches_expiry_alert on public.product_batches (expiry_date, product_id)
  where stock_quantity > 0 and expiry_date is not null;

do $copy$
declare source_rows integer; source_stock bigint; copied_rows integer; copied_stock bigint;
begin
  select count(*), coalesce(sum(stock_quantity),0) into source_rows,source_stock from public.products;
  if exists(select 1 from public.products where batch_group_id is not null
      and batch_group_id <> product_id) then
    raise exception 'Child product batch rows need an explicit catalog mapping';
  end if;
  insert into public.product_batches(id,product_id,batch_code,expiry_date,stock_quantity,received_at)
  select product_id,product_id,batch_code,expiry_date,stock_quantity,coalesce(received_at,now())
  from public.products;
  select count(*),coalesce(sum(stock_quantity),0) into copied_rows,copied_stock from public.product_batches;
  if source_rows <> copied_rows or source_stock <> copied_stock then
    raise exception 'Product batch backfill mismatch: %/% rows, %/% units',
      copied_rows,source_rows,copied_stock,source_stock;
  end if;
  if exists(select 1 from public.products p left join public.product_batches b
      on b.id=p.product_id and b.product_id=p.product_id
      where b.id is null or b.stock_quantity is distinct from p.stock_quantity
        or b.expiry_date is distinct from p.expiry_date
        or b.batch_code is distinct from p.batch_code
        or b.received_at is distinct from coalesce(p.received_at,b.received_at)) then
    raise exception 'A migrated product batch differs from its source';
  end if;
end;
$copy$;

alter table public.products
  add column stock_unit text,
  add column sale_unit text,
  add column size text;
update public.products set stock_unit = case
  when category='supplement' and supplement_form='powder' then 'gram'
  when category='supplement' and supplement_form='drinkable' then 'milliliter'
  when category='supplement' and supplement_form in ('capsule','tablet') then 'piece'
  else 'item' end;
update public.products set sale_unit=stock_unit;
alter table public.products alter column stock_unit set not null,
  alter column sale_unit set not null;

alter table public.sale_items add column batch_id uuid;
alter table public.sale_items add constraint sale_items_batch_product_fkey
  foreign key (batch_id,product_id) references public.product_batches(id,product_id);
alter table public.sale_items add constraint sale_items_batch_requires_product
  check (batch_id is null or product_id is not null);
create index sale_items_batch_idx on public.sale_items(batch_id) where batch_id is not null;

alter table public.product_batches enable row level security;
revoke all on public.product_batches from public,anon,authenticated;
grant select on public.product_batches to authenticated;
create policy product_batches_read_verified_admin on public.product_batches
  for select to authenticated using ((select public.admin_dashboard_verified()));
create policy product_batches_read_active_staff on public.product_batches
  for select to authenticated using (exists (
    select 1 from public.products p join public.authorized_accounts a
      on a.auth_user_id=auth.uid() and a.role='staff' and a.is_active
    where p.product_id=product_batches.product_id and p.is_active
      and public.current_account_session_is_active()
  ));
create policy product_batches_read_active_member on public.product_batches
  for select to authenticated using (exists (
    select 1 from public.products p join public.members m
      on m.auth_user_id=auth.uid() and m.application_status='approved'
    where p.product_id=product_batches.product_id and p.is_active
  ));

create or replace function public.create_product_batch(
  p_product_id uuid,p_stock_quantity integer,p_expiry_date date)
returns jsonb language plpgsql security definer set search_path='' as $$
declare source public.products%rowtype; batch public.product_batches%rowtype;
  business_day date := (now() at time zone 'Asia/Manila')::date;
begin
  if not public.admin_dashboard_verified() then
    raise exception 'Verified administrator access required';
  end if;
  if p_stock_quantity is null or p_stock_quantity<=0 then
    raise exception 'Enter a positive whole stock quantity';
  end if;
  select * into source from public.products where product_id=p_product_id and is_active for update;
  if not found then raise exception 'Active product not found'; end if;
  if p_expiry_date<business_day or (source.category='supplement' and p_expiry_date is null) then
    raise exception 'Enter an expiry date of today or later';
  end if;
  insert into public.product_batches(product_id,batch_code,expiry_date,stock_quantity)
  values(p_product_id,'B-'||upper(left(gen_random_uuid()::text,8)),p_expiry_date,p_stock_quantity)
  returning * into batch;
  insert into public.activity_logs(actor_auth_user_id,action,entity_type,entity_id,details)
  values(auth.uid(),'product_batch_received','product',p_product_id,
    jsonb_build_object('batch_id',batch.id,'stock_quantity',p_stock_quantity,'expiry_date',p_expiry_date));
  return to_jsonb(batch);
end;
$$;

create or replace function public.record_walk_in_sale(
  p_receipt_number text,p_customer_name text,p_product_id uuid,p_quantity numeric,p_quantity_unit text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare operator_id uuid; operator_role text; item public.products%rowtype;
  batch public.product_batches%rowtype; factor numeric; base_quantity integer;
  remaining integer; taken integer; checkout numeric; charge numeric; discount numeric;
  sale_id uuid; first_line_id uuid; line_id uuid; available integer;
  business_day date := (now() at time zone 'Asia/Manila')::date;
begin
  select id,role into operator_id,operator_role from public.authorized_accounts
  where auth_user_id=auth.uid() and is_active and role in ('admin','staff');
  if operator_id is null or not public.current_account_session_is_active()
      or (operator_role='admin' and not public.admin_dashboard_verified()) then
    raise exception 'Verified operator session required';
  end if;
  if length(btrim(coalesce(p_receipt_number,''))) not between 3 and 100
      or length(btrim(coalesce(p_customer_name,''))) not between 2 and 180
      or p_quantity is null or p_quantity<=0 or p_quantity>100000 then
    raise exception 'Invalid sale details';
  end if;
  factor := case p_quantity_unit when 'kilogram' then 1000 when 'ounce' then 28.349523125
    when 'pound' then 453.59237 when 'liter' then 1000 when 'fluid_ounce' then 29.5735295625
    when 'gram' then 1 when 'milliliter' then 1 when 'item' then 1
    when 'piece' then 1 when 'box' then 1 else null end;
  if factor is null or p_quantity*factor <> trunc(p_quantity*factor) then
    raise exception 'Select an amount with a whole number of base units';
  end if;
  base_quantity := (p_quantity*factor)::integer;
  select * into item from public.products where product_id=p_product_id and is_active for update;
  if not found then raise exception 'Product unavailable'; end if;
  checkout := case when item.promo_price is not null
      and now()>=item.promo_starts_at and now()<item.promo_ends_at
    then item.promo_price else item.selling_price end;
  remaining := base_quantity;
  insert into public.sales(recorded_by,legacy_details) values(operator_id,
    jsonb_build_object('legacy_transaction_reference',p_receipt_number,
      'legacy_customer_name',btrim(p_customer_name),
      'legacy_customer_type','walk_in',
      'legacy_total',round(checkout*base_quantity,2))) returning id into sale_id;
  for batch in select * from public.product_batches
    where product_id=item.product_id and stock_quantity>0
      and (expiry_date is null or expiry_date>=business_day)
    order by expiry_date asc nulls last,received_at,id for update
  loop
    exit when remaining=0;
    taken := least(remaining,batch.stock_quantity);
    update public.product_batches set stock_quantity=stock_quantity-taken where id=batch.id;
    charge := round(checkout*taken,2);
    discount := round((item.selling_price-checkout)*taken,2);
    insert into public.sale_items(sale_id,product_id,batch_id,quantity,unit_price,
      discount_amount,legacy_details)
    values(sale_id,item.product_id,batch.id,taken,item.selling_price,discount,
      jsonb_build_object('legacy_unit',p_quantity_unit,'legacy_line_total',charge,
        'legacy_category',item.category,'legacy_item_name',item.name,
        'batch_code',batch.batch_code)) returning id into line_id;
    first_line_id := coalesce(first_line_id,line_id);
    remaining := remaining-taken;
  end loop;
  if remaining>0 then raise exception 'Product unavailable, expired, or out of stock'; end if;
  select coalesce(sum(stock_quantity),0)::integer into available from public.product_batches
  where product_id=item.product_id and (expiry_date is null or expiry_date>=business_day);
  insert into public.activity_logs(actor_auth_user_id,action,entity_type,entity_id,details)
  values(auth.uid(),'walk_in_sale_created','sale',sale_id,
    jsonb_build_object('product_id',item.product_id,'quantity',base_quantity));
  return jsonb_build_object('id',sale_id,'sale_item_id',first_line_id,
    'receipt_number',p_receipt_number,'customer_name',btrim(p_customer_name),
    'product_id',item.product_id,'item_name',item.name,'category',item.category,
    'quantity',p_quantity,'unit',p_quantity_unit,'unit_price',checkout*factor,
    'discount_percent',case when item.selling_price>0 then
      round(100*(item.selling_price-checkout)/item.selling_price,2) else 0 end,
    'line_total',round(checkout*base_quantity,2),
    'total',round(checkout*base_quantity,2),'stock',available);
end;
$$;

drop index public.products_batch_expiry_idx;
alter table public.products drop constraint products_batch_group_id_fkey;
alter table public.products drop constraint products_batch_code_not_blank;
alter table public.products drop constraint products_stock_quantity_check;
alter table public.products drop column batch_group_id,
  drop column batch_code,drop column expiry_date,
  drop column stock_quantity,drop column received_at;

notify pgrst,'reload schema';
commit;

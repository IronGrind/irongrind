-- Product metadata and the opening batch are created atomically. Physical
-- stock changes go through create_product_batch or a sale, never catalog UPDATE.
create or replace function public.admin_create_product(p_product jsonb)
returns uuid language plpgsql security definer set search_path='' as $$
declare product_id uuid; category_value text; stock_value integer;
  expiry_value date; price_value numeric; promo_value numeric;
begin
  if not public.admin_dashboard_verified() then raise exception 'Verified administrator required'; end if;
  if p_product is null or jsonb_typeof(p_product)<>'object' then raise exception 'Invalid product'; end if;
  category_value := p_product->>'category';
  stock_value := (p_product->>'opening_stock')::integer;
  expiry_value := nullif(p_product->>'opening_expiry','')::date;
  price_value := (p_product->>'selling_price')::numeric;
  promo_value := nullif(p_product->>'promo_price','')::numeric;
  if nullif(btrim(p_product->>'name'),'') is null or category_value not in ('supplement','merchandise')
      or price_value is null or price_value<=0 or stock_value is null or stock_value<0
      or (category_value='supplement' and stock_value>0 and expiry_value is null)
      or (expiry_value is not null and expiry_value<(now() at time zone 'Asia/Manila')::date)
      or (promo_value is not null and (promo_value<0 or promo_value>=price_value)) then
    raise exception 'Invalid product, stock, expiry, or promotion';
  end if;
  insert into public.products(name,category,selling_price,is_active,promo_price,
    promo_starts_at,promo_ends_at,supplement_form,merch_type,supplement_type,
    image_path,stock_unit,sale_unit,size)
  values(btrim(p_product->>'name'),category_value,price_value,true,promo_value,
    nullif(p_product->>'promo_starts_at','')::timestamptz,
    nullif(p_product->>'promo_ends_at','')::timestamptz,
    nullif(p_product->>'supplement_form',''),nullif(p_product->>'merch_type',''),
    nullif(p_product->>'supplement_type',''),nullif(p_product->>'image_path',''),
    coalesce(nullif(p_product->>'stock_unit',''),'item'),
    coalesce(nullif(p_product->>'sale_unit',''),'item'),
    nullif(p_product->>'size','')) returning products.product_id into product_id;
  if stock_value>0 then
    insert into public.product_batches(product_id,batch_code,expiry_date,stock_quantity)
    values(product_id,'B-'||upper(left(gen_random_uuid()::text,8)),expiry_value,stock_value);
  end if;
  insert into public.activity_logs(actor_auth_user_id,action,entity_type,entity_id,details)
  values(auth.uid(),'product_created','product',product_id,
    jsonb_build_object('opening_stock',stock_value,'opening_expiry',expiry_value));
  return product_id;
end;
$$;

create or replace function public.admin_update_product(p_product_id uuid,p_product jsonb)
returns void language plpgsql security definer set search_path='' as $$
declare item public.products%rowtype;
begin
  if not public.admin_dashboard_verified() then raise exception 'Verified administrator required'; end if;
  if p_product is null or jsonb_typeof(p_product)<>'object' then raise exception 'Invalid product'; end if;
  select * into item from public.products where product_id=p_product_id for update;
  if not found then raise exception 'Product not found'; end if;
  if p_product ? 'archive' then
    if p_product->>'archive'<>'true' then raise exception 'Invalid archive action'; end if;
    update public.products set is_active=false where product_id=p_product_id;
    insert into public.activity_logs(actor_auth_user_id,action,entity_type,entity_id)
    values(auth.uid(),'product_archived','product',p_product_id);
    return;
  end if;
  if nullif(btrim(p_product->>'name'),'') is null
      or (p_product->>'selling_price')::numeric <= 0 then raise exception 'Invalid product details'; end if;
  update public.products set
    name=btrim(p_product->>'name'),
    selling_price=(p_product->>'selling_price')::numeric,
    promo_price=nullif(p_product->>'promo_price','')::numeric,
    promo_starts_at=nullif(p_product->>'promo_starts_at','')::timestamptz,
    promo_ends_at=nullif(p_product->>'promo_ends_at','')::timestamptz,
    supplement_form=nullif(p_product->>'supplement_form',''),
    merch_type=nullif(p_product->>'merch_type',''),
    supplement_type=nullif(p_product->>'supplement_type',''),
    image_path=nullif(p_product->>'image_path',''),
    stock_unit=coalesce(nullif(p_product->>'stock_unit',''),item.stock_unit),
    sale_unit=coalesce(nullif(p_product->>'sale_unit',''),item.sale_unit),
    size=nullif(p_product->>'size','')
  where product_id=p_product_id;
  insert into public.activity_logs(actor_auth_user_id,action,entity_type,entity_id)
  values(auth.uid(),'product_updated','product',p_product_id);
end;
$$;

revoke all on function public.admin_create_product(jsonb),
  public.admin_update_product(uuid,jsonb) from public,anon,authenticated;
grant execute on function public.admin_create_product(jsonb),
  public.admin_update_product(uuid,jsonb) to authenticated;
notify pgrst,'reload schema';

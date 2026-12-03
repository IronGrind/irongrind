create function public.create_product_batch(
    p_product_id uuid, p_stock_quantity integer, p_expiry_date date
)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
    source public.products%rowtype;
    batch public.products%rowtype;
    batch_id uuid := gen_random_uuid();
    business_day date := (now() at time zone 'Asia/Manila')::date;
begin
    if (auth.jwt() ->> 'aal') is distinct from 'aal2'
       or not public.admin_mfa_required() then
        raise exception 'Verified administrator access required';
    end if;
    if p_stock_quantity is null or p_stock_quantity <= 0 then raise exception 'Enter a positive whole stock quantity'; end if;
    select * into source from public.products where product_id = p_product_id and is_active;
    if not found then raise exception 'Active product not found'; end if;
    if p_expiry_date < business_day
       or (p_expiry_date is null and (source.category = 'supplement' or source.expiry_date is not null)) then
        raise exception 'Enter an expiry date of today or later';
    end if;
    insert into public.products(product_id, name, selling_price, stock_quantity, expiry_date,
        promo_price, promo_starts_at, promo_ends_at, category, supplement_form, merch_type,
        supplement_type, image_path, batch_group_id, batch_code, received_at)
    values (batch_id, source.name, source.selling_price, p_stock_quantity, p_expiry_date,
        source.promo_price, source.promo_starts_at, source.promo_ends_at, source.category, source.supplement_form,
        source.merch_type, source.supplement_type, source.image_path,
        coalesce(source.batch_group_id, source.product_id), 'B-' || upper(left(batch_id::text, 8)), now())
    returning * into batch;
    insert into public.activity_logs(actor_auth_user_id, action, entity_type, entity_id, details)
    values (auth.uid(), 'product_batch_received', 'product', batch_id,
        jsonb_build_object('batch_group_id', batch.batch_group_id, 'stock_quantity', p_stock_quantity, 'expiry_date', p_expiry_date));
    return to_jsonb(batch);
end;
$$;
revoke all on function public.create_product_batch(uuid, integer, date) from public, anon;
grant execute on function public.create_product_batch(uuid, integer, date) to authenticated;
notify pgrst, 'reload schema';

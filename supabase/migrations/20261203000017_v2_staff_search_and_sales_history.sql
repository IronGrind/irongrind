create function public.v2_staff_search(p_query text, p_active_only boolean)
returns setof jsonb language plpgsql stable security definer set search_path = '' as $$
declare
    search_term text := lower(btrim(p_query));
    business_day date := (now() at time zone 'Asia/Manila')::date;
begin
    if not exists (select from public.authorized_accounts
                   where auth_user_id = auth.uid() and role = 'staff' and is_active)
       or not public.current_account_session_is_active() then
        raise exception 'Active staff session required';
    end if;
    if search_term is null or length(search_term) not between 2 and 80 then
        raise exception 'Enter 2 to 80 characters to search';
    end if;
    return query
    select jsonb_build_object('id',m.id,'full_name',m.full_name,'email',m.email,'mobile',m.mobile,
        'plan',p.name,'plan_price',p.price,'start_date',m.start_date,'expiry_date',m.expiry_date,
        'status',case when m.membership_status = 'inactive' or m.expiry_date + 5 <= business_day then 'inactive'
            when m.expiry_date < business_day then 'expired' else m.membership_status end)
    from public.members m left join public.membership_plans p on p.id=m.plan_id
    where m.application_status = 'approved'
      and (position(search_term in lower(m.full_name)) > 0 or position(search_term in lower(coalesce(m.email,''))) > 0)
      and (not p_active_only or (m.membership_status='active' and m.expiry_date >= business_day))
    order by m.full_name, m.id limit 25;
end;
$$;

create function public.staff_search_members(p_query text)
returns setof jsonb language sql stable security definer set search_path='' as $$
    select * from public.v2_staff_search(p_query,false);
$$;
create function public.staff_search_active_members(p_query text)
returns setof jsonb language sql stable security definer set search_path='' as $$
    select * from public.v2_staff_search(p_query,true);
$$;

create function public.staff_list_own_product_sales()
returns setof jsonb language plpgsql stable security definer set search_path='' as $$
declare staff_id uuid;
begin
    select id into staff_id from public.authorized_accounts
    where auth_user_id=auth.uid() and role='staff' and is_active;
    if staff_id is null or not public.current_account_session_is_active() then raise exception 'Active staff session required'; end if;
    return query
    select jsonb_build_object(
        'id',s.id,'sold_at',s.sold_at,'customer_name',
            coalesce(s.legacy_details->>'legacy_customer_name',m.full_name,'Walk-in'),
        'total',lines.total,'items',lines.items
    )
    from public.sales s
    left join public.members m on m.id=s.member_id
    cross join lateral (
        select sum(coalesce((i.legacy_details->>'legacy_line_total')::numeric,
                i.quantity*i.unit_price-i.discount_amount)) as total,
            jsonb_agg(jsonb_build_object('item_name',coalesce(i.legacy_details->>'legacy_item_name',p.name),
                'quantity',i.quantity,'unit',coalesce(i.legacy_details->>'legacy_unit',
                    case when p.category='supplement' and p.supplement_form='drinkable' then 'ml'
                         when p.category='supplement' and p.supplement_form='powder' then 'g' else 'item' end))
                order by i.id) as items
        from public.sale_items i join public.products p on p.product_id=i.product_id
        where i.sale_id=s.id
    ) lines
    where s.recorded_by=staff_id and lines.items is not null
    order by s.sold_at desc,s.id limit 100;
end;
$$;

revoke all on function public.v2_staff_search(text,boolean) from public, anon, authenticated;
revoke all on function public.staff_search_members(text),public.staff_search_active_members(text),
    public.staff_list_own_product_sales() from public, anon;
grant execute on function public.staff_search_members(text),public.staff_search_active_members(text),
    public.staff_list_own_product_sales() to authenticated;
notify pgrst, 'reload schema';

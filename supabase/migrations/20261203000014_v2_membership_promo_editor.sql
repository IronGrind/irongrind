create function public.set_membership_plan_promo(
    p_plan_id uuid, p_promo_price numeric, p_starts_at timestamptz, p_ends_at timestamptz
)
returns void language plpgsql security definer set search_path = '' as $$
begin
    if (auth.jwt() ->> 'aal') is distinct from 'aal2' or not public.admin_mfa_required()
       or not public.current_account_session_is_active() then
        raise exception 'Verified active administrator access required';
    end if;
    update public.membership_plans set promo_price = p_promo_price,
        promo_starts_at = p_starts_at, promo_ends_at = p_ends_at
    where id = p_plan_id and is_active
      and ((p_promo_price is null and p_starts_at is null and p_ends_at is null)
        or (p_promo_price is not null and p_promo_price >= 0 and p_promo_price < price
            and p_promo_price = round(p_promo_price, 2)
            and p_starts_at is not null and p_ends_at is not null and p_ends_at > p_starts_at));
    if not found then raise exception 'Choose an active plan, a lower promo price, and a valid date range'; end if;
    insert into public.activity_logs(actor_auth_user_id, action, entity_type, entity_id, details)
    values (auth.uid(), case when p_promo_price is null then 'plan_promo_removed' else 'plan_promo_saved' end,
        'membership_plan', p_plan_id, jsonb_build_object('promo_price', p_promo_price, 'starts_at', p_starts_at, 'ends_at', p_ends_at));
end;
$$;
revoke all on function public.set_membership_plan_promo(uuid,numeric,timestamptz,timestamptz) from public, anon;
grant execute on function public.set_membership_plan_promo(uuid,numeric,timestamptz,timestamptz) to authenticated;
notify pgrst, 'reload schema';

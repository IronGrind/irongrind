create function public.review_membership_request(p_application_id uuid, p_decision text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
    reviewer uuid;
    applicant public.members%rowtype;
    plan public.membership_plans%rowtype;
    start_day date := (now() at time zone 'Asia/Manila')::date;
    end_day date;
    charge numeric(12,2);
    base_price numeric(12,2);
    transaction_id uuid;
begin
    select id into reviewer from public.authorized_accounts
    where auth_user_id = auth.uid() and role = 'admin' and is_active;
    if reviewer is null or (auth.jwt() ->> 'aal') is distinct from 'aal2'
       or not public.current_account_session_is_active() then raise exception 'Verified active administrator required'; end if;
    if p_decision is null or p_decision not in ('approved', 'rejected') then raise exception 'Invalid review decision'; end if;
    select * into applicant from public.members where id = p_application_id for update;
    if not found or applicant.application_status <> 'pending' then raise exception 'Pending registration not found'; end if;
    if p_decision = 'rejected' then
        update public.members set application_status = 'rejected', reviewed_at = now(), reviewed_by = reviewer
        where id = applicant.id;
        insert into public.membership_history(member_id, event_type, plan_id, recorded_by)
        values (applicant.id, 'rejection', applicant.plan_id, reviewer);
    else
        select * into plan from public.membership_plans where id = applicant.plan_id and is_active;
        if not found then raise exception 'This registration needs an active membership plan'; end if;
        charge := case when jsonb_typeof(applicant.profile_details -> 'requested_price') = 'number'
            then (applicant.profile_details ->> 'requested_price')::numeric else plan.price end;
        if charge < 0 then raise exception 'Invalid requested membership price'; end if;
        base_price := greatest(plan.price, charge);
        end_day := start_day + plan.duration_days;
        update public.members set application_status = 'approved', membership_status = 'active',
            reviewed_at = now(), reviewed_by = reviewer, start_date = start_day, expiry_date = end_day
        where id = applicant.id;
        insert into public.membership_history(member_id, event_type, plan_id, start_date, expiry_date, amount, recorded_by)
        values (applicant.id, 'approval', plan.id, start_day, end_day, charge, reviewer);
        insert into public.sales(member_id, recorded_by) values (applicant.id, reviewer) returning id into transaction_id;
        insert into public.sale_items(sale_id, plan_id, quantity, unit_price, discount_amount)
        values (transaction_id, plan.id, 1, base_price, base_price - charge);
    end if;
    insert into public.activity_logs(actor_auth_user_id, action, entity_type, entity_id, details)
    values (auth.uid(), 'registration_' || p_decision, 'member', applicant.id,
        jsonb_build_object('sale_id', transaction_id, 'amount', charge));
    return jsonb_build_object('status', p_decision, 'member_id', applicant.id, 'sale_id', transaction_id);
end;
$$;
revoke all on function public.review_membership_request(uuid,text) from public, anon;
grant execute on function public.review_membership_request(uuid,text) to authenticated;
notify pgrst, 'reload schema';

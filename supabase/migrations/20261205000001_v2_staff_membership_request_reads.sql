create or replace function public.staff_pending_membership_requests()
returns table (
    id uuid,
    full_name text,
    email text,
    mobile text,
    date_of_birth date,
    age text,
    sex text,
    height text,
    height_unit text,
    weight_kg text,
    emergency_contact jsonb,
    fitness_goals text,
    health_conditions text,
    other_medical_conditions text,
    signature_path text,
    application_type text,
    plan text,
    plan_price numeric,
    submitted_at timestamptz,
    start_date date,
    end_date date
)
language plpgsql stable security definer set search_path = '' as $$
declare
    account_role text;
begin
    select a.role into account_role
    from public.authorized_accounts a
    where a.auth_user_id = auth.uid() and a.is_active and a.role in ('admin', 'staff');

    if account_role is null or not public.current_account_session_is_active()
       or (account_role = 'admin' and (auth.jwt() ->> 'aal') is distinct from 'aal2') then
        raise exception 'Verified active operator access required';
    end if;

    return query
    select m.id, m.full_name, m.email, m.mobile, m.date_of_birth,
        nullif(m.profile_details ->> 'age', ''), m.sex,
        nullif(m.profile_details ->> 'height', ''), nullif(m.profile_details ->> 'height_unit', ''),
        nullif(m.profile_details ->> 'weight_kg', ''), m.emergency_contact,
        nullif(m.profile_details ->> 'fitness_goals', ''),
        nullif(m.profile_details ->> 'health_conditions', ''),
        nullif(m.profile_details ->> 'other_medical_conditions', ''),
        nullif(m.profile_details ->> 'signature_path', ''), 'registration'::text,
        p.name, coalesce(nullif(m.profile_details ->> 'requested_price', '')::numeric, p.price),
        m.applied_at,
        nullif(m.profile_details ->> 'requested_start_date', '')::date,
        nullif(m.profile_details ->> 'requested_expiry_date', '')::date
    from public.members m
    left join public.membership_plans p on p.id = m.plan_id
    where m.application_status = 'pending'
    order by m.applied_at desc, m.id;
end;
$$;

revoke all on function public.staff_pending_membership_requests() from public, anon;
grant execute on function public.staff_pending_membership_requests() to authenticated;

create or replace function public.review_membership_request(p_application_id uuid, p_decision text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
    reviewer uuid;
    reviewer_role text;
    applicant public.members%rowtype;
    plan public.membership_plans%rowtype;
    start_day date := (now() at time zone 'Asia/Manila')::date;
    end_day date;
    charge numeric(12,2);
    base_price numeric(12,2);
    transaction_id uuid;
begin
    select id, role into reviewer, reviewer_role from public.authorized_accounts
    where auth_user_id = auth.uid() and role in ('admin', 'staff') and is_active;
    if reviewer is null or (reviewer_role = 'admin' and (auth.jwt() ->> 'aal') is distinct from 'aal2')
       or not public.current_account_session_is_active() then
        raise exception 'Verified active operator required';
    end if;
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
        jsonb_build_object('sale_id', transaction_id, 'amount', charge, 'reviewed_by_role', reviewer_role));
    return jsonb_build_object('status', p_decision, 'member_id', applicant.id, 'sale_id', transaction_id);
end;
$$;

revoke all on function public.review_membership_request(uuid, text) from public, anon;
grant execute on function public.review_membership_request(uuid, text) to authenticated;

notify pgrst, 'reload schema';

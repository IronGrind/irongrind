create function public.record_counter_renewal(
    p_member_id uuid, p_plan_id uuid, p_expected_price numeric, p_mobile text, p_request_id uuid
)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
    operator_id uuid;
    member_row public.members%rowtype;
    plan public.membership_plans%rowtype;
    starts date := (now() at time zone 'Asia/Manila')::date;
    ends date;
    charge numeric(12,2);
    sale_id uuid;
    result jsonb;
begin
    select id into operator_id from public.authorized_accounts
    where auth_user_id = auth.uid() and role = 'admin' and is_active;
    if operator_id is null or (auth.jwt() ->> 'aal') is distinct from 'aal2'
       or not public.current_account_session_is_active() then raise exception 'Verified active administrator required'; end if;
    if p_request_id is null or p_mobile is null or p_mobile !~ '^09[0-9]{9}$' then
        raise exception 'Valid renewal request and contact number required';
    end if;
    perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtext(p_request_id::text));
    select details -> 'result' into result from public.activity_logs
    where entity_type = 'counter_renewal_request' and entity_id = p_request_id
      and actor_auth_user_id = auth.uid() and details ->> 'member_id' = p_member_id::text;
    if found then return result; end if;
    select * into member_row from public.members where id = p_member_id and application_status = 'approved' for update;
    if not found then raise exception 'Approved member not found'; end if;
    select * into plan from public.membership_plans where id = p_plan_id and is_active;
    if not found then raise exception 'Active plan not found'; end if;
    charge := case when plan.promo_price is not null and now() >= plan.promo_starts_at and now() < plan.promo_ends_at
        then plan.promo_price else plan.price end;
    if charge is distinct from p_expected_price then raise exception 'The plan price changed. Reopen renewal to see the current price.'; end if;
    ends := greatest(starts, member_row.expiry_date) + plan.duration_days;
    if member_row.expiry_date < starts and not exists (
        select from public.membership_history where member_id = member_row.id and event_type = 'expired'
        and expiry_date = member_row.expiry_date
    ) then
        insert into public.membership_history(member_id,event_type,plan_id,start_date,expiry_date,recorded_by)
        values (member_row.id,'expired',member_row.plan_id,member_row.start_date,member_row.expiry_date,operator_id);
    end if;
    update public.members set plan_id = plan.id, start_date = starts, expiry_date = ends,
        membership_status = 'active', mobile = p_mobile where id = member_row.id;
    insert into public.membership_history(member_id,event_type,plan_id,start_date,expiry_date,amount,recorded_by,details)
    values (member_row.id,'renewal',plan.id,starts,ends,charge,operator_id,
        jsonb_build_object('previous_plan_id',member_row.plan_id,'previous_expiry_date',member_row.expiry_date));
    insert into public.sales(member_id,recorded_by,legacy_details)
    values (member_row.id,operator_id,jsonb_build_object('legacy_source','counter-renewal')) returning id into sale_id;
    insert into public.sale_items(sale_id,plan_id,quantity,unit_price,discount_amount)
    values (sale_id,plan.id,1,plan.price,plan.price-charge);
    result := jsonb_build_object('expiry_date',ends,'sale_id',sale_id,'total',charge);
    insert into public.activity_logs(actor_auth_user_id,action,entity_type,entity_id,details)
    values (auth.uid(),'membership_renewed','counter_renewal_request',p_request_id,
        jsonb_build_object('member_id',member_row.id,'result',result));
    return result;
end;
$$;
revoke all on function public.record_counter_renewal(uuid,uuid,numeric,text,uuid) from public, anon;
grant execute on function public.record_counter_renewal(uuid,uuid,numeric,text,uuid) to authenticated;
notify pgrst, 'reload schema';

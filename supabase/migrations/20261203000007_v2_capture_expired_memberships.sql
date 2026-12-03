create function public.admin_capture_expired_memberships()
returns integer language plpgsql security definer set search_path = '' as $$
declare
    operator_id uuid;
    captured integer;
begin
    select id into operator_id from public.authorized_accounts
    where auth_user_id = auth.uid() and role = 'admin' and is_active;
    if operator_id is null or (auth.jwt() ->> 'aal') is distinct from 'aal2' then
        raise exception 'Verified administrator access required';
    end if;
    perform pg_catalog.pg_advisory_xact_lock(12031607);
    insert into public.membership_history(member_id, event_type, plan_id, start_date, expiry_date, recorded_by)
    select m.id, 'expired', m.plan_id, m.start_date, m.expiry_date, operator_id
    from public.members m
    where m.application_status = 'approved' and m.expiry_date < (now() at time zone 'Asia/Manila')::date
      and not exists (
          select from public.membership_history h where h.member_id = m.id
          and h.event_type = 'expired' and h.expiry_date = m.expiry_date
      );
    get diagnostics captured = row_count;
    return captured;
end;
$$;
revoke all on function public.admin_capture_expired_memberships() from public, anon;
grant execute on function public.admin_capture_expired_memberships() to authenticated;
notify pgrst, 'reload schema';

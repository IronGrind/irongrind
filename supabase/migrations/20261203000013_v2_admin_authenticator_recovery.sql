alter function public.current_account_session_is_active() rename to v2_account_session_status;
revoke all on function public.v2_account_session_status() from public, anon, authenticated;

create function public.current_account_session_is_active()
returns boolean language plpgsql security definer set search_path = '' as $$
begin
    if not public.v2_account_session_status() then return false; end if;
    if public.admin_mfa_required() and auth.jwt() ->> 'aal' = 'aal2' then
        update public.activity_logs set occurred_at = now()
        where entity_type = 'website_session_state' and entity_id = auth.uid()
          and details ->> 'session_id' = auth.jwt() ->> 'session_id'
          and occurred_at < now() - interval '20 seconds';
    end if;
    return true;
end;
$$;

create function public.request_admin_authenticator_recovery()
returns void language plpgsql security definer set search_path = '' as $$
declare
    old_session public.activity_logs%rowtype;
    requester text := auth.jwt() ->> 'session_id';
begin
    if not public.admin_mfa_required()
       or not exists (select from auth.sessions where user_id = auth.uid() and id::text = requester
                      and (not_after is null or not_after > now())) then
        raise exception 'Active administrator account required';
    end if;
    perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(auth.uid()::text, 817));
    select * into old_session from public.activity_logs
    where entity_type = 'website_session_state' and entity_id = auth.uid() for update;
    if not found or old_session.details ->> 'session_id' = requester then return; end if;
    if old_session.occurred_at > now() - interval '2 minutes'
       and exists (select from auth.sessions where user_id = auth.uid()
                  and id::text = old_session.details ->> 'session_id' and (not_after is null or not_after > now())) then
        raise exception 'ADMIN_BROWSER_STILL_ACTIVE';
    end if;
    update public.activity_logs set action = 'recovery_requested'
    where entity_type = 'admin_login_approval' and actor_auth_user_id = auth.uid()
      and details ->> 'requester' = requester and details ->> 'approver' = old_session.details ->> 'session_id'
      and action = 'pending' and occurred_at > now() - interval '5 minutes';
    if not found and exists (select from auth.sessions where user_id = auth.uid()
        and id::text = old_session.details ->> 'session_id' and (not_after is null or not_after > now())) then
        raise exception 'Start a new sign-in request';
    end if;
end;
$$;

create or replace function public.activate_account_session()
returns void language plpgsql security definer set search_path = '' as $$
declare
    approval jsonb;
    prior public.activity_logs%rowtype;
begin
    if public.admin_mfa_required() then
        approval := public.request_admin_login_approval('dashboard', 'Browser');
        if approval ->> 'status' = 'recovery_requested' then
            select * into prior from public.activity_logs
            where entity_type = 'website_session_state' and entity_id = auth.uid() for update;
            if prior.occurred_at > now() - interval '2 minutes' then raise exception 'ADMIN_BROWSER_STILL_ACTIVE'; end if;
        elsif approval ->> 'status' not in ('approved', 'mfa_required') then
            raise exception 'ADMIN_APPROVAL_REQUIRED';
        end if;
    end if;
    perform public.v2_activate_account_session_unchecked();
end;
$$;

revoke all on function public.current_account_session_is_active(), public.request_admin_authenticator_recovery() from public, anon;
grant execute on function public.current_account_session_is_active(), public.request_admin_authenticator_recovery() to authenticated;
notify pgrst, 'reload schema';

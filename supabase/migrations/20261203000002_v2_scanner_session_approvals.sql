-- Restore scanner handoff on V2 without adding a table. Activity logs retain
-- request/decision events and one current scanner heartbeat per operator.

create unique index if not exists activity_logs_scanner_session_state_key
    on public.activity_logs (entity_type, entity_id)
    where entity_type = 'attendance_scanner_session';
create unique index if not exists activity_logs_scanner_login_decision_key
    on public.activity_logs (entity_type, entity_id)
    where entity_type = 'scanner_login_decision';

create or replace function public.v2_scanner_operator_id()
returns uuid language plpgsql stable security definer set search_path = '' as $$
declare account_id uuid;
begin
    select id into account_id from public.authorized_accounts
    where auth_user_id = auth.uid() and is_active and role in ('staff', 'admin');
    if account_id is null then raise exception 'Active staff or admin access required'; end if;
    return account_id;
end;
$$;

create or replace function public.current_attendance_session_is_active()
returns boolean language plpgsql security definer set search_path = '' as $$
declare current_session text := auth.jwt() ->> 'session_id'; state public.activity_logs%rowtype;
begin
    if current_session is null or not exists (select 1 from public.authorized_accounts
        where auth_user_id = auth.uid() and is_active and role in ('staff', 'admin')) then return false; end if;
    select * into state from public.activity_logs
    where entity_type = 'attendance_scanner_session' and entity_id = auth.uid() for update;
    if not found or state.details ->> 'session_id' is distinct from current_session
       or state.details ->> 'active' is distinct from 'true'
       or state.occurred_at < now() - interval '2 minutes' then return false; end if;
    update public.activity_logs set occurred_at = now(),
        details = jsonb_set(details, '{heartbeat_at}', to_jsonb(now()), true)
    where id = state.id;
    return true;
end;
$$;

create or replace function public.request_scanner_login_approval(p_device_label text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
    current_session text := auth.jwt() ->> 'session_id';
    state public.activity_logs%rowtype;
    request_row public.activity_logs%rowtype;
    decision text;
    request_expiry timestamptz;
begin
    perform public.v2_scanner_operator_id();
    if current_session is null then raise exception 'Sign in again to request scanner access'; end if;
    select * into state from public.activity_logs
    where entity_type = 'attendance_scanner_session' and entity_id = auth.uid();
    if not found or state.details ->> 'session_id' = current_session
       or state.details ->> 'active' is distinct from 'true' then
        return jsonb_build_object('status', 'ready');
    end if;
    select * into request_row from public.activity_logs
    where entity_type = 'scanner_login_request' and actor_auth_user_id = auth.uid()
      and details ->> 'requester_session_id' = current_session
    order by occurred_at desc limit 1;
    if not found then
        insert into public.activity_logs(actor_auth_user_id, action, entity_type, entity_id, details)
        values (auth.uid(), 'scanner_login_requested', 'scanner_login_request', gen_random_uuid(),
            jsonb_build_object('requester_session_id', current_session,
                'device_label', left(coalesce(nullif(btrim(p_device_label), ''), 'Attendance scanner'), 180),
                'expires_at', now() + interval '5 minutes'))
        returning * into request_row;
    end if;
    request_expiry := (request_row.details ->> 'expires_at')::timestamptz;
    select decision_row.action into decision from public.activity_logs decision_row
    where decision_row.entity_type = 'scanner_login_decision' and decision_row.entity_id = request_row.entity_id;
    if decision = 'scanner_login_approved' then return jsonb_build_object('status', 'approved', 'expires_at', request_expiry); end if;
    if decision in ('scanner_login_denied', 'scanner_login_cancelled') then return jsonb_build_object('status', 'denied', 'expires_at', request_expiry); end if;
    if request_expiry <= now() then return jsonb_build_object('status', 'expired', 'expires_at', request_expiry); end if;
    return jsonb_build_object('status', 'pending', 'expires_at', request_expiry);
end;
$$;

create or replace function public.list_scanner_login_approvals()
returns setof jsonb language plpgsql security definer set search_path = '' as $$
begin
    if not public.current_attendance_session_is_active() then raise exception 'Active scanner session required'; end if;
    return query
    select jsonb_build_object('id', request.entity_id, 'device_label', request.details ->> 'device_label',
        'expires_at', request.details ->> 'expires_at')
    from public.activity_logs request
    where request.entity_type = 'scanner_login_request' and request.actor_auth_user_id = auth.uid()
      and (request.details ->> 'requester_session_id') <> (auth.jwt() ->> 'session_id')
      and (request.details ->> 'expires_at')::timestamptz > now()
      and not exists (select 1 from public.activity_logs decision
          where decision.entity_type = 'scanner_login_decision' and decision.entity_id = request.entity_id)
    order by request.occurred_at desc;
end;
$$;

create or replace function public.decide_scanner_login_approval(p_request_id uuid, p_approve boolean)
returns void language plpgsql security definer set search_path = '' as $$
declare request_row public.activity_logs%rowtype;
begin
    if not public.current_attendance_session_is_active() then raise exception 'Active scanner session required'; end if;
    select * into request_row from public.activity_logs
    where entity_type = 'scanner_login_request' and entity_id = p_request_id
      and actor_auth_user_id = auth.uid() for update;
    if not found or (request_row.details ->> 'expires_at')::timestamptz <= now() then
        raise exception 'Scanner approval request is no longer active';
    end if;
    if request_row.details ->> 'requester_session_id' = auth.jwt() ->> 'session_id' then
        raise exception 'A scanner cannot approve its own sign-in';
    end if;
    insert into public.activity_logs(actor_auth_user_id, action, entity_type, entity_id, details)
    values (auth.uid(), case when p_approve then 'scanner_login_approved' else 'scanner_login_denied' end,
        'scanner_login_decision', p_request_id,
        jsonb_build_object('requester_session_id', request_row.details ->> 'requester_session_id'));
end;
$$;

create or replace function public.cancel_scanner_login_approval()
returns void language plpgsql security definer set search_path = '' as $$
declare request_row public.activity_logs%rowtype; current_session text := auth.jwt() ->> 'session_id';
begin
    perform public.v2_scanner_operator_id();
    select * into request_row from public.activity_logs
    where entity_type = 'scanner_login_request' and actor_auth_user_id = auth.uid()
      and details ->> 'requester_session_id' = current_session
    order by occurred_at desc limit 1 for update;
    if not found or exists (select 1 from public.activity_logs
        where entity_type = 'scanner_login_decision' and entity_id = request_row.entity_id) then return; end if;
    insert into public.activity_logs(actor_auth_user_id, action, entity_type, entity_id)
    values (auth.uid(), 'scanner_login_cancelled', 'scanner_login_decision', request_row.entity_id);
end;
$$;

create or replace function public.recover_inactive_attendance_session()
returns void language plpgsql security definer set search_path = '' as $$
declare account_id uuid := public.v2_scanner_operator_id(); current_session text := auth.jwt() ->> 'session_id'; state public.activity_logs%rowtype;
begin
    if current_session is null then raise exception 'Sign in again to recover scanner access'; end if;
    perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtext(auth.uid()::text));
    select * into state from public.activity_logs
    where entity_type = 'attendance_scanner_session' and entity_id = auth.uid() for update;
    if found and state.details ->> 'session_id' <> current_session
       and state.details ->> 'active' = 'true' and state.occurred_at >= now() - interval '2 minutes' then
        raise exception 'SCANNER_STILL_ACTIVE';
    end if;
    insert into public.activity_logs(actor_auth_user_id, action, entity_type, entity_id, details)
    values (auth.uid(), 'attendance_scanner_session_recovered', 'attendance_scanner_session', auth.uid(),
        jsonb_build_object('session_id', current_session, 'active', true, 'heartbeat_at', now(), 'operator_id', account_id))
    on conflict (entity_type, entity_id) where entity_type = 'attendance_scanner_session'
    do update set actor_auth_user_id = excluded.actor_auth_user_id, action = excluded.action,
        occurred_at = excluded.occurred_at, details = excluded.details;
    insert into public.activity_logs(actor_auth_user_id, action, entity_type, entity_id, details)
    values (auth.uid(), 'attendance_scanner_recovery_completed', 'scanner_session_recovery', gen_random_uuid(),
        jsonb_build_object('session_id', current_session));
end;
$$;

create or replace function public.activate_attendance_session()
returns void language plpgsql security definer set search_path = '' as $$
declare
    account_id uuid := public.v2_scanner_operator_id(); current_session text := auth.jwt() ->> 'session_id';
    state public.activity_logs%rowtype; request_id uuid;
begin
    if current_session is null then raise exception 'Sign in again to open the attendance scanner'; end if;
    perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtext(auth.uid()::text));
    select * into state from public.activity_logs
    where entity_type = 'attendance_scanner_session' and entity_id = auth.uid() for update;
    if found and state.details ->> 'session_id' <> current_session
       and state.details ->> 'active' = 'true' then
        if state.occurred_at >= now() - interval '2 minutes' then
            select request.entity_id into request_id
            from public.activity_logs request join public.activity_logs decision
              on decision.entity_type = 'scanner_login_decision' and decision.entity_id = request.entity_id
             and decision.action = 'scanner_login_approved'
            where request.entity_type = 'scanner_login_request' and request.actor_auth_user_id = auth.uid()
              and request.details ->> 'requester_session_id' = current_session
              and (request.details ->> 'expires_at')::timestamptz > now()
              and not exists (select 1 from public.activity_logs used
                  where used.entity_type = 'scanner_login_decision_consumed' and used.entity_id = request.entity_id)
            order by request.occurred_at desc limit 1;
            if request_id is null then raise exception 'SCANNER_APPROVAL_REQUIRED'; end if;
            insert into public.activity_logs(actor_auth_user_id, action, entity_type, entity_id)
            values (auth.uid(), 'scanner_login_approval_consumed', 'scanner_login_decision_consumed', request_id);
        else
            raise exception 'SCANNER_APPROVAL_REQUIRED';
        end if;
    end if;
    insert into public.activity_logs(actor_auth_user_id, action, entity_type, entity_id, details)
    values (auth.uid(), 'attendance_scanner_session_active', 'attendance_scanner_session', auth.uid(),
        jsonb_build_object('session_id', current_session, 'active', true, 'heartbeat_at', now(), 'operator_id', account_id))
    on conflict (entity_type, entity_id) where entity_type = 'attendance_scanner_session'
    do update set actor_auth_user_id = excluded.actor_auth_user_id, action = excluded.action,
        occurred_at = excluded.occurred_at, details = excluded.details;
end;
$$;

create or replace function public.get_attendance_operator()
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
    if not public.current_attendance_session_is_active() then raise exception 'Active scanner session required'; end if;
    return (select jsonb_build_object('id', auth_user_id, 'full_name', full_name, 'role', role)
        from public.authorized_accounts where auth_user_id = auth.uid());
end;
$$;

create or replace function public.log_scanner_activity(p_event text)
returns void language plpgsql security definer set search_path = '' as $$
begin
    if not public.current_attendance_session_is_active() then raise exception 'Active scanner session required'; end if;
    if p_event not in ('scanner_signed_in', 'scanner_sign_out_requested') then raise exception 'Unsupported scanner event'; end if;
    insert into public.activity_logs(actor_auth_user_id, action, entity_type)
    values (auth.uid(), p_event, 'attendance_scanner');
end;
$$;

create or replace function public.end_attendance_session()
returns boolean language plpgsql security definer set search_path = '' as $$
begin
    if not public.current_attendance_session_is_active() then return false; end if;
    update public.activity_logs set action = 'attendance_scanner_session_ended', occurred_at = now(),
        details = details || jsonb_build_object('active', false, 'ended_at', now())
    where entity_type = 'attendance_scanner_session' and entity_id = auth.uid()
      and details ->> 'session_id' = auth.jwt() ->> 'session_id';
    insert into public.activity_logs(actor_auth_user_id, action, entity_type)
    values (auth.uid(), 'attendance_scanner_signed_out', 'attendance_scanner');
    return true;
end;
$$;

revoke all on function public.v2_scanner_operator_id() from public, anon, authenticated;
revoke all on function public.current_attendance_session_is_active() from public, anon;
revoke all on function public.request_scanner_login_approval(text) from public, anon;
revoke all on function public.list_scanner_login_approvals() from public, anon;
revoke all on function public.decide_scanner_login_approval(uuid, boolean) from public, anon;
revoke all on function public.cancel_scanner_login_approval() from public, anon;
revoke all on function public.recover_inactive_attendance_session() from public, anon;
revoke all on function public.activate_attendance_session() from public, anon;
revoke all on function public.get_attendance_operator() from public, anon;
revoke all on function public.log_scanner_activity(text) from public, anon;
revoke all on function public.end_attendance_session() from public, anon;

grant execute on function public.current_attendance_session_is_active() to authenticated;
grant execute on function public.request_scanner_login_approval(text) to authenticated;
grant execute on function public.list_scanner_login_approvals() to authenticated;
grant execute on function public.decide_scanner_login_approval(uuid, boolean) to authenticated;
grant execute on function public.cancel_scanner_login_approval() to authenticated;
grant execute on function public.recover_inactive_attendance_session() to authenticated;
grant execute on function public.activate_attendance_session() to authenticated;
grant execute on function public.get_attendance_operator() to authenticated;
grant execute on function public.log_scanner_activity(text) to authenticated;
grant execute on function public.end_attendance_session() to authenticated;

notify pgrst, 'reload schema';

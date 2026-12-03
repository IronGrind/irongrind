create function public.request_admin_login_approval(p_scope text, p_device_label text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
    requester text := auth.jwt() ->> 'session_id';
    approver text;
    request_row public.activity_logs%rowtype;
begin
    if not public.admin_mfa_required() or p_scope is distinct from 'dashboard'
       or not exists (select from auth.sessions where user_id = auth.uid() and id::text = requester
                      and (not_after is null or not_after > now())) then
        raise exception 'Active administrator session required';
    end if;
    perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(auth.uid()::text, 817));
    select s.id::text into approver
    from public.activity_logs l join auth.sessions s on s.id::text = l.details ->> 'session_id'
    where l.entity_type = 'website_session_state' and l.entity_id = auth.uid()
      and s.user_id = auth.uid() and s.id::text <> requester and (s.not_after is null or s.not_after > now());
    if approver is null then return jsonb_build_object('status', 'mfa_required'); end if;
    select * into request_row from public.activity_logs
    where entity_type = 'admin_login_approval' and actor_auth_user_id = auth.uid()
      and details ->> 'requester' = requester and details ->> 'approver' = approver
    order by occurred_at desc limit 1;
    if not found then
        insert into public.activity_logs(actor_auth_user_id, action, entity_type, details)
        values (auth.uid(), 'pending', 'admin_login_approval', jsonb_build_object(
            'requester', requester, 'approver', approver, 'device_label', left(p_device_label, 180)))
        returning * into request_row;
    end if;
    return jsonb_build_object('status', case when request_row.occurred_at + interval '5 minutes' <= now()
        then 'expired' else request_row.action end, 'expires_at', request_row.occurred_at + interval '5 minutes');
end;
$$;

create function public.list_admin_login_approvals()
returns setof jsonb language sql stable security definer set search_path = '' as $$
    select jsonb_build_object('id', id, 'device_label', details ->> 'device_label',
        'expires_at', occurred_at + interval '5 minutes', 'session_scope', 'dashboard', 'requested_at', occurred_at)
    from public.activity_logs
    where entity_type = 'admin_login_approval' and actor_auth_user_id = auth.uid()
      and details ->> 'approver' = auth.jwt() ->> 'session_id'
      and action = 'pending' and occurred_at > now() - interval '5 minutes'
      and public.admin_mfa_required() and auth.jwt() ->> 'aal' = 'aal2'
      and public.current_account_session_is_active();
$$;

create function public.decide_admin_login_approval(p_request_id uuid, p_approve boolean)
returns void language plpgsql security definer set search_path = '' as $$
begin
    if not public.admin_mfa_required() or (auth.jwt() ->> 'aal') is distinct from 'aal2'
       or not public.current_account_session_is_active() then raise exception 'Verified active administrator required'; end if;
    update public.activity_logs set action = case when p_approve then 'approved' else 'denied' end
    where id = p_request_id and entity_type = 'admin_login_approval' and actor_auth_user_id = auth.uid()
      and details ->> 'approver' = auth.jwt() ->> 'session_id' and action = 'pending'
      and occurred_at > now() - interval '5 minutes';
    if not found then raise exception 'Approval request is no longer active'; end if;
end;
$$;

create function public.cancel_admin_login_approval(p_scope text)
returns void language sql security definer set search_path = '' as $$
    update public.activity_logs set action = 'cancelled'
    where p_scope = 'dashboard' and entity_type = 'admin_login_approval' and actor_auth_user_id = auth.uid()
      and details ->> 'requester' = auth.jwt() ->> 'session_id' and action = 'pending';
$$;

alter function public.activate_account_session() rename to v2_activate_account_session_unchecked;
revoke all on function public.v2_activate_account_session_unchecked() from public, anon, authenticated;
create function public.activate_account_session()
returns void language plpgsql security definer set search_path = '' as $$
declare approval jsonb;
begin
    if public.admin_mfa_required() then
        approval := public.request_admin_login_approval('dashboard', 'Browser');
        if approval ->> 'status' not in ('approved', 'mfa_required') then
            raise exception 'ADMIN_APPROVAL_REQUIRED';
        end if;
    end if;
    perform public.v2_activate_account_session_unchecked();
end;
$$;
revoke all on function public.activate_account_session(), public.request_admin_login_approval(text,text),
    public.list_admin_login_approvals(), public.decide_admin_login_approval(uuid,boolean),
    public.cancel_admin_login_approval(text) from public, anon;
grant execute on function public.activate_account_session(), public.request_admin_login_approval(text,text),
    public.list_admin_login_approvals(), public.decide_admin_login_approval(uuid,boolean),
    public.cancel_admin_login_approval(text) to authenticated;
notify pgrst, 'reload schema';

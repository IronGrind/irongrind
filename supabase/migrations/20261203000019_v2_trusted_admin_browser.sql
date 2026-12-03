create unique index activity_logs_admin_trusted_browser_key
    on public.activity_logs(entity_id) where entity_type = 'admin_trusted_browser';

create function public.admin_dashboard_verified()
returns boolean language sql stable security definer set search_path = '' as $$
    select public.admin_mfa_required() and public.v2_account_session_status()
       and (auth.jwt() ->> 'aal' = 'aal2' or exists (
            select from public.activity_logs l
            where l.entity_type = 'admin_trusted_browser' and l.entity_id = auth.uid()
              and l.details ->> 'verified_session' = auth.jwt() ->> 'session_id'
              and (l.details ->> 'expires_at')::timestamptz > now()
       ));
$$;

create function public.finish_admin_device_login(
    p_user uuid, p_session uuid, p_challenge text, p_mfa boolean, p_label text
)
returns void language plpgsql security definer set search_path = '' as $$
declare
    candidate public.activity_logs%rowtype;
    saved public.activity_logs%rowtype;
    tracker public.activity_logs%rowtype;
    incoming auth.sessions%rowtype;
    matches_key boolean;
    expiry timestamptz;
begin
    if auth.role() is distinct from 'service_role' then raise exception 'Service access required'; end if;
    perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(p_user::text,817));
    select * into incoming from auth.sessions where id = p_session and user_id = p_user
        and (not_after is null or not_after > now());
    if not found or not exists (select from public.authorized_accounts where auth_user_id=p_user and role='admin' and is_active)
        then raise exception 'Active administrator session required'; end if;
    select * into candidate from public.activity_logs where entity_type='admin_device_challenge'
        and actor_auth_user_id=p_user and entity_id=p_session and action='browser_proof_requested'
        and details->>'message'=p_challenge and occurred_at > now()-interval '10 minutes' for update;
    if not found then raise exception 'Browser proof expired'; end if;
    select * into saved from public.activity_logs where entity_type='admin_trusted_browser' and entity_id=p_user for update;
    matches_key := found
        and saved.details->>'device_id'=candidate.details->>'device_id'
        and saved.details->'public_key'=candidate.details->'public_key'
        and (saved.details->>'expires_at')::timestamptz > now();
    select * into tracker from public.activity_logs where entity_type='website_session_state' and entity_id=p_user for update;
    if matches_key and tracker.details->>'session_id' <> p_session::text
       and tracker.details->>'session_id' is distinct from saved.details->>'verified_session'
       and exists (select from auth.sessions where user_id=p_user and id::text=tracker.details->>'session_id'
                   and (not_after is null or not_after > now())) then raise exception 'ADMIN_APPROVAL_REQUIRED'; end if;
    if matches_key is not true then
        if p_mfa is not true or incoming.aal::text is distinct from 'aal2'
            then raise exception 'ADMIN_MFA_REQUIRED'; end if;
        if tracker.details->>'session_id' is distinct from p_session::text
            then raise exception 'ADMIN_APPROVAL_REQUIRED'; end if;
    elsif tracker.id is not null and tracker.details->>'session_id' <> p_session::text
        and ((tracker.details->>'created_at')::timestamptz,(tracker.details->>'session_id')::uuid)
            >= (incoming.created_at,incoming.id) then
        raise exception 'Session has already been replaced';
    end if;
    expiry := case when matches_key then (saved.details->>'expires_at')::timestamptz else now()+interval '30 days' end;
    update public.activity_logs set action='browser_proof_used', details='{}'::jsonb where id=candidate.id;
    insert into public.activity_logs(actor_auth_user_id, action, entity_type, entity_id, details)
    values(p_user,'browser_trust_verified','admin_trusted_browser',p_user,
        jsonb_build_object('device_id',candidate.details->>'device_id','public_key',candidate.details->'public_key',
            'device_label',left(coalesce(p_label,'Browser'),180),'verified_session',p_session,'expires_at',expiry))
    on conflict (entity_id) where entity_type='admin_trusted_browser'
    do update set details=excluded.details, occurred_at=now(), action=excluded.action;
    if matches_key then
        insert into public.activity_logs(actor_auth_user_id,action,entity_type,entity_id,details)
        values(p_user,'website_session_activated','website_session_state',p_user,
            jsonb_build_object('session_id',p_session,'created_at',incoming.created_at))
        on conflict (entity_id) where entity_type='website_session_state'
        do update set details=excluded.details, occurred_at=now();
    end if;
end;
$$;

create function public.admin_device_is_reusable(p_user uuid,p_session uuid)
returns boolean language sql stable security definer set search_path = '' as $$
    select exists (
        select from public.activity_logs c join public.activity_logs t
           on t.entity_type='admin_trusted_browser' and t.entity_id=c.actor_auth_user_id
        where c.entity_type='admin_device_challenge' and c.entity_id=p_session and c.actor_auth_user_id=p_user
          and c.action='browser_proof_requested' and c.occurred_at > now()-interval '10 minutes'
          and c.details->>'device_id'=t.details->>'device_id' and c.details->'public_key'=t.details->'public_key'
          and (t.details->>'expires_at')::timestamptz > now()
          and not exists (
              select from public.activity_logs w join auth.sessions s on s.id::text=w.details->>'session_id'
              where w.entity_type='website_session_state' and w.entity_id=p_user and s.user_id=p_user
                and (s.not_after is null or s.not_after > now()) and s.id <> p_session
                and s.id::text is distinct from t.details->>'verified_session'
          )
    );
$$;

create function public.get_admin_trusted_device()
returns jsonb language sql stable security definer set search_path = '' as $$
    select jsonb_build_object('device_label',details->>'device_label','expires_at',details->>'expires_at')
    from public.activity_logs where entity_type='admin_trusted_browser' and entity_id=auth.uid()
      and details->>'verified_session'=auth.jwt()->>'session_id' and public.admin_dashboard_verified()
      and (details->>'expires_at')::timestamptz > now();
$$;
create function public.forget_admin_trusted_device()
returns void language plpgsql security definer set search_path = '' as $$
begin
    if not public.admin_dashboard_verified() then raise exception 'Verified active administrator required'; end if;
    perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(auth.uid()::text,817));
    delete from public.activity_logs where entity_type='admin_trusted_browser' and entity_id=auth.uid()
      and details->>'verified_session'=auth.jwt()->>'session_id';
    insert into public.activity_logs(actor_auth_user_id,action,entity_type,entity_id)
    values(auth.uid(),'trusted_browser_forgotten','account_session',auth.uid());
end;
$$;

revoke all on function public.finish_admin_device_login(uuid,uuid,text,boolean,text),
    public.admin_device_is_reusable(uuid,uuid) from public, anon, authenticated;
grant execute on function public.finish_admin_device_login(uuid,uuid,text,boolean,text),
    public.admin_device_is_reusable(uuid,uuid) to service_role;
revoke all on function public.admin_dashboard_verified(),public.get_admin_trusted_device(),public.forget_admin_trusted_device() from public, anon;
grant execute on function public.admin_dashboard_verified(),public.get_admin_trusted_device(),public.forget_admin_trusted_device() to authenticated;

alter policy products_read_verified_admin on public.products using ((select public.admin_dashboard_verified()));
alter policy members_read_verified_admin on public.members using ((select public.admin_dashboard_verified()));
alter policy members_update_verified_admin on public.members using ((select public.admin_dashboard_verified())) with check ((select public.admin_dashboard_verified()));
alter policy membership_history_read_verified_admin on public.membership_history using ((select public.admin_dashboard_verified()));
alter policy sales_read_verified_admin on public.sales using ((select public.admin_dashboard_verified()));
alter policy sale_items_read_verified_admin on public.sale_items using ((select public.admin_dashboard_verified()));
alter policy attendance_read_verified_admin on public.attendance using ((select public.admin_dashboard_verified()));
alter policy generated_reports_read_verified_admin on public.generated_reports using ((select public.admin_dashboard_verified()));
alter policy activity_logs_read_verified_admin on public.activity_logs using ((select public.admin_dashboard_verified()));

create or replace function public.current_account_session_is_active()
returns boolean language plpgsql security definer set search_path = '' as $$
begin
    if public.admin_mfa_required() then
        if not public.admin_dashboard_verified() then return false; end if;
        update public.activity_logs set occurred_at = now()
        where entity_type = 'website_session_state' and entity_id = auth.uid()
          and details ->> 'session_id' = auth.jwt() ->> 'session_id'
          and occurred_at < now() - interval '20 seconds';
        return true;
    end if;
    return public.v2_account_session_status();
end;
$$;

create or replace function public.list_admin_login_approvals()
returns setof jsonb language sql stable security definer set search_path = '' as $$
    select jsonb_build_object('id', id, 'device_label', details ->> 'device_label',
        'expires_at', occurred_at + interval '5 minutes', 'session_scope', 'dashboard', 'requested_at', occurred_at)
    from public.activity_logs
    where entity_type = 'admin_login_approval' and actor_auth_user_id = auth.uid()
      and details ->> 'approver' = auth.jwt() ->> 'session_id'
      and action = 'pending' and occurred_at > now() - interval '5 minutes'
      and public.admin_dashboard_verified();
$$;

create or replace function public.decide_admin_login_approval(p_request_id uuid, p_approve boolean)
returns void language plpgsql security definer set search_path = '' as $$
begin
    perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(auth.uid()::text,817));
    if not public.admin_dashboard_verified() then raise exception 'Verified active administrator required'; end if;
    update public.activity_logs set action = case when p_approve then 'approved' else 'denied' end
    where id=p_request_id and entity_type='admin_login_approval' and actor_auth_user_id=auth.uid()
      and details->>'approver'=auth.jwt()->>'session_id' and action='pending'
      and occurred_at > now()-interval '5 minutes';
    if not found then raise exception 'Approval request is no longer active'; end if;
end;
$$;
notify pgrst, 'reload schema';

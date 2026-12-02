-- Port phone pairing state and admin workflows to V2. Pairings, pending QR
-- codes and remembered phone sessions stay in attendance_phone_pairings. Phone
-- validation/registration uses an authenticated Edge Function; no anonymous
-- database RPC or new table is introduced.

create extension if not exists pgcrypto with schema extensions;

alter table public.attendance_phone_pairings
    add column if not exists created_at timestamptz not null default now(),
    add column if not exists pairing_status text not null default 'pending'
        check (pairing_status in ('pending', 'paired')),
    add column if not exists device_id uuid,
    add column if not exists remember_phone boolean not null default true;

update public.attendance_phone_pairings
set created_at = coalesce(paired_at, created_at),
    pairing_status = case when paired_at is null then 'pending' else 'paired' end;

alter table public.attendance_phone_pairings alter column paired_at drop not null;
alter table public.attendance_phone_pairings alter column paired_at drop default;

create unique index if not exists attendance_phone_pairings_device_id_key
    on public.attendance_phone_pairings (device_id)
    where device_id is not null and revoked_at is null;
create index if not exists attendance_phone_pairings_active_idx
    on public.attendance_phone_pairings (expires_at)
    where revoked_at is null;

create or replace function public.get_mobile_attendance_pairing_settings()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare paired_count integer; pending_count integer;
begin
    if (select auth.jwt() ->> 'aal') is distinct from 'aal2'
       or not (select public.admin_mfa_required()) then
        raise exception 'Verified administrator access required';
    end if;
    select count(*) filter (where pairing_status = 'paired')::integer,
           count(*) filter (where pairing_status = 'pending')::integer
      into paired_count, pending_count
      from public.attendance_phone_pairings
     where revoked_at is null and expires_at > now();
    return jsonb_build_object('max_pairs', 2, 'active_count', paired_count + pending_count,
        'paired_count', paired_count, 'pending_count', pending_count,
        'session_count', paired_count + pending_count, 'password_configured', false);
end;
$$;

create or replace function public.create_mobile_attendance_scan_session(p_remember_phone boolean default true)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare account_id uuid; session_id uuid; token text; expires timestamptz;
begin
    if (select auth.jwt() ->> 'aal') is distinct from 'aal2'
       or not (select public.admin_mfa_required()) then
        raise exception 'Verified administrator access required';
    end if;
    select id into account_id from public.authorized_accounts
    where auth_user_id = auth.uid() and role = 'admin' and is_active;
    perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtext('v2_attendance_phone_pairing_capacity'));
    update public.attendance_phone_pairings
       set revoked_at = now()
     where revoked_at is null and expires_at <= now();
    if (select count(*) from public.attendance_phone_pairings
        where revoked_at is null and expires_at > now()) >= 2 then
        raise exception 'Phone pairing limit reached. End a pending QR or paired phone first.';
    end if;
    session_id := gen_random_uuid();
    token := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
    expires := now() + interval '10 minutes';
    insert into public.attendance_phone_pairings
        (id, device_label, paired_by, paired_at, session_token_hash, expires_at,
         created_at, pairing_status, remember_phone)
    values (session_id, 'Pending phone pairing', account_id, null,
        encode(extensions.digest(convert_to(token, 'UTF8'), 'sha256'), 'hex'), expires,
        now(), 'pending', coalesce(p_remember_phone, true));
    insert into public.activity_logs(actor_auth_user_id, action, entity_type, entity_id)
    values (auth.uid(), 'attendance_phone_pairing_qr_created', 'attendance_phone_pairing', session_id);
    return jsonb_build_object('session_id', session_id, 'token', token,
        'remember_phone', coalesce(p_remember_phone, true), 'expires_at', expires);
end;
$$;

create or replace function public.validate_mobile_attendance_scan_session(p_session_id uuid, p_token text)
returns boolean language plpgsql stable security definer set search_path = '' as $$
begin
    if not exists (select 1 from public.authorized_accounts
        where auth_user_id = auth.uid() and is_active and role in ('admin', 'staff')) then
        raise exception 'Active staff or admin sign-in required';
    end if;
    return exists (
        select 1 from public.attendance_phone_pairings p
        where p.id = p_session_id and p.revoked_at is null and p.expires_at > now()
          and p.session_token_hash = encode(extensions.digest(convert_to(coalesce(p_token, ''), 'UTF8'), 'sha256'), 'hex')
    );
end;
$$;

create or replace function public.list_admin_mobile_attendance_devices()
returns setof jsonb language plpgsql stable security definer set search_path = '' as $$
begin
    if (select auth.jwt() ->> 'aal') is distinct from 'aal2'
       or not (select public.admin_mfa_required()) then
        raise exception 'Verified administrator access required';
    end if;
    return query select jsonb_build_object('session_id', id, 'paired', true,
        'device', device_label, 'paired_at', paired_at, 'expires_at', expires_at)
    from public.attendance_phone_pairings
    where pairing_status = 'paired' and revoked_at is null and expires_at > now()
    order by paired_at desc;
end;
$$;

create or replace function public.list_admin_mobile_attendance_pending_sessions()
returns setof jsonb language plpgsql stable security definer set search_path = '' as $$
begin
    if (select auth.jwt() ->> 'aal') is distinct from 'aal2'
       or not (select public.admin_mfa_required()) then
        raise exception 'Verified administrator access required';
    end if;
    return query select jsonb_build_object('session_id', id, 'created_at', created_at, 'expires_at', expires_at)
    from public.attendance_phone_pairings
    where pairing_status = 'pending' and revoked_at is null and expires_at > now()
    order by created_at desc;
end;
$$;

create or replace function public.get_admin_mobile_attendance_device(p_session_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare pairing public.attendance_phone_pairings%rowtype;
begin
    if (select auth.jwt() ->> 'aal') is distinct from 'aal2'
       or not (select public.admin_mfa_required()) then
        raise exception 'Verified administrator access required';
    end if;
    select * into pairing from public.attendance_phone_pairings
    where id = p_session_id and revoked_at is null and expires_at > now();
    if not found then raise exception 'Phone scanner session is inactive or expired'; end if;
    return jsonb_build_object('paired', pairing.pairing_status = 'paired',
        'device', pairing.device_label, 'paired_at', pairing.paired_at, 'expires_at', pairing.expires_at);
end;
$$;

create or replace function public.is_admin_mobile_attendance_scan_session_active(p_session_id uuid)
returns boolean language plpgsql stable security definer set search_path = '' as $$
begin
    if (select auth.jwt() ->> 'aal') is distinct from 'aal2'
       or not (select public.admin_mfa_required()) then
        raise exception 'Verified administrator access required';
    end if;
    return exists (select 1 from public.attendance_phone_pairings
        where id = p_session_id and revoked_at is null and expires_at > now());
end;
$$;

create or replace function public.close_mobile_attendance_scan_session(p_session_id uuid)
returns boolean language plpgsql security definer set search_path = '' as $$
begin
    if (select auth.jwt() ->> 'aal') is distinct from 'aal2'
       or not (select public.admin_mfa_required()) then
        raise exception 'Verified administrator access required';
    end if;
    update public.attendance_phone_pairings set revoked_at = now()
    where id = p_session_id and revoked_at is null;
    if not found then raise exception 'Phone pairing not found or already ended'; end if;
    insert into public.activity_logs(actor_auth_user_id, action, entity_type, entity_id)
    values (auth.uid(), 'attendance_phone_pairing_ended', 'attendance_phone_pairing', p_session_id);
    return true;
end;
$$;

revoke all on function public.get_mobile_attendance_pairing_settings() from public, anon;
revoke all on function public.create_mobile_attendance_scan_session(boolean) from public, anon;
revoke all on function public.validate_mobile_attendance_scan_session(uuid, text) from public, anon;
revoke all on function public.list_admin_mobile_attendance_devices() from public, anon;
revoke all on function public.list_admin_mobile_attendance_pending_sessions() from public, anon;
revoke all on function public.get_admin_mobile_attendance_device(uuid) from public, anon;
revoke all on function public.is_admin_mobile_attendance_scan_session_active(uuid) from public, anon;
revoke all on function public.close_mobile_attendance_scan_session(uuid) from public, anon;

grant execute on function public.get_mobile_attendance_pairing_settings() to authenticated;
grant execute on function public.create_mobile_attendance_scan_session(boolean) to authenticated;
grant execute on function public.validate_mobile_attendance_scan_session(uuid, text) to authenticated;
grant execute on function public.list_admin_mobile_attendance_devices() to authenticated;
grant execute on function public.list_admin_mobile_attendance_pending_sessions() to authenticated;
grant execute on function public.get_admin_mobile_attendance_device(uuid) to authenticated;
grant execute on function public.is_admin_mobile_attendance_scan_session_active(uuid) to authenticated;
grant execute on function public.close_mobile_attendance_scan_session(uuid) to authenticated;

notify pgrst, 'reload schema';

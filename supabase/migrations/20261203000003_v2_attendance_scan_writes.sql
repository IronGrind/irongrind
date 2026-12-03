-- Restore QR attendance writes on the V2 entities. Request idempotency and its
-- audit outcome are stored in activity_logs; no new table is added.

alter table public.attendance
    add column if not exists checked_out_by uuid references public.authorized_accounts(id);

create unique index if not exists activity_logs_attendance_scan_request_key
    on public.activity_logs (entity_type, entity_id)
    where entity_type = 'attendance_scan_request';

create or replace function public._v2_record_attendance_scan(
    p_identifier text, p_request_id uuid, p_session_id uuid, p_token text
)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
    auth_user uuid := auth.uid();
    operator_id uuid := public.v2_scanner_operator_id();
    member_row public.members%rowtype;
    visit public.attendance%rowtype;
    saved public.activity_logs%rowtype;
    result jsonb;
    identifier text := btrim(p_identifier);
begin
    if p_request_id is null or identifier is null or length(identifier) not between 1 and 500 then
        raise exception 'Invalid attendance scan';
    end if;
    if p_session_id is null and p_token is not null then raise exception 'Phone pairing is required'; end if;
    if p_session_id is not null then
        if p_token is null or not public.current_attendance_session_is_active() then
            raise exception 'Active scanner session and phone pairing are required';
        end if;
        perform 1 from public.attendance_phone_pairings
        where id = p_session_id and pairing_status = 'paired' and revoked_at is null and expires_at > now()
          and session_token_hash = encode(extensions.digest(convert_to(p_token, 'UTF8'), 'sha256'), 'hex')
        for update;
        if not found then raise exception 'Phone pairing is invalid or expired'; end if;
    elsif (select role from public.authorized_accounts where id = operator_id) = 'admin'
       and (select auth.jwt() ->> 'aal') is distinct from 'aal2' then
        raise exception 'Complete administrator MFA first';
    end if;

    perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtext(p_request_id::text));
    select * into saved from public.activity_logs
    where entity_type = 'attendance_scan_request' and entity_id = p_request_id;
    if found then
        if saved.actor_auth_user_id is distinct from auth_user then raise exception 'Scan belongs to another operator'; end if;
        return saved.details -> 'result';
    end if;

    if upper(left(identifier, 10)) = 'IRONGRIND|' then identifier := substr(identifier, 11); end if;
    select * into member_row from public.members
    where id::text = lower(identifier) or auth_user_id::text = lower(identifier)
       or lower(coalesce(username, '')) = lower(identifier)
    limit 1;
    if not found then raise exception 'Member QR was not recognized'; end if;

    perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtext(member_row.id::text));
    select * into visit from public.attendance
    where member_id = member_row.id order by time_in desc limit 1 for update;
    if found and greatest(visit.time_in, coalesce(visit.time_out, visit.time_in)) > now() - interval '8 seconds' then
        result := jsonb_build_object('action', 'duplicate', 'member_name', member_row.full_name, 'attendance_id', visit.id);
    elsif found and visit.time_out is null then
        update public.attendance set time_out = now(), checked_out_by = operator_id where id = visit.id;
        result := jsonb_build_object('action', 'check_out', 'member_name', member_row.full_name, 'attendance_id', visit.id);
    else
        if member_row.membership_status is distinct from 'active'
           or (member_row.expiry_date is not null and member_row.expiry_date < (now() at time zone 'Asia/Manila')::date) then
            raise exception 'Membership is expired or inactive. Ask the admin to check renewal status';
        end if;
        insert into public.attendance(member_id, time_in, scan_source, recorded_by, phone_pairing_id)
        values (member_row.id, now(), 'mobile_qr', operator_id, p_session_id)
        returning * into visit;
        result := jsonb_build_object('action', 'check_in', 'member_name', member_row.full_name, 'attendance_id', visit.id);
    end if;

    insert into public.activity_logs(actor_auth_user_id, action, entity_type, entity_id, details)
    values (auth_user, 'attendance_scan_' || (result ->> 'action'), 'attendance_scan_request', p_request_id,
        jsonb_build_object('result', result, 'member_id', member_row.id,
            'operator_id', operator_id, 'phone_pairing_id', p_session_id));
    if p_session_id is not null then
        update public.attendance_phone_pairings set last_seen_at = now() where id = p_session_id;
    end if;
    return result;
end;
$$;

create or replace function public.record_attendance_scan(p_identifier text, p_request_id uuid)
returns jsonb language sql security definer set search_path = '' as $$
    select public._v2_record_attendance_scan(p_identifier, p_request_id, null, null);
$$;

create or replace function public.record_scanner_attendance(p_identifier text, p_request_id uuid, p_session_id uuid, p_token text)
returns jsonb language sql security definer set search_path = '' as $$
    select public._v2_record_attendance_scan(p_identifier, p_request_id, p_session_id, p_token);
$$;

revoke all on function public._v2_record_attendance_scan(text, uuid, uuid, text) from public, anon, authenticated;
revoke all on function public.record_attendance_scan(text, uuid) from public, anon;
revoke all on function public.record_scanner_attendance(text, uuid, uuid, text) from public, anon;
grant execute on function public.record_attendance_scan(text, uuid) to authenticated;
grant execute on function public.record_scanner_attendance(text, uuid, uuid, text) to authenticated;

notify pgrst, 'reload schema';

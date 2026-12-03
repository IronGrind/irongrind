-- Browser proof challenges are scoped to the authenticated Supabase session.
-- Only the Edge Function can issue or retrieve a challenge.
create unique index activity_logs_admin_challenge_session_key
    on public.activity_logs(entity_id)
    where entity_type = 'admin_device_challenge';

create function public.create_admin_device_challenge(
    p_user uuid, p_session uuid, p_device uuid, p_scope text, p_key jsonb
)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
    challenge text := 'IronGrind V2 browser proof:' || p_session::text || ':' || gen_random_uuid()::text || gen_random_uuid()::text;
begin
    if auth.role() is distinct from 'service_role' then raise exception 'Service access required'; end if;
    if p_scope is distinct from 'dashboard' or p_device is null or p_key is null
        or p_key ->> 'kty' is distinct from 'EC' or p_key ->> 'crv' is distinct from 'P-256'
        or p_key ? 'd' or coalesce(p_key ->> 'x', '') !~ '^[A-Za-z0-9_-]{43}$'
        or coalesce(p_key ->> 'y', '') !~ '^[A-Za-z0-9_-]{43}$' then raise exception 'Invalid browser key'; end if;
    if not exists (select from public.authorized_accounts where auth_user_id = p_user and role = 'admin' and is_active)
        or not exists (select from auth.sessions where user_id = p_user and id = p_session
                       and (not_after is null or not_after > now())) then raise exception 'Active administrator session required'; end if;
    insert into public.activity_logs(actor_auth_user_id, action, entity_type, entity_id, details)
    values (p_user, 'browser_proof_requested', 'admin_device_challenge', p_session,
        jsonb_build_object('message', challenge, 'public_key', p_key, 'device_id', p_device, 'scope', p_scope))
    on conflict (entity_id) where entity_type = 'admin_device_challenge'
    do update set details = excluded.details, occurred_at = now();
    return jsonb_build_object('message', challenge, 'reusable', false);
end;
$$;

create function public.get_admin_device_challenge(p_user uuid, p_session uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
    if auth.role() is distinct from 'service_role' then raise exception 'Service access required'; end if;
    return (select jsonb_build_object('message', details ->> 'message', 'public_key', details -> 'public_key',
        'issued_at', extract(epoch from occurred_at))
        from public.activity_logs where entity_type = 'admin_device_challenge'
          and actor_auth_user_id = p_user and entity_id = p_session
          and action = 'browser_proof_requested' and occurred_at > now() - interval '10 minutes');
end;
$$;
revoke all on function public.create_admin_device_challenge(uuid,uuid,uuid,text,jsonb),
    public.get_admin_device_challenge(uuid,uuid) from public, anon, authenticated;
grant execute on function public.create_admin_device_challenge(uuid,uuid,uuid,text,jsonb),
    public.get_admin_device_challenge(uuid,uuid) to service_role;

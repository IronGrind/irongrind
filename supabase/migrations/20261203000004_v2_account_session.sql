create unique index if not exists activity_logs_website_session_key
    on public.activity_logs (entity_id) where entity_type = 'website_session_state';

create function public.activate_account_session()
returns void language plpgsql security definer set search_path = '' as $$
declare
    current_session auth.sessions%rowtype;
    previous_state jsonb;
begin
    select * into current_session from auth.sessions
    where user_id = auth.uid() and id::text = auth.jwt() ->> 'session_id'
      and (not_after is null or not_after > now());
    if not found then raise exception 'ACCOUNT_SESSION_REPLACED'; end if;
    if not exists (select from public.members where auth_user_id = auth.uid())
       and not exists (select from public.authorized_accounts where auth_user_id = auth.uid() and is_active) then
        raise exception 'Linked account required';
    end if;
    if exists (select from public.authorized_accounts where auth_user_id = auth.uid() and role = 'admin')
       and (auth.jwt() ->> 'aal') is distinct from 'aal2' then
        raise exception 'Administrator MFA required';
    end if;
    perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(auth.uid()::text, 817));
    select details into previous_state from public.activity_logs
    where entity_type = 'website_session_state' and entity_id = auth.uid();
    if previous_state is not null
       and previous_state ->> 'session_id' <> current_session.id::text
       and ((previous_state ->> 'created_at')::timestamptz, (previous_state ->> 'session_id')::uuid)
           >= (current_session.created_at, current_session.id) then
        raise exception 'ACCOUNT_SESSION_REPLACED';
    end if;
    insert into public.activity_logs(actor_auth_user_id, action, entity_type, entity_id, details)
    values (auth.uid(), 'website_session_activated', 'website_session_state', auth.uid(),
        jsonb_build_object('session_id', current_session.id, 'created_at', current_session.created_at))
    on conflict (entity_id) where entity_type = 'website_session_state'
    do update set details = excluded.details, occurred_at = now();
end;
$$;

create function public.current_account_session_is_active()
returns boolean language sql stable security definer set search_path = '' as $$
    select exists (
        select from auth.sessions s join public.activity_logs l
            on l.entity_type = 'website_session_state' and l.entity_id = s.user_id
            and l.details ->> 'session_id' = s.id::text
        where s.user_id = auth.uid() and s.id::text = auth.jwt() ->> 'session_id'
          and (s.not_after is null or s.not_after > now())
          and (exists (select from public.members where auth_user_id = s.user_id)
               or exists (select from public.authorized_accounts where auth_user_id = s.user_id and is_active))
    );
$$;

revoke all on function public.activate_account_session(), public.current_account_session_is_active() from public, anon;
grant execute on function public.activate_account_session(), public.current_account_session_is_active() to authenticated;
notify pgrst, 'reload schema';

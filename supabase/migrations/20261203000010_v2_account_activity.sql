create function public.admin_log_session_event(p_event text)
returns void language plpgsql security definer set search_path = '' as $$
declare
    account public.authorized_accounts%rowtype;
begin
    select * into account from public.authorized_accounts
    where auth_user_id = auth.uid() and is_active and role in ('admin', 'staff');
    if not found or (account.role = 'admin' and (auth.jwt() ->> 'aal') is distinct from 'aal2') then
        raise exception 'Verified operator access required';
    end if;
    if p_event is null or p_event not in ('signed_in', 'sign_out_requested') then
        raise exception 'Unsupported session event';
    end if;
    insert into public.activity_logs(actor_auth_user_id, action, entity_type, entity_id, details)
    values (auth.uid(), p_event, 'account_session', account.id, jsonb_build_object('role', account.role));
end;
$$;

create function public.log_account_activity(p_event text)
returns void language plpgsql security definer set search_path = '' as $$
declare
    member_id uuid;
begin
    select id into member_id from public.members where auth_user_id = auth.uid();
    if member_id is null then raise exception 'Linked member access required'; end if;
    if p_event is null or p_event not in ('member_signed_in', 'member_sign_out_requested') then
        raise exception 'Unsupported member event';
    end if;
    insert into public.activity_logs(actor_auth_user_id, action, entity_type, entity_id, details)
    values (auth.uid(), p_event, 'account_session', member_id, jsonb_build_object('role', 'member'));
end;
$$;

revoke all on function public.admin_log_session_event(text), public.log_account_activity(text) from public, anon;
grant execute on function public.admin_log_session_event(text), public.log_account_activity(text) to authenticated;
notify pgrst, 'reload schema';

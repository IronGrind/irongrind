-- Keep valid MFA admin sessions opened before website session tracking available.
create or replace function public.current_account_session_is_active()
returns boolean language sql stable security definer set search_path = '' as $$
    select exists (
        select from auth.sessions s
        left join public.activity_logs l
          on l.entity_type = 'website_session_state' and l.entity_id = s.user_id
        where s.user_id = auth.uid() and s.id::text = auth.jwt() ->> 'session_id'
          and (s.not_after is null or s.not_after > now())
          and (
              (l.details ->> 'session_id' = s.id::text
               and (exists (select from public.members where auth_user_id = s.user_id)
                    or exists (select from public.authorized_accounts where auth_user_id = s.user_id and is_active)))
              or (l.id is null and auth.jwt() ->> 'aal' = 'aal2'
                  and exists (select from public.authorized_accounts
                              where auth_user_id = s.user_id and role = 'admin' and is_active))
          )
    );
$$;
notify pgrst, 'reload schema';

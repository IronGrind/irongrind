-- Link an existing, confirmed V2 Auth identity to exactly one imported member.
-- This function creates no Auth user and sends no email.
create or replace function public.admin_link_existing_member_auth(
  p_member_id uuid,p_auth_user_id uuid)
returns boolean language plpgsql security definer set search_path='' as $$
declare target public.members%rowtype; account_email text; confirmed_at timestamptz;
begin
  if not public.admin_dashboard_verified() then
    raise exception 'Verified administrator access required';
  end if;
  if p_member_id is null or p_auth_user_id is null then raise exception 'Member and Auth IDs required'; end if;
  select * into target from public.members where id=p_member_id for update;
  if not found or target.auth_user_id is not null then raise exception 'Unlinked member not found'; end if;
  select lower(btrim(email)),email_confirmed_at into account_email,confirmed_at
    from auth.users where id=p_auth_user_id;
  if account_email is null or confirmed_at is null then
    raise exception 'A confirmed V2 Auth account is required';
  end if;
  if account_email is distinct from lower(btrim(target.email)) then
    raise exception 'Auth email does not match the member record';
  end if;
  if (select count(*) from public.members where lower(btrim(email))=account_email)<>1 then
    raise exception 'Member email is ambiguous; verify and resolve it before linking';
  end if;
  if exists(select 1 from public.authorized_accounts where auth_user_id=p_auth_user_id)
     or exists(select 1 from public.members where auth_user_id=p_auth_user_id) then
    raise exception 'Auth account is already assigned';
  end if;
  update public.members set auth_user_id=p_auth_user_id where id=p_member_id;
  insert into public.activity_logs(actor_auth_user_id,action,entity_type,entity_id,details)
    values(auth.uid(),'member_auth_linked','member',p_member_id,
      jsonb_build_object('auth_user_id',p_auth_user_id));
  return true;
end;
$$;
revoke all on function public.admin_link_existing_member_auth(uuid,uuid) from public,anon;
grant execute on function public.admin_link_existing_member_auth(uuid,uuid) to authenticated;
notify pgrst,'reload schema';

-- Legacy unlinked member rows contain shared contact values. Protect the 48
-- verified Auth-linked identities without modifying anyone's recorded contact.
begin;
do $check$
begin
  if exists(select 1 from public.members m join auth.users u on u.id=m.auth_user_id
      where lower(btrim(m.email)) is distinct from lower(btrim(u.email))) then
    raise exception 'Linked member email differs from Auth identity';
  end if;
  if exists(select 1 from public.members where auth_user_id is not null
      and nullif(btrim(email),'') is null) then
    raise exception 'Linked member email is missing';
  end if;
  if exists(select 1 from public.members where auth_user_id is not null
      and nullif(btrim(email),'') is not null
      group by lower(btrim(email)) having count(*)>1) then
    raise exception 'Linked member email collision needs review';
  end if;
  if exists(select 1 from public.members where auth_user_id is not null
      and nullif(btrim(username),'') is not null
      group by lower(btrim(username)) having count(*)>1) then
    raise exception 'Linked member username collision needs review';
  end if;
end;
$check$;
create unique index members_linked_email_key on public.members(lower(btrim(email)))
  where auth_user_id is not null and nullif(btrim(email),'') is not null;
create unique index members_linked_username_key on public.members(lower(btrim(username)))
  where auth_user_id is not null and nullif(btrim(username),'') is not null;
commit;

-- Operators authenticate with auth.users.email. Mirror that identity onto the
-- operator row so both the username and email are independently unique.
begin;
alter table public.authorized_accounts add column email text;
update public.authorized_accounts a set email=u.email
from auth.users u where u.id=a.auth_user_id;

do $check$
begin
  if exists(select 1 from public.authorized_accounts a
    where a.auth_user_id is not null and a.email is distinct from
      (select u.email from auth.users u where u.id=a.auth_user_id)) then
    raise exception 'Operator email backfill mismatch';
  end if;
  if exists(select 1 from public.authorized_accounts
    where email is not null group by lower(btrim(email)) having count(*)>1) then
    raise exception 'Duplicate operator emails need identity review';
  end if;
end;
$check$;
create unique index authorized_accounts_email_key on public.authorized_accounts(lower(btrim(email)))
  where nullif(btrim(email),'') is not null;

create function public.authorized_account_auth_email()
returns trigger language plpgsql security definer set search_path='' as $$
begin
  if new.auth_user_id is not null then
    select u.email into new.email from auth.users u where u.id=new.auth_user_id;
    if new.email is null then raise exception 'Operator Auth user has no email'; end if;
  end if;
  return new;
end;
$$;
create trigger authorized_accounts_auth_email before insert or update of auth_user_id
on public.authorized_accounts for each row execute function public.authorized_account_auth_email();

create function public.sync_authorized_account_email()
returns trigger language plpgsql security definer set search_path='' as $$
begin
  if new.email is distinct from old.email then
    update public.authorized_accounts set email=new.email where auth_user_id=new.id;
  end if;
  return new;
end;
$$;
create trigger auth_users_sync_authorized_account_email after update of email
on auth.users for each row execute function public.sync_authorized_account_email();
revoke all on function public.authorized_account_auth_email(),
  public.sync_authorized_account_email() from public,anon,authenticated;
notify pgrst,'reload schema';
commit;

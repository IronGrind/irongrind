alter table public.staff_accounts rename to authorized_accounts;
alter index public.staff_accounts_username_key rename to authorized_accounts_username_key;

create or replace function public.admin_mfa_required()
returns boolean
language sql
stable
set search_path = ''
as $$
    select exists (
        select from public.authorized_accounts
        where auth_user_id = (select auth.uid()) and role = 'admin' and is_active
    );
$$;

-- Previously deployed clients may still reference the old name during rollout.
create view public.staff_accounts with (security_invoker = true) as
select auth_user_id, full_name, username, role, is_active from public.authorized_accounts;
revoke all on public.staff_accounts from public, anon, authenticated, service_role;
grant select on public.staff_accounts to authenticated, service_role;
notify pgrst, 'reload schema';

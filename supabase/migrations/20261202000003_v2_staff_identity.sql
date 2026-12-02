-- Let a signed-in user verify their own active staff identity before MFA.
grant select (auth_user_id, full_name, username, role, is_active)
    on public.staff_accounts to authenticated;

create policy staff_read_own_active on public.staff_accounts
    for select to authenticated
    using (auth_user_id = (select auth.uid()) and is_active);

create function public.admin_mfa_required()
returns boolean
language sql
stable
set search_path = ''
as $$
    select exists (
        select from public.staff_accounts
        where auth_user_id = (select auth.uid()) and role = 'admin' and is_active
    );
$$;

revoke all on function public.admin_mfa_required() from public, anon, authenticated, service_role;
grant execute on function public.admin_mfa_required() to authenticated;

-- The inventory is available only to active admins who have completed MFA.
grant select on public.products to authenticated;
create policy products_read_verified_admin on public.products
    for select to authenticated
    using (
        (select auth.jwt() ->> 'aal') = 'aal2'
        and (select public.admin_mfa_required())
    );

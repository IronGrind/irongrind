-- Active administrators with an MFA-verified session can operate the imported V2 data.
create policy members_read_verified_admin on public.members
    for select to authenticated
    using ((select auth.jwt() ->> 'aal') = 'aal2' and (select public.admin_mfa_required()));
create policy members_update_verified_admin on public.members
    for update to authenticated
    using ((select auth.jwt() ->> 'aal') = 'aal2' and (select public.admin_mfa_required()))
    with check ((select auth.jwt() ->> 'aal') = 'aal2' and (select public.admin_mfa_required()));
create policy membership_history_read_verified_admin on public.membership_history
    for select to authenticated
    using ((select auth.jwt() ->> 'aal') = 'aal2' and (select public.admin_mfa_required()));

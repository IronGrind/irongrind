-- V2 administrator dashboards and reports read operational records only after
-- an active administrator has completed MFA.  Member-facing policies remain
-- separate and are not broadened by this migration.
grant select on public.sales, public.sale_items, public.attendance,
    public.generated_reports, public.activity_logs to authenticated;

create policy sales_read_verified_admin on public.sales
    for select to authenticated
    using ((select auth.jwt() ->> 'aal') = 'aal2' and (select public.admin_mfa_required()));

create policy sale_items_read_verified_admin on public.sale_items
    for select to authenticated
    using ((select auth.jwt() ->> 'aal') = 'aal2' and (select public.admin_mfa_required()));

create policy attendance_read_verified_admin on public.attendance
    for select to authenticated
    using ((select auth.jwt() ->> 'aal') = 'aal2' and (select public.admin_mfa_required()));

create policy generated_reports_read_verified_admin on public.generated_reports
    for select to authenticated
    using ((select auth.jwt() ->> 'aal') = 'aal2' and (select public.admin_mfa_required()));

create policy activity_logs_read_verified_admin on public.activity_logs
    for select to authenticated
    using ((select auth.jwt() ->> 'aal') = 'aal2' and (select public.admin_mfa_required()));

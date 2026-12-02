comment on table public.profiles is
    'Staff Accounts. Shared account profiles for administrators, staff and members. Supabase Auth manages sign-in credentials.';
comment on column public.profiles.id is
    'Account identifier shared with Supabase Auth.';
comment on column public.profiles.username is
    'Assigned sign-in username for administrator and staff accounts.';
comment on column public.profiles.role is
    'Application role. Allowed values are admin, staff and member.';
comment on column public.profiles.is_active is
    'Account enabled flag used by administrator and staff access checks.';
comment on column public.profiles.created_at is
    'Timestamp when the application profile was created.';

comment on table public.members is
    'Membership. Gym membership records with plan, charged rate and expiry. The sign-in account link is optional for walk-in members.';
comment on table public.membership_plans is
    'Membership. Catalog of standard plan rates and durations.';
comment on table public.membership_applications is
    'Membership. Submitted registration, renewal and plan-change requests with individual review decisions.';
comment on table public.membership_history is
    'Membership. Recorded changes to membership plans, rates, dates and status.';

comment on table public.attendance is
    'Attendance & QR. Member visits with check-in and check-out timestamps.';
comment on table public.mobile_attendance_scan_sessions is
    'Attendance & QR. Paired-phone scanner sessions, including paired device and session expiration.';
comment on table public.mobile_attendance_pairing_policy is
    'Attendance & QR. Shared phone-pairing settings and the allowed number of paired devices.';

comment on table public.products is
    'Inventory. Product stock, prices, expiration dates and scheduled promotional rates.';

comment on table public.sales is
    'Sales. Transaction headers for membership payments and product sales.';
comment on table public.sale_items is
    'Sales. Items and recorded charges for each transaction, including applied product discounts.';

comment on table public.generated_reports is
    'Reports. Saved report snapshots with filters, record counts, output format and the generating administrator.';
comment on table public.generated_report_sources is
    'Reports. Links from report snapshots to underlying records. Each link points to one sale, product or member.';

comment on table public.activity_logs is
    'Activity Logs. Audit events with timestamps, actor details, actions and affected records. Dashboard read access is restricted to authorized administrators.';
comment on column public.activity_logs.occurred_at is
    'Timestamp when the event was recorded.';
comment on column public.activity_logs.actor_id is
    'Account responsible for the event when an account is available.';
comment on column public.activity_logs.action is
    'Recorded action or security event.';

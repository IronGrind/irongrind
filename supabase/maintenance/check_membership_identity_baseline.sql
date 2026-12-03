-- Read-only baseline for the membership identity normalization.
select
    count(*) as membership_rows,
    count(*) filter (where m.auth_user_id is null) as unlinked_memberships,
    count(*) filter (where p.id is not null) as linked_memberships,
    count(*) filter (where m.auth_user_id is not null and p.id is null) as missing_profiles,
    count(*) filter (
        where p.id is not null
          and (m.full_name, m.email, m.username) is distinct from
              (coalesce(nullif(btrim(p.full_name), ''), m.full_name), p.email, p.username)
    ) as identity_mismatches,
    (select count(*) from public.membership_applications) as applications,
    (select count(*) from public.membership_history) as membership_history,
    (select count(*) from public.attendance) as attendance,
    (select count(*) from public.sales) as sales,
    (select count(*) from public.activity_logs) as activity_logs
from public.members m
left join public.profiles p on p.id = m.auth_user_id;

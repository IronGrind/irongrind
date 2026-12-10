-- Add the read contracts for the first phase of the membership merge.
create view public.member_identity
with (security_invoker = true) as
select m.id as member_id,
       m.auth_user_id,
       coalesce(nullif(btrim(p.full_name), ''), m.full_name) as full_name,
       case when p.id is not null then p.email else m.email end as email,
       case when p.id is not null then p.username else m.username end as username
from public.members m
left join public.profiles p on p.id = m.auth_user_id;

revoke all on public.member_identity from public, anon, authenticated, service_role;
grant select on public.member_identity to authenticated;

-- Keep each submitted application, including those without an approved member.
-- Read the member's originating application only when the link is unambiguous.
create view public.membership_application_links
with (security_invoker = true) as
select a.id as application_id,
       coalesce(a.member_id, origin.member_id) as member_id
from public.membership_applications a
left join lateral (
    select (array_agg(m.id))[1] as member_id
    from public.members m
    where a.member_id is null
      and a.application_type = 'registration'
      and a.status = 'approved'
      and a.auth_user_id is not null
      and m.application_id = a.id
      and m.auth_user_id = a.auth_user_id
    having count(*) = 1
) origin on true;

revoke all on public.membership_application_links from public, anon, authenticated, service_role;
grant select on public.membership_application_links to authenticated;

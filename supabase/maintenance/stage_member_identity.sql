-- Staging candidate. Move into migrations only after backup and integration testing.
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

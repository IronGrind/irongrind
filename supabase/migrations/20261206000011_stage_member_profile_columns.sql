-- Stage typed member fields while old clients still use JSON. The exact old
-- payload and original identifiers remain in a related archive before cleanup.
begin;

create table public.member_profile_archive (
  member_id uuid primary key references public.members(id),
  original_email text,
  original_username text,
  emergency_contact jsonb not null,
  profile_details jsonb not null,
  archived_at timestamptz not null default now()
);
alter table public.member_profile_archive enable row level security;
revoke all on public.member_profile_archive from public,anon,authenticated;
grant select on public.member_profile_archive to authenticated;
create policy member_profile_archive_read_admin on public.member_profile_archive
  for select to authenticated using ((select public.admin_dashboard_verified()));

alter table public.members
  add column emergency_name text,
  add column emergency_relationship text,
  add column emergency_mobile text,
  add column emergency_legacy_contact text,
  add column height numeric(8,2),
  add column height_unit text,
  add column weight_kg numeric(8,2),
  add column fitness_goals text[] not null default '{}',
  add column health_conditions text[] not null default '{}',
  add column other_medical_conditions text;

do $profile$
declare source_count integer; archived_count integer; mismatch_count integer;
begin
  select count(*) into source_count from public.members;
  if exists(select 1 from public.members where
      (nullif(profile_details->>'height','') is not null
        and (profile_details->>'height') !~ '^[0-9]+(\.[0-9]+)?$')
      or (nullif(profile_details->>'weight_kg','') is not null
        and (profile_details->>'weight_kg') !~ '^[0-9]+(\.[0-9]+)?$')) then
    raise exception 'Invalid legacy height or weight; review before casting';
  end if;
  insert into public.member_profile_archive(member_id,original_email,original_username,
    emergency_contact,profile_details)
  select id,email,username,coalesce(emergency_contact,'{}'::jsonb),
    coalesce(profile_details,'{}'::jsonb) from public.members;
  select count(*) into archived_count from public.member_profile_archive;
  if archived_count<>source_count then raise exception 'Member archive count mismatch'; end if;
  select count(*) into mismatch_count from public.members m
  join public.member_profile_archive a on a.member_id=m.id
  where a.original_email is distinct from m.email
    or a.original_username is distinct from m.username
    or a.emergency_contact is distinct from coalesce(m.emergency_contact,'{}'::jsonb)
    or a.profile_details is distinct from coalesce(m.profile_details,'{}'::jsonb);
  if mismatch_count<>0 then raise exception 'Member archive content mismatch'; end if;

  update public.members m set
    emergency_name=nullif(m.emergency_contact->>'name',''),
    emergency_relationship=nullif(m.emergency_contact->>'relationship',''),
    emergency_mobile=coalesce(nullif(m.emergency_contact->>'mobile',''),
      nullif(m.emergency_contact->>'contact','')),
    emergency_legacy_contact=nullif(m.emergency_contact->>'legacy_contact',''),
    height=nullif(m.profile_details->>'height','')::numeric,
    height_unit=nullif(m.profile_details->>'height_unit',''),
    weight_kg=nullif(m.profile_details->>'weight_kg','')::numeric,
    fitness_goals=case jsonb_typeof(m.profile_details->'fitness_goals')
      when 'array' then array(select jsonb_array_elements_text(m.profile_details->'fitness_goals'))
      when 'string' then (m.profile_details->>'fitness_goals')::text[]
      else '{}'::text[] end,
    health_conditions=case jsonb_typeof(m.profile_details->'health_conditions')
      when 'array' then array(select jsonb_array_elements_text(m.profile_details->'health_conditions'))
      when 'string' then (m.profile_details->>'health_conditions')::text[]
      else '{}'::text[] end,
    other_medical_conditions=nullif(m.profile_details->>'other_medical_conditions','');

  select count(*) into mismatch_count from public.members m
  join public.member_profile_archive a on a.member_id=m.id
  where m.height is distinct from nullif(a.profile_details->>'height','')::numeric
    or m.weight_kg is distinct from nullif(a.profile_details->>'weight_kg','')::numeric
    or m.emergency_legacy_contact is distinct from nullif(a.emergency_contact->>'legacy_contact','');
  if mismatch_count<>0 then raise exception 'Typed member field mismatch'; end if;
end;
$profile$;

notify pgrst,'reload schema';
commit;

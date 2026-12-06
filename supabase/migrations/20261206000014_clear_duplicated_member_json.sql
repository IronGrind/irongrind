-- Preserve every pre-cleanup member payload, verify typed equivalents, then
-- remove only emergency/health/fitness fields from operational JSON.
begin;
lock table public.members in share row exclusive mode;

insert into public.member_profile_archive(member_id,original_email,original_username,
  emergency_contact,profile_details)
select m.id,m.email,m.username,coalesce(m.emergency_contact,'{}'::jsonb),
  coalesce(m.profile_details,'{}'::jsonb)
from public.members m
where not exists(select 1 from public.member_profile_archive a where a.member_id=m.id);

do $verify$
declare mismatch_count integer;
begin
  if (select count(*) from public.members)<>(select count(*) from public.member_profile_archive) then
    raise exception 'Member profile archive row count differs from members'; end if;
  if exists(select 1 from public.members m left join public.member_profile_archive a
      on a.member_id=m.id where a.member_id is null) then
    raise exception 'A member is missing a related profile archive'; end if;
  select count(*) into mismatch_count from public.members m where
    (m.profile_details ? 'height' and m.height is distinct from nullif(m.profile_details->>'height','')::numeric)
    or (m.profile_details ? 'height_unit' and m.height_unit is distinct from nullif(m.profile_details->>'height_unit',''))
    or (m.profile_details ? 'weight_kg' and m.weight_kg is distinct from nullif(m.profile_details->>'weight_kg','')::numeric)
    or (m.profile_details ? 'other_medical_conditions' and m.other_medical_conditions is distinct from nullif(m.profile_details->>'other_medical_conditions',''))
    or (m.emergency_contact ? 'legacy_contact' and m.emergency_legacy_contact is distinct from nullif(m.emergency_contact->>'legacy_contact',''))
    or (m.emergency_contact ? 'name' and m.emergency_name is distinct from nullif(m.emergency_contact->>'name',''))
    or (m.emergency_contact ? 'relationship' and m.emergency_relationship is distinct from nullif(m.emergency_contact->>'relationship',''));
  if mismatch_count<>0 then raise exception '% member typed fields mismatch JSON',mismatch_count; end if;
  select count(*) into mismatch_count from public.members m where
    (m.profile_details ? 'fitness_goals' and m.fitness_goals is distinct from
      case jsonb_typeof(m.profile_details->'fitness_goals')
        when 'array' then array(select jsonb_array_elements_text(m.profile_details->'fitness_goals'))
        when 'string' then (m.profile_details->>'fitness_goals')::text[]
        else '{}'::text[] end)
    or (m.profile_details ? 'health_conditions' and m.health_conditions is distinct from
      case jsonb_typeof(m.profile_details->'health_conditions')
        when 'array' then array(select jsonb_array_elements_text(m.profile_details->'health_conditions'))
        when 'string' then (m.profile_details->>'health_conditions')::text[]
        else '{}'::text[] end);
  if mismatch_count<>0 then raise exception '% member health arrays mismatch JSON',mismatch_count; end if;
end;
$verify$;

update public.members set emergency_contact='{}'::jsonb,
  profile_details=profile_details-'height'-'height_unit'-'weight_kg'
    -'fitness_goals'-'health_conditions'-'other_medical_conditions'
where emergency_contact<>'{}'::jsonb or profile_details ?| array[
  'height','height_unit','weight_kg','fitness_goals','health_conditions','other_medical_conditions'];

create function public.member_strip_profile_json()
returns trigger language plpgsql set search_path='' as $$
begin
  new.emergency_contact:='{}'::jsonb;
  new.profile_details:=coalesce(new.profile_details,'{}'::jsonb)
    -'height'-'height_unit'-'weight_kg'-'fitness_goals'
    -'health_conditions'-'other_medical_conditions';
  return new;
end;
$$;
create trigger members_profile_z_strip
before insert or update of emergency_contact,profile_details on public.members
for each row execute function public.member_strip_profile_json();

alter table public.members add constraint members_emergency_json_retired
  check (emergency_contact='{}'::jsonb);
alter table public.members add constraint members_health_json_retired check (
  not (profile_details ?| array['height','height_unit','weight_kg','fitness_goals',
    'health_conditions','other_medical_conditions']));
notify pgrst,'reload schema';
commit;

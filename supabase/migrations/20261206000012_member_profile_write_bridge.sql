-- During the frontend/Edge rollout, old JSON writers also populate the new
-- typed fields. Cleanup runs only after their V2 replacements are deployed.
create function public.member_profile_json_to_columns()
returns trigger language plpgsql set search_path='' as $$
begin
  if new.emergency_contact ? 'name' then
    new.emergency_name := nullif(new.emergency_contact->>'name','');
  end if;
  if new.emergency_contact ? 'relationship' then
    new.emergency_relationship := nullif(new.emergency_contact->>'relationship','');
  end if;
  if new.emergency_contact ? 'mobile' or new.emergency_contact ? 'contact' then
    new.emergency_mobile := coalesce(nullif(new.emergency_contact->>'mobile',''),
      nullif(new.emergency_contact->>'contact',''));
  end if;
  if new.emergency_contact ? 'legacy_contact' then
    new.emergency_legacy_contact := nullif(new.emergency_contact->>'legacy_contact','');
  end if;
  if new.profile_details ? 'height' then
    new.height := nullif(new.profile_details->>'height','')::numeric;
  end if;
  if new.profile_details ? 'height_unit' then
    new.height_unit := nullif(new.profile_details->>'height_unit','');
  end if;
  if new.profile_details ? 'weight_kg' then
    new.weight_kg := nullif(new.profile_details->>'weight_kg','')::numeric;
  end if;
  if new.profile_details ? 'fitness_goals' then
    new.fitness_goals := case jsonb_typeof(new.profile_details->'fitness_goals')
      when 'array' then array(select jsonb_array_elements_text(new.profile_details->'fitness_goals'))
      when 'string' then (new.profile_details->>'fitness_goals')::text[]
      else '{}'::text[] end;
  end if;
  if new.profile_details ? 'health_conditions' then
    new.health_conditions := case jsonb_typeof(new.profile_details->'health_conditions')
      when 'array' then array(select jsonb_array_elements_text(new.profile_details->'health_conditions'))
      when 'string' then (new.profile_details->>'health_conditions')::text[]
      else '{}'::text[] end;
  end if;
  if new.profile_details ? 'other_medical_conditions' then
    new.other_medical_conditions := nullif(new.profile_details->>'other_medical_conditions','');
  end if;
  return new;
end;
$$;
create trigger members_profile_json_to_columns
before insert or update of emergency_contact,profile_details on public.members
for each row execute function public.member_profile_json_to_columns();
notify pgrst,'reload schema';

-- Preserve every member and relationship while enforcing canonical identities.
-- Recreate PL/pgSQL bodies because PostgreSQL does not rewrite stored function text
-- when a referenced table or column is renamed.
begin;

lock table public.members, public.member_profile_archive in access exclusive mode;

create temp table _v2_before_counts on commit drop as
select (select count(*) from public.members) members,
       (select count(*) from public.member_profile_archive) archives,
       (select count(*) from public.attendance) attendance,
       (select count(*) from public.sales) sales,
       (select count(*) from public.membership_history) history,
       (select count(*) from public.members where auth_user_id is not null) linked_members,
       (select count(*) from public.generated_report_sources) report_sources;

do $guard$
begin
  if exists(select 1 from public.members m
      left join public.member_profile_archive a on a.member_id=m.id
      where a.member_id is null or m.emergency_contact <> '{}'::jsonb) then
    raise exception 'Emergency JSON is populated or a member archive row is missing';
  end if;
  if not exists(select 1 from public.members where id='240840c7-ac1d-453b-a0ac-0d7717c2fd04'
      and lower(btrim(email))='anajeanseripa14@gmail.com')
     or not exists(select 1 from public.members where id='38572a30-2cab-4452-9ffa-a808ceae32fb'
      and lower(btrim(email))='jmbi001122@gmail.com' and lower(btrim(username))='juan')
     or not exists(select 1 from public.members where id='ec8f649e-9d4d-4704-b9b2-dde75cb5d862'
      and lower(btrim(email))='mikazukarin@gmail.com') then
    raise exception 'A designated identity keeper changed since audit';
  end if;
  if (select count(*) from public.members where id in
       ('392262fc-d6c2-4139-a03e-a3c83d020961',
        'de02c9dd-fa8b-4399-801a-dc0c02842b5d',
        '650b9e72-29f0-4d1d-aba1-0a2236aa3ec3')
       and auth_user_id is null
       and lower(btrim(email)) in
         ('anajeanseripa14@gmail.com','jmbi001122@gmail.com','mikazukarin@gmail.com')) <> 3
     or not exists(select 1 from public.members
       where id='197e816f-c76b-442d-8274-1a83500dd8d1'
         and auth_user_id is null and lower(btrim(username))='juan')
     or exists(select 1 from public.members where lower(btrim(username))='roshe2') then
    raise exception 'An identity target changed or roshe2 is already taken';
  end if;
end;
$guard$;

-- Capture definitions before the DDL changes their referenced row types.
create temp table _v2_function_defs on commit drop as
select p.proname, pg_get_functiondef(p.oid) definition
from pg_proc p join pg_namespace n on n.oid=p.pronamespace
where n.nspname='public' and p.prokind='f'
  and (pg_get_functiondef(p.oid) ilike any (array[
       '%attendance_phone_pairings%', '%authorized_accounts%',
       '%generated_report_sources%', '%generated_reports%',
       '%member_profile_archive%'])
    or p.proname in ('admin_create_product','admin_update_product',
       'create_product_batch','link_generated_report_source',
       'record_walk_in_sale','staff_list_own_product_sales'));

alter table public.attendance_phone_pairings rename to scanner_devices;
alter table public.authorized_accounts rename to staff_accounts;
alter table public.generated_report_sources rename to report_sources;
alter table public.generated_reports rename to reports;
alter table public.member_profile_archive rename to member_archive;
alter table public.products rename column product_id to id;

-- Existing archive rows already contain the original identity values; write
-- the current values again and verify them before clearing duplicate emails.
do $identities$
declare changed integer;
begin
  update public.member_archive a set original_email=m.email
  from public.members m where a.member_id=m.id and m.id in
    ('392262fc-d6c2-4139-a03e-a3c83d020961',
     'de02c9dd-fa8b-4399-801a-dc0c02842b5d',
     '650b9e72-29f0-4d1d-aba1-0a2236aa3ec3');
  get diagnostics changed = row_count;
  if changed <> 3 then raise exception 'Could not archive all three original emails'; end if;
  update public.member_archive a set original_username=m.username
  from public.members m where a.member_id=m.id
    and m.id='197e816f-c76b-442d-8274-1a83500dd8d1';
  get diagnostics changed = row_count;
  if changed <> 1 then raise exception 'Could not archive the original username'; end if;

  update public.members set email=null where id in
    ('392262fc-d6c2-4139-a03e-a3c83d020961',
     'de02c9dd-fa8b-4399-801a-dc0c02842b5d',
     '650b9e72-29f0-4d1d-aba1-0a2236aa3ec3');
  get diagnostics changed = row_count;
  if changed <> 3 then raise exception 'Could not clear all three duplicate emails'; end if;
  update public.members set username='roshe2'
  where id='197e816f-c76b-442d-8274-1a83500dd8d1';
  get diagnostics changed = row_count;
  if changed <> 1 then raise exception 'Could not correct the duplicate username'; end if;
end;
$identities$;

create unique index members_email_ci_unique on public.members (lower(btrim(email)))
  where nullif(btrim(email),'') is not null;
create unique index members_username_ci_unique on public.members (lower(btrim(username)))
  where nullif(btrim(username),'') is not null;

-- Preserve typed profile conversion while removing the unused JSON column.
drop trigger members_profile_json_to_columns on public.members;
drop trigger members_profile_z_strip on public.members;
create or replace function public.member_profile_json_to_columns()
returns trigger language plpgsql set search_path='' as $body$
begin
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
$body$;
create or replace function public.member_strip_profile_json()
returns trigger language plpgsql set search_path='' as $body$
begin
  new.profile_details:=coalesce(new.profile_details,'{}'::jsonb)
    -'height'-'height_unit'-'weight_kg'-'fitness_goals'
    -'health_conditions'-'other_medical_conditions';
  return new;
end;
$body$;
create trigger members_profile_json_to_columns before insert or update of profile_details
  on public.members for each row execute function public.member_profile_json_to_columns();
create trigger members_profile_z_strip before insert or update of profile_details
  on public.members for each row execute function public.member_strip_profile_json();

-- The counter registration RPC previously inserted the removed JSON column.
-- Rewrite that statement to write typed emergency fields instead.
do $rewrite$
declare f record; ddl text;
begin
  for f in select * from _v2_function_defs order by proname loop
    ddl := f.definition;
    ddl := replace(ddl,'attendance_phone_pairings','scanner_devices');
    ddl := replace(ddl,'authorized_accounts','staff_accounts');
    ddl := replace(ddl,'generated_report_sources','report_sources');
    ddl := replace(ddl,'generated_reports','reports');
    ddl := replace(ddl,'member_profile_archive','member_archive');
    if f.proname='admin_create_product' then
      ddl := replace(ddl,'products.product_id','products.id');
    elsif f.proname in ('admin_update_product','create_product_batch') then
      ddl := replace(ddl,'where product_id=','where id=');
    elsif f.proname='record_walk_in_sale' then
      ddl := replace(ddl,'from public.products where product_id=','from public.products where id=');
      ddl := replace(ddl,'item.product_id','item.id');
    elsif f.proname in ('link_generated_report_source','staff_list_own_product_sales') then
      ddl := replace(ddl,'p.product_id','p.id');
    end if;
    if f.proname='create_member_and_sale_with_actor' then
      if position('emergency_contact,application_status' in ddl)=0
         or position($old$coalesce(p_member->'emergency_contact','{}'::jsonb),'approved'$old$ in ddl)=0 then
        raise exception 'Counter registration definition changed; emergency rewrite is unsafe';
      end if;
      ddl := replace(ddl,'emergency_contact,application_status',
        'emergency_name,emergency_relationship,emergency_mobile,emergency_legacy_contact,application_status');
      ddl := replace(ddl,$old$coalesce(p_member->'emergency_contact','{}'::jsonb),'approved'$old$,
        $new$nullif(p_member->'emergency_contact'->>'name',''),
    nullif(p_member->'emergency_contact'->>'relationship',''),
    coalesce(nullif(p_member->'emergency_contact'->>'mobile',''),
      nullif(p_member->'emergency_contact'->>'contact','')),
    nullif(p_member->'emergency_contact'->>'legacy_contact',''),'approved'$new$);
    end if;
    execute ddl;
  end loop;
end;
$rewrite$;

alter table public.members drop column emergency_contact;

do $verify$
declare before_counts record;
begin
  select * into before_counts from _v2_before_counts;
  if (select count(*) from public.members)<>before_counts.members
     or (select count(*) from public.member_archive)<>before_counts.archives
     or (select count(*) from public.attendance)<>before_counts.attendance
     or (select count(*) from public.sales)<>before_counts.sales
     or (select count(*) from public.membership_history)<>before_counts.history
     or (select count(*) from public.members where auth_user_id is not null)<>before_counts.linked_members
     or (select count(*) from public.report_sources)<>before_counts.report_sources then
    raise exception 'A protected member, link, or related record count changed';
  end if;
  if exists(select 1 from public.members m where m.id in
      ('392262fc-d6c2-4139-a03e-a3c83d020961',
       'de02c9dd-fa8b-4399-801a-dc0c02842b5d',
       '650b9e72-29f0-4d1d-aba1-0a2236aa3ec3') and m.email is not null)
     or not exists(select 1 from public.members where id='197e816f-c76b-442d-8274-1a83500dd8d1'
       and username='roshe2') then
    raise exception 'Identity correction did not complete';
  end if;
end;
$verify$;

commit;

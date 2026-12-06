-- Rename dependent metadata after table renames. Table OIDs, rows, policies,
-- grants, and foreign-key targets stay unchanged.
begin;

create temp table _v2_name_map(old_prefix text,new_prefix text) on commit drop;
insert into _v2_name_map values
  ('attendance_phone_pairings','scanner_devices'),
  ('authorized_accounts','staff_accounts'),
  ('generated_report_sources','report_sources'),
  ('generated_reports','reports'),
  ('member_profile_archive','member_archive');

do $rename$
declare r record; new_name text;
begin
  for r in
    select c.conrelid::regclass table_oid,c.conname old_name,m.old_prefix,m.new_prefix
    from pg_constraint c join _v2_name_map m on c.conname like m.old_prefix||'_%'
    where c.connamespace='public'::regnamespace
    order by length(m.old_prefix) desc,c.conname
  loop
    new_name := r.new_prefix||substr(r.old_name,length(r.old_prefix)+1);
    execute format('alter table %s rename constraint %I to %I',r.table_oid,r.old_name,new_name);
  end loop;
  for r in
    select i.indexname old_name,m.old_prefix,m.new_prefix
    from pg_indexes i join _v2_name_map m on i.indexname like m.old_prefix||'_%'
    where i.schemaname='public'
    order by length(m.old_prefix) desc,i.indexname
  loop
    new_name := r.new_prefix||substr(r.old_name,length(r.old_prefix)+1);
    execute format('alter index public.%I rename to %I',r.old_name,new_name);
  end loop;
  for r in
    select p.tablename,p.policyname old_name,m.old_prefix,m.new_prefix
    from pg_policies p join _v2_name_map m on p.policyname like m.old_prefix||'_%'
    where p.schemaname='public'
    order by length(m.old_prefix) desc,p.policyname
  loop
    new_name := r.new_prefix||substr(r.old_name,length(r.old_prefix)+1);
    execute format('alter policy %I on public.%I rename to %I',r.old_name,r.tablename,new_name);
  end loop;
  for r in
    select c.relname table_name,t.tgname old_name,m.old_prefix,m.new_prefix
    from pg_trigger t join pg_class c on c.oid=t.tgrelid
    join pg_namespace n on n.oid=c.relnamespace
    join _v2_name_map m on t.tgname like m.old_prefix||'_%'
    where n.nspname='public' and not t.tgisinternal
    order by length(m.old_prefix) desc,t.tgname
  loop
    new_name := r.new_prefix||substr(r.old_name,length(r.old_prefix)+1);
    execute format('alter trigger %I on public.%I rename to %I',r.old_name,r.table_name,new_name);
  end loop;
end;
$rename$;

commit;

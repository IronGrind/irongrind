-- Rename the three application tables while preserving rows, foreign keys,
-- RLS, grants, and currently deployed clients during the rollout.
begin;

lock table public.member_archive, public.staff_accounts, public.scanner_devices
  in access exclusive mode;

create temp table _v2_rename_counts on commit drop as
select (select count(*) from public.member_archive) archives,
       (select count(*) from public.staff_accounts) accounts,
       (select count(*) from public.scanner_devices) devices,
       (select count(*) from public.attendance) attendance,
       (select count(*) from public.members) members;

-- PostgreSQL preserves table OIDs across RENAME, but PL/pgSQL source text
-- still contains old names. Capture those definitions before changing tables.
create temp table _v2_rename_functions on commit drop as
select p.oid, pg_get_functiondef(p.oid) definition
from pg_proc p join pg_namespace n on n.oid=p.pronamespace
where n.nspname='public' and p.prokind='f'
  and pg_get_functiondef(p.oid) ~
    'member_archive|staff_accounts|scanner_devices';

alter table public.member_archive rename to archives;
alter table public.staff_accounts rename to authorized_accounts;
alter table public.scanner_devices rename to devices;

do $rewrite$
declare f record; ddl text;
begin
  for f in select * from _v2_rename_functions order by oid loop
    ddl := replace(f.definition,'member_archive','archives');
    ddl := replace(ddl,'staff_accounts','authorized_accounts');
    ddl := replace(ddl,'scanner_devices','devices');
    execute ddl;
  end loop;
end;
$rewrite$;

-- Old deployed clients can continue using these names until Edge Functions
-- and the Vercel frontend have both been updated. Security-invoker views
-- retain the underlying table's RLS and caller privileges.
create view public.member_archive with (security_invoker=true) as
  select * from public.archives;
create view public.staff_accounts with (security_invoker=true) as
  select * from public.authorized_accounts;
create view public.scanner_devices with (security_invoker=true) as
  select * from public.devices;

revoke all on public.member_archive,public.staff_accounts,public.scanner_devices
  from public,anon,authenticated,service_role;
grant select on public.member_archive to authenticated;
grant select on public.staff_accounts to authenticated;
grant select,insert,update,delete on public.member_archive,public.staff_accounts,
  public.scanner_devices to service_role;

create temp table _v2_name_map(old_prefix text,new_prefix text) on commit drop;
insert into _v2_name_map values
  ('member_archive','archives'),
  ('staff_accounts','authorized_accounts'),
  ('scanner_devices','devices');

do $rename_metadata$
declare r record; new_name text;
begin
  for r in
    select c.conrelid::regclass table_oid,c.conname old_name,
      m.old_prefix,m.new_prefix
    from pg_constraint c join _v2_name_map m
      on c.conname like m.old_prefix||'_%'
    where c.connamespace='public'::regnamespace
    order by length(m.old_prefix) desc,c.conname
  loop
    new_name := r.new_prefix||substr(r.old_name,length(r.old_prefix)+1);
    execute format('alter table %s rename constraint %I to %I',
      r.table_oid,r.old_name,new_name);
  end loop;
  for r in
    select i.indexname old_name,m.old_prefix,m.new_prefix
    from pg_indexes i join _v2_name_map m
      on i.indexname like m.old_prefix||'_%'
    where i.schemaname='public'
    order by length(m.old_prefix) desc,i.indexname
  loop
    new_name := r.new_prefix||substr(r.old_name,length(r.old_prefix)+1);
    execute format('alter index public.%I rename to %I',r.old_name,new_name);
  end loop;
  for r in
    select p.tablename,p.policyname old_name,m.old_prefix,m.new_prefix
    from pg_policies p join _v2_name_map m
      on p.policyname like m.old_prefix||'_%'
    where p.schemaname='public'
    order by length(m.old_prefix) desc,p.policyname
  loop
    new_name := r.new_prefix||substr(r.old_name,length(r.old_prefix)+1);
    execute format('alter policy %I on public.%I rename to %I',
      r.old_name,r.tablename,new_name);
  end loop;
  for r in
    select c.relname table_name,t.tgname old_name,
      m.old_prefix,m.new_prefix
    from pg_trigger t join pg_class c on c.oid=t.tgrelid
    join pg_namespace n on n.oid=c.relnamespace
    join _v2_name_map m on t.tgname like m.old_prefix||'_%'
    where n.nspname='public' and not t.tgisinternal
    order by length(m.old_prefix) desc,t.tgname
  loop
    new_name := r.new_prefix||substr(r.old_name,length(r.old_prefix)+1);
    execute format('alter trigger %I on public.%I rename to %I',
      r.old_name,r.table_name,new_name);
  end loop;
end;
$rename_metadata$;

do $verify$
declare before_counts record;
begin
  select * into before_counts from _v2_rename_counts;
  if (select count(*) from public.archives)<>before_counts.archives
     or (select count(*) from public.authorized_accounts)<>before_counts.accounts
     or (select count(*) from public.devices)<>before_counts.devices
     or (select count(*) from public.attendance)<>before_counts.attendance
     or (select count(*) from public.members)<>before_counts.members then
    raise exception 'A protected row count changed during table rename';
  end if;
  if exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
      where n.nspname='public' and p.prokind='f'
        and pg_get_functiondef(p.oid) ~
          'member_archive|staff_accounts|scanner_devices') then
    raise exception 'A public SQL function still references an old table name';
  end if;
  if (select count(*) from pg_class c join pg_namespace n on n.oid=c.relnamespace
      where n.nspname='public' and c.relkind='r' and c.relname in
        ('archives','authorized_accounts','devices'))<>3 then
    raise exception 'Expected renamed base tables were not found';
  end if;
  raise notice 'Preserved % archives, % authorized accounts, and % devices',
    before_counts.archives,before_counts.accounts,before_counts.devices;
end;
$verify$;

notify pgrst,'reload schema';
commit;

-- Give bounded identifiers and labels explicit PostgreSQL varchar lengths.
-- Keep free-form descriptions, migrated text and product image data as text.
begin;

create temp table _v2_varchar_limits(
  table_name text not null,
  column_name text not null,
  max_chars integer not null,
  primary key(table_name,column_name)
) on commit drop;

insert into _v2_varchar_limits values
  ('activity_logs','action',100),
  ('activity_logs','entity_type',100),
  ('archives','original_email',254),
  ('archives','original_username',50),
  ('attendance','scan_source',50),
  ('authorized_accounts','full_name',150),
  ('authorized_accounts','username',50),
  ('authorized_accounts','role',20),
  ('authorized_accounts','phone_number',20),
  ('authorized_accounts','gender',30),
  ('authorized_accounts','email',254),
  ('devices','device_label',100),
  ('devices','session_token_hash',64),
  ('devices','pairing_status',20),
  ('members','full_name',150),
  ('members','email',254),
  ('members','username',50),
  ('members','mobile',20),
  ('members','sex',30),
  ('members','application_status',30),
  ('members','membership_status',30),
  ('members','emergency_name',150),
  ('members','emergency_relationship',50),
  ('members','emergency_mobile',20),
  ('members','height_unit',10),
  ('membership_history','event_type',50),
  ('membership_history','request_type',50),
  ('membership_history','request_status',30),
  ('membership_plans','name',100),
  ('product_batches','batch_code',50),
  ('products','name',150),
  ('products','category',50),
  ('products','supplement_form',50),
  ('products','merch_type',50),
  ('products','supplement_type',50),
  ('products','stock_unit',30),
  ('products','sale_unit',30),
  ('products','size',50),
  ('reports','report_type',50);

create temp table _v2_varchar_counts(
  table_name text primary key, row_count bigint not null
) on commit drop;

do $check_existing$
declare r record; actual_length integer; existing_type text;
begin
  for r in select * from _v2_varchar_limits order by table_name,column_name loop
    if not exists(select 1 from pg_class c join pg_namespace n
        on n.oid=c.relnamespace where n.nspname='public'
        and c.relname=r.table_name and c.relkind='r') then
      raise exception 'Expected base table public.% is missing',r.table_name;
    end if;
    select data_type into existing_type from information_schema.columns
      where table_schema='public' and table_name=r.table_name
        and column_name=r.column_name;
    if existing_type is distinct from 'text' then
      raise exception 'Expected text column public.%.%, found %',
        r.table_name,r.column_name,existing_type;
    end if;
    execute format('select max(char_length(%I)) from public.%I',
      r.column_name,r.table_name) into actual_length;
    if actual_length>r.max_chars then
      raise exception 'public.%.% contains % characters, above planned limit %',
        r.table_name,r.column_name,actual_length,r.max_chars;
    end if;
  end loop;
  for r in select distinct table_name from _v2_varchar_limits loop
    execute format('insert into _v2_varchar_counts select %L,count(*) from public.%I',
      r.table_name,r.table_name);
  end loop;
end;
$check_existing$;

-- Three UPDATE OF triggers depend on columns whose types are changing.
-- Preserve their exact definitions and recreate them in this transaction.
create temp table _v2_varchar_triggers on commit drop as
select c.relname table_name,t.tgname trigger_name,
  pg_get_triggerdef(t.oid) definition
from pg_trigger t join pg_class c on c.oid=t.tgrelid
join pg_namespace n on n.oid=c.relnamespace
where n.nspname='public' and not t.tgisinternal and
  (c.relname,t.tgname) in (
    ('activity_logs','activity_logs_fill_relationships'),
    ('members','members_registration_request_sync'),
    ('membership_history','membership_history_assign_reviewer'));
do $drop_triggers$
declare r record;
begin
  if (select count(*) from _v2_varchar_triggers)<>3 then
    raise exception 'Expected three column-specific triggers before changing types';
  end if;
  for r in select * from _v2_varchar_triggers loop
    execute format('drop trigger %I on public.%I',r.trigger_name,r.table_name);
  end loop;
end;
$drop_triggers$;

-- RLS policies can depend on a referenced role/status column even when the
-- policy belongs to another table. Preserve and rebuild all 20 public policies
-- atomically so no committed state lacks the existing access rules.
create temp table _v2_varchar_policies on commit drop as
select schemaname,tablename,policyname,permissive,roles,cmd,qual,with_check
from pg_policies where schemaname='public';
do $drop_policies$
declare r record;
begin
  if (select count(*) from _v2_varchar_policies)<1 then
    raise exception 'No public RLS policies found before type changes';
  end if;
  for r in select * from _v2_varchar_policies loop
    execute format('drop policy %I on public.%I',r.policyname,r.tablename);
  end loop;
end;
$drop_policies$;

-- Compatibility views were introduced for a safe table-name rollout. A view
-- depends on its source column types and must be rebuilt in this transaction.
drop view public.member_archive;
drop view public.staff_accounts;
drop view public.scanner_devices;

do $apply_limits$
declare r record;
begin
  for r in select * from _v2_varchar_limits order by table_name,column_name loop
    execute format('alter table public.%I alter column %I type varchar(%s)',
      r.table_name,r.column_name,r.max_chars);
  end loop;
end;
$apply_limits$;

-- Keep stable RPC output contracts declared as text. PL/pgSQL RETURN QUERY
-- requires explicit casts when a selected column becomes varchar(n).
do $rpc_casts$
declare definition text;
begin
  select pg_get_functiondef('public.staff_list_attendance()'::regprocedure)
    into definition;
  if position('select m.full_name, a.time_in' in definition)=0 then
    raise exception 'staff_list_attendance definition changed; cast review needed';
  end if;
  execute replace(definition,'select m.full_name, a.time_in',
    'select m.full_name::text, a.time_in');

  select pg_get_functiondef('public.staff_pending_membership_requests()'::regprocedure)
    into definition;
  if position('m.full_name,m.email,m.mobile,m.date_of_birth' in definition)=0
     or position('m.sex,m.height::text,m.height_unit,m.weight_kg::text' in definition)=0
     or position($old$'registration'::text,p.name,$old$ in definition)=0
     or position('h.request_type,p.name,h.amount' in definition)=0 then
    raise exception 'staff_pending_membership_requests definition changed; cast review needed';
  end if;
  definition:=replace(definition,
    'm.full_name,m.email,m.mobile,m.date_of_birth',
    'm.full_name::text,m.email::text,m.mobile::text,m.date_of_birth');
  definition:=replace(definition,
    'm.sex,m.height::text,m.height_unit,m.weight_kg::text',
    'm.sex::text,m.height::text,m.height_unit::text,m.weight_kg::text');
  definition:=replace(definition,$old$'registration'::text,p.name,$old$,
    $new$'registration'::text,p.name::text,$new$);
  definition:=replace(definition,'h.request_type,p.name,h.amount',
    'h.request_type::text,p.name::text,h.amount');
  execute definition;
end;
$rpc_casts$;

do $restore_triggers$
declare r record;
begin
  for r in select * from _v2_varchar_triggers loop
    execute r.definition;
  end loop;
end;
$restore_triggers$;

create view public.member_archive with (security_invoker=true) as
  select * from public.archives;
create view public.staff_accounts with (security_invoker=true) as
  select * from public.authorized_accounts;
create view public.scanner_devices with (security_invoker=true) as
  select * from public.devices;
revoke all on public.member_archive,public.staff_accounts,public.scanner_devices
  from public,anon,authenticated,service_role;
grant select on public.member_archive,public.staff_accounts to authenticated;
grant select,insert,update,delete on public.member_archive,public.staff_accounts,
  public.scanner_devices to service_role;

do $restore_policies$
declare r record; roles_sql text; ddl text;
begin
  for r in select * from _v2_varchar_policies order by tablename,policyname loop
    select string_agg(quote_ident(role_name),',') into roles_sql
    from unnest(r.roles) role_name;
    ddl:=format('create policy %I on public.%I as %s for %s to %s',
      r.policyname,r.tablename,r.permissive,r.cmd,roles_sql);
    if r.qual is not null then ddl:=ddl||' using ('||r.qual||')'; end if;
    if r.with_check is not null then
      ddl:=ddl||' with check ('||r.with_check||')';
    end if;
    execute ddl;
  end loop;
end;
$restore_policies$;

do $verify$
declare r record; actual_count bigint; actual_limit integer;
begin
  for r in select * from _v2_varchar_limits loop
    select character_maximum_length into actual_limit
      from information_schema.columns where table_schema='public'
        and table_name=r.table_name and column_name=r.column_name;
    if actual_limit is distinct from r.max_chars then
      raise exception 'Length not applied to public.%.%',r.table_name,r.column_name;
    end if;
  end loop;
  for r in select * from _v2_varchar_counts loop
    execute format('select count(*) from public.%I',r.table_name)
      into actual_count;
    if actual_count<>r.row_count then
      raise exception 'Row count changed in public.%: % to %',
        r.table_name,r.row_count,actual_count;
    end if;
  end loop;
  if (select count(*) from pg_policies where schemaname='public')<>
      (select count(*) from _v2_varchar_policies)
     or exists(select 1 from _v2_varchar_policies b
       left join pg_policies a on a.schemaname=b.schemaname
         and a.tablename=b.tablename and a.policyname=b.policyname
       where a.policyname is null) then
    raise exception 'A public RLS policy was not restored';
  end if;
  raise notice 'Applied % length limits; all affected row counts preserved',
    (select count(*) from _v2_varchar_limits);
end;
$verify$;

notify pgrst,'reload schema';
commit;

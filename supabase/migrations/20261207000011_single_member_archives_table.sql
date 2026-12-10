-- Keep one clearly named member archive table. Remove the temporary
-- compatibility view without copying or deleting any archived member data.
begin;

lock table public.archives in access exclusive mode;
create temp table _member_archives_before on commit drop as
  select * from public.archives;
create temp table _member_archives_oid on commit drop as
  select 'public.archives'::regclass::oid as table_oid;

drop view public.member_archive;
alter table public.archives rename to member_archives;
alter table public.member_archives
  rename constraint archives_pkey to member_archives_pkey;
alter table public.member_archives
  rename constraint archives_member_id_fkey to member_archives_member_id_fkey;
alter policy archives_read_admin on public.member_archives
  rename to member_archives_read_admin;
comment on table public.member_archives is
  'Preserved original member identity and profile details; one row per member.';

do $verify$
begin
  if (select table_oid from _member_archives_oid)
     is distinct from 'public.member_archives'::regclass::oid then
    raise exception 'The archive table identity changed';
  end if;
  if (select count(*) from _member_archives_before)<>
      (select count(*) from public.member_archives)
     or exists(select * from _member_archives_before
       except select * from public.member_archives)
     or exists(select * from public.member_archives
       except select * from _member_archives_before) then
    raise exception 'Archived member rows changed during the rename';
  end if;
  if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace
      where n.nspname='public' and c.relname in ('archives','member_archive')
        and c.relkind in ('r','v')) then
    raise exception 'An old archive table or view still exists';
  end if;
  if not exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace
      where n.nspname='public' and c.relname='member_archives'
        and c.relkind='r' and c.relrowsecurity)
     or not has_table_privilege('authenticated','public.member_archives','SELECT')
     or not exists(select 1 from pg_policies
       where schemaname='public' and tablename='member_archives'
         and policyname='member_archives_read_admin')
     or not exists(select 1 from pg_constraint
       where conrelid='public.member_archives'::regclass
         and confrelid='public.members'::regclass and contype='f') then
    raise exception 'Member archive RLS, grant, or foreign key was not preserved';
  end if;
  raise notice 'Renamed member archive table; % rows preserved',
    (select count(*) from public.member_archives);
end;
$verify$;

notify pgrst,'reload schema';
commit;

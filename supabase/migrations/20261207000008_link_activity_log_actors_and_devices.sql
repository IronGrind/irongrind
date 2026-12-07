-- Give the audit log genuine public-schema relationships for known actors
-- and paired-device events. Historical anonymous/legacy logs stay untouched.
begin;

lock table public.activity_logs in access exclusive mode;

create temp table _activity_link_before on commit drop as
select
  (select count(*) from public.activity_logs) total_logs,
  (select count(*) from public.activity_logs l
    join public.authorized_accounts a
      on a.auth_user_id=l.actor_auth_user_id) account_logs,
  (select count(*) from public.activity_logs l
    join public.members m on m.auth_user_id=l.actor_auth_user_id) member_logs,
  (select count(*) from public.activity_logs l
    join public.devices d on d.id=l.entity_id
    where l.entity_type='attendance_phone_pairing') device_logs;

alter table public.activity_logs
  add column actor_account_id uuid
    references public.authorized_accounts(id) on delete set null,
  add column actor_member_id uuid
    references public.members(id) on delete set null,
  add column device_id uuid
    references public.devices(id) on delete set null;

comment on column public.activity_logs.actor_account_id is
  'Authorized admin/staff account that performed the action, when the Auth user is linked.';
comment on column public.activity_logs.actor_member_id is
  'Member account that performed the action, when the Auth user is linked.';
comment on column public.activity_logs.device_id is
  'Paired scanner device affected by a phone-pairing event, when present.';

create index activity_logs_actor_account_idx
  on public.activity_logs(actor_account_id) where actor_account_id is not null;
create index activity_logs_actor_member_idx
  on public.activity_logs(actor_member_id) where actor_member_id is not null;
create index activity_logs_device_idx
  on public.activity_logs(device_id) where device_id is not null;

update public.activity_logs l set actor_account_id=a.id
from public.authorized_accounts a
where a.auth_user_id=l.actor_auth_user_id;

update public.activity_logs l set actor_member_id=m.id
from public.members m
where m.auth_user_id=l.actor_auth_user_id;

update public.activity_logs l set device_id=d.id
from public.devices d
where l.entity_type='attendance_phone_pairing' and l.entity_id=d.id;

create function public.activity_logs_fill_relationships()
returns trigger language plpgsql security definer set search_path='' as $body$
begin
  new.actor_account_id:=null;
  new.actor_member_id:=null;
  new.device_id:=null;

  if new.actor_auth_user_id is not null then
    select a.id into new.actor_account_id
    from public.authorized_accounts a
    where a.auth_user_id=new.actor_auth_user_id;
    select m.id into new.actor_member_id
    from public.members m
    where m.auth_user_id=new.actor_auth_user_id;
  end if;

  if new.entity_id is not null and new.entity_type in
      ('attendance_phone_pairing','devices','scanner_device') then
    select d.id into new.device_id
    from public.devices d where d.id=new.entity_id;
  end if;
  return new;
end;
$body$;

revoke all on function public.activity_logs_fill_relationships()
  from public,anon,authenticated;
create trigger activity_logs_fill_relationships
before insert or update of actor_auth_user_id,entity_type,entity_id
on public.activity_logs for each row
execute function public.activity_logs_fill_relationships();

do $verify$
declare expected record;
begin
  select * into expected from _activity_link_before;
  if (select count(*) from public.activity_logs)<>expected.total_logs
     or (select count(*) from public.activity_logs where actor_account_id is not null)
       <>expected.account_logs
     or (select count(*) from public.activity_logs where actor_member_id is not null)
       <>expected.member_logs
     or (select count(*) from public.activity_logs where device_id is not null)
       <>expected.device_logs then
    raise exception 'Activity log row or relationship counts changed unexpectedly';
  end if;
  if exists(select 1 from public.activity_logs l
      join public.authorized_accounts a on a.id=l.actor_account_id
      where a.auth_user_id is distinct from l.actor_auth_user_id)
     or exists(select 1 from public.activity_logs l
      join public.members m on m.id=l.actor_member_id
      where m.auth_user_id is distinct from l.actor_auth_user_id)
     or exists(select 1 from public.activity_logs l
      join public.devices d on d.id=l.device_id
      where l.entity_id is distinct from d.id) then
    raise exception 'Activity log relationship backfill contains an incorrect link';
  end if;
  raise notice 'Preserved % logs; linked % accounts, % members, % devices',
    expected.total_logs,expected.account_logs,expected.member_logs,
    expected.device_logs;
end;
$verify$;

notify pgrst,'reload schema';
commit;

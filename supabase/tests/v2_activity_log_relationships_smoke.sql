-- Test real actor/device foreign keys and trigger behavior without keeping rows.
begin;
do $test$
declare
  account_row record; member_row record; paired_device uuid;
  saved_id uuid; saved_log public.activity_logs%rowtype;
begin
  select id,auth_user_id into account_row
    from public.authorized_accounts where auth_user_id is not null limit 1;
  select id,auth_user_id into member_row
    from public.members where auth_user_id is not null limit 1;
  select id into paired_device from public.devices limit 1;
  if account_row.id is null or member_row.id is null or paired_device is null then
    raise exception 'Local actor or device fixture is missing';
  end if;

  insert into public.activity_logs(actor_auth_user_id,action,entity_type,entity_id)
  values(account_row.auth_user_id,'relationship_test','attendance_phone_pairing',
    paired_device) returning id into saved_id;
  select * into saved_log from public.activity_logs where id=saved_id;
  if saved_log.actor_account_id is distinct from account_row.id
     or saved_log.actor_member_id is not null
     or saved_log.device_id is distinct from paired_device then
    raise exception 'Account or device log relationship was not filled';
  end if;

  update public.activity_logs set entity_type='sales',entity_id=gen_random_uuid()
    where id=saved_id;
  select * into saved_log from public.activity_logs where id=saved_id;
  if saved_log.actor_account_id is distinct from account_row.id
     or saved_log.device_id is not null then
    raise exception 'Changing a log target did not clear its device link';
  end if;

  insert into public.activity_logs(actor_auth_user_id,action,entity_type)
  values(member_row.auth_user_id,'relationship_test','member_profile')
  returning id into saved_id;
  select * into saved_log from public.activity_logs where id=saved_id;
  if saved_log.actor_member_id is distinct from member_row.id
     or saved_log.actor_account_id is not null then
    raise exception 'Member actor relationship was not filled';
  end if;

  insert into public.activity_logs(action,entity_type)
  values('relationship_test','legacy_event') returning id into saved_id;
  select * into saved_log from public.activity_logs where id=saved_id;
  if saved_log.actor_account_id is not null
     or saved_log.actor_member_id is not null
     or saved_log.device_id is not null then
    raise exception 'Anonymous log gained an invented relationship';
  end if;
  raise notice 'Rollback-only actor and device Activity Logs links passed';
end;
$test$;
rollback;

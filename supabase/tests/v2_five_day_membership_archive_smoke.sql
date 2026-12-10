-- Rollback-only acceptance for the five-day membership archive transition.
begin;
do $test$
declare business_day date := (now() at time zone 'Asia/Manila')::date;
  plan_id uuid; reviewer uuid; admin_user uuid;
  overdue_member uuid; grace_member uuid;
  staff_user uuid:=gen_random_uuid(); staff_session uuid:=gen_random_uuid();
  staff_status text;
begin
  select id into plan_id from public.membership_plans where is_active limit 1;
  select id into reviewer from public.authorized_accounts
    where role='admin' and is_active limit 1;
  select auth_user_id into admin_user from public.authorized_accounts
    where id=reviewer;
  if plan_id is null or reviewer is null or admin_user is null then
    raise exception 'Local plan or administrator fixture is missing';
  end if;

  insert into public.members(full_name,application_status,reviewed_at,reviewed_by,
    plan_id,start_date,expiry_date,membership_status)
  values('Five-Day Archive Fixture','approved',now(),reviewer,
    plan_id,business_day-45,business_day-15,'active')
  returning id into overdue_member;
  insert into public.members(full_name,application_status,reviewed_at,reviewed_by,
    plan_id,start_date,expiry_date,membership_status)
  values('Grace Window Fixture','approved',now(),reviewer,
    plan_id,business_day-33,business_day-3,'active')
  returning id into grace_member;

  perform private.process_membership_expiry();
  if (select membership_status from public.members where id=overdue_member)<>'inactive'
     or (select membership_status from public.members where id=grace_member)<>'expired'
     or (select count(*) from public.membership_history
         where member_id=overdue_member and event_type='expired')<>1
     or exists(select 1 from public.membership_history
         where member_id=grace_member and event_type='expired') then
    raise exception 'Five-day transition or grace window failed';
  end if;
  perform set_config('request.jwt.claim.sub',admin_user::text,true);
  perform set_config('request.jwt.claims',
    jsonb_build_object('sub',admin_user,'aal','aal2')::text,true);
  perform public.admin_capture_expired_memberships();
  if (select count(*) from public.membership_history
      where member_id=overdue_member and event_type='expired')<>1 then
    raise exception 'Admin archive fallback duplicated the history row';
  end if;
  insert into auth.users(id,email)
  values(staff_user,'archive-fixture-'||staff_user||'@example.test');
  insert into public.authorized_accounts(auth_user_id,full_name,username,role)
  values(staff_user,'Archive Test Staff',
    'archive_staff_'||left(staff_user::text,8),'staff');
  insert into auth.sessions(id,user_id) values(staff_session,staff_user);
  insert into public.activity_logs(actor_auth_user_id,action,entity_type,entity_id,details)
  values(staff_user,'test_session','website_session_state',staff_user,
    jsonb_build_object('session_id',staff_session));
  perform set_config('request.jwt.claim.sub',staff_user::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',staff_user,
    'session_id',staff_session,'aal','aal1')::text,true);
  select row_data->>'status' into staff_status
    from public.staff_search_members('Five-Day Archive Fixture') as result(row_data);
  if staff_status<>'inactive' then
    raise exception 'Staff search did not return stored Inactive status';
  end if;
  perform private.process_membership_expiry();
  if (select count(*) from public.membership_history
      where member_id=overdue_member and event_type='expired')<>1
     or (select count(*) from public.activity_logs
      where entity_id=overdue_member and action='membership_auto_archived')<>1 then
    raise exception 'Repeated scheduled run duplicated archive history';
  end if;

  update public.members set start_date=business_day,expiry_date=business_day+30,
    membership_status='active' where id=grace_member;
  if (select count(*) from public.membership_history
      where member_id=grace_member and event_type='expired')<>1 then
    raise exception 'Early renewal did not preserve the old expired period';
  end if;
  update public.members set start_date=business_day-10,expiry_date=business_day-6,
    membership_status='active' where id=overdue_member;
  perform private.process_membership_expiry();
  if (select membership_status from public.members where id=overdue_member)<>'inactive'
     or (select count(*) from public.membership_history
      where member_id=overdue_member and event_type='expired')<>2 then
    raise exception 'Second expired period did not create its own archive record';
  end if;
  update public.members set start_date=business_day,expiry_date=business_day+30,
    membership_status='active' where id=overdue_member;
  perform private.process_membership_expiry();
  if exists(select 1 from public.members where id in (overdue_member,grace_member)
      and membership_status<>'active')
     or (select count(*) from public.membership_history
      where member_id in (overdue_member,grace_member) and event_type='expired')<>3 then
    raise exception 'Renewal failed to restore Active or lost archive history';
  end if;
  select row_data->>'status' into staff_status
    from public.staff_search_members('Five-Day Archive Fixture') as result(row_data);
  if staff_status<>'active' then
    raise exception 'Staff search did not return stored Active status after renewal';
  end if;
  raise notice 'Five-day expiry, archive, idempotency, and renewal history checks passed';
end;
$test$;
rollback;

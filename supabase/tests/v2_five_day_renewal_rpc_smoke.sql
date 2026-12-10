-- Rollback-only acceptance for real Admin renewal RPC across two expirations.
begin;
do $test$
declare business_day date := (now() at time zone 'Asia/Manila')::date;
  admin_user uuid:=gen_random_uuid(); admin_session uuid:=gen_random_uuid();
  admin_account uuid; fixture_member_id uuid; monthly_plan uuid;
  first_result jsonb; second_result jsonb;
begin
  select id into monthly_plan from public.membership_plans
    where name='Monthly' and is_active;
  if monthly_plan is null then raise exception 'Monthly plan fixture missing'; end if;

  insert into auth.users(id,email)
  values(admin_user,'archive-admin-'||admin_user||'@example.test');
  insert into public.authorized_accounts(auth_user_id,full_name,username,role)
  values(admin_user,'Archive RPC Admin',
    'archive_admin_'||left(admin_user::text,8),'admin')
  returning id into admin_account;
  insert into auth.sessions(id,user_id) values(admin_session,admin_user);
  insert into public.activity_logs(actor_auth_user_id,action,entity_type,entity_id,details)
  values(admin_user,'test_session','website_session_state',admin_user,
    jsonb_build_object('session_id',admin_session));
  perform set_config('request.jwt.claim.sub',admin_user::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',admin_user,
    'session_id',admin_session,'aal','aal2')::text,true);
  if not public.admin_dashboard_verified()
     or not public.current_account_session_is_active() then
    raise exception 'Synthetic administrator session is not verified';
  end if;

  insert into public.members(full_name,application_status,reviewed_at,reviewed_by,
    plan_id,start_date,expiry_date,membership_status)
  values('Renewal RPC Archive Fixture','approved',now(),admin_account,
    monthly_plan,business_day-45,business_day-15,'active')
  returning id into fixture_member_id;
  perform private.process_membership_expiry();
  if (select membership_status from public.members where id=fixture_member_id)<>'inactive'
     or (select count(*) from public.membership_history
      where member_id=fixture_member_id and event_type='expired')<>1 then
    raise exception 'Initial five-day archive failed';
  end if;

  first_result:=public.admin_record_membership_change(fixture_member_id,'renewal',
    'Walk-in',80,business_day-7,business_day-6,
    'Renewal RPC Archive Fixture',null,'IG-RPC-ONE-'||left(fixture_member_id::text,8));
  if first_result->>'member_id'<>fixture_member_id::text
     or (select membership_status from public.members where id=fixture_member_id)<>'active'
     or (select count(*) from public.membership_history
      where member_id=fixture_member_id and event_type='expired')<>1 then
    raise exception 'First renewal did not restore Active or preserve history';
  end if;

  perform private.process_membership_expiry();
  if (select membership_status from public.members where id=fixture_member_id)<>'inactive'
     or (select count(*) from public.membership_history
      where member_id=fixture_member_id and event_type='expired')<>2 then
    raise exception 'Second expiry did not create one new archive record';
  end if;

  second_result:=public.admin_record_membership_change(fixture_member_id,'renewal',
    'Monthly',800,business_day,business_day+30,
    'Renewal RPC Archive Fixture',null,'IG-RPC-TWO-'||left(fixture_member_id::text,8));
  if second_result->>'member_id'<>fixture_member_id::text
     or (select membership_status from public.members where id=fixture_member_id)<>'active'
     or (select count(*) from public.membership_history
      where member_id=fixture_member_id and event_type='expired')<>2
     or (select count(*) from public.membership_history
      where member_id=fixture_member_id and event_type='renewal')<>2
     or (select count(*) from public.sales where sales.member_id=fixture_member_id)<>2 then
    raise exception 'Second renewal did not preserve both histories and sales';
  end if;
  raise notice 'Admin RPC renewal, repeated expiry, archive history, and sales preservation passed';
end;
$test$;
rollback;

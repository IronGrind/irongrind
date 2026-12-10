-- Synthetic fixture checks; every write is rolled back.
begin;
do $test$
declare staff_user uuid:=gen_random_uuid(); session_id uuid:=gen_random_uuid(); operator_id uuid;
  member_user uuid:=gen_random_uuid(); member_session uuid:=gen_random_uuid();
  admin_user uuid:=gen_random_uuid(); admin_session uuid:=gen_random_uuid(); claim_user uuid:=gen_random_uuid();
  member_id uuid; plan_id uuid; test_product_id uuid; expired_id uuid;
  sale_result jsonb; scan_result jsonb; review_result jsonb; request_id uuid;
  start_day date:=(now() at time zone 'Asia/Manila')::date;
begin
  insert into auth.users(id,email) values(staff_user,'staff-fixture-'||staff_user||'@example.test');
  insert into public.authorized_accounts(auth_user_id,full_name,username,role)
    values(staff_user,'Test Staff','fixture_'||left(staff_user::text,8),'staff') returning id into operator_id;
  insert into auth.sessions(id,user_id) values(session_id,staff_user);
  insert into public.activity_logs(actor_auth_user_id,action,entity_type,entity_id,details)
    values(staff_user,'test_session','website_session_state',staff_user,jsonb_build_object('session_id',session_id));
  perform set_config('request.jwt.claim.sub',staff_user::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',staff_user,'session_id',session_id,'aal','aal1')::text,true);
  if not public.current_account_session_is_active() then raise exception 'Staff fixture session inactive'; end if;

  insert into public.products(name,category,selling_price,stock_unit,sale_unit,is_active,promo_price,promo_starts_at,promo_ends_at)
    values('Test Product','merchandise',10,'item','item',true,8,now()-interval '1 day',now()+interval '1 day')
    returning products.id into test_product_id;
  insert into public.product_batches(product_id,stock_quantity,expiry_date)
    values(test_product_id,5,start_day+1);
  sale_result:=public.record_walk_in_sale('IG-TEST-'||test_product_id,'Fixture Customer',test_product_id,1,'item');
  if (select sum(stock_quantity) from public.product_batches b where b.product_id=test_product_id)<>4
     or (select sum(quantity*unit_price-discount_amount) from public.sale_items where sale_id=(sale_result->>'id')::uuid)<>8 then
    raise exception 'Stock or promo sale mismatch'; end if;
  insert into public.products(name,category,selling_price,stock_unit,sale_unit,is_active)
    values('Expired Test Product','merchandise',10,'item','item',true) returning products.id into expired_id;
  insert into public.product_batches(product_id,stock_quantity,expiry_date)
    values(expired_id,5,start_day-1);
  begin
    perform public.record_walk_in_sale('IG-TEST-'||expired_id,'Fixture Customer',expired_id,1,'item');
    raise exception 'Expired product sale incorrectly succeeded';
  exception when others then
    if sqlerrm not like '%expired%' then raise; end if;
  end;
  if (select sum(stock_quantity) from public.product_batches b where b.product_id=expired_id)<>5 then raise exception 'Expired stock changed'; end if;

  select id into plan_id from public.membership_plans where name='Monthly';
  insert into public.members(full_name,email,application_status,applied_at,reviewed_at,reviewed_by,plan_id,start_date,expiry_date,membership_status)
    values('Test Scanner Member','scanner-fixture-'||gen_random_uuid()||'@example.test','approved',now(),now(),operator_id,plan_id,start_day,start_day+30,'active')
    returning members.id into member_id;
  scan_result:=public.record_attendance_scan('IRONGRIND|'||member_id,gen_random_uuid());
  if scan_result->>'action'<>'check_in' then raise exception 'Attendance check-in failed'; end if;
  scan_result:=public.record_attendance_scan('IRONGRIND|'||member_id,gen_random_uuid());
  if scan_result->>'action'<>'duplicate' then raise exception 'Attendance duplicate protection failed'; end if;

  insert into auth.users(id,email) values(member_user,'request-fixture-'||member_user||'@example.test');
  insert into auth.sessions(id,user_id) values(member_session,member_user);
  insert into public.activity_logs(actor_auth_user_id,action,entity_type,entity_id,details)
    values(member_user,'test_session','website_session_state',member_user,jsonb_build_object('session_id',member_session));
  insert into public.members(auth_user_id,full_name,email,application_status,applied_at,reviewed_at,reviewed_by,
    plan_id,start_date,expiry_date,membership_status)
    values(member_user,'Test Request Member','request-fixture-'||member_user||'@example.test',
      'approved',now(),now(),operator_id,plan_id,start_day,start_day+30,'active') returning members.id into member_id;
  perform set_config('request.jwt.claim.sub',member_user::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',member_user,'session_id',member_session,'aal','aal1')::text,true);
  request_id:=public.submit_member_membership_request('renewal','Half Month');
  perform set_config('request.jwt.claim.sub',staff_user::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',staff_user,'session_id',session_id,'aal','aal1')::text,true);
  review_result:=public.review_membership_request(request_id,'approved');
  if review_result->>'status'<>'approved' or
     (select request_status from public.membership_history where id=request_id)<>'approved' or
     (select reviewed_by from public.membership_history where id=request_id) is distinct from operator_id or
     (select p.name from public.members m join public.membership_plans p on p.id=m.plan_id where m.id=member_id)<>'Half Month' then
    raise exception 'Renewal approval failed'; end if;
  perform set_config('request.jwt.claim.sub',member_user::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',member_user,'session_id',member_session,'aal','aal1')::text,true);
  request_id:=public.submit_member_membership_request('plan_change','Monthly');
  perform set_config('request.jwt.claim.sub',staff_user::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',staff_user,'session_id',session_id,'aal','aal1')::text,true);
  review_result:=public.review_membership_request(request_id,'rejected');
  if review_result->>'status'<>'rejected' or
     (select request_status from public.membership_history where id=request_id)<>'rejected' or
     (select reviewed_by from public.membership_history where id=request_id) is distinct from operator_id or
     (select p.name from public.members m join public.membership_plans p on p.id=m.plan_id where m.id=member_id)<>'Half Month' then
    raise exception 'Plan-change rejection failed'; end if;

  insert into public.members(full_name,email,application_status,plan_id,emergency_name,emergency_mobile,profile_details)
    values('Test Pending Member','pending-fixture-'||gen_random_uuid()||'@example.test','pending',plan_id,
      'Fixture Contact','9000000000',
      jsonb_build_object('requested_price',700,'height','170',
        'fitness_goals',jsonb_build_array('strength'),'age',25,
        'signature_path','test-signature-path',
        'requested_start_date',start_day::text,
        'requested_expiry_date',(start_day+30)::text))
    returning members.id into member_id;
  if not exists(select 1 from public.members where id=member_id and emergency_name='Fixture Contact'
      and emergency_mobile='9000000000' and height=170 and fitness_goals=array['strength']::text[]
      and requested_price=700 and signature_path='test-signature-path'
      and requested_start_date=start_day
      and requested_expiry_date=start_day+30
      and profile_details='{}'::jsonb) then
    raise exception 'Typed member profile bridge or JSON cleanup failed'; end if;
  review_result:=public.review_registration_member_request(member_id,'approved');
  if review_result->>'status'<>'approved' or review_result->>'sale_id' is null or
     (select application_status from public.members where id=member_id)<>'approved' then
    raise exception 'Registration approval failed'; end if;
  insert into public.members(full_name,email,application_status,plan_id)
    values('Test Rejected Member','rejected-fixture-'||gen_random_uuid()||'@example.test','pending',plan_id)
    returning members.id into member_id;
  review_result:=public.review_registration_member_request(member_id,'rejected');
  if review_result->>'status'<>'rejected' or review_result->>'sale_id' is not null or
     (select application_status from public.members where id=member_id)<>'rejected' then
    raise exception 'Registration rejection failed'; end if;
  insert into auth.users(id,email) values(admin_user,'admin-fixture-'||admin_user||'@example.test');
  insert into public.authorized_accounts(auth_user_id,full_name,username,role)
    values(admin_user,'Test Administrator','admin_fixture_'||left(admin_user::text,8),'admin');
  insert into auth.sessions(id,user_id) values(admin_session,admin_user);
  insert into auth.users(id,email,email_confirmed_at)
    values(claim_user,'claim-fixture-'||claim_user||'@example.test',now());
  insert into public.members(full_name,email,application_status)
    values('Claim Fixture Member','claim-fixture-'||claim_user||'@example.test','pending')
    returning members.id into member_id;
  perform set_config('request.jwt.claim.sub',admin_user::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',admin_user,'session_id',admin_session,'aal','aal2')::text,true);
  if not public.admin_link_existing_member_auth(member_id,claim_user) or
     (select auth_user_id from public.members where id=member_id)<>claim_user then
    raise exception 'Verified manual member link failed'; end if;
  raise notice 'Rollback-only stock, expiry, promo, attendance, membership review, and verified account-link tests passed';
end;
$test$;
rollback;

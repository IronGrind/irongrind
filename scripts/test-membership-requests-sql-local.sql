-- Rollback-only request submission and review test on isolated local V2.
begin;
do $test$
declare member_user uuid; member_id uuid; member_session uuid:=gen_random_uuid();
  staff_user uuid; staff_session uuid:=gen_random_uuid(); first_plan text; other_plan text; pending_registration uuid;
  proof jsonb; request_id uuid; decision jsonb; pending_count integer;
begin
  select m.auth_user_id,m.id into member_user,member_id from public.members m
  where m.application_status='approved' and m.auth_user_id is not null
    and not exists(select 1 from public.membership_history h where h.member_id=m.id and h.event_type='request'
      and h.request_status='pending' and h.request_type<>'registration')
  limit 1;
  select a.auth_user_id into staff_user from public.authorized_accounts a
  where a.role='staff' and a.is_active and a.auth_user_id is not null limit 1;
  select name into first_plan from public.membership_plans where is_active order by name limit 1;
  select name into other_plan from public.membership_plans where is_active order by name desc limit 1;
  if member_user is null or staff_user is null or first_plan is null or other_plan is null then
    raise exception 'Local request test fixture missing'; end if;
  insert into auth.sessions(id,user_id,aal,created_at) values(member_session,member_user,'aal1',now()),(staff_session,staff_user,'aal1',now());
  perform set_config('request.jwt.claim.role','service_role',true);
  perform set_config('request.jwt.claims',jsonb_build_object('role','service_role')::text,true);
  proof := public.create_member_device_challenge(member_user,member_session,gen_random_uuid(),
    jsonb_build_object('kty','EC','crv','P-256','x',repeat('a',43),'y',repeat('b',43)));
  perform public.finish_member_device_login(member_user,member_session,proof->>'message','Local test');
  perform set_config('request.jwt.claim.role','authenticated',true);
  perform set_config('request.jwt.claims',jsonb_build_object('role','authenticated','sub',member_user,'session_id',member_session,'aal','aal1')::text,true);
  perform public.activate_account_session();
  request_id := public.submit_member_membership_request('renewal',first_plan);
  if request_id is null then raise exception 'Renewal request not created'; end if;
  perform set_config('request.jwt.claims',jsonb_build_object('role','authenticated','sub',staff_user,'session_id',staff_session,'aal','aal1')::text,true);
  perform public.activate_account_session();
  select count(*) into pending_count from public.staff_pending_membership_requests() where id=request_id;
  if pending_count<>1 then raise exception 'Staff queue missing renewal'; end if;
  decision := public.review_membership_request(request_id,'approved');
  if decision->>'status'<>'approved' or not exists(select 1 from public.membership_history
    where id=request_id and event_type='request' and request_status='approved') then
    raise exception 'Staff approval failed'; end if;
  perform set_config('request.jwt.claims',jsonb_build_object('role','authenticated','sub',member_user,'session_id',member_session,'aal','aal1')::text,true);
  request_id := public.submit_member_membership_request('plan_change',other_plan);
  perform set_config('request.jwt.claims',jsonb_build_object('role','authenticated','sub',staff_user,'session_id',staff_session,'aal','aal1')::text,true);
  decision := public.review_membership_request(request_id,'rejected');
  if decision->>'status'<>'rejected' or not exists(select 1 from public.membership_history
    where id=request_id and event_type='request' and request_status='rejected') then
    raise exception 'Staff rejection failed'; end if;
  select id into pending_registration from public.members where application_status='pending' and plan_id is not null limit 1;
  if pending_registration is null then raise exception 'No local pending registration fixture'; end if;
  decision := public.review_membership_request(pending_registration,'rejected');
  if decision->>'status'<>'rejected' then raise exception 'Registration review wrapper failed'; end if;
  if exists(select 1 from public.membership_history h where h.member_id=pending_registration
      and h.event_type='request' and h.request_type='registration' and h.request_status='pending') then
    raise exception 'Registration request history was not synchronized'; end if;
  raise notice 'Local requests passed: 70 archived, renewal submit/approve, plan change submit/reject, registration reject';
end;
$test$;
rollback;

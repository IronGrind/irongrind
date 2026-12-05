-- Run only on an isolated local V2 restore; every fixture is rolled back.
begin;
do $test$
declare
  member_user uuid;
  first_session uuid := gen_random_uuid();
  second_session uuid := gen_random_uuid();
  first_key jsonb := jsonb_build_object('kty','EC','crv','P-256','x',repeat('a',43),'y',repeat('b',43));
  second_key jsonb := jsonb_build_object('kty','EC','crv','P-256','x',repeat('c',43),'y',repeat('d',43));
  challenge_one jsonb;
  challenge_two jsonb;
  outcome jsonb;
  request_id uuid;
begin
  select m.auth_user_id into member_user from public.members m
  where m.application_status='approved' and m.auth_user_id is not null
    and not exists(select 1 from public.activity_logs l where l.entity_type='website_session_state' and l.entity_id=m.auth_user_id)
  limit 1;
  if member_user is null then raise exception 'No local approved linked member fixture'; end if;
  insert into auth.sessions(id,user_id,aal) values(first_session,member_user,'aal1'),(second_session,member_user,'aal1');
  perform set_config('request.jwt.claim.role','service_role',true);
  perform set_config('request.jwt.claims',jsonb_build_object('role','service_role')::text,true);
  challenge_one := public.create_member_device_challenge(member_user,first_session,gen_random_uuid(),first_key);
  outcome := public.finish_member_device_login(member_user,first_session,challenge_one->>'message','First test browser');
  if outcome->>'status'<>'authorized' then raise exception 'First browser: %',outcome; end if;
  perform set_config('request.jwt.claim.role','authenticated',true);
  perform set_config('request.jwt.claims',jsonb_build_object('role','authenticated','sub',member_user,'session_id',first_session,'aal','aal1')::text,true);
  perform public.activate_account_session();
  perform set_config('request.jwt.claim.role','service_role',true);
  perform set_config('request.jwt.claims',jsonb_build_object('role','service_role')::text,true);
  challenge_two := public.create_member_device_challenge(member_user,second_session,gen_random_uuid(),second_key);
  outcome := public.finish_member_device_login(member_user,second_session,challenge_two->>'message','Second test browser');
  if outcome->>'status'<>'pending' then raise exception 'Second browser before approval: %',outcome; end if;
  perform set_config('request.jwt.claim.role','authenticated',true);
  perform set_config('request.jwt.claims',jsonb_build_object('role','authenticated','sub',member_user,'session_id',first_session,'aal','aal1')::text,true);
  select id into request_id from public.list_member_device_approvals();
  if request_id is null then raise exception 'No approval shown to first browser'; end if;
  perform public.decide_member_device_approval(request_id,true);
  perform set_config('request.jwt.claim.role','service_role',true);
  perform set_config('request.jwt.claims',jsonb_build_object('role','service_role')::text,true);
  outcome := public.finish_member_device_login(member_user,second_session,challenge_two->>'message','Second test browser');
  if outcome->>'status'<>'authorized' then raise exception 'Second browser after approval: %',outcome; end if;
  perform set_config('request.jwt.claim.role','authenticated',true);
  perform set_config('request.jwt.claims',jsonb_build_object('role','authenticated','sub',member_user,'session_id',second_session,'aal','aal1')::text,true);
  perform public.activate_account_session();
  raise notice 'Local device test passed: first trusted, second pending, first approved, second activated';
end;
$test$;
rollback;

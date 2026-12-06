-- Rollback-only checks for the V2 identity corrections and renamed schema.
begin;
do $test$
declare admin_user uuid:=gen_random_uuid(); admin_session uuid:=gen_random_uuid();
  pairing jsonb; settings jsonb;
begin
  if (select count(*) from public.members)<>58
     or (select count(*) from public.member_archive)<>58
     or (select count(*) from public.attendance)<>27
     or (select count(*) from public.sales)<>97
     or (select count(*) from public.membership_history)<>140
     or (select count(*) from public.report_sources)<>22 then
    raise exception 'Imported row counts changed';
  end if;
  if exists(select 1 from public.members where id in
      ('392262fc-d6c2-4139-a03e-a3c83d020961',
       'de02c9dd-fa8b-4399-801a-dc0c02842b5d',
       '650b9e72-29f0-4d1d-aba1-0a2236aa3ec3') and email is not null)
     or not exists(select 1 from public.members where id='197e816f-c76b-442d-8274-1a83500dd8d1'
       and username='roshe2')
     or not exists(select 1 from public.member_archive where member_id='392262fc-d6c2-4139-a03e-a3c83d020961'
       and original_email='anajeanseripa14@gmail.com')
     or not exists(select 1 from public.member_archive where member_id='197e816f-c76b-442d-8274-1a83500dd8d1'
       and original_username='juan') then
    raise exception 'Identity correction or archive preservation failed';
  end if;
  begin
    update public.members set email='jmbi001122@gmail.com'
      where id='de02c9dd-fa8b-4399-801a-dc0c02842b5d';
    raise exception 'Duplicate member email unexpectedly succeeded';
  exception when unique_violation then null;
  end;
  begin
    update public.members set username='juan'
      where id='197e816f-c76b-442d-8274-1a83500dd8d1';
    raise exception 'Duplicate member username unexpectedly succeeded';
  exception when unique_violation then null;
  end;
  if (select count(*) from pg_indexes where schemaname='public' and tablename='staff_accounts'
      and indexdef like '%UNIQUE%' and indexdef like '%lower(btrim(%')<2
     or exists(select 1 from information_schema.columns where table_schema='public'
       and table_name='products' and column_name='product_id')
     or not exists(select 1 from information_schema.columns where table_schema='public'
       and table_name='products' and column_name='id')
     or exists(select 1 from information_schema.columns where table_schema='public'
       and table_name='members' and column_name='emergency_contact') then
    raise exception 'Index or column rename check failed';
  end if;

  insert into auth.users(id,email) values(admin_user,'rename-fixture-'||admin_user||'@example.test');
  insert into public.staff_accounts(auth_user_id,full_name,username,role)
    values(admin_user,'Rename Test Admin','rename_'||left(admin_user::text,8),'admin');
  insert into auth.sessions(id,user_id) values(admin_session,admin_user);
  insert into public.activity_logs(actor_auth_user_id,action,entity_type,entity_id,details)
    values(admin_user,'test_session','website_session_state',admin_user,
      jsonb_build_object('session_id',admin_session));
  perform set_config('request.jwt.claim.sub',admin_user::text,true);
  perform set_config('request.jwt.claims',
    jsonb_build_object('sub',admin_user,'session_id',admin_session,'aal','aal2')::text,true);
  settings:=public.get_mobile_attendance_pairing_settings();
  if (settings->>'max_pairs')::integer<>2 then raise exception 'Scanner settings failed'; end if;
  pairing:=public.create_mobile_attendance_scan_session(true);
  if pairing->>'session_id' is null
     or not exists(select 1 from public.scanner_devices
       where id=(pairing->>'session_id')::uuid and pairing_status='pending')
     or not public.validate_mobile_attendance_scan_session(
       (pairing->>'session_id')::uuid,pairing->>'token') then
    raise exception 'Scanner device pairing failed';
  end if;
  raise notice 'Identity, archive, indexes, product key, and scanner RPC checks passed';
end;
$test$;
rollback;

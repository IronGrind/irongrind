-- Rollback-only checks for the V2 identity corrections and renamed schema.
begin;
do $test$
declare admin_user uuid:=gen_random_uuid(); admin_session uuid:=gen_random_uuid();
  member_user uuid:=gen_random_uuid(); fixture_member_id uuid; plan_row public.membership_plans%rowtype;
  business_day date:=(now() at time zone 'Asia/Manila')::date;
  pairing jsonb; settings jsonb; registered jsonb; charge numeric;
begin
  if (select count(*) from public.members)<>58
     or (select count(*) from public.member_archives)<>58
     or (select count(*) from public.attendance)<>27
     or (select count(*) from public.sales)<>97
     or (select count(*) from public.membership_history)<>140
     or (select coalesce(sum(jsonb_array_length(source_links)),0) from public.reports)<>22 then
    raise exception 'Imported row counts changed';
  end if;
  if exists(select 1 from public.members where id in
      ('392262fc-d6c2-4139-a03e-a3c83d020961',
       'de02c9dd-fa8b-4399-801a-dc0c02842b5d',
       '650b9e72-29f0-4d1d-aba1-0a2236aa3ec3') and email is not null)
     or not exists(select 1 from public.members where id='197e816f-c76b-442d-8274-1a83500dd8d1'
       and username='roshe2')
     or not exists(select 1 from public.member_archives where member_id='392262fc-d6c2-4139-a03e-a3c83d020961'
       and original_email='anajeanseripa14@gmail.com')
     or not exists(select 1 from public.member_archives where member_id='197e816f-c76b-442d-8274-1a83500dd8d1'
       and original_username='juan') then
    raise exception 'Identity correction or archive preservation failed';
  end if;
  if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace
      where n.nspname='public' and c.relname in ('archives','member_archive')
        and c.relkind in ('r','v'))
     or not exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace
      where n.nspname='public' and c.relname='member_archives' and c.relkind='r') then
    raise exception 'More than one member archive relation is visible';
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
  if (select count(*) from pg_indexes where schemaname='public' and tablename='authorized_accounts'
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
  insert into public.authorized_accounts(auth_user_id,full_name,username,role)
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
     or not exists(select 1 from public.devices
       where id=(pairing->>'session_id')::uuid and pairing_status='pending')
     or not public.validate_mobile_attendance_scan_session(
       (pairing->>'session_id')::uuid,pairing->>'token') then
    raise exception 'Scanner device pairing failed';
  end if;
  select * into plan_row from public.membership_plans where is_active order by name limit 1;
  if plan_row.id is null then raise exception 'No active plan for registration fixture'; end if;
  charge:=case when plan_row.promo_price is not null
      and now()>=plan_row.promo_starts_at and now()<plan_row.promo_ends_at
    then plan_row.promo_price else plan_row.price end;
  insert into auth.users(id,email)
    values(member_user,'new-member-fixture-'||member_user||'@example.test');
  registered:=public.create_member_and_sale_with_actor(admin_user,
    jsonb_build_object('auth_user_id',member_user,'email','new-member-fixture-'||member_user||'@example.test',
      'full_name','Renamed Schema Member','mobile','09123456789','plan',plan_row.name,
      'plan_price',charge,'start_date',business_day,
      'expiry_date',business_day+plan_row.duration_days,
      'emergency_contact',jsonb_build_object('name','Fixture Contact',
        'relationship','Sibling','contact','09998887777'),
      'fitness_goals',jsonb_build_array('Strength')),'IG-RENAME-TEST');
  fixture_member_id:=(registered->>'member_id')::uuid;
  if fixture_member_id is null or not exists(select 1 from public.members m where m.id=fixture_member_id
      and m.emergency_name='Fixture Contact' and m.emergency_relationship='Sibling'
      and m.emergency_mobile='09998887777' and m.fitness_goals=array['Strength']::text[])
     or not exists(select 1 from public.sales s where s.member_id=fixture_member_id) then
    raise exception 'Counter registration did not write typed details and linked sale';
  end if;
  raise notice 'Identity, archive, indexes, product key, scanner, and counter registration checks passed';
end;
$test$;
rollback;

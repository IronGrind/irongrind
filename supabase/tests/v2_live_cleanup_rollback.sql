-- One-statement, rollback-only check suitable for Supabase db query --file.
-- Every fixture write occurs inside a caught subtransaction.
do $audit$
declare
  admin_auth uuid; staff_auth uuid; member_auth uuid;
  account_id uuid; member_id uuid; history_id uuid; request_id uuid;
  sale_id uuid; sale_item_id uuid; product_id uuid; attendance_id uuid;
  plan_id uuid; report_id uuid; fixture_member_id uuid;
  before_reports integer; before_members integer; denied boolean;
  today date := (now() at time zone 'Asia/Manila')::date;
begin
  select auth_user_id into admin_auth from public.authorized_accounts
    where role='admin' and auth_user_id is not null limit 1;
  select auth_user_id into staff_auth from public.authorized_accounts
    where role='staff' and auth_user_id is not null limit 1;
  select auth_user_id into member_auth from public.members
    where auth_user_id is not null limit 1;
  select id into account_id from public.authorized_accounts
    where auth_user_id=admin_auth;
  select id into member_id from public.members limit 1;
  select id into history_id from public.membership_history limit 1;
  select id into request_id from public.membership_history
    where event_type='request' limit 1;
  select si.id,si.sale_id,si.product_id into sale_item_id,sale_id,product_id
    from public.sale_items si where si.product_id is not null limit 1;
  select id into attendance_id from public.attendance limit 1;
  select id into plan_id from public.membership_plans where is_active limit 1;
  if admin_auth is null or staff_auth is null or member_auth is null
     or account_id is null or member_id is null or history_id is null
     or request_id is null or sale_item_id is null or sale_id is null
     or product_id is null or attendance_id is null or plan_id is null then
    raise exception 'Live test prerequisites are incomplete';
  end if;
  select count(*) into before_reports from public.reports;
  select count(*) into before_members from public.members;
  if (select count(*) from public.member_archives a join public.members m
      on m.id=a.member_id
      where a.profile_details_before_cleanup is not null) <> 58
     or (select count(*) from public.members
         where profile_details='{}'::jsonb) <> 58 then
    raise exception 'Member archive copies or normalized profiles are incomplete';
  end if;
  begin
    perform set_config('request.jwt.claim.sub',admin_auth::text,true);
    perform set_config('request.jwt.claims',
      jsonb_build_object('sub',admin_auth,'aal','aal2')::text,true);

    report_id := public.record_generated_report('sales','Audit',today,today,
      '{}'::jsonb,'preview',1,jsonb_build_array(jsonb_build_object(
        'databaseId',sale_id,'memberId',member_id,'lineItems',
        jsonb_build_array(jsonb_build_object('productId',product_id)))));
    if (select jsonb_array_length(source_links) from public.reports
        where id=report_id) <> 3 then
      raise exception 'Sales report links failed';
    end if;
    report_id := public.record_generated_report('sale-items','Audit',today,today,
      '{}'::jsonb,'preview',1,jsonb_build_array(jsonb_build_object(
        'sale_database_id',sale_id,'sale_item_id',sale_item_id,
        'product_id',product_id,'member_id',member_id)));
    if (select jsonb_array_length(source_links) from public.reports
        where id=report_id) <> 4 then
      raise exception 'Sale-item report links failed';
    end if;
    report_id := public.record_generated_report('members','Audit',today,today,
      '{}'::jsonb,'preview',1,
      jsonb_build_array(jsonb_build_object('id',member_id)));
    if (select jsonb_array_length(source_links) from public.reports
        where id=report_id) <> 1 then
      raise exception 'Member report link failed';
    end if;
    report_id := public.record_generated_report('attendance','Audit',today,today,
      '{}'::jsonb,'preview',1,
      jsonb_build_array(jsonb_build_object('id',attendance_id)));
    if (select jsonb_array_length(source_links) from public.reports
        where id=report_id) <> 0 then
      raise exception 'Attendance report added an unsupported source type';
    end if;
    report_id := public.record_generated_report('membership-history','Audit',today,
      today,'{}'::jsonb,'preview',1,
      jsonb_build_array(jsonb_build_object('id',history_id,'memberId',member_id)));
    if not exists(select from public.reports r,
      jsonb_array_elements(r.source_links) as link(item)
      where r.id=report_id and link.item->>'source_type'='membership_history'
        and link.item->>'source_id'=history_id::text) then
      raise exception 'Membership-history report link failed';
    end if;
    report_id := public.record_generated_report('membership-applications','Audit',
      today,today,'{}'::jsonb,'preview',1,
      jsonb_build_array(jsonb_build_object('id',request_id,'memberId',member_id)));
    if not exists(select from public.reports r,
      jsonb_array_elements(r.source_links) as link(item)
      where r.id=report_id and link.item->>'source_type'='membership_history'
        and link.item->>'source_id'=request_id::text) then
      raise exception 'Membership application report link failed';
    end if;

    begin
      update public.reports set source_links=jsonb_build_array(
        jsonb_build_object('source_type','sale',
          'source_id',gen_random_uuid()::text)) where id=report_id;
      raise exception 'A nonexistent report source was accepted';
    exception when foreign_key_violation then null;
    end;
    begin
      update public.reports set source_links=jsonb_build_array(
        jsonb_build_object('source_type','sale','source_id','invalid'))
        where id=report_id;
      raise exception 'A malformed report source was accepted';
    exception when check_violation then null;
    end;

    insert into public.members(full_name,application_status,plan_id,
      profile_details)
    values('Rollback test member','pending',plan_id,
      jsonb_build_object('requested_price',500,
        'requested_start_date',today::text,
        'requested_expiry_date',(today+30)::text,
        'signature_path','rollback-test')) returning id into fixture_member_id;
    if not exists(select from public.members where id=fixture_member_id
        and requested_price=500 and requested_start_date=today
        and requested_expiry_date=today+30
        and signature_path='rollback-test'
        and profile_details='{}'::jsonb) then
      raise exception 'Registration field normalization failed';
    end if;

    denied := false;
    perform set_config('request.jwt.claim.sub',staff_auth::text,true);
    perform set_config('request.jwt.claims',
      jsonb_build_object('sub',staff_auth,'aal','aal1')::text,true);
    begin
      perform public.record_generated_report('members','Audit',today,today,
        '{}'::jsonb,'preview',0,'[]'::jsonb);
    exception when others then
      if sqlerrm='Verified administrator access required' then denied:=true;
      else raise; end if;
    end;
    if not denied then raise exception 'Staff could save an admin report'; end if;

    denied := false;
    perform set_config('request.jwt.claim.sub',member_auth::text,true);
    perform set_config('request.jwt.claims',
      jsonb_build_object('sub',member_auth,'aal','aal1')::text,true);
    begin
      perform public.record_generated_report('members','Audit',today,today,
        '{}'::jsonb,'preview',0,'[]'::jsonb);
    exception when others then
      if sqlerrm='Verified administrator access required' then denied:=true;
      else raise; end if;
    end;
    if not denied then raise exception 'Member could save an admin report'; end if;

    raise exception 'Rollback successful audit fixtures' using errcode='PT999';
  exception when sqlstate 'PT999' then null;
  end;
  if (select count(*) from public.reports) <> before_reports
     or (select count(*) from public.members) <> before_members then
    raise exception 'Audit test fixtures were not rolled back';
  end if;
  raise notice 'Live-compatible report and member checks passed; fixtures rolled back';
end;
$audit$;

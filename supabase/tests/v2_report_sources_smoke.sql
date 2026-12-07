-- Embedded report links and report RPC; all fixture writes roll back.
begin;
do $test$
declare
  v_operator_id uuid; v_sale_id uuid; v_sale_item_id uuid;
  v_product_id uuid; v_member_id uuid; v_history_id uuid;
  v_attendance_id uuid;
  v_admin_user uuid := gen_random_uuid(); v_report_id uuid; v_rows jsonb;
  v_links jsonb;
  report_day date := (now() at time zone 'Asia/Manila')::date;
begin
  if to_regclass('public.report_sources') is not null then
    raise exception 'The old report_sources table still exists';
  end if;
  if (select count(*) from public.reports) <> 12
     or (select coalesce(sum(jsonb_array_length(source_links)),0)
         from public.reports) <> 22 then
    raise exception 'Historical reports or embedded links changed';
  end if;

  select id into v_operator_id from public.authorized_accounts limit 1;
  select id into v_sale_id from public.sales limit 1;
  select id into v_sale_item_id from public.sale_items limit 1;
  select id into v_product_id from public.products limit 1;
  select id into v_member_id from public.members limit 1;
  select id into v_history_id from public.membership_history limit 1;
  select id into v_attendance_id from public.attendance limit 1;
  if v_operator_id is null or v_sale_id is null or v_sale_item_id is null
      or v_history_id is null or v_attendance_id is null or
      v_product_id is null or v_member_id is null then
    raise exception 'Local data fixture is incomplete';
  end if;

  insert into public.reports(report_type,period_start,period_end,generated_by,legacy_details)
  values('sales',report_day,report_day,v_operator_id,
    jsonb_build_object('report_data',jsonb_build_array(
      jsonb_build_object('databaseId',v_sale_id))))
  returning id into v_report_id;
  select source_links into v_links from public.reports where id=v_report_id;
  if jsonb_array_length(v_links) <> 1 or not
      (v_links @> jsonb_build_array(jsonb_build_object(
        'source_type','sale','source_id',v_sale_id::text))) then
    raise exception 'Exact sale source link failed';
  end if;
  begin
    insert into public.reports(report_type,period_start,period_end,generated_by,legacy_details)
      values('sales',report_day,report_day,v_operator_id,
        jsonb_build_object('report_data',jsonb_build_array(
          jsonb_build_object('databaseId',gen_random_uuid()))));
    raise exception 'Missing sale source was accepted';
  exception when foreign_key_violation then null;
  end;

  insert into public.reports(report_type,period_start,period_end,generated_by,legacy_details)
  values('inventory',report_day,report_day,v_operator_id,
    jsonb_build_object('report_data',jsonb_build_array(
      jsonb_build_object('id',v_product_id))))
  returning id into v_report_id;
  select source_links into v_links from public.reports where id=v_report_id;
  if not (v_links @> jsonb_build_array(jsonb_build_object(
      'source_type','product','source_id',v_product_id::text))) then
    raise exception 'Exact product source link failed';
  end if;

  insert into public.reports(report_type,period_start,period_end,generated_by,legacy_details)
  values('members',report_day,report_day,v_operator_id,
    jsonb_build_object('report_data',jsonb_build_array(
      jsonb_build_object('id',v_member_id))))
  returning id into v_report_id;
  select source_links into v_links from public.reports where id=v_report_id;
  if not (v_links @> jsonb_build_array(jsonb_build_object(
      'source_type','member','source_id',v_member_id::text))) then
    raise exception 'Exact member source link failed';
  end if;

  insert into public.reports(report_type,period_start,period_end,generated_by,legacy_details)
  values('sales',report_day,report_day,v_operator_id,
    jsonb_build_object('report_data',jsonb_build_array(jsonb_build_object(
      'databaseId',v_sale_id,'memberId',v_member_id,
      'lineItems',jsonb_build_array(jsonb_build_object('productId',v_product_id))))))
  returning id into v_report_id;
  select source_links into v_links from public.reports where id=v_report_id;
  if jsonb_array_length(v_links) <> 3 then
    raise exception 'Related sale, member, and product links failed';
  end if;

  insert into public.reports(report_type,period_start,period_end,generated_by,legacy_details)
  values('sale-items',report_day,report_day,v_operator_id,
    jsonb_build_object('report_data',jsonb_build_array(jsonb_build_object(
      'sale_database_id',v_sale_id,'sale_item_id',v_sale_item_id,
      'product_id',v_product_id,'member_id',v_member_id))))
  returning id into v_report_id;
  select source_links into v_links from public.reports where id=v_report_id;
  if jsonb_array_length(v_links) <> 4 then
    raise exception 'Sale-item report links failed';
  end if;

  insert into auth.users(id,email)
    values(v_admin_user,'report-fixture-'||v_admin_user||'@example.test');
  insert into public.authorized_accounts(auth_user_id,full_name,username,role)
    values(v_admin_user,'Report Fixture Admin',
      'report_fixture_'||left(v_admin_user::text,8),'admin');
  perform set_config('request.jwt.claim.sub',v_admin_user::text,true);
  perform set_config('request.jwt.claims',
    jsonb_build_object('sub',v_admin_user,'aal','aal2')::text,true);
  v_rows := jsonb_build_array(jsonb_build_object('databaseId',v_sale_id,
    'memberId',v_member_id,'lineItems',
    jsonb_build_array(jsonb_build_object('productId',v_product_id))));
  v_report_id := public.record_generated_report('sales','Today',
    report_day,report_day,'{}'::jsonb,'preview',1,v_rows);
  select source_links into v_links from public.reports where id=v_report_id;
  if jsonb_array_length(v_links) <> 3 or not exists(
      select 1 from public.reports r where r.id=v_report_id
        and r.legacy_details->'report_data'=v_rows) then
    raise exception 'Report RPC did not save sale, product, and member links';
  end if;
  v_rows := jsonb_build_array(jsonb_build_object(
    'sale_database_id',v_sale_id,'sale_item_id',v_sale_item_id,
    'product_id',v_product_id,'member_id',v_member_id));
  v_report_id := public.record_generated_report('sale-items','Today',
    report_day,report_day,'{}'::jsonb,'preview',1,v_rows);
  if (select jsonb_array_length(source_links) from public.reports
      where id=v_report_id) <> 4 then
    raise exception 'Sale-item report RPC links failed';
  end if;
  v_report_id := public.record_generated_report('members','Today',
    report_day,report_day,'{}'::jsonb,'preview',1,
    jsonb_build_array(jsonb_build_object('id',v_member_id)));
  if (select jsonb_array_length(source_links) from public.reports
      where id=v_report_id) <> 1 then
    raise exception 'Member report RPC link failed';
  end if;
  v_report_id := public.record_generated_report('attendance','Today',
    report_day,report_day,'{}'::jsonb,'preview',1,
    jsonb_build_array(jsonb_build_object('id',v_attendance_id)));
  if (select jsonb_array_length(source_links) from public.reports
      where id=v_report_id) <> 0 then
    raise exception 'Attendance report unexpectedly created a source link';
  end if;
  v_rows := jsonb_build_array(jsonb_build_object('id',v_history_id,
    'memberId',v_member_id));
  v_report_id := public.record_generated_report('membership-history','Today',
    report_day,report_day,'{}'::jsonb,'preview',1,v_rows);
  select source_links into v_links from public.reports where id=v_report_id;
  if jsonb_array_length(v_links) <> 2 or not
      (v_links @> jsonb_build_array(jsonb_build_object(
        'source_type','membership_history','source_id',v_history_id::text))) then
    raise exception 'Membership-history report links failed';
  end if;
  v_report_id := public.record_generated_report('membership-applications','Today',
    report_day,report_day,'{}'::jsonb,'preview',1,v_rows);
  select source_links into v_links from public.reports where id=v_report_id;
  if jsonb_array_length(v_links) <> 2 then
    raise exception 'Membership-application history links failed';
  end if;
  begin
    update public.reports set source_links=jsonb_build_array(jsonb_build_object(
      'source_type','member','source_id',gen_random_uuid()::text))
      where id=v_report_id;
    raise exception 'Missing member source was accepted';
  exception when foreign_key_violation then null;
  end;
  begin
    update public.reports set source_links=jsonb_build_array(jsonb_build_object(
      'source_type','member','source_id','not-a-uuid'))
      where id=v_report_id;
    raise exception 'Malformed source ID was accepted';
  exception when check_violation then null;
  end;
  begin
    update public.reports set source_links='{}'::jsonb where id=v_report_id;
    raise exception 'Non-array source links were accepted';
  exception when check_violation then null;
  end;
  raise notice 'Rollback-only embedded report link checks passed';
end;
$test$;
rollback;

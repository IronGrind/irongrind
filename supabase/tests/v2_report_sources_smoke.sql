-- Exact report source foreign keys and the report RPC; all fixture writes roll back.
begin;
do $test$
declare v_operator_id uuid; v_sale_id uuid; v_product_id uuid; v_member_id uuid;
  v_admin_user uuid:=gen_random_uuid(); v_report_id uuid; v_rows jsonb;
  report_day date:=(now() at time zone 'Asia/Manila')::date;
begin
  select id into v_operator_id from public.authorized_accounts limit 1;
  select id into v_sale_id from public.sales limit 1;
  select p.product_id into v_product_id from public.products p limit 1;
  select m.id into v_member_id from public.members m
  where not exists(select 1 from public.membership_history h where h.id=m.id) limit 1;
  if v_operator_id is null or v_sale_id is null or v_product_id is null or v_member_id is null then
    raise exception 'Local data fixture is incomplete';
  end if;
  insert into public.generated_reports(report_type,period_start,period_end,generated_by,legacy_details)
  values('sales',report_day,report_day,v_operator_id,
    jsonb_build_object('report_data',jsonb_build_array(
      jsonb_build_object('databaseId',v_sale_id),
      jsonb_build_object('databaseId',gen_random_uuid())))) returning id into v_report_id;
  if (select count(*) from public.generated_report_sources where generated_report_sources.report_id=v_report_id)<>1
      or not exists(select 1 from public.generated_report_sources
        where generated_report_sources.report_id=v_report_id and generated_report_sources.sale_id=v_sale_id) then
    raise exception 'Exact sale source link failed';
  end if;
  insert into public.generated_reports(report_type,period_start,period_end,generated_by,legacy_details)
  values('inventory',report_day,report_day,v_operator_id,
    jsonb_build_object('report_data',jsonb_build_array(jsonb_build_object('id',v_product_id))))
  returning id into v_report_id;
  if not exists(select 1 from public.generated_report_sources
    where generated_report_sources.report_id=v_report_id and generated_report_sources.product_id=v_product_id) then
    raise exception 'Exact product source link failed';
  end if;
  insert into public.generated_reports(report_type,period_start,period_end,generated_by,legacy_details)
  values('members',report_day,report_day,v_operator_id,
    jsonb_build_object('report_data',jsonb_build_array(jsonb_build_object('id',v_member_id))))
  returning id into v_report_id;
  if not exists(select 1 from public.generated_report_sources
    where generated_report_sources.report_id=v_report_id and generated_report_sources.member_id=v_member_id) then
    raise exception 'Exact member source link failed';
  end if;
  insert into public.generated_reports(report_type,period_start,period_end,generated_by,legacy_details)
  values('sales',report_day,report_day,v_operator_id,
    jsonb_build_object('report_data',jsonb_build_array(jsonb_build_object(
      'databaseId',v_sale_id,'memberId',v_member_id,
      'lineItems',jsonb_build_array(jsonb_build_object('productId',v_product_id))))))
  returning id into v_report_id;
  if (select count(*) from public.generated_report_sources where report_id=v_report_id)<>3 then
    raise exception 'Related sale, member, and product links failed'; end if;
  insert into public.generated_reports(report_type,period_start,period_end,generated_by,legacy_details)
  values('membership-applications',report_day,report_day,v_operator_id,
    jsonb_build_object('report_data',jsonb_build_array(jsonb_build_object('id',v_member_id))))
  returning id into v_report_id;
  if not exists(select 1 from public.generated_report_sources
      where report_id=v_report_id and generated_report_sources.member_id=v_member_id) then
    raise exception 'Application fallback member link failed'; end if;
  insert into auth.users(id,email)
    values(v_admin_user,'report-fixture-'||v_admin_user||'@example.test');
  insert into public.authorized_accounts(auth_user_id,full_name,username,role)
    values(v_admin_user,'Report Fixture Admin','report_fixture_'||left(v_admin_user::text,8),'admin');
  perform set_config('request.jwt.claim.sub',v_admin_user::text,true);
  perform set_config('request.jwt.claims',
    jsonb_build_object('sub',v_admin_user,'aal','aal2')::text,true);
  v_rows:=jsonb_build_array(jsonb_build_object('databaseId',v_sale_id,
    'memberId',v_member_id,'lineItems',
    jsonb_build_array(jsonb_build_object('productId',v_product_id))));
  v_report_id:=public.record_generated_report('sales','Today',report_day,report_day,
    '{}'::jsonb,'preview',1,v_rows);
  if (select count(*) from public.generated_report_sources where report_id=v_report_id)<>3
      or not exists(select 1 from public.generated_reports r
        where r.id=v_report_id and r.legacy_details->'report_data'=v_rows) then
    raise exception 'Report RPC did not save exact sale, product, and member links'; end if;
  begin
    insert into public.generated_report_sources(report_id,sale_id,product_id)
      values(v_report_id,v_sale_id,v_product_id);
    raise exception 'A report link with two sources was accepted';
  exception when check_violation then null;
  end;
  raise notice 'Rollback-only report source links passed';
end;
$test$;
rollback;

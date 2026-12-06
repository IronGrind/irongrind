-- Report snapshots keep their source IDs without an operational join table.
-- All fixture writes roll back.
begin;
do $test$
declare v_admin_user uuid:=gen_random_uuid(); v_sale_id uuid; v_product_id uuid;
  v_member_id uuid; v_report_id uuid; v_rows jsonb;
  v_day date:=(now() at time zone 'Asia/Manila')::date;
begin
  if to_regclass('public.generated_report_sources') is not null then
    raise exception 'The redundant report source table still exists'; end if;
  if (select coalesce(sum(jsonb_array_length(legacy_details->'source_links'))
      filter(where legacy_details ? 'source_links'),0) from public.generated_reports)<>22 then
    raise exception 'Historical source links were not preserved'; end if;
  select s.id into v_sale_id from public.sales s limit 1;
  select p.product_id into v_product_id from public.products p limit 1;
  select m.id into v_member_id from public.members m limit 1;
  if v_sale_id is null or v_product_id is null or v_member_id is null then
    raise exception 'Local source fixture is incomplete'; end if;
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
  v_report_id:=public.record_generated_report('sales','Today',v_day,v_day,
    '{}'::jsonb,'preview',1,v_rows);
  if not exists(select 1 from public.generated_reports r where r.id=v_report_id
      and r.legacy_details->'report_data'=v_rows
      and r.generated_by=(select a.id from public.authorized_accounts a
        where a.auth_user_id=v_admin_user)) then
    raise exception 'New report snapshot lost its exact source IDs'; end if;
  raise notice 'Rollback-only report storage and historical link checks passed';
end;
$test$;
rollback;

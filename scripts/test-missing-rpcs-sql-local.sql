-- Rollback-only acceptance test on the isolated local V2 restore.
begin;
do $test$
declare staff_user uuid; staff_session uuid := gen_random_uuid(); member_id uuid;
  member_user uuid; member_session uuid := gen_random_uuid(); plan_row public.membership_plans%rowtype;
  target_product_id uuid; initial_stock integer; result jsonb; initial_sales bigint; proof jsonb;
begin
  select auth_user_id into staff_user from public.authorized_accounts
  where role='staff' and is_active and auth_user_id is not null limit 1;
  select id,auth_user_id into member_id,member_user from public.members
  where application_status='approved' and auth_user_id is not null limit 1;
  select * into plan_row from public.membership_plans where is_active limit 1;
  select p.id,sum(b.stock_quantity)::integer into target_product_id,initial_stock
  from public.products p join public.product_batches b on b.product_id=p.id
  where p.is_active and b.stock_quantity>0 and (b.expiry_date is null or b.expiry_date>=current_date)
  group by p.id order by p.id limit 1;
  if staff_user is null or member_user is null or plan_row.id is null or target_product_id is null then
    raise exception 'Missing local test fixture';
  end if;
  select count(*) into initial_sales from public.sales;
  insert into auth.sessions(id,user_id,aal,created_at) values(staff_session,staff_user,'aal1',now()),(member_session,member_user,'aal1',now());
  perform set_config('request.jwt.claim.role','authenticated',true);
  perform set_config('request.jwt.claims',jsonb_build_object('role','authenticated','sub',staff_user,'session_id',staff_session,'aal','aal1')::text,true);
  perform public.activate_account_session();
  result := public.record_walk_in_sale('IG-TEST-LOCAL','Local Test Customer',target_product_id,1,'item');
  if result->>'total' is null or (select coalesce(sum(stock_quantity),0) from public.product_batches
      where product_id=target_product_id and (expiry_date is null or expiry_date>=current_date))<>initial_stock-1 then
    raise exception 'Walk-in sale did not update stock';
  end if;
  result := public.admin_record_membership_change(member_id,'renewal',plan_row.name,plan_row.price,current_date,
    current_date+plan_row.duration_days,'Local Test Customer',null,'IG-TEST-RENEWAL');
  if result->>'expiry_date' is null or (select count(*) from public.sales)<>initial_sales+2 then
    raise exception 'Renewal did not create linked sales';
  end if;
  perform set_config('request.jwt.claim.role','service_role',true);
  perform set_config('request.jwt.claims',jsonb_build_object('role','service_role')::text,true);
  proof := public.create_member_device_challenge(member_user,member_session,gen_random_uuid(),
    jsonb_build_object('kty','EC','crv','P-256','x',repeat('a',43),'y',repeat('b',43)));
  result := public.finish_member_device_login(member_user,member_session,proof->>'message','Local test');
  if result->>'status'<>'authorized' then raise exception 'Member fixture device unavailable'; end if;
  perform set_config('request.jwt.claim.role','authenticated',true);
  perform set_config('request.jwt.claims',jsonb_build_object('role','authenticated','sub',member_user,'session_id',member_session,'aal','aal1')::text,true);
  perform public.activate_account_session();
  perform public.update_own_member_personal_info(jsonb_build_object('full_name','Local Test Member',
    'mobile','09123456789','date_of_birth','1999-01-01','sex','Female','height',160,'height_unit','cm',
    'weight_kg',60,'emergency_contact','{}'::jsonb,'fitness_goals','[]'::jsonb,'health_conditions','[]'::jsonb));
  if (select full_name from public.members where id=member_id)<>'Local Test Member' then
    raise exception 'Member profile update failed';
  end if;
  raise notice 'Local RPC test passed: walk-in sale, renewal, member profile update';
end;
$test$;
rollback;

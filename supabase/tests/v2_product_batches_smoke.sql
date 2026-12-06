-- Synthetic batch checkout assertions. Every row is rolled back.
begin;
do $test$
declare staff_user uuid:=gen_random_uuid(); session_id uuid:=gen_random_uuid();
  admin_user uuid:=gen_random_uuid(); admin_session uuid:=gen_random_uuid();
  operator_id uuid; product_id uuid; catalog_id uuid; old_batch uuid; new_batch uuid; expired_batch uuid;
  sale_result jsonb; business_day date:=(now() at time zone 'Asia/Manila')::date;
begin
  insert into auth.users(id,email) values(staff_user,'batch-fixture-'||staff_user||'@example.test');
  insert into public.authorized_accounts(auth_user_id,full_name,username,role)
  values(staff_user,'Batch Test Staff','batch_fixture_'||left(staff_user::text,8),'staff')
  returning id into operator_id;
  insert into auth.sessions(id,user_id) values(session_id,staff_user);
  insert into public.activity_logs(actor_auth_user_id,action,entity_type,entity_id,details)
  values(staff_user,'test_session','website_session_state',staff_user,
    jsonb_build_object('session_id',session_id));
  perform set_config('request.jwt.claim.sub',staff_user::text,true);
  perform set_config('request.jwt.claims',
    jsonb_build_object('sub',staff_user,'session_id',session_id,'aal','aal1')::text,true);
  if not public.current_account_session_is_active() then raise exception 'Fixture session inactive'; end if;

  insert into public.products(name,category,selling_price,promo_price,promo_starts_at,
    promo_ends_at,stock_unit,sale_unit)
  values('Batch Fixture','merchandise',10,8,now()-interval '1 day',
    now()+interval '1 day','item','item') returning products.product_id into product_id;
  insert into public.product_batches(product_id,batch_code,expiry_date,stock_quantity,received_at)
  values(product_id,'OLD',business_day+1,2,now()-interval '2 days') returning id into old_batch;
  insert into public.product_batches(product_id,batch_code,expiry_date,stock_quantity,received_at)
  values(product_id,'NEW',business_day+30,3,now()-interval '1 day') returning id into new_batch;
  insert into public.product_batches(product_id,batch_code,expiry_date,stock_quantity,received_at)
  values(product_id,'EXPIRED',business_day-1,4,now()-interval '3 days') returning id into expired_batch;

  sale_result:=public.record_walk_in_sale('IG-BATCH-'||product_id,
    'Fixture Customer',product_id,3,'item');
  if (select stock_quantity from public.product_batches where id=old_batch)<>0
      or (select stock_quantity from public.product_batches where id=new_batch)<>2
      or (select stock_quantity from public.product_batches where id=expired_batch)<>4
      or (select count(*) from public.sale_items where sale_id=(sale_result->>'id')::uuid)<>2
      or (select sum(quantity*unit_price-discount_amount) from public.sale_items
          where sale_id=(sale_result->>'id')::uuid)<>24
      or (select sum(discount_amount) from public.sale_items
          where sale_id=(sale_result->>'id')::uuid)<>6 then
    raise exception 'FIFO, expired-stock exclusion, or promo line accounting failed';
  end if;
  begin
    perform public.record_walk_in_sale('IG-OVER-'||product_id,
      'Fixture Customer',product_id,3,'item');
    raise exception 'Out-of-stock checkout unexpectedly succeeded';
  exception when others then
    if sqlerrm not like '%out of stock%' then raise; end if;
  end;
  if (select stock_quantity from public.product_batches where id=new_batch)<>2 then
    raise exception 'Failed checkout changed stock';
  end if;
  insert into auth.users(id,email) values(admin_user,'admin-batch-fixture-'||admin_user||'@example.test');
  insert into public.authorized_accounts(auth_user_id,full_name,username,role)
  values(admin_user,'Batch Test Admin','admin_batch_'||left(admin_user::text,8),'admin');
  insert into auth.sessions(id,user_id) values(admin_session,admin_user);
  insert into public.activity_logs(actor_auth_user_id,action,entity_type,entity_id,details)
  values(admin_user,'test_session','website_session_state',admin_user,
    jsonb_build_object('session_id',admin_session));
  perform set_config('request.jwt.claim.sub',admin_user::text,true);
  perform set_config('request.jwt.claims',
    jsonb_build_object('sub',admin_user,'session_id',admin_session,'aal','aal2')::text,true);
  if not public.admin_dashboard_verified() then raise exception 'Admin fixture not verified'; end if;
  catalog_id := public.admin_create_product(jsonb_build_object(
    'name','New Catalog Fixture','category','merchandise','selling_price',10,
    'opening_stock',5,'stock_unit','item','sale_unit','item'));
  if (select sum(stock_quantity) from public.product_batches b where b.product_id=catalog_id)<>5 then
    raise exception 'Opening batch was not created';
  end if;
  perform public.admin_update_product(catalog_id,jsonb_build_object(
    'name','Edited Catalog Fixture','selling_price',10,'promo_price',8,
    'promo_starts_at',now()-interval '1 day','promo_ends_at',now()+interval '1 day',
    'stock_unit','item','sale_unit','item'));
  if (select promo_price from public.products p where p.product_id=catalog_id)<>8 then
    raise exception 'Catalog promotion was not updated';
  end if;
  perform public.create_product_batch(catalog_id,3,null);
  if (select sum(stock_quantity) from public.product_batches b where b.product_id=catalog_id)<>8 then
    raise exception 'Restock batch was not created';
  end if;
  perform public.admin_update_product(catalog_id,'{"archive":true}'::jsonb);
  if (select is_active from public.products p where p.product_id=catalog_id) then
    raise exception 'Catalog archive failed';
  end if;
  raise notice 'Local FIFO checkout, expiry, promo, catalog create/edit/archive, and restock checks passed';
end;
$test$;
rollback;

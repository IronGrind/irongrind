-- Synthetic batch checkout assertions. Every row is rolled back.
begin;
do $test$
declare staff_user uuid:=gen_random_uuid(); session_id uuid:=gen_random_uuid();
  operator_id uuid; product_id uuid; old_batch uuid; new_batch uuid; expired_batch uuid;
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
  raise notice 'Local FIFO batch, expiry, promotion, and sale-line checks passed';
end;
$test$;
rollback;

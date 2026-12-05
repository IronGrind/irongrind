-- Restore V2 operations referenced by the admin, staff, and member clients.
create function public.update_own_member_personal_info(p_profile jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare target uuid; dob date; height_value numeric; weight_value numeric;
begin
  if not public.current_account_session_is_active() or jsonb_typeof(p_profile)<>'object' then
    raise exception 'Active member session and profile required';
  end if;
  select id into target from public.members where auth_user_id=auth.uid() and application_status='approved' for update;
  if target is null then raise exception 'Approved member account required'; end if;
  if length(btrim(coalesce(p_profile->>'full_name',''))) not between 2 and 180 then raise exception 'Invalid member name'; end if;
  if length(coalesce(p_profile->>'mobile',''))>30 then raise exception 'Invalid mobile number'; end if;
  dob := nullif(p_profile->>'date_of_birth','')::date;
  if dob is null or dob>current_date or dob<date '1900-01-01' then raise exception 'Invalid birth date'; end if;
  if p_profile->>'sex' not in ('Male','Female','Other','Prefer not to say','male','female','other') then raise exception 'Invalid sex'; end if;
  height_value := nullif(p_profile->>'height','')::numeric;
  weight_value := nullif(p_profile->>'weight_kg','')::numeric;
  if height_value is not null and (height_value<0 or height_value>300) then raise exception 'Invalid height'; end if;
  if weight_value is not null and (weight_value<0 or weight_value>500) then raise exception 'Invalid weight'; end if;
  if jsonb_typeof(p_profile->'emergency_contact')<>'object'
     or jsonb_typeof(p_profile->'fitness_goals')<>'array'
     or jsonb_typeof(p_profile->'health_conditions')<>'array' then raise exception 'Invalid profile details'; end if;
  update public.members set full_name=btrim(p_profile->>'full_name'),mobile=nullif(btrim(p_profile->>'mobile'),''),
    date_of_birth=dob,sex=p_profile->>'sex',emergency_contact=p_profile->'emergency_contact',
    profile_details=profile_details || jsonb_build_object('height',height_value,'height_unit',p_profile->>'height_unit',
      'weight_kg',weight_value,'fitness_goals',p_profile->'fitness_goals',
      'health_conditions',p_profile->'health_conditions',
      'other_medical_conditions',coalesce(p_profile->>'other_medical_conditions',''))
  where id=target;
  insert into public.activity_logs(actor_auth_user_id,action,entity_type,entity_id)
  values(auth.uid(),'member_profile_updated','member',target);
end;
$$;

create function public.admin_record_membership_change(
  p_member_id uuid,p_event_type text,p_new_plan text,p_new_price numeric,
  p_new_start_date date,p_new_expiry_date date,p_customer_name text,p_mobile text,p_receipt_number text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare operator_id uuid; operator_role text; target public.members%rowtype;
  plan_row public.membership_plans%rowtype; sale_id uuid;
begin
  select id,role into operator_id,operator_role from public.authorized_accounts
  where auth_user_id=auth.uid() and is_active and role in ('admin','staff');
  if operator_id is null or not public.current_account_session_is_active()
     or (operator_role='admin' and (auth.jwt()->>'aal') is distinct from 'aal2') then
    raise exception 'Verified operator session required';
  end if;
  if p_event_type not in ('renewal','plan_change') then raise exception 'Invalid membership change'; end if;
  if p_new_price is null or p_new_price<0 or p_new_start_date is null or p_new_expiry_date<=p_new_start_date
     or length(coalesce(p_receipt_number,'')) not between 3 and 100 then raise exception 'Invalid change details'; end if;
  select * into target from public.members where id=p_member_id and application_status='approved' for update;
  if not found then raise exception 'Approved member not found'; end if;
  select * into plan_row from public.membership_plans where lower(name)=lower(btrim(p_new_plan)) and is_active;
  if not found then raise exception 'Active plan not found'; end if;
  if p_new_expiry_date<>p_new_start_date+plan_row.duration_days then raise exception 'Incorrect plan duration'; end if;
  if p_new_price>plan_row.price then raise exception 'Price exceeds plan price'; end if;
  update public.members set plan_id=plan_row.id,start_date=p_new_start_date,expiry_date=p_new_expiry_date,
    membership_status='active' where id=target.id;
  insert into public.membership_history(member_id,event_type,plan_id,start_date,expiry_date,amount,recorded_by,details)
  values(target.id,p_event_type,plan_row.id,p_new_start_date,p_new_expiry_date,p_new_price,operator_id,
    jsonb_build_object('previous_plan_id',target.plan_id,'previous_start_date',target.start_date,
      'previous_expiry_date',target.expiry_date,'transaction_reference',p_receipt_number));
  insert into public.sales(member_id,recorded_by,legacy_details) values(target.id,operator_id,
    jsonb_build_object('legacy_transaction_reference',p_receipt_number,'legacy_customer_name',coalesce(p_customer_name,target.full_name),
      'legacy_customer_type','member','legacy_total',p_new_price)) returning id into sale_id;
  insert into public.sale_items(sale_id,plan_id,quantity,unit_price,discount_amount)
  values(sale_id,plan_row.id,1,plan_row.price,plan_row.price-p_new_price);
  insert into public.activity_logs(actor_auth_user_id,action,entity_type,entity_id,details)
  values(auth.uid(),'membership_'||p_event_type,'member',target.id,jsonb_build_object('sale_id',sale_id));
  return jsonb_build_object('member_id',target.id,'plan',plan_row.name,'start_date',p_new_start_date,
    'expiry_date',p_new_expiry_date,'sale_id',sale_id);
end;
$$;

create function public.record_walk_in_sale(
  p_receipt_number text,p_customer_name text,p_product_id uuid,p_quantity numeric,p_quantity_unit text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare operator_id uuid; operator_role text; item public.products%rowtype;
  factor numeric; base_quantity numeric; checkout numeric; charge numeric; discount numeric; sale_id uuid; line_id uuid;
begin
  select id,role into operator_id,operator_role from public.authorized_accounts
  where auth_user_id=auth.uid() and is_active and role in ('admin','staff');
  if operator_id is null or not public.current_account_session_is_active()
     or (operator_role='admin' and (auth.jwt()->>'aal') is distinct from 'aal2') then
    raise exception 'Verified operator session required';
  end if;
  if length(btrim(coalesce(p_receipt_number,''))) not between 3 and 100
     or length(btrim(coalesce(p_customer_name,''))) not between 2 and 180
     or p_quantity is null or p_quantity<=0 or p_quantity>100000 then raise exception 'Invalid sale details'; end if;
  factor := case p_quantity_unit when 'kilogram' then 1000 when 'ounce' then 28.349523125
    when 'pound' then 453.59237 when 'liter' then 1000 when 'fluid_ounce' then 29.5735295625
    when 'gram' then 1 when 'milliliter' then 1 when 'item' then 1 when 'piece' then 1 when 'box' then 1 else null end;
  if factor is null then raise exception 'Unsupported sale unit'; end if;
  base_quantity := p_quantity*factor;
  if base_quantity<>trunc(base_quantity) then raise exception 'Select an amount with a whole number of base units'; end if;
  select * into item from public.products where product_id=p_product_id for update;
  if not found or not item.is_active or (item.expiry_date is not null and item.expiry_date<current_date)
     or item.stock_quantity<base_quantity then raise exception 'Product unavailable, expired, or out of stock'; end if;
  checkout := case when item.promo_price is not null and now() between item.promo_starts_at and item.promo_ends_at
    then item.promo_price else item.selling_price end;
  charge := round(checkout*base_quantity,2);
  discount := round((item.selling_price-checkout)*base_quantity,2);
  update public.products set stock_quantity=stock_quantity-base_quantity where product_id=item.product_id;
  insert into public.sales(recorded_by,legacy_details) values(operator_id,
    jsonb_build_object('legacy_transaction_reference',p_receipt_number,'legacy_customer_name',btrim(p_customer_name),
      'legacy_customer_type','walk_in','legacy_total',charge)) returning id into sale_id;
  insert into public.sale_items(sale_id,product_id,quantity,unit_price,discount_amount,legacy_details)
  values(sale_id,item.product_id,base_quantity,item.selling_price,discount,
    jsonb_build_object('legacy_unit',p_quantity_unit,'legacy_quantity',p_quantity,'legacy_line_total',charge,
      'legacy_category',item.category,'legacy_item_name',item.name)) returning id into line_id;
  insert into public.activity_logs(actor_auth_user_id,action,entity_type,entity_id,details)
  values(auth.uid(),'walk_in_sale_created','sale',sale_id,jsonb_build_object('product_id',item.product_id,'quantity',base_quantity));
  return jsonb_build_object('id',sale_id,'sale_item_id',line_id,'receipt_number',p_receipt_number,
    'customer_name',btrim(p_customer_name),'product_id',item.product_id,'item_name',item.name,
    'category',item.category,'quantity',p_quantity,'unit',p_quantity_unit,'unit_price',checkout*factor,
    'discount_percent',case when item.selling_price>0 then round(100*(item.selling_price-checkout)/item.selling_price,2) else 0 end,
    'line_total',charge,'total',charge,'stock',item.stock_quantity-base_quantity);
end;
$$;

revoke all on function public.update_own_member_personal_info(jsonb),
  public.admin_record_membership_change(uuid,text,text,numeric,date,date,text,text,text),
  public.record_walk_in_sale(text,text,uuid,numeric,text) from public,anon;
grant execute on function public.update_own_member_personal_info(jsonb),
  public.admin_record_membership_change(uuid,text,text,numeric,date,date,text,text,text),
  public.record_walk_in_sale(text,text,uuid,numeric,text) to authenticated;
notify pgrst,'reload schema';

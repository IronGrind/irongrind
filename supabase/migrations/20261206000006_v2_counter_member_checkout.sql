-- Restore the counter registration RPC used by the Admin and Staff pages.
create or replace function public.is_registration_email_available(p_email text)
returns boolean language plpgsql stable security definer set search_path='' as $$
declare normalized text := lower(btrim(p_email));
begin
  if normalized !~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$' then return false; end if;
  if not (public.admin_dashboard_verified() or exists (
    select 1 from public.authorized_accounts a where a.auth_user_id=auth.uid()
      and a.role='staff' and a.is_active and public.current_account_session_is_active()
  )) then raise exception 'Verified operator session required'; end if;
  return not exists(select 1 from public.members m where lower(btrim(m.email))=normalized)
    and not exists(select 1 from auth.users u where lower(btrim(u.email))=normalized);
end;
$$;

create or replace function public.create_member_and_sale_with_actor(
  p_actor_id uuid,p_member jsonb,p_receipt_number text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare operator_row public.authorized_accounts%rowtype;
  plan_row public.membership_plans%rowtype; new_member_id uuid; new_sale_id uuid;
  auth_id uuid; email_value text; full_name_value text; mobile_value text;
  start_day date; end_day date; charge numeric; effective_price numeric;
begin
  select * into operator_row from public.authorized_accounts
    where auth_user_id=p_actor_id and role in ('admin','staff') and is_active;
  if not found then raise exception 'Active operator required'; end if;
  if p_member is null or jsonb_typeof(p_member)<>'object' then raise exception 'Member details required'; end if;
  auth_id := nullif(p_member->>'auth_user_id','')::uuid;
  email_value := lower(btrim(p_member->>'email'));
  full_name_value := btrim(p_member->>'full_name');
  mobile_value := btrim(p_member->>'mobile');
  start_day := (p_member->>'start_date')::date;
  end_day := (p_member->>'expiry_date')::date;
  charge := (p_member->>'plan_price')::numeric;
  if auth_id is null or email_value is null or full_name_value is null or length(full_name_value)<2
     or mobile_value !~ '^09[0-9]{9}$' or charge is null or charge<0
     or start_day is null or end_day is null
     or length(coalesce(p_receipt_number,'')) not between 3 and 100 then
    raise exception 'Invalid counter registration details';
  end if;
  if not exists(select 1 from auth.users u where u.id=auth_id and lower(btrim(u.email))=email_value) then
    raise exception 'Auth user does not match member email';
  end if;
  if exists(select 1 from public.members m where m.auth_user_id=auth_id or lower(btrim(m.email))=email_value) then
    raise exception 'Member account already exists';
  end if;
  select * into plan_row from public.membership_plans
    where lower(name)=lower(btrim(p_member->>'plan')) and is_active;
  if not found or end_day<>start_day+plan_row.duration_days then raise exception 'Invalid active plan or dates'; end if;
  effective_price := case when plan_row.promo_price is not null
      and now()>=plan_row.promo_starts_at and now()<plan_row.promo_ends_at
    then plan_row.promo_price else plan_row.price end;
  if charge>effective_price or (operator_row.role='staff' and charge<>effective_price) then
    raise exception 'Invalid membership price';
  end if;
  insert into public.members(auth_user_id,full_name,email,mobile,date_of_birth,sex,
    emergency_contact,application_status,applied_at,reviewed_at,reviewed_by,
    plan_id,start_date,expiry_date,membership_status,profile_details)
  values(auth_id,full_name_value,email_value,mobile_value,
    nullif(p_member->>'date_of_birth','')::date,nullif(p_member->>'sex',''),
    coalesce(p_member->'emergency_contact','{}'::jsonb),'approved',now(),now(),operator_row.id,
    plan_row.id,start_day,end_day,'active',
    jsonb_build_object('height',p_member->>'height','height_unit',p_member->>'height_unit',
      'weight_kg',p_member->>'weight_kg','fitness_goals',coalesce(p_member->'fitness_goals','[]'::jsonb),
      'health_conditions',coalesce(p_member->'health_conditions','[]'::jsonb),
      'other_medical_conditions',p_member->>'other_medical_conditions',
      'signature_path',p_member->>'signature_path'))
  returning id into new_member_id;
  insert into public.membership_history(member_id,event_type,plan_id,start_date,expiry_date,
    amount,recorded_by,details)
  values(new_member_id,'approval',plan_row.id,start_day,end_day,charge,operator_row.id,
    jsonb_build_object('source','counter_registration'));
  insert into public.sales(member_id,recorded_by,legacy_details)
  values(new_member_id,operator_row.id,
    jsonb_build_object('legacy_transaction_reference',p_receipt_number,
      'legacy_customer_name',full_name_value,'legacy_customer_type','member','legacy_total',charge))
  returning id into new_sale_id;
  insert into public.sale_items(sale_id,plan_id,quantity,unit_price,discount_amount)
  values(new_sale_id,plan_row.id,1,plan_row.price,plan_row.price-charge);
  insert into public.activity_logs(actor_auth_user_id,action,entity_type,entity_id,details)
  values(p_actor_id,'counter_member_registered','member',new_member_id,
    jsonb_build_object('sale_id',new_sale_id));
  return jsonb_build_object('id',new_member_id,'member_id',new_member_id,
    'sale_id',new_sale_id,'plan',plan_row.name,'total',charge);
end;
$$;

revoke all on function public.is_registration_email_available(text) from public,anon;
grant execute on function public.is_registration_email_available(text) to authenticated;
revoke all on function public.create_member_and_sale_with_actor(uuid,jsonb,text) from public,anon,authenticated;
grant execute on function public.create_member_and_sale_with_actor(uuid,jsonb,text) to service_role;
notify pgrst,'reload schema';

create or replace function public.update_own_member_personal_info(p_profile jsonb)
returns void language plpgsql security definer set search_path='' as $$
declare target uuid; dob date; height_value numeric; weight_value numeric;
begin
  if not public.current_account_session_is_active() or jsonb_typeof(p_profile)<>'object' then
    raise exception 'Active member session and profile required'; end if;
  select id into target from public.members where auth_user_id=auth.uid()
    and application_status='approved' for update;
  if target is null then raise exception 'Approved member account required'; end if;
  if length(btrim(coalesce(p_profile->>'full_name',''))) not between 2 and 180 then
    raise exception 'Invalid member name'; end if;
  if length(coalesce(p_profile->>'mobile',''))>30 then raise exception 'Invalid mobile number'; end if;
  dob:=nullif(p_profile->>'date_of_birth','')::date;
  if dob is null or dob>current_date or dob<date '1900-01-01' then raise exception 'Invalid birth date'; end if;
  if p_profile->>'sex' not in ('Male','Female','Other','Prefer not to say','male','female','other') then
    raise exception 'Invalid sex'; end if;
  height_value:=nullif(p_profile->>'height','')::numeric;
  weight_value:=nullif(p_profile->>'weight_kg','')::numeric;
  if height_value is not null and (height_value<0 or height_value>300) then raise exception 'Invalid height'; end if;
  if weight_value is not null and (weight_value<0 or weight_value>500) then raise exception 'Invalid weight'; end if;
  if jsonb_typeof(p_profile->'emergency_contact')<>'object'
      or jsonb_typeof(p_profile->'fitness_goals')<>'array'
      or jsonb_typeof(p_profile->'health_conditions')<>'array' then
    raise exception 'Invalid profile details'; end if;
  update public.members set full_name=btrim(p_profile->>'full_name'),
    mobile=nullif(btrim(p_profile->>'mobile'),''),date_of_birth=dob,sex=p_profile->>'sex',
    emergency_name=nullif(p_profile->'emergency_contact'->>'name',''),
    emergency_relationship=nullif(p_profile->'emergency_contact'->>'relationship',''),
    emergency_mobile=coalesce(nullif(p_profile->'emergency_contact'->>'mobile',''),
      nullif(p_profile->'emergency_contact'->>'contact','')),
    height=height_value,height_unit=nullif(p_profile->>'height_unit',''),weight_kg=weight_value,
    fitness_goals=array(select jsonb_array_elements_text(p_profile->'fitness_goals')),
    health_conditions=array(select jsonb_array_elements_text(p_profile->'health_conditions')),
    other_medical_conditions=nullif(p_profile->>'other_medical_conditions','')
  where id=target;
  insert into public.activity_logs(actor_auth_user_id,action,entity_type,entity_id)
  values(auth.uid(),'member_profile_updated','member',target);
end;
$$;

create or replace function public.staff_pending_membership_requests()
returns table(id uuid,full_name text,email text,mobile text,date_of_birth date,age text,sex text,
  height text,height_unit text,weight_kg text,emergency_contact jsonb,fitness_goals text,
  health_conditions text,other_medical_conditions text,signature_path text,application_type text,
  plan text,plan_price numeric,submitted_at timestamptz,start_date date,end_date date)
language plpgsql stable security definer set search_path='' as $$
declare operator_role text;
begin
  select a.role into operator_role from public.authorized_accounts a
  where a.auth_user_id=auth.uid() and a.is_active and a.role in ('admin','staff');
  if operator_role is null or not public.current_account_session_is_active()
      or (operator_role='admin' and not public.admin_dashboard_verified()) then
    raise exception 'Verified operator access required'; end if;
  return query
  select m.id,m.full_name,m.email,m.mobile,m.date_of_birth,
    extract(year from age((now() at time zone 'Asia/Manila')::date,m.date_of_birth))::int::text,
    m.sex,m.height::text,m.height_unit,m.weight_kg::text,
    jsonb_build_object('name',m.emergency_name,'relationship',m.emergency_relationship,
      'contact',coalesce(m.emergency_mobile,m.emergency_legacy_contact)),
    array_to_string(m.fitness_goals,', '),array_to_string(m.health_conditions,', '),
    m.other_medical_conditions,m.profile_details->>'signature_path',
    'registration'::text,p.name,
    coalesce(nullif(m.profile_details->>'requested_price','')::numeric,p.price),
    m.applied_at,nullif(m.profile_details->>'requested_start_date','')::date,
    nullif(m.profile_details->>'requested_expiry_date','')::date
  from public.members m left join public.membership_plans p on p.id=m.plan_id
  where m.application_status='pending'
  union all
  select h.id,m.full_name,m.email,m.mobile,m.date_of_birth,
    extract(year from age((now() at time zone 'Asia/Manila')::date,m.date_of_birth))::int::text,
    m.sex,m.height::text,m.height_unit,m.weight_kg::text,
    jsonb_build_object('name',m.emergency_name,'relationship',m.emergency_relationship,
      'contact',coalesce(m.emergency_mobile,m.emergency_legacy_contact)),
    array_to_string(m.fitness_goals,', '),array_to_string(m.health_conditions,', '),
    m.other_medical_conditions,m.profile_details->>'signature_path',
    h.request_type,p.name,h.amount,h.recorded_at,h.start_date,h.expiry_date
  from public.membership_history h join public.members m on m.id=h.member_id
  join public.membership_plans p on p.id=h.plan_id
  where h.event_type='request' and h.request_status='pending'
    and h.request_type in ('renewal','plan_change')
  order by 19 desc;
end;
$$;

notify pgrst,'reload schema';

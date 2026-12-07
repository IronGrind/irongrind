-- Preserve the exact current member JSON beside the original archival
-- snapshot, then move live registration fields into typed member columns.
begin;

lock table public.members in share row exclusive mode;
lock table public.member_archives in share row exclusive mode;

alter table public.members
  add column requested_price numeric(12,2) check (requested_price >= 0),
  add column requested_start_date date,
  add column requested_expiry_date date,
  add column signature_path text,
  add constraint members_requested_dates_order
    check (requested_expiry_date is null or requested_start_date is null
           or requested_expiry_date >= requested_start_date);
alter table public.member_archives
  add column profile_details_before_cleanup jsonb
    check (profile_details_before_cleanup is null or
           jsonb_typeof(profile_details_before_cleanup)='object');

do $preflight$
begin
  if (select count(*) from public.members) <> 58
     or (select count(*) from public.member_archives) <> 58 then
    raise exception 'Expected 58 members and 58 member archives; review changed counts';
  end if;
  if exists(
    select from public.members m
    left join public.member_archives a on a.member_id=m.id
    where a.member_id is null or not (a.profile_details @> m.profile_details)
  ) then
    raise exception 'An archived profile does not contain its current member JSON';
  end if;
  if exists(
    select from public.members m
    where m.profile_details-'requested_price'-'legacy_application_id'
      <> '{}'::jsonb
       or (m.profile_details ? 'requested_price' and
           jsonb_typeof(m.profile_details->'requested_price') <> 'number')
  ) then
    raise exception 'Unrecognized member profile JSON requires manual review';
  end if;
end;
$preflight$;

update public.member_archives a
set profile_details_before_cleanup=m.profile_details
from public.members m where a.member_id=m.id;

do $copy_verified$
begin
  if exists(
    select from public.members m
    join public.member_archives a on a.member_id=m.id
    where a.profile_details_before_cleanup is distinct from m.profile_details
  ) then
    raise exception 'The exact member profile copy was not preserved';
  end if;
end;
$copy_verified$;

-- Existing compatibility writers can submit known fields through JSON. The
-- BEFORE triggers move those fields into columns and leave profile_details empty.
create or replace function public.member_profile_json_to_columns()
returns trigger language plpgsql set search_path = '' as $function$
begin
  if new.profile_details ? 'height' then
    new.height := nullif(new.profile_details->>'height','')::numeric;
  end if;
  if new.profile_details ? 'height_unit' then
    new.height_unit := nullif(new.profile_details->>'height_unit','');
  end if;
  if new.profile_details ? 'weight_kg' then
    new.weight_kg := nullif(new.profile_details->>'weight_kg','')::numeric;
  end if;
  if new.profile_details ? 'fitness_goals' then
    new.fitness_goals := case jsonb_typeof(new.profile_details->'fitness_goals')
      when 'array' then array(select jsonb_array_elements_text(
        new.profile_details->'fitness_goals'))
      when 'string' then (new.profile_details->>'fitness_goals')::text[]
      else '{}'::text[] end;
  end if;
  if new.profile_details ? 'health_conditions' then
    new.health_conditions := case jsonb_typeof(new.profile_details->'health_conditions')
      when 'array' then array(select jsonb_array_elements_text(
        new.profile_details->'health_conditions'))
      when 'string' then (new.profile_details->>'health_conditions')::text[]
      else '{}'::text[] end;
  end if;
  if new.profile_details ? 'other_medical_conditions' then
    new.other_medical_conditions := nullif(
      new.profile_details->>'other_medical_conditions','');
  end if;
  if new.profile_details ? 'requested_price' then
    new.requested_price := nullif(new.profile_details->>'requested_price','')::numeric;
  end if;
  if new.profile_details ? 'requested_start_date' then
    new.requested_start_date := nullif(
      new.profile_details->>'requested_start_date','')::date;
  end if;
  if new.profile_details ? 'requested_expiry_date' then
    new.requested_expiry_date := nullif(
      new.profile_details->>'requested_expiry_date','')::date;
  end if;
  if new.profile_details ? 'signature_path' then
    new.signature_path := nullif(new.profile_details->>'signature_path','');
  end if;
  return new;
end;
$function$;

create or replace function public.member_strip_profile_json()
returns trigger language plpgsql set search_path = '' as $function$
begin
  new.profile_details:=coalesce(new.profile_details,'{}'::jsonb)
    -'height'-'height_unit'-'weight_kg'-'fitness_goals'
    -'health_conditions'-'other_medical_conditions'-'age'
    -'requested_price'-'requested_start_date'-'requested_expiry_date'
    -'signature_path';
  if new.profile_details <> '{}'::jsonb then
    raise exception 'Unsupported member profile JSON field; use typed columns';
  end if;
  return new;
end;
$function$;

-- The historical legacy_application_id remains in member_archives. It is not
-- used by a current runtime function, so no live member column is needed.
update public.members m
set requested_price=case when m.profile_details ? 'requested_price'
      then (m.profile_details->>'requested_price')::numeric else null end,
    profile_details='{}'::jsonb;

do $verified$
begin
  if exists(select from public.members where profile_details <> '{}'::jsonb)
     or exists(
       select from public.members m
       join public.member_archives a on a.member_id=m.id
       where a.profile_details_before_cleanup is null
          or (a.profile_details_before_cleanup ? 'requested_price'
              and m.requested_price is distinct from
                (a.profile_details_before_cleanup->>'requested_price')::numeric)
     ) then
    raise exception 'Member JSON cleanup or requested-price copy did not match';
  end if;
end;
$verified$;

create or replace function public.review_registration_member_request(
  p_application_id uuid,p_decision text)
returns jsonb language plpgsql security definer set search_path = '' as $function$
declare reviewer uuid; reviewer_role text; applicant public.members%rowtype;
  plan public.membership_plans%rowtype;
  start_day date := (now() at time zone 'Asia/Manila')::date;
  end_day date; charge numeric(12,2); base_price numeric(12,2);
  transaction_id uuid;
begin
  select id,role into reviewer,reviewer_role from public.authorized_accounts
  where auth_user_id=auth.uid() and role in ('admin','staff') and is_active;
  if reviewer is null or (reviewer_role='admin' and
      (auth.jwt()->>'aal') is distinct from 'aal2')
      or not public.current_account_session_is_active() then
    raise exception 'Verified active operator required';
  end if;
  if p_decision is null or p_decision not in ('approved','rejected') then
    raise exception 'Invalid review decision';
  end if;
  select * into applicant from public.members where id=p_application_id for update;
  if not found or applicant.application_status<>'pending' then
    raise exception 'Pending registration not found';
  end if;
  if p_decision='rejected' then
    update public.members set application_status='rejected',reviewed_at=now(),
      reviewed_by=reviewer where id=applicant.id;
    insert into public.membership_history(member_id,event_type,plan_id,recorded_by)
      values(applicant.id,'rejection',applicant.plan_id,reviewer);
  else
    select * into plan from public.membership_plans
      where id=applicant.plan_id and is_active;
    if not found then raise exception 'This registration needs an active membership plan';
    end if;
    charge:=coalesce(applicant.requested_price,plan.price);
    if charge<0 then raise exception 'Invalid requested membership price'; end if;
    base_price:=greatest(plan.price,charge);
    end_day:=start_day+plan.duration_days;
    update public.members set application_status='approved',
      membership_status='active',reviewed_at=now(),reviewed_by=reviewer,
      start_date=start_day,expiry_date=end_day where id=applicant.id;
    insert into public.membership_history(member_id,event_type,plan_id,
      start_date,expiry_date,amount,recorded_by)
      values(applicant.id,'approval',plan.id,start_day,end_day,charge,reviewer);
    insert into public.sales(member_id,recorded_by)
      values(applicant.id,reviewer) returning id into transaction_id;
    insert into public.sale_items(sale_id,plan_id,quantity,unit_price,discount_amount)
      values(transaction_id,plan.id,1,base_price,base_price-charge);
  end if;
  insert into public.activity_logs(actor_auth_user_id,action,entity_type,entity_id,details)
    values(auth.uid(),'registration_' || p_decision,'member',applicant.id,
      jsonb_build_object('sale_id',transaction_id,'amount',charge,
        'reviewed_by_role',reviewer_role));
  return jsonb_build_object('status',p_decision,'member_id',applicant.id,
    'sale_id',transaction_id);
end;
$function$;

create or replace function public.staff_pending_membership_requests()
returns table(id uuid,full_name text,email text,mobile text,
  date_of_birth date,age text,sex text,height text,height_unit text,
  weight_kg text,emergency_contact jsonb,fitness_goals text,
  health_conditions text,other_medical_conditions text,signature_path text,
  application_type text,plan text,plan_price numeric,
  submitted_at timestamptz,start_date date,end_date date)
language plpgsql stable security definer set search_path = '' as $function$
declare operator_role text;
begin
  select a.role into operator_role from public.authorized_accounts a
    where a.auth_user_id=auth.uid() and a.is_active
      and a.role in ('admin','staff');
  if operator_role is null or not public.current_account_session_is_active()
      or (operator_role='admin' and not public.admin_dashboard_verified()) then
    raise exception 'Verified operator access required';
  end if;
  return query
  select m.id,m.full_name::text,m.email::text,m.mobile::text,m.date_of_birth,
    extract(year from age((now() at time zone 'Asia/Manila')::date,
      m.date_of_birth))::int::text,
    m.sex::text,m.height::text,m.height_unit::text,m.weight_kg::text,
    jsonb_build_object('name',m.emergency_name,
      'relationship',m.emergency_relationship,
      'contact',coalesce(m.emergency_mobile,m.emergency_legacy_contact)),
    array_to_string(m.fitness_goals,', '),
    array_to_string(m.health_conditions,', '),m.other_medical_conditions,
    m.signature_path,'registration'::text,p.name::text,
    coalesce(m.requested_price,p.price),m.applied_at,
    m.requested_start_date,m.requested_expiry_date
  from public.members m left join public.membership_plans p on p.id=m.plan_id
  where m.application_status='pending'
  union all
  select h.id,m.full_name::text,m.email::text,m.mobile::text,m.date_of_birth,
    extract(year from age((now() at time zone 'Asia/Manila')::date,
      m.date_of_birth))::int::text,
    m.sex::text,m.height::text,m.height_unit::text,m.weight_kg::text,
    jsonb_build_object('name',m.emergency_name,
      'relationship',m.emergency_relationship,
      'contact',coalesce(m.emergency_mobile,m.emergency_legacy_contact)),
    array_to_string(m.fitness_goals,', '),
    array_to_string(m.health_conditions,', '),m.other_medical_conditions,
    m.signature_path,h.request_type::text,p.name::text,h.amount,
    h.recorded_at,h.start_date,h.expiry_date
  from public.membership_history h join public.members m on m.id=h.member_id
  join public.membership_plans p on p.id=h.plan_id
  where h.event_type='request' and h.request_status='pending'
    and h.request_type in ('renewal','plan_change')
  order by 19 desc;
end;
$function$;

notify pgrst,'reload schema';
commit;

-- Move request state into the existing membership_history entity. This first
-- stage preserves the source table until frontend and live count verification.
alter table public.membership_history
  add column request_type text check(request_type in ('registration','renewal','plan_change')),
  add column request_status text check(request_status in ('pending','approved','rejected')),
  add column reviewed_at timestamptz;
alter table public.membership_history drop constraint membership_history_event_type_check;
alter table public.membership_history add constraint membership_history_event_type_check
  check(event_type in ('approval','rejection','renewal','plan_change','expired','request'));
alter table public.membership_history add constraint membership_history_request_state_check
  check((event_type='request' and request_type is not null and request_status is not null)
    or (event_type<>'request' and request_type is null and request_status is null));
create index membership_history_pending_requests_idx on public.membership_history(recorded_at desc)
  where event_type='request' and request_status='pending';
create unique index membership_history_one_pending_request_type on public.membership_history(member_id,request_type)
  where event_type='request' and request_status='pending' and request_type<>'registration';

do $copy$
declare source_count bigint; copied bigint; mismatches bigint;
begin
  select count(*) into source_count from public.membership_request_history;
  if source_count<70 then raise exception 'Request source smaller than verified baseline: %',source_count; end if;
  if exists(select 1 from public.membership_request_history r join public.membership_history h on h.id=r.id) then
    raise exception 'A request ID already exists in membership_history'; end if;
  insert into public.membership_history(id,member_id,event_type,plan_id,start_date,expiry_date,
    amount,recorded_by,recorded_at,details,request_type,request_status,reviewed_at)
  select r.id,r.member_id,'request',r.plan_id,r.requested_start_date,r.requested_end_date,
    r.quoted_price,r.reviewed_by,r.submitted_at,jsonb_build_object('original_request',to_jsonb(r)),
    r.request_type,r.status,r.reviewed_at
  from public.membership_request_history r;
  get diagnostics copied=row_count;
  select count(*) into mismatches from public.membership_request_history r
  left join public.membership_history h on h.id=r.id and h.member_id=r.member_id
  where h.id is null or h.details->'original_request' is distinct from to_jsonb(r)
    or h.event_type<>'request' or h.request_type is distinct from r.request_type
    or h.request_status is distinct from r.status;
  if copied<>source_count or mismatches<>0 then
    raise exception 'Request copy mismatch: source %, copied %, mismatches %',source_count,copied,mismatches;
  end if;
end;
$copy$;

create or replace function public.submit_member_membership_request(p_request_type text,p_plan text)
returns uuid language plpgsql security definer set search_path='' as $$
declare m public.members%rowtype; p public.membership_plans%rowtype; charge numeric; request_id uuid;
  start_day date := (now() at time zone 'Asia/Manila')::date;
begin
  if p_request_type not in ('renewal','plan_change') or not public.current_account_session_is_active() then
    raise exception 'Active member session required'; end if;
  select * into m from public.members where auth_user_id=auth.uid() and application_status='approved' for update;
  if not found then raise exception 'Approved member required'; end if;
  if p_request_type='plan_change' and m.membership_status<>'active' then
    raise exception 'Active membership required for plan change'; end if;
  select * into p from public.membership_plans where lower(name)=lower(btrim(p_plan)) and is_active;
  if not found then raise exception 'Active plan not found'; end if;
  charge := case when p.promo_price is not null and now()>=p.promo_starts_at and now()<p.promo_ends_at
    then p.promo_price else p.price end;
  if p_request_type='plan_change' and m.plan_id=p.id then raise exception 'Choose a different plan'; end if;
  insert into public.membership_history(member_id,event_type,plan_id,start_date,expiry_date,amount,
    request_type,request_status,recorded_at,details)
  values(m.id,'request',p.id,start_day,start_day+p.duration_days,charge,p_request_type,'pending',now(),'{}'::jsonb)
  returning id into request_id;
  insert into public.activity_logs(actor_auth_user_id,action,entity_type,entity_id)
  values(auth.uid(),'membership_'||p_request_type||'_requested','member',m.id);
  return request_id;
end;
$$;

create or replace function public.review_membership_request(p_application_id uuid,p_decision text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare operator_id uuid; operator_role text; request_row public.membership_history%rowtype;
  plan_row public.membership_plans%rowtype; member_row public.members%rowtype;
  changed jsonb; start_day date := (now() at time zone 'Asia/Manila')::date;
begin
  if exists(select 1 from public.members where id=p_application_id and application_status='pending') then
    return public.review_registration_member_request(p_application_id,p_decision);
  end if;
  select id,role into operator_id,operator_role from public.authorized_accounts
  where auth_user_id=auth.uid() and is_active and role in ('admin','staff');
  if operator_id is null or not public.current_account_session_is_active()
     or (operator_role='admin' and (auth.jwt()->>'aal') is distinct from 'aal2') then
    raise exception 'Verified operator session required'; end if;
  if p_decision not in ('approved','rejected') then raise exception 'Invalid decision'; end if;
  select * into request_row from public.membership_history
  where id=p_application_id and event_type='request' and request_status='pending'
    and request_type in ('renewal','plan_change') for update;
  if not found then raise exception 'Pending request not found'; end if;
  select * into member_row from public.members where id=request_row.member_id and application_status='approved' for update;
  if not found then raise exception 'Approved member not found'; end if;
  select * into plan_row from public.membership_plans where id=request_row.plan_id and is_active;
  if not found then raise exception 'Active plan not found'; end if;
  if p_decision='approved' then
    changed := public.admin_record_membership_change(member_row.id,request_row.request_type,plan_row.name,
      request_row.amount,start_day,start_day+plan_row.duration_days,member_row.full_name,
      member_row.mobile,'IG-REQ-'||request_row.id::text);
  else
    insert into public.membership_history(member_id,event_type,plan_id,amount,recorded_by,details)
    values(member_row.id,'rejection',plan_row.id,request_row.amount,operator_id,
      jsonb_build_object('request_id',request_row.id,'request_type',request_row.request_type));
    insert into public.activity_logs(actor_auth_user_id,action,entity_type,entity_id)
    values(auth.uid(),'membership_request_rejected','member',member_row.id);
  end if;
  update public.membership_history set request_status=p_decision,reviewed_at=now(),recorded_by=operator_id
  where id=request_row.id;
  return jsonb_build_object('status',p_decision,'member_id',member_row.id,'request_id',request_row.id,
    'sale_id',changed->'sale_id');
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
     or (operator_role='admin' and (auth.jwt()->>'aal') is distinct from 'aal2') then
    raise exception 'Verified operator access required'; end if;
  return query
  select m.id,m.full_name,m.email,m.mobile,m.date_of_birth,nullif(m.profile_details->>'age',''),m.sex,
    nullif(m.profile_details->>'height',''),nullif(m.profile_details->>'height_unit',''),
    nullif(m.profile_details->>'weight_kg',''),m.emergency_contact,
    m.profile_details->>'fitness_goals',m.profile_details->>'health_conditions',
    m.profile_details->>'other_medical_conditions',m.profile_details->>'signature_path',
    'registration'::text,p.name,coalesce(nullif(m.profile_details->>'requested_price','')::numeric,p.price),
    m.applied_at,nullif(m.profile_details->>'requested_start_date','')::date,
    nullif(m.profile_details->>'requested_expiry_date','')::date
  from public.members m left join public.membership_plans p on p.id=m.plan_id
  where m.application_status='pending'
  union all
  select h.id,m.full_name,m.email,m.mobile,m.date_of_birth,nullif(m.profile_details->>'age',''),m.sex,
    nullif(m.profile_details->>'height',''),nullif(m.profile_details->>'height_unit',''),
    nullif(m.profile_details->>'weight_kg',''),m.emergency_contact,
    m.profile_details->>'fitness_goals',m.profile_details->>'health_conditions',
    m.profile_details->>'other_medical_conditions',m.profile_details->>'signature_path',
    h.request_type,p.name,h.amount,h.recorded_at,h.start_date,h.expiry_date
  from public.membership_history h join public.members m on m.id=h.member_id
  join public.membership_plans p on p.id=h.plan_id
  where h.event_type='request' and h.request_status='pending' and h.request_type in ('renewal','plan_change')
  order by 19 desc;
end;
$$;

do $realtime$
begin
  if exists(select 1 from pg_publication where pubname='supabase_realtime')
     and not exists(select 1 from pg_publication_tables
       where pubname='supabase_realtime' and schemaname='public' and tablename='membership_history') then
    alter publication supabase_realtime add table public.membership_history;
  end if;
end;
$realtime$;
notify pgrst,'reload schema';

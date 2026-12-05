-- One related history row per request; member identity and profile stay in members.
create table public.membership_request_history (
  id uuid primary key default gen_random_uuid(),
  member_id uuid not null references public.members(id),
  source_auth_user_id uuid,
  request_type text not null check(request_type in ('registration','renewal','plan_change')),
  status text not null check(status in ('pending','approved','rejected')),
  plan_id uuid not null references public.membership_plans(id),
  quoted_price numeric(12,2) not null check(quoted_price>=0),
  requested_start_date date,
  requested_end_date date,
  submitted_at timestamptz not null,
  reviewed_at timestamptz,
  reviewed_by uuid references public.authorized_accounts(id),
  archived_snapshot jsonb not null default '{}'::jsonb check(jsonb_typeof(archived_snapshot)='object'),
  check(requested_end_date is null or requested_start_date is not null and requested_end_date>=requested_start_date)
);
create index membership_request_history_member_idx on public.membership_request_history(member_id,submitted_at desc);
create index membership_request_history_pending_idx on public.membership_request_history(submitted_at desc) where status='pending';
create unique index membership_request_history_one_pending_type on public.membership_request_history(member_id,request_type) where status='pending' and request_type<>'registration';

do $backfill$
declare source_count bigint; copied_count bigint; mismatch_count bigint;
begin
  select count(*) into source_count from public.members m
  cross join lateral jsonb_array_elements(coalesce(m.profile_details->'legacy_membership_applications','[]'::jsonb)) a;
  if source_count<>70 then raise exception 'Expected 70 preserved source snapshots, found %',source_count; end if;
  insert into public.membership_request_history(id,member_id,source_auth_user_id,request_type,status,
    plan_id,quoted_price,requested_start_date,requested_end_date,submitted_at,reviewed_at,archived_snapshot)
  select (a->>'id')::uuid,m.id,nullif(a->>'auth_user_id','')::uuid,a->>'application_type',a->>'status',
    p.id,(a->>'plan_price')::numeric,nullif(a->>'start_date','')::date,nullif(a->>'end_date','')::date,
    (a->>'submitted_at')::timestamptz,nullif(a->>'reviewed_at','')::timestamptz,a
  from public.members m
  cross join lateral jsonb_array_elements(coalesce(m.profile_details->'legacy_membership_applications','[]'::jsonb)) a
  join public.membership_plans p on lower(p.name)=lower(a->>'plan');
  get diagnostics copied_count = row_count;
  select count(*) into mismatch_count from public.members m
  cross join lateral jsonb_array_elements(coalesce(m.profile_details->'legacy_membership_applications','[]'::jsonb)) a
  left join public.membership_request_history h on h.id=(a->>'id')::uuid and h.member_id=m.id
  where h.id is null or h.archived_snapshot is distinct from a;
  if copied_count<>source_count or mismatch_count<>0 then
    raise exception 'Snapshot copy mismatch: source %, copied %, mismatches %',source_count,copied_count,mismatch_count;
  end if;
end;
$backfill$;

alter table public.membership_request_history enable row level security;
grant select on public.membership_request_history to authenticated;
create policy membership_request_history_read_operator on public.membership_request_history
  for select to authenticated using(public.admin_dashboard_verified() or
    exists(select 1 from public.authorized_accounts a where a.auth_user_id=auth.uid() and a.role='staff'
      and a.is_active and public.current_account_session_is_active()));
create policy membership_request_history_read_member on public.membership_request_history
  for select to authenticated using(exists(select 1 from public.members m where m.id=member_id
    and m.auth_user_id=auth.uid() and public.current_account_session_is_active()));

create function public.submit_member_membership_request(p_request_type text,p_plan text)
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
  charge := case when p.promo_price is not null and now() between p.promo_starts_at and p.promo_ends_at
    then p.promo_price else p.price end;
  if p_request_type='plan_change' and m.plan_id=p.id then raise exception 'Choose a different plan'; end if;
  insert into public.membership_request_history(member_id,source_auth_user_id,request_type,status,plan_id,
    quoted_price,requested_start_date,requested_end_date,submitted_at)
  values(m.id,auth.uid(),p_request_type,'pending',p.id,charge,start_day,start_day+p.duration_days,now())
  returning id into request_id;
  insert into public.activity_logs(actor_auth_user_id,action,entity_type,entity_id)
  values(auth.uid(),'membership_'||p_request_type||'_requested','member',m.id);
  return request_id;
end;
$$;

alter function public.review_membership_request(uuid,text) rename to review_registration_member_request;
revoke all on function public.review_registration_member_request(uuid,text) from public,anon,authenticated;

create function public.review_membership_request(p_application_id uuid,p_decision text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare operator_id uuid; operator_role text; request_row public.membership_request_history%rowtype;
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
  select * into request_row from public.membership_request_history
  where id=p_application_id and status='pending' and request_type in ('renewal','plan_change') for update;
  if not found then raise exception 'Pending request not found'; end if;
  select * into member_row from public.members where id=request_row.member_id and application_status='approved' for update;
  if not found then raise exception 'Approved member not found'; end if;
  select * into plan_row from public.membership_plans where id=request_row.plan_id and is_active;
  if not found then raise exception 'Active plan not found'; end if;
  if p_decision='approved' then
    changed := public.admin_record_membership_change(member_row.id,request_row.request_type,plan_row.name,
      request_row.quoted_price,start_day,start_day+plan_row.duration_days,member_row.full_name,
      member_row.mobile,'IG-REQ-'||request_row.id::text);
  else
    insert into public.membership_history(member_id,event_type,plan_id,amount,recorded_by,details)
    values(member_row.id,'rejection',plan_row.id,request_row.quoted_price,operator_id,
      jsonb_build_object('request_id',request_row.id,'request_type',request_row.request_type));
    insert into public.activity_logs(actor_auth_user_id,action,entity_type,entity_id)
    values(auth.uid(),'membership_request_rejected','member',member_row.id);
  end if;
  update public.membership_request_history set status=p_decision,reviewed_at=now(),reviewed_by=operator_id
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
    h.request_type,p.name,h.quoted_price,h.submitted_at,h.requested_start_date,h.requested_end_date
  from public.membership_request_history h join public.members m on m.id=h.member_id
  join public.membership_plans p on p.id=h.plan_id
  where h.status='pending' and h.request_type in ('renewal','plan_change')
  order by 19 desc;
end;
$$;

revoke all on function public.submit_member_membership_request(text,text),
  public.review_membership_request(uuid,text) from public,anon;
grant execute on function public.submit_member_membership_request(text,text),
  public.review_membership_request(uuid,text) to authenticated;
notify pgrst,'reload schema';

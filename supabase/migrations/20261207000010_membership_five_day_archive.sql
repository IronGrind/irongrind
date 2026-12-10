-- Keep the member row. After five calendar days past expiry (Asia/Manila),
-- mark the current membership inactive and retain one expired-period record.
-- Renewal returns the current row to active without removing that history.
begin;

do $extension_check$
begin
  if not exists(select 1 from pg_extension where extname='pg_cron') then
    raise exception 'Enable the pg_cron extension in Supabase Database > Extensions before this migration';
  end if;
end;
$extension_check$;

create unique index membership_history_expired_period_key
  on public.membership_history(member_id,expiry_date)
  where event_type='expired' and expiry_date is not null;

create or replace function private.process_membership_expiry()
returns jsonb language plpgsql security definer set search_path='' as $$
declare business_day date := (now() at time zone 'Asia/Manila')::date;
  newly_expired integer := 0; newly_inactive integer := 0; archived_periods integer := 0;
begin
  perform pg_catalog.pg_advisory_xact_lock(12031607);

  update public.members m set membership_status='expired'
  where m.application_status='approved' and m.membership_status='active'
    and m.expiry_date < business_day and m.expiry_date + 5 > business_day;
  get diagnostics newly_expired = row_count;

  with moved as (
    update public.members m set membership_status='inactive'
    where m.application_status='approved' and m.membership_status in ('active','expired')
      and m.expiry_date + 5 <= business_day
    returning m.id,m.expiry_date
  ), logged as (
    insert into public.activity_logs(action,entity_type,entity_id,details)
    select 'membership_auto_archived','members',m.id,
      jsonb_build_object('expiry_date',m.expiry_date,'business_day',business_day)
    from moved m returning id
  ) select count(*) into newly_inactive from logged;

  insert into public.membership_history
    (member_id,event_type,plan_id,start_date,expiry_date,details)
  select m.id,'expired',m.plan_id,m.start_date,m.expiry_date,
    jsonb_build_object('archived_at',now(),'archive_reason','five_day_expiry')
  from public.members m
  where m.application_status='approved' and m.membership_status='inactive'
    and m.expiry_date + 5 <= business_day
    and not exists (
      select 1 from public.membership_history h
      where h.member_id=m.id and h.event_type='expired'
        and h.expiry_date=m.expiry_date
    )
  on conflict do nothing;
  get diagnostics archived_periods = row_count;

  update public.membership_history h
    set details=h.details || jsonb_build_object('archived_at',now(),
      'archive_reason','five_day_expiry')
  from public.members m
  where h.member_id=m.id and h.event_type='expired'
    and h.expiry_date=m.expiry_date
    and m.application_status='approved' and m.membership_status='inactive'
    and m.expiry_date + 5 <= business_day
    and not (h.details ? 'archived_at');

  return jsonb_build_object('newly_expired',newly_expired,
    'newly_inactive',newly_inactive,'archived_periods',archived_periods);
end;
$$;
revoke all on function private.process_membership_expiry()
  from public,anon,authenticated,service_role;

-- If a period is replaced by a renewal before the daily job runs, retain it
-- in membership_history in the same transaction as the member update.
create or replace function private.archive_replaced_expired_period()
returns trigger language plpgsql security definer set search_path='' as $$
declare operator_id uuid;
begin
  if old.application_status='approved'
     and old.expiry_date < (now() at time zone 'Asia/Manila')::date
     and new.expiry_date > old.expiry_date then
    select id into operator_id from public.authorized_accounts
      where auth_user_id=auth.uid() and is_active and role in ('admin','staff')
      limit 1;
    insert into public.membership_history
      (member_id,event_type,plan_id,start_date,expiry_date,recorded_by,details)
    values (old.id,'expired',old.plan_id,old.start_date,old.expiry_date,
      operator_id,jsonb_build_object('archived_at',now(),
        'archive_reason','renewed_after_expiry'))
    on conflict do nothing;
    update public.membership_history h
      set details=h.details || jsonb_build_object('archived_at',now(),
        'archive_reason','renewed_after_expiry')
    where h.member_id=old.id and h.event_type='expired'
      and h.expiry_date=old.expiry_date and not (h.details ? 'archived_at');
  end if;
  return new;
end;
$$;
revoke all on function private.archive_replaced_expired_period()
  from public,anon,authenticated,service_role;
create trigger members_archive_replaced_expired_period
  before update of plan_id,start_date,expiry_date on public.members
  for each row execute function private.archive_replaced_expired_period();

-- The admin read path is a safe fallback if a scheduled execution is delayed.
create or replace function public.admin_capture_expired_memberships()
returns integer language plpgsql security definer set search_path='' as $$
declare operator_id uuid; result jsonb;
begin
  select id into operator_id from public.authorized_accounts
  where auth_user_id=auth.uid() and role='admin' and is_active;
  if operator_id is null or (auth.jwt()->>'aal') is distinct from 'aal2' then
    raise exception 'Verified administrator access required';
  end if;
  result := private.process_membership_expiry();
  return (result->>'archived_periods')::integer;
end;
$$;
revoke all on function public.admin_capture_expired_memberships()
  from public,anon,authenticated;
grant execute on function public.admin_capture_expired_memberships()
  to authenticated;

-- Staff search returns the stored status rather than recalculating it from
-- dates. The scheduled function is the single writer of expiry transitions.
create or replace function public.v2_staff_search(p_query text,p_active_only boolean)
returns setof jsonb language plpgsql stable security definer set search_path='' as $$
declare search_term text := lower(btrim(p_query));
begin
  if not exists(select from public.authorized_accounts
      where auth_user_id=auth.uid() and role='staff' and is_active)
     or not public.current_account_session_is_active() then
    raise exception 'Active staff session required';
  end if;
  if search_term is null or length(search_term) not between 2 and 80 then
    raise exception 'Enter 2 to 80 characters to search';
  end if;
  return query
  select jsonb_build_object('id',m.id,'full_name',m.full_name,
    'email',m.email,'mobile',m.mobile,'plan',p.name,
    'plan_price',p.price,'start_date',m.start_date,
    'expiry_date',m.expiry_date,'status',m.membership_status)
  from public.members m left join public.membership_plans p on p.id=m.plan_id
  where m.application_status='approved'
    and (position(search_term in lower(m.full_name))>0
      or position(search_term in lower(coalesce(m.email,'')))>0)
    and (not p_active_only or m.membership_status='active')
  order by m.full_name,m.id limit 25;
end;
$$;

do $schedule$
begin
  if current_setting('cron.timezone') not in ('GMT','UTC') then
    raise exception 'Review pg_cron timezone before scheduling membership archival';
  end if;
  perform cron.schedule('irongrind-v2-membership-five-day-archive',
    '0 16 * * *','select private.process_membership_expiry()');
end;
$schedule$;

-- Reconcile existing overdue memberships once; the scheduled job handles new
-- expirations at midnight Asia/Manila each day thereafter.
select private.process_membership_expiry();
notify pgrst,'reload schema';
commit;

-- Preserve legacy request snapshots in one related archive, then remove only
-- their duplicate JSON copies after exact source-to-archive checks.
begin;
create unique index if not exists membership_history_id_member_id_unique
  on public.membership_history(id, member_id);

create table public.membership_snapshot_archive (
  id uuid primary key default gen_random_uuid(),
  member_id uuid not null references public.members(id),
  request_history_id uuid not null,
  snapshot_kind text not null check (snapshot_kind in ('application','plan_change')),
  snapshot jsonb not null check (jsonb_typeof(snapshot)='object'),
  source_request jsonb not null default '{}'::jsonb check (jsonb_typeof(source_request)='object'),
  archived_at timestamptz not null default now(),
  unique(request_history_id, snapshot_kind),
  foreign key (request_history_id,member_id)
    references public.membership_history(id,member_id)
);
create index membership_snapshot_archive_member_idx
  on public.membership_snapshot_archive(member_id);
alter table public.membership_snapshot_archive enable row level security;
revoke all on public.membership_snapshot_archive from public,anon,authenticated;
grant select on public.membership_snapshot_archive to authenticated;
create policy membership_snapshot_archive_read_operator
  on public.membership_snapshot_archive for select to authenticated
  using (public.admin_dashboard_verified() or exists (
    select 1 from public.authorized_accounts a
    where a.auth_user_id=auth.uid() and a.role='staff' and a.is_active
      and public.current_account_session_is_active()
  ));

do $archive$
declare application_count integer; plan_change_count integer; copied integer; mismatches integer;
begin
  select count(*) into application_count from public.members m
    cross join lateral jsonb_array_elements(coalesce(m.profile_details->'legacy_membership_applications','[]'::jsonb)) a;
  select count(*) into plan_change_count from public.members m
    cross join lateral jsonb_array_elements(coalesce(m.profile_details->'legacy_plan_change_requests','[]'::jsonb)) a;
  if application_count<>70 or plan_change_count<>1 then
    raise exception 'Snapshot source count changed: applications %, plan changes %',application_count,plan_change_count;
  end if;

  insert into public.membership_snapshot_archive(member_id,request_history_id,snapshot_kind,snapshot,source_request)
  select m.id,h.id,'application',a.value,(h.details->'original_request')-'archived_snapshot'
  from public.members m
  cross join lateral jsonb_array_elements(m.profile_details->'legacy_membership_applications') a
  join public.membership_history h on h.id=(a.value->>'id')::uuid
    and h.member_id=m.id and h.event_type='request'
    and h.details->'original_request'->'archived_snapshot'=a.value;
  get diagnostics copied=row_count;
  if copied<>application_count then raise exception 'Application archive copied %, expected %',copied,application_count; end if;

  insert into public.membership_snapshot_archive(member_id,request_history_id,snapshot_kind,snapshot)
  select m.id,h.id,'plan_change',a.value
  from public.members m
  cross join lateral jsonb_array_elements(m.profile_details->'legacy_plan_change_requests') a
  join public.membership_history h on h.member_id=m.id and h.event_type='request'
    and h.request_type='plan_change' and h.recorded_at=(a.value->>'submitted_at')::timestamptz
    and h.amount=(a.value->>'requested_plan_price')::numeric
  join public.membership_plans p on p.id=h.plan_id and lower(p.name)=lower(a.value->>'requested_plan');
  get diagnostics copied=row_count;
  if copied<>plan_change_count then raise exception 'Plan-change archive copied %, expected %',copied,plan_change_count; end if;

  select count(*) into mismatches from public.members m
  cross join lateral jsonb_array_elements(m.profile_details->'legacy_membership_applications') a
  left join public.membership_snapshot_archive s on s.member_id=m.id
    and s.request_history_id=(a.value->>'id')::uuid and s.snapshot_kind='application'
  left join public.membership_history h on h.id=s.request_history_id
  where s.id is null or s.snapshot is distinct from a.value
    or (s.source_request || jsonb_build_object('archived_snapshot',s.snapshot))
       is distinct from h.details->'original_request';
  if mismatches<>0 then raise exception 'Application archive mismatch count %',mismatches; end if;
  select count(*) into mismatches from public.members m
  cross join lateral jsonb_array_elements(m.profile_details->'legacy_plan_change_requests') a
  left join public.membership_snapshot_archive s on s.member_id=m.id
    and s.snapshot_kind='plan_change' and s.snapshot=a.value
  where s.id is null;
  if mismatches<>0 then raise exception 'Plan-change archive mismatch count %',mismatches; end if;
  if (select count(*) from public.membership_snapshot_archive)<>application_count+plan_change_count then
    raise exception 'Archive total mismatch';
  end if;

  update public.members set profile_details=profile_details
    -'legacy_membership_applications'-'legacy_plan_change_requests'
  where profile_details ?| array['legacy_membership_applications','legacy_plan_change_requests'];
  update public.membership_history set details=details-'original_request'
  where event_type='request' and details ? 'original_request';
  if exists(select 1 from public.members where profile_details ?|
      array['legacy_membership_applications','legacy_plan_change_requests'])
      or exists(select 1 from public.membership_history where details ? 'original_request') then
    raise exception 'Duplicate snapshots remain after archive';
  end if;
end;
$archive$;
notify pgrst,'reload schema';
commit;

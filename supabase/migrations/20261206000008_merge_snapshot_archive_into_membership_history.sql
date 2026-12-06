-- Keep the original V1 request documents with their existing typed request
-- events. Verify every archived row inside this transaction before retiring
-- the redundant public archive table.
begin;

lock table public.membership_snapshot_archive in access exclusive mode;
lock table public.membership_history in share row exclusive mode;

do $merge$
declare
  archived_count integer;
  history_count integer;
  updated_count integer;
  mismatch_count integer;
begin
  select count(*) into archived_count from public.membership_snapshot_archive;
  if archived_count <> 71 then
    raise exception 'Expected 71 archived snapshots, found %', archived_count;
  end if;

  if exists (
    select 1 from public.membership_snapshot_archive s
    left join public.membership_history h on h.id = s.request_history_id
    where h.id is null or h.member_id is distinct from s.member_id
      or h.event_type is distinct from 'request'
  ) then
    raise exception 'An archived snapshot has no matching membership request';
  end if;

  if exists (
    select 1 from public.membership_snapshot_archive s
    join public.membership_history h on h.id = s.request_history_id
    where h.details ? 'legacy_snapshots'
  ) then
    raise exception 'A request already contains legacy_snapshots';
  end if;

  select count(distinct request_history_id) into history_count
  from public.membership_snapshot_archive;

  with grouped as (
    select s.request_history_id,
      jsonb_object_agg(s.snapshot_kind, to_jsonb(s)) as legacy_snapshots
    from public.membership_snapshot_archive s
    group by s.request_history_id
  )
  update public.membership_history h
  set details = coalesce(h.details, '{}'::jsonb)
    || jsonb_build_object('legacy_snapshots', grouped.legacy_snapshots)
  from grouped where h.id = grouped.request_history_id;
  get diagnostics updated_count = row_count;
  if updated_count <> history_count then
    raise exception 'Updated % requests, expected %', updated_count, history_count;
  end if;

  select count(*) into mismatch_count
  from public.membership_snapshot_archive s
  join public.membership_history h on h.id = s.request_history_id
  where h.details->'legacy_snapshots'->s.snapshot_kind is distinct from to_jsonb(s);
  if mismatch_count <> 0 then
    raise exception '% archived snapshots did not match after copying', mismatch_count;
  end if;

  select count(*) into mismatch_count
  from public.membership_history h
  cross join lateral jsonb_each(coalesce(h.details->'legacy_snapshots', '{}'::jsonb)) e
  where not exists (
    select 1 from public.membership_snapshot_archive s
    where s.request_history_id = h.id and s.snapshot_kind = e.key
      and to_jsonb(s) = e.value
  );
  if mismatch_count <> 0 then
    raise exception '% unexpected legacy snapshots were written', mismatch_count;
  end if;
end;
$merge$;

drop table public.membership_snapshot_archive;
notify pgrst, 'reload schema';
commit;

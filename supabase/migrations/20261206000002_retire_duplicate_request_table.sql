-- The UI and RPCs now use membership_history. Retire the duplicate table only
-- when every stored row is preserved exactly in membership_history.details.
do $verify$
declare source_count bigint; moved_count bigint; mismatches bigint;
begin
  select count(*) into source_count from public.membership_request_history;
  select count(*) into moved_count from public.membership_history where event_type='request';
  select count(*) into mismatches from public.membership_request_history r
  left join public.membership_history h on h.id=r.id and h.member_id=r.member_id
  where h.id is null or h.details->'original_request' is distinct from to_jsonb(r)
    or h.request_type is distinct from r.request_type
    or h.request_status is distinct from r.status;
  if source_count<70 or moved_count<source_count or mismatches<>0 then
    raise exception 'Request-table retirement refused: source %, moved %, mismatches %',
      source_count,moved_count,mismatches;
  end if;
  if exists(select 1 from pg_publication_tables where pubname='supabase_realtime'
    and schemaname='public' and tablename='membership_request_history') then
    alter publication supabase_realtime drop table public.membership_request_history;
  end if;
end;
$verify$;
drop table public.membership_request_history;
notify pgrst,'reload schema';

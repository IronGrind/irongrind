-- Keep each report's source references on the report row. The historical link
-- identifiers are retained in JSON so no existing report-link data is lost.
begin;

lock table public.reports in share row exclusive mode;
lock table public.report_sources in access exclusive mode;

alter table public.reports
  add column source_links jsonb not null default '[]'::jsonb;
alter table public.reports
  add constraint reports_source_links_array check (jsonb_typeof(source_links) = 'array');
comment on column public.reports.source_links is
  'Source references covered by this report. Each entry has source_type and source_id; migrated entries also retain their former link_id.';

update public.reports r
set source_links = links.items
from (
  select s.report_id,
    jsonb_agg(jsonb_build_object(
      'link_id', s.id,
      'source_type', case
        when s.sale_id is not null then 'sale'
        when s.sale_item_id is not null then 'sale_item'
        when s.product_id is not null then 'product'
        when s.member_id is not null then 'member'
        else 'membership_history' end,
      'source_id', coalesce(s.sale_id, s.sale_item_id, s.product_id,
        s.member_id, s.membership_history_id)::text
    ) order by s.id) as items
  from public.report_sources s
  group by s.report_id
) links
where r.id = links.report_id;

do $verify$
declare
  previous_count bigint;
  embedded_count bigint;
  missing_count bigint;
  report_count bigint;
begin
  select count(*) into report_count from public.reports;
  select count(*) into previous_count from public.report_sources;
  select coalesce(sum(jsonb_array_length(source_links)), 0)
    into embedded_count from public.reports;
  if previous_count <> embedded_count then
    raise exception 'Report links differ: table %, embedded %',
      previous_count, embedded_count;
  end if;

  select count(*) into missing_count
  from public.report_sources s
  join public.reports r on r.id = s.report_id
  where not (r.source_links @> jsonb_build_array(jsonb_build_object(
    'link_id', s.id,
    'source_type', case
      when s.sale_id is not null then 'sale'
      when s.sale_item_id is not null then 'sale_item'
      when s.product_id is not null then 'product'
      when s.member_id is not null then 'member'
      else 'membership_history' end,
    'source_id', coalesce(s.sale_id, s.sale_item_id, s.product_id,
      s.member_id, s.membership_history_id)::text
  )));
  if missing_count <> 0 then
    raise exception '% report links do not match their embedded copies', missing_count;
  end if;
  raise notice 'Verified % reports and % preserved source links',
    report_count, previous_count;
end;
$verify$;

-- The existing report insert trigger calls this helper. Continue producing
-- source links for new reports, now writing them to reports.source_links.
create or replace function public.link_generated_report_source(
  p_report_id uuid, p_source_type text, p_source_id text
) returns void
language plpgsql security definer set search_path = '' as $function$
declare
  source_uuid uuid;
  source_exists boolean := false;
  source_link jsonb;
begin
  if p_source_id is null or p_source_id !~*
      '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$' then
    return;
  end if;
  source_uuid := p_source_id::uuid;

  case p_source_type
    when 'sale' then
      select exists(select 1 from public.sales where id = source_uuid)
        into source_exists;
    when 'sale_item' then
      select exists(select 1 from public.sale_items where id = source_uuid)
        into source_exists;
    when 'product' then
      select exists(select 1 from public.products where id = source_uuid)
        into source_exists;
    when 'member' then
      select exists(select 1 from public.members where id = source_uuid)
        into source_exists;
    when 'membership_history' then
      select exists(select 1 from public.membership_history where id = source_uuid)
        into source_exists;
    else
      raise exception 'Unsupported report source type: %', p_source_type;
  end case;

  if not source_exists then return; end if;
  source_link := jsonb_build_object(
    'source_type', p_source_type, 'source_id', source_uuid::text);
  update public.reports r
  set source_links = r.source_links || jsonb_build_array(source_link)
  where r.id = p_report_id
    and not (r.source_links @> jsonb_build_array(source_link));
end;
$function$;

drop table public.report_sources;
notify pgrst, 'reload schema';
commit;

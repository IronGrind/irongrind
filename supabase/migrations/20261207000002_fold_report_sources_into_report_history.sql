-- Report source IDs are already part of each immutable report snapshot. Keep
-- the retired link rows in report metadata, then remove the extra join table.
begin;
lock table public.generated_reports in share row exclusive mode;
lock table public.generated_report_sources in access exclusive mode;

do $check$
begin
  if exists(select 1 from public.generated_reports where legacy_details ? 'source_links') then
    raise exception 'Existing report source_links metadata requires review';
  end if;
  if exists(select 1 from public.generated_report_sources s
    join public.generated_reports r on r.id=s.report_id
    where not (r.legacy_details ? 'report_data')
      or position(coalesce(s.sale_id::text,s.sale_item_id::text,s.product_id::text,
        s.member_id::text,s.membership_history_id::text)
        in (r.legacy_details->'report_data')::text)=0) then
    raise exception 'A report link cannot be found in its saved report snapshot';
  end if;
end;
$check$;

update public.generated_reports r set legacy_details=r.legacy_details ||
  jsonb_build_object('source_links',(
    select jsonb_agg(jsonb_build_object(
      'link_id',s.id,
      'source_type',case when s.sale_id is not null then 'sale'
        when s.sale_item_id is not null then 'sale_item'
        when s.product_id is not null then 'product'
        when s.member_id is not null then 'member'
        else 'membership_history' end,
      'source_id',coalesce(s.sale_id::text,s.sale_item_id::text,s.product_id::text,
        s.member_id::text,s.membership_history_id::text)) order by s.id)
    from public.generated_report_sources s where s.report_id=r.id))
where exists(select 1 from public.generated_report_sources s where s.report_id=r.id);

do $verify$
declare original_count bigint; archived_count bigint; mismatch_count bigint;
begin
  select count(*) into original_count from public.generated_report_sources;
  select coalesce(sum(jsonb_array_length(legacy_details->'source_links')),0)
    into archived_count from public.generated_reports where legacy_details ? 'source_links';
  if original_count<>archived_count then
    raise exception 'Report source link count mismatch: % vs %',archived_count,original_count;
  end if;
  select count(*) into mismatch_count from public.generated_report_sources s
  join public.generated_reports r on r.id=s.report_id
  where not (r.legacy_details->'source_links' @> jsonb_build_array(jsonb_build_object(
    'link_id',s.id,
    'source_type',case when s.sale_id is not null then 'sale'
      when s.sale_item_id is not null then 'sale_item'
      when s.product_id is not null then 'product'
      when s.member_id is not null then 'member'
      else 'membership_history' end,
    'source_id',coalesce(s.sale_id::text,s.sale_item_id::text,s.product_id::text,
      s.member_id::text,s.membership_history_id::text))));
  if mismatch_count<>0 then
    raise exception '% report source links differ from archived metadata',mismatch_count;
  end if;
end;
$verify$;

drop trigger generated_reports_link_sources on public.generated_reports;
drop function public.generated_report_source_trigger();
drop function public.link_generated_report_related_sources(uuid,text,jsonb);
drop function public.link_generated_report_sources(uuid,text,jsonb);
drop table public.generated_report_sources;
notify pgrst,'reload schema';
commit;

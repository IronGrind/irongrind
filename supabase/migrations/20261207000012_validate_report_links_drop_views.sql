-- Keep report references on reports.source_links, validate them, and remove
-- unused compatibility views. Historical source links remain unchanged.
begin;

create or replace function public.report_source_links_shape_valid(p_links jsonb)
returns boolean language plpgsql immutable set search_path = '' as $function$
declare item jsonb;
begin
  if jsonb_typeof(p_links) is distinct from 'array' then return false; end if;
  for item in select value from jsonb_array_elements(p_links) loop
    if jsonb_typeof(item) is distinct from 'object'
       or jsonb_typeof(item->'source_type') is distinct from 'string'
       or item->>'source_type' not in
         ('sale','sale_item','product','member','membership_history')
       or jsonb_typeof(item->'source_id') is distinct from 'string'
       or item->>'source_id' !~*
         '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$' then
      return false;
    end if;
  end loop;
  return true;
end;
$function$;

do $shape_constraint$
begin
  if not exists(select from pg_catalog.pg_constraint
      where conrelid='public.reports'::regclass
        and conname='reports_source_links_valid_shape') then
    alter table public.reports add constraint reports_source_links_valid_shape
      check (public.report_source_links_shape_valid(source_links)) not valid;
  end if;
end;
$shape_constraint$;
alter table public.reports validate constraint reports_source_links_valid_shape;

create or replace function private.assert_report_source_links(p_links jsonb)
returns void language plpgsql stable security definer set search_path = '' as $function$
declare item jsonb; source_uuid uuid; source_type text; source_exists boolean;
begin
  if not public.report_source_links_shape_valid(p_links) then
    raise exception 'Invalid report source link format' using errcode = '23514';
  end if;
  for item in select value from jsonb_array_elements(p_links) loop
    source_type := item->>'source_type';
    source_uuid := (item->>'source_id')::uuid;
    case source_type
      when 'sale' then
        select exists(select from public.sales where id=source_uuid) into source_exists;
      when 'sale_item' then
        select exists(select from public.sale_items where id=source_uuid) into source_exists;
      when 'product' then
        select exists(select from public.products where id=source_uuid) into source_exists;
      when 'member' then
        select exists(select from public.members where id=source_uuid) into source_exists;
      when 'membership_history' then
        select exists(select from public.membership_history where id=source_uuid)
          into source_exists;
    end case;
    if not source_exists then
      raise exception 'Report source does not exist: %', source_type
        using errcode = '23503';
    end if;
  end loop;
end;
$function$;
revoke all on function private.assert_report_source_links(jsonb)
  from public,anon,authenticated,service_role;

create or replace function private.validate_report_source_links_trigger()
returns trigger language plpgsql security definer set search_path = '' as $function$
begin
  perform private.assert_report_source_links(new.source_links);
  return new;
end;
$function$;
revoke all on function private.validate_report_source_links_trigger()
  from public,anon,authenticated,service_role;
do $validation_trigger$
begin
  if not exists(select from pg_catalog.pg_trigger
      where tgrelid='public.reports'::regclass
        and tgname='reports_validate_source_links' and not tgisinternal) then
    create trigger reports_validate_source_links
      before insert or update of source_links on public.reports
      for each row execute function private.validate_report_source_links_trigger();
  end if;
end;
$validation_trigger$;

-- Check all pre-existing links before changing the report writer.
do $verify$
declare report_row record; report_count integer := 0; link_count integer := 0;
begin
  for report_row in select id,source_links from public.reports loop
    perform private.assert_report_source_links(report_row.source_links);
    report_count := report_count + 1;
    link_count := link_count + jsonb_array_length(report_row.source_links);
  end loop;
  if report_count <> 12 or link_count <> 22 then
    raise exception 'Expected 12 preserved reports and 22 links, found % and %',
      report_count,link_count;
  end if;
end;
$verify$;

-- A missing source identifier means that row has no database source to link.
-- A supplied but invalid identifier is an error, rather than a silent omission.
create or replace function public.link_generated_report_source(
  p_report_id uuid,p_source_type text,p_source_id text)
returns void language plpgsql security definer set search_path = '' as $function$
declare source_link jsonb;
begin
  if p_source_id is null then return; end if;
  source_link := jsonb_build_object('source_type',p_source_type,
    'source_id',p_source_id);
  perform private.assert_report_source_links(jsonb_build_array(source_link));
  update public.reports r
    set source_links=r.source_links || jsonb_build_array(source_link)
    where r.id=p_report_id
      and not (r.source_links @> jsonb_build_array(source_link));
end;
$function$;

-- Membership reports use membership_history row IDs. A report row may also
-- explicitly name a history ID, even when its report type is sales or members.
create or replace function public.link_generated_report_rows(
  p_report_id uuid,p_report_type text,p_rows jsonb)
returns void language plpgsql security definer set search_path = '' as $function$
declare report_row jsonb; line_row jsonb; source_id text;
begin
  if jsonb_typeof(p_rows) is distinct from 'array' then return; end if;
  for report_row in select value from jsonb_array_elements(p_rows) loop
    if p_report_type in ('sales','sale-items') then
      perform public.link_generated_report_source(p_report_id,'sale',
        coalesce(report_row->>'databaseId',report_row->>'sale_database_id'));
    end if;
    if p_report_type='sale-items' then
      perform public.link_generated_report_source(p_report_id,'sale_item',
        report_row->>'sale_item_id');
      perform public.link_generated_report_source(p_report_id,'product',
        report_row->>'product_id');
    end if;
    if p_report_type='inventory' then
      perform public.link_generated_report_source(p_report_id,'product',
        report_row->>'id');
    end if;
    if p_report_type='members' then
      perform public.link_generated_report_source(p_report_id,'member',
        report_row->>'id');
    end if;
    source_id := report_row->>'membership_history_id';
    if p_report_type in ('membership-history','membership-applications') then
      source_id := coalesce(source_id,report_row->>'id');
    end if;
    perform public.link_generated_report_source(p_report_id,
      'membership_history',source_id);
    if p_report_type in
      ('sales','sale-items','membership-history','membership-applications') then
      perform public.link_generated_report_source(p_report_id,'member',
        coalesce(report_row->>'member_id',report_row->>'memberId'));
    end if;
    if p_report_type='sales' and jsonb_typeof(report_row->'lineItems')='array' then
      for line_row in select value from jsonb_array_elements(report_row->'lineItems') loop
        perform public.link_generated_report_source(p_report_id,'product',
          line_row->>'productId');
      end loop;
    end if;
  end loop;
end;
$function$;

-- The insert trigger writes links first; the RPC confirms that every explicit
-- membership-history row in its snapshot was linked in the same transaction.
create or replace function public.record_generated_report(
  p_report_type text,p_period_label text,p_period_start date,p_period_end date,
  p_filters jsonb,p_output_format text,p_record_count integer,p_report_data jsonb)
returns uuid language plpgsql security definer set search_path = '' as $function$
declare operator_id uuid; report_id uuid;
begin
  select id into operator_id from public.authorized_accounts
    where auth_user_id=auth.uid() and role='admin' and is_active;
  if operator_id is null or (auth.jwt()->>'aal') is distinct from 'aal2' then
    raise exception 'Verified administrator access required';
  end if;
  if p_output_format is null or p_output_format not in ('preview','print','pdf','zip')
     or p_record_count is null or p_record_count<0
     or jsonb_typeof(p_report_data) is distinct from 'array'
     or jsonb_typeof(p_filters) is distinct from 'object' then
    raise exception 'Invalid report metadata';
  end if;
  insert into public.reports(report_type,period_start,period_end,generated_by,legacy_details)
  values(left(btrim(p_report_type),100),p_period_start,p_period_end,operator_id,
    jsonb_build_object('period_label',left(p_period_label,150),'filters',p_filters,
      'output_format',p_output_format,'record_count',p_record_count,
      'report_data',p_report_data)) returning id into report_id;
  if p_report_type in ('membership-history','membership-applications')
     and exists(
       select from jsonb_array_elements(p_report_data) as row_data(item)
       where not exists(
         select from public.reports r,
           jsonb_array_elements(r.source_links) as link(item)
         where r.id=report_id
           and link.item->>'source_type'='membership_history'
           and link.item->>'source_id'=coalesce(row_data.item->>'membership_history_id',
                                                row_data.item->>'id')
       )
     ) then
    raise exception 'Membership-history report source link was not saved';
  end if;
  return report_id;
end;
$function$;

-- Only reports with actual membership-history snapshot rows can be backfilled.
-- The existing five legacy membership reports contain an empty result set.
do $backfill$
declare report_row record;
begin
  for report_row in
    select id,report_type,legacy_details->'report_data' as report_data
    from public.reports
    where report_type in ('membership-history','membership-applications')
      and jsonb_typeof(legacy_details->'report_data')='array'
  loop
    perform public.link_generated_report_rows(report_row.id,report_row.report_type,
      report_row.report_data);
  end loop;
  if exists(
    select from public.reports
    where report_type in ('membership-history','membership-applications')
      and legacy_details ? 'legacy_report_data'
      and (legacy_details->>'legacy_record_count' is distinct from '0'
           or legacy_details->>'legacy_report_data' is distinct from '[]')
  ) then
    raise exception 'Historical membership report requires manual source review';
  end if;
end;
$backfill$;

-- Runtime code and deployed routines no longer reference these aliases.
do $view_dependencies$
begin
  if exists(
    select from pg_catalog.pg_proc p
    join pg_catalog.pg_namespace n on n.oid=p.pronamespace
    where n.nspname in ('public','private')
      and (p.prosrc ilike '%staff_accounts%'
           or p.prosrc ilike '%scanner_devices%')
  ) then
    raise exception 'A deployed routine still refers to a compatibility view';
  end if;
end;
$view_dependencies$;
drop view if exists public.staff_accounts restrict;
drop view if exists public.scanner_devices restrict;

notify pgrst,'reload schema';
commit;

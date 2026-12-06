-- A report row may cover several entities. Link only exact UUIDs present in V2.
begin;
create function public.link_generated_report_related_sources(
  p_report_id uuid,p_report_type text,p_rows jsonb)
returns void language plpgsql security definer set search_path='' as $$
declare row_data jsonb; item_data jsonb; candidate text; source_id uuid;
begin
  if jsonb_typeof(p_rows)<>'array' then return; end if;
  for row_data in select value from jsonb_array_elements(p_rows) loop
    if p_report_type in ('sales','sale-items','membership-history','membership-applications') then
      candidate:=coalesce(row_data->>'member_id',row_data->>'memberId');
      if p_report_type='membership-applications' and candidate is null
          and not exists(select 1 from public.membership_history h
            where h.id::text=row_data->>'id') then
        candidate:=row_data->>'id';
      end if;
      if candidate ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
        source_id:=candidate::uuid;
        insert into public.generated_report_sources(report_id,member_id)
        select p_report_id,m.id from public.members m where m.id=source_id
        on conflict do nothing;
      end if;
    end if;
    if p_report_type='sales' and jsonb_typeof(row_data->'lineItems')='array' then
      for item_data in select value from jsonb_array_elements(row_data->'lineItems') loop
        candidate:=item_data->>'productId';
        if candidate ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
          source_id:=candidate::uuid;
          insert into public.generated_report_sources(report_id,product_id)
          select p_report_id,p.product_id from public.products p where p.product_id=source_id
          on conflict do nothing;
        end if;
      end loop;
    end if;
  end loop;
end;
$$;
revoke all on function public.link_generated_report_related_sources(uuid,text,jsonb)
  from public,anon,authenticated;

create or replace function public.generated_report_source_trigger()
returns trigger language plpgsql set search_path='' as $$
begin
  perform public.link_generated_report_sources(new.id,new.report_type,new.legacy_details->'report_data');
  perform public.link_generated_report_related_sources(new.id,new.report_type,new.legacy_details->'report_data');
  return new;
end;
$$;

do $backfill$
declare report_row public.generated_reports%rowtype;
begin
  for report_row in select * from public.generated_reports
    where legacy_details ? 'report_data' loop
    perform public.link_generated_report_related_sources(report_row.id,report_row.report_type,
      report_row.legacy_details->'report_data');
  end loop;
end;
$backfill$;
notify pgrst,'reload schema';
commit;

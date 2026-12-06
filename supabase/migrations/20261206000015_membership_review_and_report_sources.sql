-- Record the actual reviewer separately from the operator who recorded an event.
-- Link report snapshots only when they contain an exact UUID present in V2.
begin;

alter table public.membership_history
  add column reviewed_by uuid references public.authorized_accounts(id);
update public.membership_history h set reviewed_by=h.recorded_by
where h.event_type='request' and h.reviewed_at is not null
  and h.recorded_by is not null;

create function public.membership_history_assign_reviewer()
returns trigger language plpgsql set search_path='' as $$
begin
  if new.event_type='request' and old.request_status='pending'
      and new.request_status in ('approved','rejected')
      and new.reviewed_by is null then
    new.reviewed_by:=new.recorded_by;
  end if;
  return new;
end;
$$;
create trigger membership_history_assign_reviewer before update of request_status
on public.membership_history for each row
execute function public.membership_history_assign_reviewer();

create or replace function public.membership_request_review_sync()
returns trigger language plpgsql set search_path='' as $$
begin
  if new.application_status is distinct from old.application_status
      and new.application_status in ('approved','rejected') then
    update public.membership_history h
    set request_status=new.application_status, reviewed_at=new.reviewed_at,
      reviewed_by=new.reviewed_by
    where h.member_id=new.id and h.event_type='request'
      and h.request_type='registration' and h.request_status='pending';
  end if;
  return new;
end;
$$;
drop trigger if exists members_sync_registration_request_history on public.members;
drop trigger if exists members_registration_request_sync on public.members;
create trigger members_registration_request_sync after update of application_status on public.members
for each row execute function public.membership_request_review_sync();

create table public.generated_report_sources (
  id bigint generated always as identity primary key,
  report_id uuid not null references public.generated_reports(id) on delete cascade,
  sale_id uuid references public.sales(id),
  sale_item_id uuid references public.sale_items(id),
  product_id uuid references public.products(product_id),
  member_id uuid references public.members(id),
  membership_history_id uuid references public.membership_history(id),
  check (num_nonnulls(sale_id,sale_item_id,product_id,member_id,membership_history_id)=1)
);
create unique index generated_report_sources_sale on public.generated_report_sources(report_id,sale_id)
  where sale_id is not null;
create unique index generated_report_sources_sale_item on public.generated_report_sources(report_id,sale_item_id)
  where sale_item_id is not null;
create unique index generated_report_sources_product on public.generated_report_sources(report_id,product_id)
  where product_id is not null;
create unique index generated_report_sources_member on public.generated_report_sources(report_id,member_id)
  where member_id is not null;
create unique index generated_report_sources_history on public.generated_report_sources(report_id,membership_history_id)
  where membership_history_id is not null;
create index generated_report_sources_report_idx on public.generated_report_sources(report_id);
alter table public.generated_report_sources enable row level security;
revoke all on public.generated_report_sources from public,anon,authenticated;
grant select on public.generated_report_sources to authenticated;
create policy generated_report_sources_admin_read on public.generated_report_sources
  for select to authenticated using ((select public.admin_dashboard_verified()));

create function public.link_generated_report_sources(p_report_id uuid,p_report_type text,p_rows jsonb)
returns void language plpgsql security definer set search_path='' as $$
declare row_data jsonb; candidate text; source_id uuid;
begin
  if jsonb_typeof(p_rows)<>'array' then return; end if;
  for row_data in select value from jsonb_array_elements(p_rows) loop
    if p_report_type in ('sales','sale-items') then
      candidate := coalesce(row_data->>'databaseId',row_data->>'sale_database_id');
      if candidate ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
        source_id := candidate::uuid;
        insert into public.generated_report_sources(report_id,sale_id)
        select p_report_id,s.id from public.sales s where s.id=source_id
        on conflict do nothing;
      end if;
    end if;
    if p_report_type='sale-items' then
      candidate := row_data->>'sale_item_id';
      if candidate ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
        source_id := candidate::uuid;
        insert into public.generated_report_sources(report_id,sale_item_id)
        select p_report_id,i.id from public.sale_items i where i.id=source_id
        on conflict do nothing;
      end if;
    end if;
    if p_report_type in ('inventory','sale-items') then
      candidate := case when p_report_type='inventory' then row_data->>'id'
        else row_data->>'product_id' end;
      if candidate ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
        source_id := candidate::uuid;
        insert into public.generated_report_sources(report_id,product_id)
        select p_report_id,p.product_id from public.products p where p.product_id=source_id
        on conflict do nothing;
      end if;
    end if;
    if p_report_type='members' then
      candidate := row_data->>'id';
      if candidate ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
        source_id := candidate::uuid;
        insert into public.generated_report_sources(report_id,member_id)
        select p_report_id,m.id from public.members m where m.id=source_id
        on conflict do nothing;
      end if;
    end if;
    if p_report_type in ('membership-history','membership-applications') then
      candidate := row_data->>'id';
      if candidate ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
        source_id := candidate::uuid;
        insert into public.generated_report_sources(report_id,membership_history_id)
        select p_report_id,h.id from public.membership_history h where h.id=source_id
        on conflict do nothing;
      end if;
    end if;
  end loop;
end;
$$;
revoke all on function public.link_generated_report_sources(uuid,text,jsonb)
  from public,anon,authenticated;

create function public.generated_report_source_trigger()
returns trigger language plpgsql set search_path='' as $$
begin
  perform public.link_generated_report_sources(new.id,new.report_type,new.legacy_details->'report_data');
  return new;
end;
$$;
create trigger generated_reports_link_sources after insert on public.generated_reports
for each row execute function public.generated_report_source_trigger();

do $backfill$
declare report_row public.generated_reports%rowtype;
begin
  for report_row in select * from public.generated_reports
    where legacy_details ? 'report_data' loop
    perform public.link_generated_report_sources(report_row.id,report_row.report_type,
      report_row.legacy_details->'report_data');
  end loop;
end;
$backfill$;
notify pgrst,'reload schema';
commit;

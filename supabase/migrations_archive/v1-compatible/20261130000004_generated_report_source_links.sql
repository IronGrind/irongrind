create table public.generated_report_sources (
    report_id bigint not null references public.generated_reports (id) on delete cascade,
    sale_id uuid references public.sales (id) on delete cascade,
    product_id uuid references public.products (id) on delete cascade,
    member_id uuid references public.members (id) on delete cascade,
    check (num_nonnulls(sale_id, product_id, member_id) = 1),
    unique nulls not distinct (report_id, sale_id, product_id, member_id)
);

create index generated_report_sources_sale_idx on public.generated_report_sources (sale_id) where sale_id is not null;
create index generated_report_sources_product_idx on public.generated_report_sources (product_id) where product_id is not null;
create index generated_report_sources_member_idx on public.generated_report_sources (member_id) where member_id is not null;

alter table public.generated_report_sources enable row level security;
revoke all on public.generated_report_sources from anon, authenticated, service_role;
grant select on public.generated_report_sources to authenticated;
create policy generated_report_sources_admin_read
    on public.generated_report_sources for select to authenticated
    using ((select private.is_admin()));

create function private.link_generated_report_sources(p_report_id bigint, p_report_type text, p_report_data jsonb)
returns void
language sql
set search_path = ''
as $$
    with report_rows as (
        select value as row
        from jsonb_array_elements(case when jsonb_typeof(p_report_data) = 'array' then p_report_data else '[]'::jsonb end)
    ), source_sales as (
        select s.id, s.member_id
        from public.sales s
        join report_rows r on s.receipt_number = case p_report_type
            when 'sales' then r.row ->> 'id'
            when 'sale-items' then r.row ->> 'sale_id'
        end
    ), source_products as (
        select si.product_id as id
        from public.sale_items si join source_sales s on s.id = si.sale_id
        where p_report_type = 'sales'
        union
        select p.id
        from public.products p join report_rows r on p.id = case
            when pg_input_is_valid(case p_report_type
                when 'sale-items' then coalesce(r.row ->> 'product_id', r.row ->> 'productId')
                when 'inventory' then r.row ->> 'id'
            end, 'uuid') then (case p_report_type
                when 'sale-items' then coalesce(r.row ->> 'product_id', r.row ->> 'productId')
                when 'inventory' then r.row ->> 'id'
            end)::uuid
        end
    ), source_members as (
        select member_id as id from source_sales
        union
        select m.id from public.members m
        join report_rows r on m.id = case
            when pg_input_is_valid(case p_report_type
                when 'members' then r.row ->> 'id'
                when 'membership-applications' then r.row ->> 'member_id'
                when 'membership-history' then r.row ->> 'memberId'
                when 'attendance' then r.row ->> 'memberId'
            end, 'uuid') then (case p_report_type
                when 'members' then r.row ->> 'id'
                when 'membership-applications' then r.row ->> 'member_id'
                when 'membership-history' then r.row ->> 'memberId'
                when 'attendance' then r.row ->> 'memberId'
            end)::uuid
        end
    )
    insert into public.generated_report_sources (report_id, sale_id, product_id, member_id)
    select p_report_id, id, null::uuid, null::uuid from source_sales
    union all
    select p_report_id, null::uuid, id, null::uuid from source_products where id is not null
    union all
    select p_report_id, null::uuid, null::uuid, id from source_members where id is not null
    on conflict do nothing;
$$;

create function private.capture_generated_report_sources()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
    perform private.link_generated_report_sources(new.id, new.report_type, new.report_data);
    return new;
end;
$$;

revoke all on function private.link_generated_report_sources(bigint, text, jsonb) from public, anon, authenticated, service_role;
revoke all on function private.capture_generated_report_sources() from public, anon, authenticated, service_role;

create trigger capture_generated_report_sources
after insert on public.generated_reports
for each row execute function private.capture_generated_report_sources();

do $$
declare
    saved_report record;
begin
    for saved_report in select id, report_type, report_data from public.generated_reports loop
        perform private.link_generated_report_sources(saved_report.id, saved_report.report_type, saved_report.report_data);
    end loop;
end;
$$;

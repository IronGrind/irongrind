-- Keep V1-only transaction and report fields while preserving the normalized
-- V2 ERD and its sales / sale_items / generated_reports entities.
alter table public.sales
    add column legacy_details jsonb not null default '{}'::jsonb
        check (jsonb_typeof(legacy_details) = 'object');

alter table public.sale_items
    add column legacy_details jsonb not null default '{}'::jsonb
        check (jsonb_typeof(legacy_details) = 'object');

alter table public.generated_reports
    add column legacy_details jsonb not null default '{}'::jsonb
        check (jsonb_typeof(legacy_details) = 'object');

-- Clean baseline for the separate IronGrind V2 Supabase project.

create table public.staff_accounts (
    id uuid primary key default gen_random_uuid(),
    auth_user_id uuid unique references auth.users(id) on delete set null,
    full_name text not null check (btrim(full_name) <> ''),
    username text not null check (btrim(username) <> ''),
    role text not null check (role in ('admin', 'staff')),
    is_active boolean not null default true,
    created_at timestamptz not null default now()
);
create unique index staff_accounts_username_key on public.staff_accounts (lower(btrim(username)));

create table public.membership_plans (
    id uuid primary key default gen_random_uuid(),
    name text not null check (btrim(name) <> ''),
    price numeric(12,2) not null check (price >= 0),
    duration_days integer not null check (duration_days > 0),
    is_active boolean not null default true,
    promo_price numeric(12,2),
    promo_starts_at timestamptz,
    promo_ends_at timestamptz,
    check (
        (promo_price is null and promo_starts_at is null and promo_ends_at is null)
        or (promo_price is not null and promo_starts_at is not null and promo_ends_at is not null
            and promo_price >= 0 and promo_price < price and promo_ends_at > promo_starts_at)
    )
);
create unique index membership_plans_name_key on public.membership_plans (lower(btrim(name)));

create table public.members (
    id uuid primary key default gen_random_uuid(),
    auth_user_id uuid unique references auth.users(id) on delete set null,
    full_name text not null check (btrim(full_name) <> ''),
    email text,
    username text,
    mobile text,
    date_of_birth date,
    sex text,
    emergency_contact jsonb not null default '{}' check (jsonb_typeof(emergency_contact) = 'object'),
    application_status text not null default 'pending' check (application_status in ('pending', 'approved', 'rejected')),
    applied_at timestamptz not null default now(),
    reviewed_at timestamptz,
    reviewed_by uuid references public.staff_accounts(id),
    plan_id uuid references public.membership_plans(id),
    start_date date,
    expiry_date date,
    membership_status text check (membership_status in ('active', 'expired', 'inactive')),
    check (
        (application_status = 'pending' and reviewed_at is null and reviewed_by is null)
        or (application_status in ('approved', 'rejected') and reviewed_at is not null and reviewed_by is not null
            and reviewed_at >= applied_at)
    ),
    check (
        (application_status = 'approved' and plan_id is not null and start_date is not null
            and expiry_date is not null and expiry_date >= start_date and membership_status is not null)
        or (application_status <> 'approved' and start_date is null and expiry_date is null and membership_status is null)
    )
);
create unique index members_username_key on public.members (lower(btrim(username))) where nullif(btrim(username), '') is not null;
create unique index members_email_key on public.members (lower(btrim(email))) where nullif(btrim(email), '') is not null;
create index members_plan_idx on public.members (plan_id);

create table public.membership_history (
    id uuid primary key default gen_random_uuid(),
    member_id uuid not null references public.members(id),
    event_type text not null check (event_type in ('approval', 'rejection', 'renewal', 'plan_change')),
    plan_id uuid references public.membership_plans(id),
    start_date date,
    expiry_date date,
    amount numeric(12,2) check (amount >= 0),
    recorded_by uuid not null references public.staff_accounts(id),
    recorded_at timestamptz not null default now(),
    check ((start_date is null and expiry_date is null)
        or (start_date is not null and expiry_date is not null and expiry_date >= start_date))
);
create index membership_history_member_idx on public.membership_history (member_id, recorded_at desc);

create table public.attendance_phone_pairings (
    id uuid primary key default gen_random_uuid(),
    device_label text not null check (btrim(device_label) <> ''),
    paired_by uuid not null references public.staff_accounts(id),
    paired_at timestamptz not null default now(),
    session_token_hash text not null unique check (session_token_hash ~ '^[0-9a-f]{64}$'),
    expires_at timestamptz not null,
    last_seen_at timestamptz,
    revoked_at timestamptz,
    check (expires_at > paired_at),
    check (last_seen_at >= paired_at),
    check (revoked_at >= paired_at)
);

create table public.attendance (
    id uuid primary key default gen_random_uuid(),
    member_id uuid not null references public.members(id),
    time_in timestamptz not null default now(),
    time_out timestamptz,
    scan_source text not null check (scan_source in ('manual', 'mobile_qr')),
    recorded_by uuid not null references public.staff_accounts(id),
    phone_pairing_id uuid references public.attendance_phone_pairings(id),
    check (time_out >= time_in),
    check (phone_pairing_id is null or scan_source = 'mobile_qr')
);
create index attendance_member_idx on public.attendance (member_id, time_in desc);
create unique index attendance_open_visit_key on public.attendance (member_id) where time_out is null;

create table public.products (
    product_id uuid primary key default gen_random_uuid(),
    name text not null check (btrim(name) <> ''),
    selling_price numeric(12,2) not null check (selling_price >= 0),
    stock_quantity integer not null default 0 check (stock_quantity >= 0),
    expiry_date date,
    is_active boolean not null default true,
    promo_price numeric(12,2),
    promo_starts_at timestamptz,
    promo_ends_at timestamptz,
    check (
        (promo_price is null and promo_starts_at is null and promo_ends_at is null)
        or (promo_price is not null and promo_starts_at is not null and promo_ends_at is not null
            and promo_price >= 0 and promo_price < selling_price and promo_ends_at > promo_starts_at)
    )
);

create table public.sales (
    id uuid primary key default gen_random_uuid(),
    member_id uuid references public.members(id),
    sold_at timestamptz not null default now(),
    recorded_by uuid not null references public.staff_accounts(id)
);
create index sales_member_idx on public.sales (member_id, sold_at desc);
create index sales_sold_at_idx on public.sales (sold_at desc);

create table public.sale_items (
    id uuid primary key default gen_random_uuid(),
    sale_id uuid not null references public.sales(id),
    product_id uuid references public.products(product_id),
    plan_id uuid references public.membership_plans(id),
    quantity integer not null check (quantity > 0),
    unit_price numeric(12,2) not null check (unit_price >= 0),
    discount_amount numeric(12,2) not null default 0 check (discount_amount >= 0),
    check (num_nonnulls(product_id, plan_id) = 1),
    check (discount_amount <= quantity * unit_price)
);
comment on column public.sale_items.discount_amount is 'Total discount for the line. The final line charge is quantity times unit_price minus discount_amount.';
create index sale_items_sale_idx on public.sale_items(sale_id);
create index sale_items_product_idx on public.sale_items(product_id) where product_id is not null;
create index sale_items_plan_idx on public.sale_items(plan_id) where plan_id is not null;

create table public.generated_reports (
    id uuid primary key default gen_random_uuid(),
    report_type text not null check (btrim(report_type) <> ''),
    period_start date not null,
    period_end date not null,
    generated_by uuid not null references public.staff_accounts(id),
    generated_at timestamptz not null default now(),
    check (period_end >= period_start)
);
comment on table public.generated_reports is 'Report history. Reports use sales, products, and members as query sources.';

create table public.activity_logs (
    id uuid primary key default gen_random_uuid(),
    actor_auth_user_id uuid references auth.users(id) on delete set null,
    action text not null check (btrim(action) <> ''),
    entity_type text not null check (btrim(entity_type) <> ''),
    entity_id uuid,
    occurred_at timestamptz not null default now(),
    details jsonb not null default '{}' check (jsonb_typeof(details) = 'object')
);
create index activity_logs_occurred_at_idx on public.activity_logs (occurred_at desc);
create index activity_logs_entity_idx on public.activity_logs (entity_type, entity_id);

-- Server workflows will use narrowly scoped RPCs or trusted backend handlers.
-- Limit direct browser access to the member's own data and the active plan catalog.
do $$
declare
    table_name text;
begin
    foreach table_name in array array[
        'staff_accounts', 'membership_plans', 'members', 'membership_history',
        'attendance_phone_pairings', 'attendance', 'products', 'sales',
        'sale_items', 'generated_reports', 'activity_logs'
    ] loop
        execute format('alter table public.%I enable row level security', table_name);
        execute format('revoke all on table public.%I from public, anon, authenticated, service_role', table_name);
        execute format('grant select, insert, update, delete on table public.%I to service_role', table_name);
    end loop;
end
$$;

revoke update, delete on public.activity_logs from service_role;
grant select on public.members, public.membership_history, public.attendance to authenticated;
grant select on public.membership_plans to anon, authenticated;

create policy members_read_own on public.members
    for select to authenticated using (auth_user_id = (select auth.uid()));
create policy membership_history_read_own on public.membership_history
    for select to authenticated using (
        exists (select from public.members where members.id = membership_history.member_id
            and members.auth_user_id = (select auth.uid()))
    );
create policy attendance_read_own on public.attendance
    for select to authenticated using (
        exists (select from public.members where members.id = attendance.member_id
            and members.auth_user_id = (select auth.uid()))
    );
create policy active_membership_plans_read on public.membership_plans
    for select to anon, authenticated using (is_active);

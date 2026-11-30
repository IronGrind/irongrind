create table public.membership_plans (
    name varchar(30) primary key,
    standard_price numeric(12, 2) not null check (standard_price > 0),
    duration_days integer not null check (duration_days > 0)
);

insert into public.membership_plans (name, standard_price, duration_days) values
    ('Monthly', 800, 30),
    ('Half Month', 400, 15),
    ('Walk-in', 80, 1);

alter table public.membership_plans enable row level security;

revoke all on public.membership_plans from anon, authenticated, service_role;
grant select on public.membership_plans to anon, authenticated, service_role;
create policy membership_plans_read on public.membership_plans
    for select to anon, authenticated using (true);

alter table public.members
    add constraint members_membership_plan_fkey
    foreign key (plan) references public.membership_plans (name);

alter table public.membership_applications
    add constraint membership_applications_membership_plan_fkey
    foreign key (plan) references public.membership_plans (name);

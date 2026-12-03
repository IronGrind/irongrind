alter table public.authorized_accounts
    add column if not exists phone_number text,
    add column if not exists gender text;

comment on column public.authorized_accounts.phone_number is
    'Contact number for staff/admin directory records; can be retained independently of an Auth login link.';
comment on column public.authorized_accounts.gender is
    'Gender value supplied for staff/admin directory records; can be retained independently of an Auth login link.';

update public.authorized_accounts a
set phone_number = coalesce(nullif(btrim(a.phone_number), ''), nullif(btrim(u.raw_user_meta_data ->> 'phone_number'), '')),
    gender = coalesce(nullif(btrim(a.gender), ''), nullif(btrim(u.raw_user_meta_data ->> 'gender'), ''))
from auth.users u
where a.auth_user_id = u.id and a.role in ('admin', 'staff')
  and (nullif(btrim(a.phone_number), '') is null or nullif(btrim(a.gender), '') is null);

notify pgrst, 'reload schema';

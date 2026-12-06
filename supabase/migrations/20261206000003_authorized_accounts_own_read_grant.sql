-- Login and staff workspace read the operator's own active account. The
-- existing staff_read_own_active RLS policy already limits visible rows.
grant select on public.authorized_accounts to authenticated;
notify pgrst,'reload schema';

create policy products_read_active_staff on public.products
for select to authenticated using (
    is_active and exists (
        select from public.authorized_accounts a
        where a.auth_user_id = auth.uid() and a.role = 'staff' and a.is_active
    )
);

create function public.staff_list_attendance()
returns table(member_name text, time_in timestamptz, time_out timestamptz)
language plpgsql stable security definer set search_path = '' as $$
begin
    if not exists (select from public.authorized_accounts
                   where auth_user_id = auth.uid() and role = 'staff' and is_active) then
        raise exception 'Active staff access required';
    end if;
    return query
    select m.full_name, a.time_in, a.time_out
    from public.attendance a join public.members m on m.id = a.member_id
    order by a.time_in desc limit 100;
end;
$$;
revoke all on function public.staff_list_attendance() from public, anon;
grant execute on function public.staff_list_attendance() to authenticated;
notify pgrst, 'reload schema';

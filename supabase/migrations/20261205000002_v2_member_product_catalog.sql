-- Members may read active catalog items shown by the V2 member store.
-- Product writes remain restricted to existing administrator policies.
create policy products_read_active_member on public.products
for select to authenticated using (
    is_active and exists (
        select 1 from public.members m
        where m.auth_user_id = auth.uid()
          and m.application_status = 'approved'
    )
);

notify pgrst, 'reload schema';

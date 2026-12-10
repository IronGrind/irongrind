-- Keep imported registration request rows in the same history table aligned
-- with the current member application state after staff/admin review.
create function public.sync_registration_request_history()
returns trigger language plpgsql security definer set search_path='' as $$
begin
  if old.application_status='pending' and new.application_status in ('approved','rejected') then
    update public.membership_history
    set request_status=new.application_status,reviewed_at=new.reviewed_at,recorded_by=new.reviewed_by
    where member_id=new.id and event_type='request' and request_type='registration'
      and request_status='pending';
  end if;
  return new;
end;
$$;
create trigger members_sync_registration_request_history
after update of application_status on public.members
for each row when (old.application_status is distinct from new.application_status)
execute function public.sync_registration_request_history();
revoke all on function public.sync_registration_request_history() from public,anon,authenticated;

do $$
begin
    perform set_config('lock_timeout', '5s', true);
    lock table public.mobile_attendance_scan_events in access exclusive mode;

    if exists (select 1 from public.mobile_attendance_scan_events) then
        raise exception 'Cannot remove mobile_attendance_scan_events while it contains scan records';
    end if;

    drop table public.mobile_attendance_scan_events restrict;
end
$$;

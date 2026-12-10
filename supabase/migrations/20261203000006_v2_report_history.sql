create function public.record_generated_report(
    p_report_type text, p_period_label text, p_period_start date, p_period_end date,
    p_filters jsonb, p_output_format text, p_record_count integer, p_report_data jsonb
)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
    operator_id uuid;
    report_id uuid;
begin
    select id into operator_id from public.authorized_accounts
    where auth_user_id = auth.uid() and role = 'admin' and is_active;
    if operator_id is null or (auth.jwt() ->> 'aal') is distinct from 'aal2' then
        raise exception 'Verified administrator access required';
    end if;
    if p_output_format is null or p_output_format not in ('preview', 'print', 'pdf', 'zip')
       or p_record_count is null or p_record_count < 0
       or jsonb_typeof(p_report_data) is distinct from 'array'
       or jsonb_typeof(p_filters) is distinct from 'object' then
        raise exception 'Invalid report metadata';
    end if;
    insert into public.generated_reports(report_type, period_start, period_end, generated_by, legacy_details)
    values (left(btrim(p_report_type), 100), p_period_start, p_period_end, operator_id,
        jsonb_build_object('period_label', left(p_period_label, 150), 'filters', p_filters,
            'output_format', p_output_format, 'record_count', p_record_count, 'report_data', p_report_data))
    returning id into report_id;
    return report_id;
end;
$$;

revoke all on function public.record_generated_report(text,text,date,date,jsonb,text,integer,jsonb) from public, anon;
grant execute on function public.record_generated_report(text,text,date,date,jsonb,text,integer,jsonb) to authenticated;
notify pgrst, 'reload schema';

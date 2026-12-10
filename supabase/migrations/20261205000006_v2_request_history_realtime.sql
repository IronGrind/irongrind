-- Member portals receive approval and rejection status changes through Realtime.
do $realtime$
begin
  if exists(select 1 from pg_publication where pubname='supabase_realtime')
     and not exists(select 1 from pg_publication_tables
       where pubname='supabase_realtime' and schemaname='public' and tablename='membership_request_history') then
    alter publication supabase_realtime add table public.membership_request_history;
  end if;
end;
$realtime$;

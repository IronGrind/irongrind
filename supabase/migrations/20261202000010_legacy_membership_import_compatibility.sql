-- Preserve imported V1 membership records whose legacy reviewer is unavailable.
-- Historical emails and usernames are retained for audit and recovery, while
-- Supabase Auth links remain the only unique login identity.
drop index if exists public.members_email_key;
drop index if exists public.members_username_key;

alter table public.members
    add column profile_details jsonb not null default '{}'::jsonb check (jsonb_typeof(profile_details) = 'object'),
    drop constraint members_check,
    add constraint members_import_review_check check (
        (application_status = 'pending' and reviewed_at is null and reviewed_by is null)
        or (application_status in ('approved', 'rejected') and reviewed_at is not null and reviewed_at >= applied_at)
    );

alter table public.membership_history
    add column details jsonb not null default '{}'::jsonb check (jsonb_typeof(details) = 'object'),
    alter column recorded_by drop not null,
    drop constraint membership_history_event_type_check,
    add constraint membership_history_event_type_check
        check (event_type in ('approval', 'rejection', 'renewal', 'plan_change', 'expired'));

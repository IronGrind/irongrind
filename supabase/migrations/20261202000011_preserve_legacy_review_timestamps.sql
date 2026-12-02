alter table public.members
    drop constraint members_import_review_check,
    add constraint members_import_review_check check (
        (application_status = 'pending' and reviewed_at is null and reviewed_by is null)
        or (application_status in ('approved', 'rejected') and reviewed_at is not null)
    );

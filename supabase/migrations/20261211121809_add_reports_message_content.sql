-- A reported message's text when it was reported, so an edit or an unsend
-- afterwards doesn't change what the team reviews
-- (docs/backend/api/social.md § POST /reports).
alter table public.reports
  add column message_content text,
  add constraint reports_message_content_check
    check (message_id is not null or message_content is null);

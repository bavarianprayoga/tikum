-- Pin and archive chats, per member (docs/backend/api/chats.md § Pin and
-- archive chats). The API already running doesn't read the new columns, so
-- it keeps working while this applies.

-- Pinning unarchives and archiving unpins, so a member's room is never both.
alter table public.chat_members
  add column pinned_at timestamptz,
  add column archived_at timestamptz,
  add constraint chat_members_pinned_or_archived_check
    check (pinned_at is null or archived_at is null);

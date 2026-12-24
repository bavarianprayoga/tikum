-- A message ends in two ways: its sender unsends it, or Tikum removes it after
-- a report. Both keep the row and `unsent_at`, so chats showed a removed
-- message as unsent, as if the sender had taken it back.
alter table public.messages
  add column is_removed boolean not null default false,
  add constraint messages_removed_check check (not is_removed or unsent_at is not null);

-- Either way nothing the sender wrote stays. Unsending left these behind until
-- now. The check that they're empty comes in a later migration, because the API
-- running while this one applies still leaves them.
delete from public.message_mentions mm
  using public.messages m
  where m.id = mm.message_id and m.unsent_at is not null;

update public.messages
  set edited_at = null, is_forwarded = false, reply_to_id = null
  where unsent_at is not null
    and (edited_at is not null or is_forwarded or reply_to_id is not null);

-- The leftovers of derive_archived_chats_in_rls and add_direct_chat_recipient:
-- the API running since then reads whether a room is archived from its
-- session, and names the recipient of every direct room.
alter table public.chat_rooms
  drop column is_archived,
  drop constraint chat_rooms_recipient_check,
  add constraint chat_rooms_direct_recipient_check
    check ((type = 'direct') = (recipient_id is not null)),
  add constraint chat_rooms_recipient_check check (recipient_id <> created_by);

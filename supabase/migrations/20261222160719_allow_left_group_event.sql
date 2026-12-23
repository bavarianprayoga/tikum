-- Leaving a group (docs/backend/api/chats.md § POST /chats/{id}/leave) adds a
-- "Bima left the group" line. The API already running doesn't write the
-- event, so it keeps working while this applies.
alter table public.messages drop constraint messages_event_check;

alter table public.messages add constraint messages_event_check check (
  event in (
    'group_created', 'member_added', 'left_group', 'joined_session',
    'left_session', 'rescheduled', 'cancelled', 'message_pinned'
  )
);

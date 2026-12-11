-- Edit, forward, pin and mention messages (docs/backend/api/chats.md). The
-- API already running doesn't read the new columns, so it keeps working
-- while this applies.

-- An edit sets `edited_at`. A forwarded message is a new message carrying
-- the label. Both are for text messages only.
alter table public.messages
  add column edited_at timestamptz,
  add column is_forwarded boolean not null default false,
  add constraint messages_text_only_check
    check (kind = 'text' or (edited_at is null and not is_forwarded));

-- Pinning a message adds a "Bima pinned a message" line in group and
-- session chats.
alter table public.messages drop constraint messages_event_check;

alter table public.messages add constraint messages_event_check check (
  event in (
    'group_created', 'member_added', 'joined_session', 'left_session',
    'rescheduled', 'cancelled', 'message_pinned'
  )
);

-- One pinned message per room. Messages are deleted only with their room, so
-- the `set null` doesn't happen in practice.
alter table public.chat_rooms
  add column pinned_message_id uuid references public.messages (id) on delete set null;

create index chat_rooms_pinned_message_id_idx on public.chat_rooms (pinned_message_id)
  where pinned_message_id is not null;

-- The members a message mentions (group and session chats, checked by the
-- API). A mention lets the push through a muted room.
create table public.message_mentions (
  message_id uuid not null references public.messages (id) on delete cascade,
  user_id uuid not null references public.profiles (id) on delete restrict,
  primary key (message_id, user_id)
);

alter table public.message_mentions enable row level security;

create index message_mentions_user_id_idx on public.message_mentions (user_id);

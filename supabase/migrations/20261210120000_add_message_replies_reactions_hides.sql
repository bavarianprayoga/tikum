-- Replies, reactions and "Delete for me" (docs/backend/api/chats.md), and
-- chat_room_changes, the Realtime signal for what changes a chat without
-- changing a `messages` row: reactions and reads (docs/backend/realtime.md).

-- A reply quotes an earlier text message of the same room (checked by the
-- API). It keeps its place when the quoted message is unsent; the quote then
-- reads "Message unsent".
alter table public.messages
  add column reply_to_id uuid references public.messages (id) on delete set null,
  add constraint messages_reply_check check (kind = 'text' or reply_to_id is null);

create index messages_reply_to_id_idx on public.messages (reply_to_id)
  where reply_to_id is not null;

-- One reaction per member per message, from a fixed set.
create table public.message_reactions (
  message_id uuid not null references public.messages (id) on delete cascade,
  user_id uuid not null references public.profiles (id) on delete restrict,
  emoji text not null check (emoji in ('👍', '❤️', '😂', '😮', '😢', '🙏')),
  reacted_at timestamptz not null default now(),
  primary key (message_id, user_id)
);

alter table public.message_reactions enable row level security;

create index message_reactions_user_id_idx on public.message_reactions (user_id);

-- "Delete for me": the message stays for everyone else.
create table public.message_hides (
  message_id uuid not null references public.messages (id) on delete cascade,
  user_id uuid not null references public.profiles (id) on delete restrict,
  hidden_at timestamptz not null default now(),
  primary key (message_id, user_id)
);

alter table public.message_hides enable row level security;

create index message_hides_user_id_idx on public.message_hides (user_id);

-- One row per room, touched by the API when a reaction changes or a member
-- reads messages they hadn't. Members read it through Realtime, like
-- `messages`; the row says only that the room changed.
create table public.chat_room_changes (
  chat_room_id uuid primary key references public.chat_rooms (id) on delete cascade,
  changed_at timestamptz not null default now()
);

alter table public.chat_room_changes enable row level security;

grant select on public.chat_room_changes to authenticated;

create policy "members read their rooms' changes"
  on public.chat_room_changes
  for select
  to authenticated
  using (private.is_chat_member(chat_room_id));

alter publication supabase_realtime add table public.chat_room_changes;

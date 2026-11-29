-- Chat rooms, members, messages and attachments, plus the one RLS policy
-- Tikum has: members read their rooms' messages through Realtime
-- (docs/backend/database.md § Row level security, docs/backend/realtime.md).

create table public.chat_rooms (
  id uuid primary key default gen_random_uuid(),
  type text not null check (type in ('session', 'direct', 'group')),
  session_id uuid unique references public.sessions (id) on delete restrict,
  name text check (char_length(name) between 1 and 50),
  request_status text check (request_status in ('pending', 'accepted', 'declined')),
  is_archived boolean not null default false,
  created_by uuid not null references public.profiles (id) on delete restrict,
  created_at timestamptz not null default now(),
  check ((type = 'session') = (session_id is not null)),
  constraint chat_rooms_group_name_check check ((type = 'group') = (name is not null)),
  check (type = 'direct' or request_status is null)
);

alter table public.chat_rooms enable row level security;

create table public.chat_members (
  chat_room_id uuid not null references public.chat_rooms (id) on delete cascade,
  user_id uuid not null references public.profiles (id) on delete restrict,
  is_muted boolean not null default false,
  joined_at timestamptz not null default now(),
  last_read_at timestamptz,
  primary key (chat_room_id, user_id)
);

alter table public.chat_members enable row level security;

create index chat_members_user_id_idx on public.chat_members (user_id);

create table public.messages (
  id uuid primary key default gen_random_uuid(),
  chat_room_id uuid not null references public.chat_rooms (id) on delete restrict,
  sender_id uuid not null references public.profiles (id) on delete restrict,
  kind text not null default 'text' check (kind in ('text', 'system')),
  event text check (
    event in ('group_created', 'member_added', 'joined_session', 'left_session', 'rescheduled', 'cancelled')
  ),
  subject_id uuid references public.profiles (id) on delete restrict,
  content text check (char_length(content) <= 4000),
  sent_at timestamptz not null default now(),
  unsent_at timestamptz,
  check (unsent_at is null or content is null),
  constraint messages_system_event_check check ((kind = 'system') = (event is not null)),
  constraint messages_system_content_check check (kind = 'text' or content is null),
  -- Only `member_added` names a second person (who was added).
  constraint messages_subject_check
    check ((event is not distinct from 'member_added') = (subject_id is not null))
);

alter table public.messages enable row level security;

create index messages_chat_room_id_sent_at_id_idx on public.messages (chat_room_id, sent_at desc, id desc);

create table public.message_attachments (
  id uuid primary key default gen_random_uuid(),
  message_id uuid not null references public.messages (id) on delete cascade,
  file_path text not null unique,
  media_type text not null check (media_type in ('photo', 'video')),
  thumbnail_path text,
  duration_seconds integer,
  width integer check (width > 0),
  height integer check (height > 0),
  check ((media_type = 'video') = (thumbnail_path is not null)),
  check (media_type = 'photo' or duration_seconds between 1 and 60)
);

alter table public.message_attachments enable row level security;

create index message_attachments_message_id_idx on public.message_attachments (message_id);

-- Membership check for the `messages` policy. A policy's subquery runs with the
-- caller's rights, and `chat_members` has RLS with no policy, so it would see
-- no rows. A security definer function runs as its owner instead, in a schema
-- the Data API doesn't expose (Supabase: RLS § Use security definer functions).
create schema private;

create function private.is_chat_member(room_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.chat_members m
    where m.chat_room_id = room_id
      and m.user_id = (select auth.uid())
  );
$$;

revoke execute on function private.is_chat_member(uuid) from public, anon;
grant usage on schema private to authenticated;
grant execute on function private.is_chat_member(uuid) to authenticated;

grant select on public.messages to authenticated;

create policy "members read messages"
  on public.messages
  for select
  to authenticated
  using (private.is_chat_member(chat_room_id));

alter publication supabase_realtime add table public.messages;

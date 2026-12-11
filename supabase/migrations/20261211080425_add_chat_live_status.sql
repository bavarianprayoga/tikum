-- Online / last seen (me.md § PATCH /me, objects.md § ChatRoom) and the
-- typing indicator (realtime.md § Typing). The API already running doesn't
-- read the columns, so it keeps working while this applies.
alter table public.profiles
  add column last_seen_at timestamptz,
  add column last_seen_visibility text not null default 'everyone'
    check (last_seen_visibility in ('everyone', 'friends', 'nobody'));

-- Whether the current user hid the message: "Delete for me", or a message
-- from someone they blocked (chats.md § POST /chats/{id}/messages).
-- `message_hides` has RLS with no policy, so it's a security definer
-- function like `private.is_chat_member`.
create function private.is_message_hidden(msg_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.message_hides h
    where h.message_id = msg_id
      and h.user_id = (select auth.uid())
  );
$$;

revoke execute on function private.is_message_hidden(uuid) from public, anon;
grant execute on function private.is_message_hidden(uuid) to authenticated;

-- Realtime no longer passes a member the messages hidden from them, so a
-- blocked sender's message never reaches the blocker's device.
alter policy "members read messages"
  on public.messages
  using (
    private.is_chat_member(chat_room_id)
    and not private.is_message_hidden(id)
  );

-- Typing: Realtime Broadcast on the private channel `chat:{room id}`
-- (Supabase: Realtime Authorization). The same channel carries the Postgres
-- Changes of `messages` and `chat_room_changes`, and Realtime refuses a
-- private join without read access, so reading needs membership only.
-- `case` keeps the uuid cast away from topics that aren't `chat:{uuid}`
-- (PostgreSQL: expression evaluation rules).
create function private.can_read_chat_topic(topic text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select case
    when topic ~ '^chat:[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
      then private.is_chat_member(substr(topic, 6)::uuid)
    else false
  end;
$$;

-- Sending typing follows the send rules (chats.md § POST
-- /chats/{id}/messages): a member of a room that isn't archived, and in a
-- direct room no block either way, a request that isn't declined, and not
-- the recipient of a pending request, whose reading stays hidden until
-- they reply. Blocks don't apply to group and session chats.
create function private.can_type_in_chat_topic(topic text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select case
    when topic ~ '^chat:[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
      then exists (
        select 1
        from public.chat_rooms r
        join public.chat_members m
          on m.chat_room_id = r.id and m.user_id = (select auth.uid())
        where r.id = substr(topic, 6)::uuid
          and not r.is_archived
          and (
            r.type <> 'direct'
            or (
              r.request_status is distinct from 'declined'
              and (r.request_status is distinct from 'pending' or r.created_by = m.user_id)
              and not exists (
                select 1
                from public.chat_members o
                join public.blocks b
                  on (b.blocker_id = o.user_id and b.blocked_id = m.user_id)
                  or (b.blocker_id = m.user_id and b.blocked_id = o.user_id)
                where o.chat_room_id = r.id
                  and o.user_id <> m.user_id
              )
            )
          )
      )
    else false
  end;
$$;

revoke execute on function private.can_read_chat_topic(text) from public, anon;
revoke execute on function private.can_type_in_chat_topic(text) from public, anon;
grant execute on function private.can_read_chat_topic(text) to authenticated;
grant execute on function private.can_type_in_chat_topic(text) to authenticated;

create policy "chat members receive typing"
  on realtime.messages
  for select
  to authenticated
  using (
    realtime.messages.extension = 'broadcast'
    and private.can_read_chat_topic((select realtime.topic()))
  );

create policy "chat members who may send type"
  on realtime.messages
  for insert
  to authenticated
  with check (
    realtime.messages.extension = 'broadcast'
    and private.can_type_in_chat_topic((select realtime.topic()))
  );

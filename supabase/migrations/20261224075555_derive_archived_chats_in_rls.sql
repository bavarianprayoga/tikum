-- Whether a session chat is read-only follows from its session, which is
-- cancelled or rescheduled, and the other person of a direct room is on the
-- room itself (add_direct_chat_recipient). The typing policy's function reads
-- both there, no longer `chat_rooms.is_archived`, a copy of the session's
-- status that a later migration drops. The API already running still writes
-- and reads the copy, so it keeps working. `create or replace` keeps the
-- grants and the policy that calls it.
create or replace function private.can_type_in_chat_topic(topic text)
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
        join public.profiles p on p.id = m.user_id
        where r.id = substr(topic, 6)::uuid
          and not exists (
            select 1
            from public.sessions s
            where s.id = r.session_id
              and s.status in ('cancelled', 'rescheduled')
          )
          and p.deleted_at is null
          and (p.suspended_until is null or p.suspended_until <= now())
          and (
            r.type <> 'direct'
            or (
              r.request_status is distinct from 'declined'
              and (r.request_status is distinct from 'pending' or r.created_by = m.user_id)
              and not exists (
                select 1
                from public.blocks b
                where (b.blocker_id = r.created_by and b.blocked_id = r.recipient_id)
                   or (b.blocker_id = r.recipient_id and b.blocked_id = r.created_by)
              )
            )
          )
      )
    else false
  end;
$$;

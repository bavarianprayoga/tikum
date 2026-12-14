-- A suspended or deleted account keeps its access token until it expires,
-- and only ProfileGuard refuses it, on the API (social.md § Reviewing
-- reports, me.md § DELETE /me). Realtime reads `messages` and
-- `chat_room_changes`, and joins and sends typing on `chat:{room id}`,
-- through these functions, which checked membership only, so such an
-- account still received new messages and could type. They now also need a
-- live profile that isn't suspended, as ProfileGuard does. `create or
-- replace` keeps the grants and the policies that call them.
create or replace function private.is_chat_member(room_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.chat_members m
    join public.profiles p on p.id = m.user_id
    where m.chat_room_id = room_id
      and m.user_id = (select auth.uid())
      and p.deleted_at is null
      and (p.suspended_until is null or p.suspended_until <= now())
  );
$$;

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
          and not r.is_archived
          and p.deleted_at is null
          and (p.suspended_until is null or p.suspended_until <= now())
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

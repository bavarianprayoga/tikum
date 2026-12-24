import { sql } from 'kysely';

// The lists of GET /chats and the counts of Me share these predicates
// (objects.md § Me, `unread_chat_count` and `message_request_count`). They
// read `chat_rooms as r` and the viewer's own `chat_members as m` row.

export type ChatsFilter = 'active' | 'archived' | 'requests';

/** `true` when the room has a message the viewer didn't hide. */
function hasMessage(viewerId: string) {
  return sql<boolean>`exists (
    select 1 from messages msg
    where msg.chat_room_id = r.id and ${notHiddenFrom('msg', viewerId)}
  )`;
}

/**
 * `true` when room `r` is one of the viewer's Messages, archived by them or
 * not: not an archived session chat, not a declined request, not an incoming
 * pending request, and not a direct room without messages that someone else
 * started (a request only appears once it says something). Pinning and
 * archiving a chat take these rooms only (chats.md § Pin and archive chats).
 */
export function inMessages(viewerId: string) {
  return sql<boolean>`(
    not r.is_archived
    and r.request_status is distinct from 'declined'
    and (r.request_status is distinct from 'pending' or r.created_by = ${viewerId}::uuid)
    and (r.type <> 'direct' or r.created_by = ${viewerId}::uuid or ${hasMessage(viewerId)})
  )`;
}

/**
 * `true` when room `r` is in the viewer's `filter` list of GET /chats:
 * - `active`: `inMessages` and not archived by the viewer;
 * - `archived`: archived session chats, and the rooms of `inMessages` the
 *   viewer archived;
 * - `requests`: incoming pending requests with at least one message, except
 *   from someone the viewer blocked.
 */
export function listedIn(filter: ChatsFilter, viewerId: string) {
  switch (filter) {
    case 'active':
      return sql<boolean>`(${inMessages(viewerId)} and m.archived_at is null)`;
    case 'archived':
      return sql<boolean>`(
        r.is_archived or (m.archived_at is not null and ${inMessages(viewerId)})
      )`;
    case 'requests':
      return sql<boolean>`(
        r.request_status = 'pending'
        and r.created_by <> ${viewerId}::uuid
        and ${hasMessage(viewerId)}
        and not exists (
          select 1 from blocks b
          where b.blocker_id = ${viewerId}::uuid and b.blocked_id = r.created_by
        )
      )`;
  }
}

/**
 * The `from … where` of the viewer's unread messages in room `r`: `text`
 * messages from others after the viewer's `last_read_at`, all of them when
 * it's `null`, except those hidden from the viewer. System messages don't
 * count; unsent ones do.
 */
function unreadMessages(viewerId: string) {
  return sql`from messages msg
    where msg.chat_room_id = r.id
      and msg.kind = 'text'
      and msg.sender_id <> ${viewerId}::uuid
      and (m.last_read_at is null or msg.sent_at > m.last_read_at)
      and ${notHiddenFrom('msg', viewerId)}`;
}

/** ChatRoom's `unread_count`. */
export function unreadCount(viewerId: string) {
  return sql<number>`(select count(*)::int ${unreadMessages(viewerId)})`;
}

/** `true` when the room has an unread message: Me's `unread_chat_count` counts these rooms. */
export function hasUnread(viewerId: string) {
  return sql<boolean>`exists (select 1 ${unreadMessages(viewerId)})`;
}

/**
 * `true` unless message `alias` is hidden from the viewer (`message_hides`):
 * they deleted it for themselves, or it came from someone they blocked.
 */
export function notHiddenFrom(
  alias: 'msg' | 't' | 'p' | 'side',
  viewerId: string,
) {
  return sql<boolean>`not exists (
    select 1 from message_hides h
    where h.message_id = ${sql.ref(`${alias}.id`)} and h.user_id = ${viewerId}::uuid
  )`;
}

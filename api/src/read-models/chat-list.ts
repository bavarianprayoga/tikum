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
 * `true` when room `r` is the chat of a cancelled or rescheduled session: an
 * archived, read-only room (chats.md § Room types and membership). Written
 * this way it costs the chat list nothing measurable; an `exists` added
 * 0.8 ms per page for a user with 80 rooms (24 December 2026).
 */
export const isArchived = sql<boolean>`(r.type = 'session' and (
  select rs.status in ('cancelled', 'rescheduled') from sessions rs
  where rs.id = r.session_id
))`;

/** The other person of direct room `r`, `null` in a room of another type. */
export function otherUserId(viewerId: string) {
  return sql<
    string | null
  >`case when r.created_by = ${viewerId}::uuid then r.recipient_id
    when r.recipient_id is not null then r.created_by end`;
}

/** `true` when `r` is the direct room of `a` and `b`, through the unique (least, greatest) index. */
export function isDirectRoomOf(a: string, b: string) {
  return sql<boolean>`(
    r.recipient_id is not null
    and least(r.created_by, r.recipient_id) = least(${a}::uuid, ${b}::uuid)
    and greatest(r.created_by, r.recipient_id) = greatest(${a}::uuid, ${b}::uuid)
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
    not ${isArchived}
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
        ${isArchived} or (m.archived_at is not null and ${inMessages(viewerId)})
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
 * count; unsent ones do. With `coalesce`, not an `or`, the time is a condition
 * on the `(chat_room_id, sent_at desc, id desc)` index: a chat with nothing
 * new reads no messages.
 */
function unreadMessages(viewerId: string) {
  return sql`from messages msg
    where msg.chat_room_id = r.id
      and msg.kind = 'text'
      and msg.sender_id <> ${viewerId}::uuid
      and msg.sent_at > coalesce(m.last_read_at, '-infinity')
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

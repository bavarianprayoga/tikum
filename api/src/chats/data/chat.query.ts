import { Injectable } from '@nestjs/common';
import { sql, type ExpressionBuilder } from 'kysely';
import { jsonArrayFrom, jsonObjectFrom } from 'kysely/helpers/postgres';
import type { Database, Executor } from '../../database/executor.js';
import { escapeLike } from '../../database/like.js';
import {
  blockedEitherWay,
  isFriend,
  sessionSummary,
} from '../../sessions/data/session.query.js';

export type ChatsFilter = 'active' | 'archived' | 'requests';

/**
 * The filter, the last item's pin key, its sort key and its room id (keyset
 * pagination). The pin key is the caller's `pinned_at` in the `active` list,
 * `null` when not pinned and in the other lists. The sort key is the last
 * message's `sent_at`, else the room's `created_at`.
 */
export type ChatsCursor = [
  filter: ChatsFilter,
  pin: string | null,
  key: string,
  id: string,
];

/** `GET /chats/{id}/media`: the last item's `sent_at`, message id and attachment position. */
export type MediaCursor = [key: string, messageId: string, position: number];

// The lists of GET /chats and the counts of Me share these predicates
// (objects.md § Me, `unread_chat_count` and `message_request_count`). They
// read `chat_rooms as r` and the viewer's own `chat_members as m` row.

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
 * - `requests`: incoming pending requests with at least one message.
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
function notHiddenFrom(alias: 'msg' | 't' | 'p' | 'side', viewerId: string) {
  return sql<boolean>`not exists (
    select 1 from message_hides h
    where h.message_id = ${sql.ref(`${alias}.id`)} and h.user_id = ${viewerId}::uuid
  )`;
}

/**
 * Message `alias`'s shared location as the `location` object of objects.md §
 * Message, `null` without one.
 */
function locationOf(alias: 'msg' | 't' | 'p' | 'q') {
  const column = (name: string) => sql.ref(`${alias}.location_${name}`);
  return sql<{
    lat: number;
    lng: number;
    name: string | null;
    address: string | null;
  } | null>`case when ${column('lat')} is not null then json_build_object(
    'lat', ${column('lat')},
    'lng', ${column('lng')},
    'name', ${column('name')},
    'address', ${column('address')}
  ) end`;
}

type ProfileExpressions = ExpressionBuilder<
  Database & { u: Database['profiles'] },
  'u'
>;

/** ProfileSummary columns of `profiles as u` relative to the viewer. */
function profileSummary(viewerId: string) {
  return (eb: ProfileExpressions) => [
    eb.ref('u.id').as('id'),
    eb.ref('u.username').as('username'),
    eb.ref('u.name').as('name'),
    eb.ref('u.photo_path').as('photo_path'),
    isFriend('u.id', viewerId).as('is_friend'),
  ];
}

/**
 * Read models for [ChatRoom](docs/backend/api/objects.md#chatroom) and
 * [Message](docs/backend/api/objects.md#message), one statement each.
 */
@Injectable()
export class ChatQuery {
  /**
   * `GET /chats`: `limit + 1` rooms of the list from after `cursor`, by the
   * last message's `sent_at` (else the room's `created_at`), newest first,
   * then id. In `active`, the caller's pinned rooms come first, the latest
   * pin first: unpinned rooms sort as pinned at `-infinity`.
   */
  list(
    db: Executor,
    viewerId: string,
    filter: ChatsFilter,
    page: { cursor: ChatsCursor | undefined; limit: number },
  ) {
    let query = this.select(db, viewerId).where(listedIn(filter, viewerId));
    if (filter === 'active')
      query = query.orderBy(
        sql`coalesce(m.pinned_at, '-infinity'::timestamptz)`,
        'desc',
      );
    query = query
      .orderBy(sql`coalesce(lm.sent_at, r.created_at)`, 'desc')
      .orderBy('r.id', 'desc');
    if (page.cursor) {
      const [, pin, key, id] = page.cursor;
      query = query.where(
        filter === 'active'
          ? sql<boolean>`(coalesce(m.pinned_at, '-infinity'::timestamptz), coalesce(lm.sent_at, r.created_at), r.id) < (coalesce(${pin}::timestamptz, '-infinity'::timestamptz), ${key}::timestamptz, ${id}::uuid)`
          : sql<boolean>`(coalesce(lm.sent_at, r.created_at), r.id) < (${key}::timestamptz, ${id}::uuid)`,
      );
    }
    return query.limit(page.limit + 1).execute();
  }

  /**
   * `GET /chats/{id}`: the room as a member sees it, with every member by
   * `joined_at`, then user id. Another member's `last_read_at` is hidden
   * from the sender of a request that is pending or declined (chats.md §
   * Message requests) and in a direct room with a block either way (§ Blocks).
   * `other_last_seen_at` follows me.md § Last seen. `pinned_message` is
   * `null` for a viewer the message is hidden from (§ Pinned message).
   * `is_host`: the viewer hosts the room's session, `false` outside a
   * session chat.
   */
  find(db: Executor, viewerId: string, id: string) {
    return this.select(db, viewerId)
      .select((eb) => [
        jsonArrayFrom(
          eb
            .selectFrom('chat_members as cm')
            .select((w) => [
              jsonObjectFrom(
                w
                  .selectFrom('profiles as u')
                  .select(profileSummary(viewerId))
                  .whereRef('u.id', '=', 'cm.user_id'),
              )
                .$notNull()
                .as('user'),
              'cm.joined_at',
              sql<Date | null>`case
                when cm.user_id <> ${viewerId}::uuid
                  and (
                    (r.request_status in ('pending', 'declined') and r.created_by = ${viewerId}::uuid)
                    or (r.type = 'direct' and ${blockedEitherWay('cm.user_id', viewerId)})
                  )
                then null
                else cm.last_read_at
              end`.as('last_read_at'),
            ])
            .whereRef('cm.chat_room_id', '=', 'r.id')
            .orderBy('cm.joined_at')
            .orderBy('cm.user_id'),
        ).as('members'),
        // Direct rooms only: the other member's last activity, when both
        // share it with each other (me.md § Last seen).
        eb
          .selectFrom('chat_members as cm')
          .innerJoin('profiles as u', 'u.id', 'cm.user_id')
          .select(
            sql<Date | null>`case
              when u.deleted_at is null
                and (r.request_status is null or r.request_status = 'accepted')
                and not ${blockedEitherWay('u.id', viewerId)}
                and (select me.last_seen_visibility from profiles me where me.id = ${viewerId}::uuid) <> 'nobody'
                and (
                  u.last_seen_visibility = 'everyone'
                  or (u.last_seen_visibility = 'friends' and ${isFriend('u.id', viewerId)})
                )
              then u.last_seen_at
            end`.as('last_seen_at'),
          )
          .whereRef('cm.chat_room_id', '=', 'r.id')
          .where('r.type', '=', 'direct')
          .where('cm.user_id', '<>', viewerId)
          .as('other_last_seen_at'),
        jsonObjectFrom(
          eb
            .selectFrom('messages as p')
            .select((p) => [
              'p.id',
              jsonObjectFrom(
                p
                  .selectFrom('profiles as u')
                  .select(profileSummary(viewerId))
                  .whereRef('u.id', '=', 'p.sender_id'),
              )
                .$notNull()
                .as('sender'),
              'p.content',
              locationOf('p').as('location'),
              sql<string[]>`array(
                select a.media_type from message_attachments a
                where a.message_id = p.id
                order by a.position
              )`.as('media_types'),
              'p.sent_at',
            ])
            .whereRef('p.id', '=', 'r.pinned_message_id')
            .where(notHiddenFrom('p', viewerId)),
        ).as('pinned_message'),
        sql<boolean>`exists (
          select 1 from sessions s
          where s.id = r.session_id and s.host_id = ${viewerId}::uuid
        )`.as('is_host'),
      ])
      .where('r.id', '=', id)
      .executeTakeFirst();
  }

  /**
   * `GET /chats/{id}/messages`: `limit + 1` messages of the room, system and
   * unsent ones included, on the `(sent_at, id)` key. Before the cursor
   * message (or the latest) newest first; after it oldest first. With `q`,
   * only messages whose `content` contains it, case-insensitive: the room's
   * `(chat_room_id, sent_at desc, id desc)` index reads it newest first and
   * stops after `limit + 1` matches (chats.md § Search in a chat).
   */
  messages(
    db: Executor,
    viewerId: string,
    roomId: string,
    page: { before?: string; after?: string; q?: string; limit: number },
  ) {
    const direction = page.after ? 'asc' : 'desc';
    let query = this.selectMessages(db, viewerId)
      .where('msg.chat_room_id', '=', roomId)
      .where(notHiddenFrom('msg', viewerId))
      .orderBy('msg.sent_at', direction)
      .orderBy('msg.id', direction);
    if (page.q !== undefined)
      query = query.where('msg.content', 'ilike', `%${escapeLike(page.q)}%`);
    if (page.before)
      query = query.where(
        sql<boolean>`(msg.sent_at, msg.id) < (select c.sent_at, c.id from messages c where c.id = ${page.before}::uuid)`,
      );
    if (page.after)
      query = query.where(
        sql<boolean>`(msg.sent_at, msg.id) > (select c.sent_at, c.id from messages c where c.id = ${page.after}::uuid)`,
      );
    return query.limit(page.limit + 1).execute();
  }

  /**
   * `GET /chats/{id}/messages?around=`: up to `half` messages of the room
   * before message `around`, the message, and up to `half` after it, oldest
   * first. Hidden messages are left out, the anchor too.
   */
  around(
    db: Executor,
    viewerId: string,
    roomId: string,
    page: { around: string; half: number },
  ) {
    const side = (op: '<' | '>', direction: 'asc' | 'desc') =>
      db
        .selectFrom('messages as side')
        .select('side.id')
        .where('side.chat_room_id', '=', roomId)
        .where(notHiddenFrom('side', viewerId))
        .where(
          sql<boolean>`(side.sent_at, side.id) ${sql.raw(op)} (select c.sent_at, c.id from messages c where c.id = ${page.around}::uuid)`,
        )
        .orderBy('side.sent_at', direction)
        .orderBy('side.id', direction)
        .limit(page.half);
    return this.selectMessages(db, viewerId)
      .where('msg.chat_room_id', '=', roomId)
      .where(notHiddenFrom('msg', viewerId))
      .where((eb) =>
        eb.or([
          eb('msg.id', '=', page.around),
          eb('msg.id', 'in', side('<', 'desc')),
          eb('msg.id', 'in', side('>', 'asc')),
        ]),
      )
      .orderBy('msg.sent_at')
      .orderBy('msg.id')
      .execute();
  }

  /**
   * `GET /chats/{id}/media`: `limit + 1` attachments of the room's messages
   * that aren't hidden from the viewer, the newest message first, then
   * message id, each message's in `position` order, from after `cursor`.
   */
  media(
    db: Executor,
    viewerId: string,
    roomId: string,
    page: { cursor: MediaCursor | undefined; limit: number },
  ) {
    let query = db
      .selectFrom('message_attachments as a')
      .innerJoin('messages as msg', 'msg.id', 'a.message_id')
      .select((eb) => [
        'msg.id as message_id',
        'msg.sent_at',
        jsonObjectFrom(
          eb
            .selectFrom('profiles as u')
            .select(profileSummary(viewerId))
            .whereRef('u.id', '=', 'msg.sender_id'),
        )
          .$notNull()
          .as('sender'),
        'a.id',
        'a.media_type',
        'a.file_path',
        'a.thumbnail_path',
        'a.duration_seconds',
        'a.width',
        'a.height',
        'a.position',
        // Cursor key with the column's full microsecond precision.
        sql<string>`to_char(msg.sent_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"')`.as(
          'sort_key',
        ),
      ])
      .where('msg.chat_room_id', '=', roomId)
      .where(notHiddenFrom('msg', viewerId))
      .orderBy('msg.sent_at', 'desc')
      .orderBy('msg.id', 'desc')
      .orderBy('a.position');
    if (page.cursor) {
      const [key, messageId, position] = page.cursor;
      query = query.where(
        sql<boolean>`(
          (msg.sent_at, msg.id) < (${key}::timestamptz, ${messageId}::uuid)
          or ((msg.sent_at, msg.id) = (${key}::timestamptz, ${messageId}::uuid) and a.position > ${position})
        )`,
      );
    }
    return query.limit(page.limit + 1).execute();
  }

  /** One message as the viewer sees it. */
  message(db: Executor, viewerId: string, id: string) {
    return this.selectMessages(db, viewerId)
      .where('msg.id', '=', id)
      .executeTakeFirstOrThrow();
  }

  private select(db: Executor, viewerId: string) {
    return db
      .selectFrom('chat_members as m')
      .innerJoin('chat_rooms as r', 'r.id', 'm.chat_room_id')
      .leftJoinLateral(
        (eb) =>
          eb
            .selectFrom('messages as t')
            .select([
              't.id',
              't.sender_id',
              't.event',
              't.content',
              locationOf('t').as('location'),
              't.sent_at',
              't.unsent_at',
              // For the Inbox line of a system message: "Bima joined the
              // session". Null once the profile is gone.
              sql<
                string | null
              >`(select u.name from profiles u where u.id = t.sender_id)`.as(
                'sender_name',
              ),
              sql<
                string | null
              >`(select u.name from profiles u where u.id = t.subject_id)`.as(
                'subject_name',
              ),
              sql<string[]>`array(
                select a.media_type from message_attachments a
                where a.message_id = t.id
                order by a.position
              )`.as('media_types'),
            ])
            .whereRef('t.chat_room_id', '=', 'r.id')
            .where(notHiddenFrom('t', viewerId))
            .orderBy('t.sent_at', 'desc')
            .orderBy('t.id', 'desc')
            .limit(1)
            .as('lm'),
        (join) => join.onTrue(),
      )
      .select((eb) => [
        'r.id',
        'r.type',
        'r.name',
        'r.request_status',
        'r.is_archived',
        'r.created_by',
        'r.created_at',
        'm.is_muted',
        // A pin shows only while the room is in the active list, so one
        // that left it (a cancelled session, a declined request) never does.
        sql<boolean>`(m.pinned_at is not null and ${listedIn('active', viewerId)})`.as(
          'is_pinned',
        ),
        sql<boolean>`m.archived_at is not null`.as('is_archived_for_me'),
        'lm.id as last_message_id',
        'lm.sender_id as last_message_sender_id',
        'lm.event as last_message_event',
        'lm.content as last_message_content',
        'lm.location as last_message_location',
        'lm.sent_at as last_message_sent_at',
        'lm.unsent_at as last_message_unsent_at',
        'lm.media_types as last_message_media_types',
        'lm.sender_name as last_message_sender_name',
        'lm.subject_name as last_message_subject_name',
        // Cursor keys with the columns' full microsecond precision.
        sql<
          string | null
        >`to_char(m.pinned_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"')`.as(
          'pin_key',
        ),
        sql<string>`to_char(coalesce(lm.sent_at, r.created_at) at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"')`.as(
          'sort_key',
        ),
        unreadCount(viewerId).as('unread_count'),
        eb
          .selectFrom('chat_members as cm')
          .select(sql<number>`count(*)::int`.as('n'))
          .whereRef('cm.chat_room_id', '=', 'r.id')
          .as('member_count'),
        jsonObjectFrom(
          eb
            .selectFrom('sessions as s')
            .select(sessionSummary)
            .whereRef('s.id', '=', 'r.session_id'),
        ).as('session'),
        jsonObjectFrom(
          eb
            .selectFrom('chat_members as cm')
            .innerJoin('profiles as u', 'u.id', 'cm.user_id')
            .select(profileSummary(viewerId))
            .whereRef('cm.chat_room_id', '=', 'r.id')
            .where('r.type', '=', 'direct')
            .where('cm.user_id', '<>', viewerId),
        ).as('other_user'),
        jsonArrayFrom(
          eb
            .selectFrom('chat_members as cm')
            .innerJoin('profiles as u', 'u.id', 'cm.user_id')
            .select(profileSummary(viewerId))
            .whereRef('cm.chat_room_id', '=', 'r.id')
            .where('r.type', '=', 'group')
            .where('cm.user_id', '<>', viewerId)
            .orderBy('cm.joined_at')
            .orderBy('cm.user_id')
            .limit(3),
        ).as('members_preview'),
      ])
      .where('m.user_id', '=', viewerId);
  }

  private selectMessages(db: Executor, viewerId: string) {
    return db.selectFrom('messages as msg').select((eb) => [
      'msg.id',
      'msg.chat_room_id',
      'msg.kind',
      'msg.event',
      'msg.content',
      locationOf('msg').as('location'),
      'msg.is_forwarded',
      'msg.sent_at',
      'msg.edited_at',
      'msg.unsent_at',
      jsonObjectFrom(
        eb
          .selectFrom('profiles as u')
          .select(profileSummary(viewerId))
          .whereRef('u.id', '=', 'msg.sender_id'),
      )
        .$notNull()
        .as('sender'),
      // The members the message mentions, by name.
      jsonArrayFrom(
        eb
          .selectFrom('message_mentions as mm')
          .innerJoin('profiles as u', 'u.id', 'mm.user_id')
          .select(profileSummary(viewerId))
          .whereRef('mm.message_id', '=', 'msg.id')
          .orderBy('u.name')
          .orderBy('u.id'),
      ).as('mentions'),
      // The quoted message of a reply, as it is now (unsent: no content).
      // None when a block withheld it from the viewer: its hide was stored
      // in the transaction that sent it, so before `sent_at`, where "Delete
      // for me" comes after (chats.md § Blocks).
      jsonObjectFrom(
        eb
          .selectFrom('messages as q')
          .select((q) => [
            'q.id',
            jsonObjectFrom(
              q
                .selectFrom('profiles as u')
                .select(profileSummary(viewerId))
                .whereRef('u.id', '=', 'q.sender_id'),
            )
              .$notNull()
              .as('sender'),
            'q.content',
            locationOf('q').as('location'),
            sql<string[]>`array(
              select a.media_type from message_attachments a
              where a.message_id = q.id
              order by a.position
            )`.as('media_types'),
            'q.unsent_at',
          ])
          .whereRef('q.id', '=', 'msg.reply_to_id')
          .where(
            sql<boolean>`not exists (
              select 1 from message_hides h
              where h.message_id = q.id
                and h.user_id = ${viewerId}::uuid
                and h.hidden_at <= q.sent_at
            )`,
          ),
      ).as('reply_to'),
      // Each member's reaction, oldest first; the presenter groups them.
      jsonArrayFrom(
        eb
          .selectFrom('message_reactions as x')
          .select((x) => [
            'x.emoji',
            jsonObjectFrom(
              x
                .selectFrom('profiles as u')
                .select(profileSummary(viewerId))
                .whereRef('u.id', '=', 'x.user_id'),
            )
              .$notNull()
              .as('user'),
          ])
          .whereRef('x.message_id', '=', 'msg.id')
          // In a direct room, the reactions someone set after the viewer
          // blocked them are hidden from the viewer (chats.md § Blocks).
          .where(
            sql<boolean>`not exists (
              select 1 from blocks b
              join chat_rooms br on br.id = msg.chat_room_id
              where br.type = 'direct'
                and b.blocker_id = ${viewerId}::uuid
                and b.blocked_id = x.user_id
                and x.reacted_at > b.created_at
            )`,
          )
          .orderBy('x.reacted_at')
          .orderBy('x.user_id'),
      ).as('reactions'),
      jsonObjectFrom(
        eb
          .selectFrom('profiles as u')
          .select(profileSummary(viewerId))
          .whereRef('u.id', '=', 'msg.subject_id'),
      ).as('subject'),
      jsonArrayFrom(
        eb
          .selectFrom('message_attachments as a')
          .select([
            'a.id',
            'a.media_type',
            'a.file_path',
            'a.thumbnail_path',
            'a.duration_seconds',
            'a.width',
            'a.height',
          ])
          .whereRef('a.message_id', '=', 'msg.id')
          .orderBy('a.position'),
      ).as('attachments'),
    ]);
  }
}

export type ChatRoomView = Awaited<ReturnType<ChatQuery['list']>>[number];
export type ChatRoomDetailView = NonNullable<
  Awaited<ReturnType<ChatQuery['find']>>
>;
export type MessageView = Awaited<ReturnType<ChatQuery['message']>>;
export type MediaView = Awaited<ReturnType<ChatQuery['media']>>[number];

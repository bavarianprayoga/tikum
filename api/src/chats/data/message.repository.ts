import { Injectable } from '@nestjs/common';
import { sql } from 'kysely';
import { jsonArrayFrom } from 'kysely/helpers/postgres';
import type { Executor } from '../../database/executor.js';
import type { PushedChatMessage } from '../../notifications/domain/push.js';
import {
  Message,
  MessageAttachment,
  type MentionRange,
  type MessageKind,
  type ReactionEmoji,
} from '../domain/message.js';
import { type MediaType } from '../../uploads/domain/upload.js';

/** An element of `messages.mention_ranges`, as the API sends it. */
export interface MentionRangeRow {
  user_id: string;
  start: number;
  length: number;
}

/** pg sends an array as a Postgres array, so `jsonb` takes the JSON text. */
const toMentionRangeRows = (ranges: MentionRange[]): string =>
  JSON.stringify(
    ranges.map(({ userId, start, length }) => ({
      user_id: userId,
      start,
      length,
    })),
  );

function toMessage(row: {
  id: string;
  chat_room_id: string;
  sender_id: string;
  kind: string;
  content: string | null;
  reply_to_id: string | null;
  is_forwarded: boolean;
  mention_ids: string[];
  mention_ranges: MentionRangeRow[];
  location_lat: number | null;
  location_lng: number | null;
  location_name: string | null;
  location_address: string | null;
  sent_at: Date;
  edited_at: Date | null;
  unsent_at: Date | null;
  is_removed: boolean;
  attachments: {
    file_path: string;
    media_type: string;
    thumbnail_path: string | null;
    duration_seconds: number | null;
    width: number | null;
    height: number | null;
  }[];
}): Message {
  return Message.fromPersistence({
    id: row.id,
    chatRoomId: row.chat_room_id,
    senderId: row.sender_id,
    kind: row.kind as MessageKind,
    content: row.content,
    replyToId: row.reply_to_id,
    isForwarded: row.is_forwarded,
    mentionIds: row.mention_ids,
    mentionRanges: row.mention_ranges.map((r) => ({
      userId: r.user_id,
      start: r.start,
      length: r.length,
    })),
    location:
      row.location_lat === null
        ? null
        : {
            lat: row.location_lat,
            lng: row.location_lng!,
            name: row.location_name,
            address: row.location_address,
          },
    sentAt: row.sent_at,
    editedAt: row.edited_at,
    unsentAt: row.unsent_at,
    isRemoved: row.is_removed,
    attachments: row.attachments.map((a) =>
      MessageAttachment.fromPersistence({
        filePath: a.file_path,
        mediaType: a.media_type as MediaType,
        thumbnailPath: a.thumbnail_path,
        durationSeconds: a.duration_seconds,
        width: a.width,
        height: a.height,
      }),
    ),
  });
}

/**
 * Data Mapper for `Message` (`messages`), its `MessageAttachment`s
 * (`message_attachments`) and its mentions (`message_mentions`).
 */
@Injectable()
export class MessageRepository {
  /** The message with this id in any room: client ids are unique across rooms. */
  async find(db: Executor, id: string): Promise<Message | null> {
    const row = await this.select(db).where('id', '=', id).executeTakeFirst();
    return row ? toMessage(row) : null;
  }

  /** The message with this id in the room, or `null`. */
  async findInRoom(
    db: Executor,
    roomId: string,
    id: string,
  ): Promise<Message | null> {
    const row = await this.select(db)
      .where('id', '=', id)
      .where('chat_room_id', '=', roomId)
      .executeTakeFirst();
    return row ? toMessage(row) : null;
  }

  /**
   * Inserts a text message, `sent_at` taken at the insert (callers hold
   * the room lock), its attachments with their index as `position` and its
   * mentions, and returns its `sent_at`, or `null` when the id is taken. A
   * concurrent insert of the same id makes this wait for its commit and
   * then do nothing.
   */
  async insert(db: Executor, message: Message): Promise<Date | null> {
    const {
      id,
      chatRoomId,
      senderId,
      content,
      replyToId,
      isForwarded,
      mentionIds,
      mentionRanges,
      location,
      attachments,
    } = message.toState();
    const row = await db
      .insertInto('messages')
      .values({
        id,
        chat_room_id: chatRoomId,
        sender_id: senderId,
        kind: 'text',
        content,
        reply_to_id: replyToId,
        is_forwarded: isForwarded,
        mention_ranges: toMentionRangeRows(mentionRanges),
        location_lat: location?.lat,
        location_lng: location?.lng,
        location_name: location?.name,
        location_address: location?.address,
      })
      .onConflict((oc) => oc.column('id').doNothing())
      .returning('sent_at')
      .executeTakeFirst();
    if (!row) return null;
    if (attachments.length)
      await db
        .insertInto('message_attachments')
        .values(
          attachments.map((attachment, position) => {
            const a = attachment.toState();
            return {
              message_id: id,
              position,
              file_path: a.filePath,
              media_type: a.mediaType,
              thumbnail_path: a.thumbnailPath,
              duration_seconds: a.durationSeconds,
              width: a.width,
              height: a.height,
            };
          }),
        )
        .execute();
    if (mentionIds.length)
      await db
        .insertInto('message_mentions')
        .values(
          mentionIds.map((userId) => ({ message_id: id, user_id: userId })),
        )
        .execute();
    return row.sent_at;
  }

  /** Editing: the new text, the mentions' places in it and `edited_at`. */
  async edit(db: Executor, message: Message): Promise<void> {
    const { id, content, mentionRanges, editedAt } = message.toState();
    await db
      .updateTable('messages')
      .set({
        content,
        mention_ranges: toMentionRangeRows(mentionRanges),
        edited_at: editedAt,
      })
      .where('id', '=', id)
      .execute();
  }

  /**
   * A text message for `chat-message-push`, `null` when it's gone or
   * unsent (jobs.md § Idempotency), or in a declined message request: only
   * its recipient could get the push, and they declined it before the job
   * ran (notifications.md § Chat messages). `pendingRequest` is the room's
   * request state now; `first` says no earlier text message is in the room.
   */
  async findForPush(
    db: Executor,
    id: string,
  ): Promise<
    | (Omit<PushedChatMessage, 'opensRequest'> & {
        pendingRequest: boolean;
        first: boolean;
      })
    | null
  > {
    const row = await db
      .selectFrom('messages as m')
      .innerJoin('chat_rooms as r', 'r.id', 'm.chat_room_id')
      .innerJoin('profiles as p', 'p.id', 'm.sender_id')
      .leftJoin('sessions as s', 's.id', 'r.session_id')
      .select((eb) => [
        'm.id',
        'm.chat_room_id',
        'm.content',
        'm.location_lat',
        'm.location_name',
        'r.type',
        'r.name as group_name',
        'r.request_status',
        's.name as session_name',
        'p.name as sender_name',
        jsonArrayFrom(
          eb
            .selectFrom('message_attachments as a')
            .select('a.media_type')
            .whereRef('a.message_id', '=', 'm.id')
            .orderBy('a.position'),
        ).as('attachments'),
        eb
          .not(
            eb.exists(
              eb
                .selectFrom('messages as e')
                .select('e.id')
                .whereRef('e.chat_room_id', '=', 'm.chat_room_id')
                .where('e.kind', '=', 'text')
                .whereRef('e.sent_at', '<', 'm.sent_at'),
            ),
          )
          .$castTo<boolean>()
          .as('first'),
      ])
      .where('m.id', '=', id)
      .where('m.unsent_at', 'is', null)
      .where('r.request_status', 'is distinct from', 'declined')
      .executeTakeFirst();
    if (!row) return null;
    const roomType = row.type as PushedChatMessage['roomType'];
    return {
      id: row.id,
      roomId: row.chat_room_id,
      roomType,
      // A session chat's session is published, so it has a name.
      roomName: roomType === 'session' ? row.session_name : row.group_name,
      senderName: row.sender_name,
      content: row.content,
      location: row.location_lat === null ? null : { name: row.location_name },
      mediaTypes: row.attachments.map((a) => a.media_type as MediaType),
      pendingRequest: row.request_status === 'pending',
      first: row.first,
    };
  }

  /**
   * The device tokens of the message's recipients (notifications.md § Chat
   * messages): the room's members other than the sender who have `messages`
   * push on, haven't muted or archived the room (unless it mentions them)
   * or blocked the sender, don't have the message hidden (`message_hides`,
   * which outlasts a block), and haven't read the room up to the message
   * (`last_read_at < sent_at`).
   */
  async pushTokens(db: Executor, id: string): Promise<string[]> {
    const rows = await db
      .selectFrom('messages as m')
      .innerJoin('chat_members as cm', 'cm.chat_room_id', 'm.chat_room_id')
      .innerJoin('device_tokens as t', 't.user_id', 'cm.user_id')
      .innerJoin('notification_settings as ns', (join) =>
        join
          .onRef('ns.user_id', '=', 'cm.user_id')
          .on('ns.type', '=', 'messages')
          .on('ns.is_enabled', '=', true),
      )
      .select('t.token')
      .where('m.id', '=', id)
      .whereRef('cm.user_id', '<>', 'm.sender_id')
      // A mention gets through a muted or archived room (chats.md §
      // Mentions).
      .where((eb) =>
        eb.or([
          eb.and([
            eb('cm.is_muted', '=', false),
            eb('cm.archived_at', 'is', null),
          ]),
          eb.exists(
            eb
              .selectFrom('message_mentions as mm')
              .select('mm.message_id')
              .whereRef('mm.message_id', '=', 'm.id')
              .whereRef('mm.user_id', '=', 'cm.user_id'),
          ),
        ]),
      )
      .where((eb) =>
        eb.or([
          eb('cm.last_read_at', 'is', null),
          eb('cm.last_read_at', '<', eb.ref('m.sent_at')),
        ]),
      )
      .where((eb) =>
        eb.not(
          eb.exists(
            eb
              .selectFrom('blocks as b')
              .select('b.id')
              .whereRef('b.blocker_id', '=', 'cm.user_id')
              .whereRef('b.blocked_id', '=', 'm.sender_id'),
          ),
        ),
      )
      .where((eb) =>
        eb.not(
          eb.exists(
            eb
              .selectFrom('message_hides as h')
              .select('h.message_id')
              .whereRef('h.message_id', '=', 'm.id')
              .whereRef('h.user_id', '=', 'cm.user_id'),
          ),
        ),
      )
      .execute();
    return rows.map((r) => r.token);
  }

  /** An unsent or removed message keeps its row, with nothing the sender wrote. */
  async end(db: Executor, message: Message): Promise<void> {
    const state = message.toState();
    await db
      .updateTable('messages')
      .set({
        content: state.content,
        reply_to_id: state.replyToId,
        is_forwarded: state.isForwarded,
        mention_ranges: toMentionRangeRows(state.mentionRanges),
        location_lat: null,
        location_lng: null,
        location_name: null,
        location_address: null,
        edited_at: state.editedAt,
        unsent_at: state.unsentAt,
        is_removed: state.isRemoved,
      })
      .where('id', '=', state.id)
      .execute();
    for (const table of [
      'message_attachments',
      'message_mentions',
      'message_reactions',
    ] as const)
      await db.deleteFrom(table).where('message_id', '=', state.id).execute();
  }

  /**
   * Sets the user's reaction to the message (one per member, replacing
   * another emoji). Returns whether it changed.
   */
  async react(
    db: Executor,
    messageId: string,
    userId: string,
    emoji: ReactionEmoji,
  ): Promise<boolean> {
    const row = await db
      .insertInto('message_reactions')
      .values({ message_id: messageId, user_id: userId, emoji })
      .onConflict((oc) =>
        oc
          .columns(['message_id', 'user_id'])
          .doUpdateSet({ emoji, reacted_at: sql`now()` })
          .where('message_reactions.emoji', '<>', emoji),
      )
      .returning('message_id')
      .executeTakeFirst();
    return row !== undefined;
  }

  /** Removes the user's reaction. Returns whether there was one. */
  async unreact(
    db: Executor,
    messageId: string,
    userId: string,
  ): Promise<boolean> {
    const rows = await db
      .deleteFrom('message_reactions')
      .where('message_id', '=', messageId)
      .where('user_id', '=', userId)
      .returning('message_id')
      .execute();
    return rows.length > 0;
  }

  /** "Delete for me": hides the message from the user only. Repeating it changes nothing. */
  async hide(db: Executor, messageId: string, userId: string): Promise<void> {
    await db
      .insertInto('message_hides')
      .values({ message_id: messageId, user_id: userId })
      .onConflict((oc) => oc.columns(['message_id', 'user_id']).doNothing())
      .execute();
  }

  private select(db: Executor) {
    return db.selectFrom('messages').select((eb) => [
      'id',
      'chat_room_id',
      'sender_id',
      'kind',
      'content',
      'reply_to_id',
      'is_forwarded',
      sql<MentionRangeRow[]>`mention_ranges`.as('mention_ranges'),
      'location_lat',
      'location_lng',
      'location_name',
      'location_address',
      'sent_at',
      'edited_at',
      'unsent_at',
      'is_removed',
      sql<string[]>`array(
        select mm.user_id from message_mentions mm
        where mm.message_id = messages.id
      )`.as('mention_ids'),
      jsonArrayFrom(
        eb
          .selectFrom('message_attachments as a')
          .select([
            'a.file_path',
            'a.media_type',
            'a.thumbnail_path',
            'a.duration_seconds',
            'a.width',
            'a.height',
          ])
          .whereRef('a.message_id', '=', 'messages.id')
          .orderBy('a.position'),
      ).as('attachments'),
    ]);
  }
}

import { Injectable } from '@nestjs/common';
import { jsonArrayFrom } from 'kysely/helpers/postgres';
import type { Executor } from '../../database/executor.js';
import {
  Message,
  MessageAttachment,
  type MediaType,
  type MessageKind,
} from '../domain/message.js';

function toMessage(row: {
  id: string;
  chat_room_id: string;
  sender_id: string;
  kind: string;
  content: string | null;
  unsent_at: Date | null;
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
    unsentAt: row.unsent_at,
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

/** Data Mapper for `Message` (`messages`) and its `MessageAttachment`s (`message_attachments`). */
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
   * the room lock), and its attachments with their index as `position`,
   * and returns its `sent_at`, or `null` when the id is taken. A concurrent
   * insert of the same id makes this wait for its commit and then do
   * nothing.
   */
  async insert(db: Executor, message: Message): Promise<Date | null> {
    const { id, chatRoomId, senderId, content, attachments } =
      message.toState();
    const row = await db
      .insertInto('messages')
      .values({
        id,
        chat_room_id: chatRoomId,
        sender_id: senderId,
        kind: 'text',
        content,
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
    return row.sent_at;
  }

  /** Unsending: the message keeps its row without `content`, and its attachments go. */
  async unsend(db: Executor, message: Message): Promise<void> {
    const { id, content, unsentAt } = message.toState();
    await db
      .updateTable('messages')
      .set({ content, unsent_at: unsentAt })
      .where('id', '=', id)
      .execute();
    await db
      .deleteFrom('message_attachments')
      .where('message_id', '=', id)
      .execute();
  }

  private select(db: Executor) {
    return db
      .selectFrom('messages')
      .select((eb) => [
        'id',
        'chat_room_id',
        'sender_id',
        'kind',
        'content',
        'unsent_at',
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

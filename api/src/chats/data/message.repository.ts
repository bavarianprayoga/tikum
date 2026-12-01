import { Injectable } from '@nestjs/common';
import type { Executor } from '../../database/executor.js';
import { Message, type MessageKind } from '../domain/message.js';

const COLUMNS = [
  'id',
  'chat_room_id',
  'sender_id',
  'kind',
  'content',
  'unsent_at',
] as const;

function toMessage(row: {
  id: string;
  chat_room_id: string;
  sender_id: string;
  kind: string;
  content: string | null;
  unsent_at: Date | null;
}): Message {
  return Message.fromPersistence({
    id: row.id,
    chatRoomId: row.chat_room_id,
    senderId: row.sender_id,
    kind: row.kind as MessageKind,
    content: row.content,
    unsentAt: row.unsent_at,
  });
}

/** Data Mapper for `Message` (`messages`, and later `message_attachments`). */
@Injectable()
export class MessageRepository {
  /** The message with this id in any room: client ids are unique across rooms. */
  async find(db: Executor, id: string): Promise<Message | null> {
    const row = await db
      .selectFrom('messages')
      .select(COLUMNS)
      .where('id', '=', id)
      .executeTakeFirst();
    return row ? toMessage(row) : null;
  }

  /** The message with this id in the room, or `null`. */
  async findInRoom(
    db: Executor,
    roomId: string,
    id: string,
  ): Promise<Message | null> {
    const row = await db
      .selectFrom('messages')
      .select(COLUMNS)
      .where('id', '=', id)
      .where('chat_room_id', '=', roomId)
      .executeTakeFirst();
    return row ? toMessage(row) : null;
  }

  /**
   * Inserts a text message, `sent_at` taken at the insert (callers hold
   * the room lock), and returns its `sent_at`, or `null` when the id is
   * taken. A concurrent insert of the
   * same id makes this wait for its commit and then do nothing.
   */
  async insert(db: Executor, message: Message): Promise<Date | null> {
    const { id, chatRoomId, senderId, content } = message.toState();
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
    return row?.sent_at ?? null;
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
}

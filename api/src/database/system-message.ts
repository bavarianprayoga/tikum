import type { Executor } from './executor.js';

/** A system message from `senderId` (chats.md § System messages). Callers hold the room lock. */
export async function insertSystemMessage(
  db: Executor,
  roomId: string,
  senderId: string,
  event: string,
): Promise<void> {
  await db
    .insertInto('messages')
    .values({
      chat_room_id: roomId,
      sender_id: senderId,
      kind: 'system',
      event,
    })
    .execute();
}

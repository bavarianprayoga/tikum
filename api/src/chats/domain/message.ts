import { DomainError, ValidationFailed } from '../../common/domain-error.js';

export type MessageKind = 'text' | 'system';
export type SystemEvent =
  | 'group_created'
  | 'member_added'
  | 'joined_session'
  | 'left_session'
  | 'rescheduled'
  | 'cancelled';

/** `messages.content` (database.md § messages). */
export const MAX_CONTENT_LENGTH = 4000;

export interface MessageState {
  id: string;
  chatRoomId: string;
  senderId: string;
  kind: MessageKind;
  content: string | null;
  unsentAt: Date | null;
}

/** Not a message the caller may act on (chats.md § DELETE /chats/{id}/messages/{message_id}). */
export class MessageNotFound extends DomainError {
  constructor() {
    super(404, 'NOT_FOUND', 'Message not found');
  }
}

export class MessageIdConflict extends DomainError {
  constructor() {
    super(
      409,
      'MESSAGE_ID_CONFLICT',
      'This message id was already used for a different message',
    );
  }
}

/** Pesan in the class diagram (docs/backend/architecture.md § Domain model). */
export class Message {
  private constructor(private state: MessageState) {}

  static fromPersistence(state: MessageState): Message {
    return new Message(state);
  }

  /**
   * A text message with its client-generated `id` (chats.md § POST
   * /chats/{id}/messages): `content` 1–4000 characters after trimming.
   * Attachments come with chat media.
   */
  static text(fields: {
    id: string;
    chatRoomId: string;
    senderId: string;
    content: string;
  }): Message {
    const content = fields.content.trim();
    if (content.length === 0 || content.length > MAX_CONTENT_LENGTH)
      throw new ValidationFailed([
        {
          path: ['content'],
          code: content.length === 0 ? 'too_small' : 'too_big',
          message: `content must be 1–${MAX_CONTENT_LENGTH} characters`,
        },
      ]);
    return new Message({
      id: fields.id,
      chatRoomId: fields.chatRoomId,
      senderId: fields.senderId,
      kind: 'text',
      content,
      unsentAt: null,
    });
  }

  get id(): string {
    return this.state.id;
  }

  toState(): MessageState {
    return { ...this.state };
  }

  /**
   * A send with an `id` that's already stored as this message
   * (conventions.md § Idempotency and retries): a retry when it's the same
   * sender's identical text in the same room, else `409
   * MESSAGE_ID_CONFLICT`.
   */
  checkRetry(sent: Message): void {
    const a = this.state;
    const b = sent.state;
    if (
      a.kind !== 'text' ||
      a.chatRoomId !== b.chatRoomId ||
      a.senderId !== b.senderId ||
      a.content !== b.content
    )
      throw new MessageIdConflict();
  }

  /**
   * Unsend (Fungsi 8): the sender's own text messages only, `404` for
   * anything else. Final: `content` goes, and repeating it changes nothing.
   * Returns whether the message changed.
   */
  unsend(by: string, at: Date): boolean {
    if (this.state.kind !== 'text' || this.state.senderId !== by)
      throw new MessageNotFound();
    if (this.state.unsentAt !== null) return false;
    this.state.unsentAt = at;
    this.state.content = null;
    return true;
  }
}

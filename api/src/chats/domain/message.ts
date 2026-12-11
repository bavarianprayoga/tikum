import {
  DomainError,
  ValidationFailed,
  type ValidationIssue,
} from '../../common/domain-error.js';

export type MessageKind = 'text' | 'system';
export type SystemEvent =
  | 'group_created'
  | 'member_added'
  | 'joined_session'
  | 'left_session'
  | 'rescheduled'
  | 'cancelled';

export type MediaType = 'photo' | 'video';

/** `messages.content` (database.md § messages). */
export const MAX_CONTENT_LENGTH = 4000;

/** Attachments per message (UC-08 S-1). */
export const MAX_ATTACHMENTS = 10;

/** Video length in seconds (chats.md § POST /chats/{id}/messages). */
export const MAX_VIDEO_SECONDS = 60;

/** The reactions a member can pick (chats.md § Reactions), as `message_reactions.emoji` checks them. */
export const REACTION_EMOJIS = ['👍', '❤️', '😂', '😮', '😢', '🙏'] as const;
export type ReactionEmoji = (typeof REACTION_EMOJIS)[number];

export interface MessageAttachmentState {
  filePath: string;
  mediaType: MediaType;
  thumbnailPath: string | null;
  durationSeconds: number | null;
  width: number | null;
  height: number | null;
}

export interface MessageState {
  id: string;
  chatRoomId: string;
  senderId: string;
  kind: MessageKind;
  content: string | null;
  /** The quoted message of a reply. */
  replyToId: string | null;
  unsentAt: Date | null;
  attachments: MessageAttachment[];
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

/**
 * LampiranPesan in the class diagram (docs/backend/architecture.md § Domain
 * model). Composed into `Message`: never loaded or saved alone.
 */
export class MessageAttachment {
  private constructor(private readonly state: MessageAttachmentState) {}

  static fromPersistence(state: MessageAttachmentState): MessageAttachment {
    return new MessageAttachment(state);
  }

  /**
   * The media rules of chats.md § POST /chats/{id}/messages, with issue
   * paths under `at`: a video has a thumbnail and a duration of 1–60
   * seconds; a photo has neither.
   */
  static create(
    fields: MessageAttachmentState,
    at: PropertyKey[],
  ): MessageAttachment {
    const issues: ValidationIssue[] = [];
    const isVideo = fields.mediaType === 'video';
    if (isVideo !== (fields.thumbnailPath !== null))
      issues.push({
        path: [...at, 'thumbnail_path'],
        code: 'custom',
        message:
          'thumbnail_path is required for videos and forbidden for photos',
      });
    if (isVideo !== (fields.durationSeconds !== null))
      issues.push({
        path: [...at, 'duration_seconds'],
        code: 'custom',
        message:
          'duration_seconds is required for videos and forbidden for photos',
      });
    else if (
      isVideo &&
      (fields.durationSeconds! < 1 ||
        fields.durationSeconds! > MAX_VIDEO_SECONDS)
    )
      issues.push({
        path: [...at, 'duration_seconds'],
        code: fields.durationSeconds! < 1 ? 'too_small' : 'too_big',
        message: `duration_seconds must be 1–${MAX_VIDEO_SECONDS}`,
      });
    if (issues.length) throw new ValidationFailed(issues);
    return new MessageAttachment({ ...fields });
  }

  toState(): MessageAttachmentState {
    return { ...this.state };
  }

  equals(other: MessageAttachment): boolean {
    const a = this.state;
    const b = other.state;
    return (
      a.filePath === b.filePath &&
      a.mediaType === b.mediaType &&
      a.thumbnailPath === b.thumbnailPath &&
      a.durationSeconds === b.durationSeconds &&
      a.width === b.width &&
      a.height === b.height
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
   * /chats/{id}/messages): `content` up to 4000 characters after trimming,
   * required unless there are attachments (then an empty one is `null`),
   * and at most 10 attachments.
   */
  static text(fields: {
    id: string;
    chatRoomId: string;
    senderId: string;
    content: string | null;
    replyToId?: string | null;
    attachments: MessageAttachmentState[];
  }): Message {
    const content = fields.content?.trim() ?? '';
    if (
      (content.length === 0 && fields.attachments.length === 0) ||
      content.length > MAX_CONTENT_LENGTH
    )
      throw new ValidationFailed([
        {
          path: ['content'],
          code: content.length === 0 ? 'too_small' : 'too_big',
          message: `content must be 1–${MAX_CONTENT_LENGTH} characters, or empty with attachments`,
        },
      ]);
    if (fields.attachments.length > MAX_ATTACHMENTS)
      throw new ValidationFailed([
        {
          path: ['attachments'],
          code: 'too_big',
          message: `attachments must be at most ${MAX_ATTACHMENTS}`,
        },
      ]);
    return new Message({
      id: fields.id,
      chatRoomId: fields.chatRoomId,
      senderId: fields.senderId,
      kind: 'text',
      content: content || null,
      replyToId: fields.replyToId ?? null,
      unsentAt: null,
      attachments: fields.attachments.map((attachment, i) =>
        MessageAttachment.create(attachment, ['attachments', i]),
      ),
    });
  }

  get id(): string {
    return this.state.id;
  }

  get replyToId(): string | null {
    return this.state.replyToId;
  }

  /**
   * A reply's `reply_to_id` (chats.md § Replies): a text message of the
   * same room that isn't unsent. `quoted` is what the id found in the room,
   * `null` for nothing.
   */
  static checkQuotable(quoted: Message | null): void {
    if (
      !quoted ||
      quoted.state.kind !== 'text' ||
      quoted.state.unsentAt !== null
    )
      throw new ValidationFailed([
        {
          path: ['reply_to_id'],
          code: 'custom',
          message: 'reply_to_id is not a message of this chat you can reply to',
        },
      ]);
  }

  /** Reactions (chats.md § Reactions) go on text messages that aren't unsent; `404` otherwise. */
  checkReactable(): void {
    if (this.state.kind !== 'text' || this.state.unsentAt !== null)
      throw new MessageNotFound();
  }

  /** "Delete for me" (chats.md § POST /chats/{id}/messages/{message_id}/hide) takes text messages; `404` for system lines. */
  checkHideable(): void {
    if (this.state.kind !== 'text') throw new MessageNotFound();
  }

  /** The Storage paths of the attachments' files and video thumbnails, in `chat-media`. */
  get mediaPaths(): string[] {
    return this.state.attachments.flatMap((attachment) => {
      const { filePath, thumbnailPath } = attachment.toState();
      return thumbnailPath === null ? [filePath] : [filePath, thumbnailPath];
    });
  }

  toState(): MessageState {
    return { ...this.state };
  }

  /**
   * A send with an `id` that's already stored as this message
   * (conventions.md § Idempotency and retries): a retry when it's the same
   * sender's identical text, reply and attachments, in the same order, in
   * the same room, else `409 MESSAGE_ID_CONFLICT`.
   */
  checkRetry(sent: Message): void {
    const a = this.state;
    const b = sent.state;
    if (
      a.kind !== 'text' ||
      a.chatRoomId !== b.chatRoomId ||
      a.senderId !== b.senderId ||
      a.content !== b.content ||
      a.replyToId !== b.replyToId ||
      a.attachments.length !== b.attachments.length ||
      !a.attachments.every((x, i) => x.equals(b.attachments[i]))
    )
      throw new MessageIdConflict();
  }

  /**
   * Unsend (Fungsi 8): the sender's own text messages only, `404` for
   * anything else. Final: `content` and the attachments go, and repeating
   * it changes nothing.
   * Returns whether the message changed.
   */
  unsend(by: string, at: Date): boolean {
    if (this.state.kind !== 'text' || this.state.senderId !== by)
      throw new MessageNotFound();
    if (this.state.unsentAt !== null) return false;
    this.state.unsentAt = at;
    this.state.content = null;
    this.state.attachments = [];
    return true;
  }

  /**
   * Removal by a report decision (social.md § Reviewing reports): the state
   * an unsend leaves, whoever sent the message. Returns whether it changed:
   * an unsent message stays as it is.
   */
  remove(at: Date): boolean {
    if (this.state.unsentAt !== null) return false;
    this.state.unsentAt = at;
    this.state.content = null;
    this.state.attachments = [];
    return true;
  }
}

import { DomainError, ValidationFailed } from '../../common/domain-error.js';
import { NotHost } from '../../sessions/domain/session.js';
import {
  acceptsMessagesFrom,
  type MessagePermission,
} from '../../users/domain/profile.js';

export type ChatRoomType = 'session' | 'direct' | 'group';
export type RequestStatus = 'pending' | 'accepted' | 'declined';

/** A group's members, the creator included (chats.md § POST /chats). */
export const MAX_GROUP_MEMBERS = 50;

export interface ChatRoomState {
  id: string;
  type: ChatRoomType;
  name: string | null;
  requestStatus: RequestStatus | null;
  /** The chat of a cancelled or rescheduled session. */
  isArchived: boolean;
  createdBy: string;
  /** In a direct room, the one `createdBy` started it with. */
  recipientId: string | null;
  /** The room's one pinned message (chats.md § Pinned message). */
  pinnedMessageId: string | null;
}

/** The recipient of a new direct chat, as the sender relates to them. */
export interface DirectRecipient {
  messagePermission: MessagePermission;
  isFriend: boolean;
  /** A block in either direction. */
  blocked: boolean;
}

/**
 * What sending depends on beyond the room: in a direct room, whether the
 * caller blocked the other member. A block the other way doesn't refuse:
 * the message is hidden from the blocker (chats.md § Blocks).
 */
export interface SendContext {
  blocked: boolean;
}

/** Not a room the caller is a member of (chats.md § Room types and membership). */
export class ChatNotFound extends DomainError {
  constructor() {
    super(404, 'NOT_FOUND', 'Chat not found');
  }
}

export class MessageNotAllowed extends DomainError {
  constructor() {
    super(403, 'MESSAGE_NOT_ALLOWED', "This user doesn't accept your messages");
  }
}

export class MessageRequestDeclined extends DomainError {
  constructor() {
    super(
      403,
      'MESSAGE_REQUEST_DECLINED',
      'The recipient declined this message request',
    );
  }
}

export class ChatArchived extends DomainError {
  constructor() {
    super(409, 'CHAT_ARCHIVED', 'Archived chats are read-only');
  }
}

export class MessageRequestNotPending extends DomainError {
  constructor() {
    super(
      409,
      'REQUEST_NOT_PENDING',
      'The message request is no longer pending',
    );
  }
}

/**
 * `true` when `viewerId` is the recipient of the room's pending message
 * request: the member who didn't start it (objects.md § ChatRoom,
 * `is_incoming_request`).
 */
export function isIncomingRequest(
  requestStatus: RequestStatus | null,
  createdBy: string,
  viewerId: string,
): boolean {
  return requestStatus === 'pending' && createdBy !== viewerId;
}

/**
 * `true` when `userId` got the room as a message request and hasn't accepted
 * it, declined ones included: the sender doesn't see that they read it
 * (chats.md § Message requests).
 */
export function hidesReads(
  requestStatus: RequestStatus | null,
  createdBy: string,
  userId: string,
): boolean {
  return (
    (requestStatus === 'pending' || requestStatus === 'declined') &&
    createdBy !== userId
  );
}

/** RuangObrolan in the class diagram (docs/backend/architecture.md § Domain model). */
export class ChatRoom {
  private constructor(private state: ChatRoomState) {}

  static fromPersistence(state: ChatRoomState): ChatRoom {
    return new ChatRoom(state);
  }

  /**
   * The `request_status` of a new direct room with `recipient`
   * (chats.md § Message requests): `null` between friends, `pending` for a
   * message request. `403 MESSAGE_NOT_ALLOWED` when the recipient's
   * `message_permission` or a block refuses it.
   */
  static openDirect(recipient: DirectRecipient): RequestStatus | null {
    if (!acceptsMessagesFrom(recipient.messagePermission, recipient))
      throw new MessageNotAllowed();
    return recipient.isFriend ? null : 'pending';
  }

  get id(): string {
    return this.state.id;
  }

  get type(): ChatRoomType {
    return this.state.type;
  }

  toState(): ChatRoomState {
    return { ...this.state };
  }

  /** The other member of a direct room, `null` in a room of another type. */
  otherThan(userId: string): string | null {
    const { createdBy, recipientId } = this.state;
    return recipientId === userId ? createdBy : recipientId;
  }

  /** Archived session chats are read-only (UC-08 alternate flow 4a). */
  checkWritable(): void {
    if (this.state.isArchived) throw new ChatArchived();
  }

  /**
   * `POST /chats/{id}/messages` (chats.md): not archived; in a direct room
   * no block either way and no declined request. The sender of a pending
   * request keeps sending.
   */
  checkSend(context: SendContext): void {
    this.checkWritable();
    if (this.state.type !== 'direct') return;
    if (context.blocked) throw new MessageNotAllowed();
    if (this.state.requestStatus === 'declined')
      throw new MessageRequestDeclined();
  }

  /** A reply, a reaction or a pin by the recipient of a pending request accepts it. Returns whether it did. */
  acceptOnReply(senderId: string): boolean {
    if (
      !isIncomingRequest(
        this.state.requestStatus,
        this.state.createdBy,
        senderId,
      )
    )
      return false;
    this.state.requestStatus = 'accepted';
    return true;
  }

  /**
   * `PATCH request_status` (chats.md): only the recipient of a direct
   * message request, only while it's `pending`.
   */
  decide(by: string, status: 'accepted' | 'declined'): void {
    if (this.state.requestStatus === null)
      throw invalid('request_status', 'This chat is not a message request');
    if (by === this.state.createdBy)
      throw invalid(
        'request_status',
        'Only the recipient can accept or decline a message request',
      );
    if (this.state.requestStatus !== 'pending')
      throw new MessageRequestNotPending();
    this.state.requestStatus = status;
  }

  /**
   * Pinning and unpinning (chats.md § Pinned message): any member, but in a
   * session chat only the host, the member who started it (`403 NOT_HOST`).
   */
  checkPinner(by: string): void {
    if (this.state.type === 'session' && this.state.createdBy !== by)
      throw new NotHost();
  }

  /** Pins the message, replacing the earlier pin. Returns whether the pin changed. */
  pin(messageId: string): boolean {
    if (this.state.pinnedMessageId === messageId) return false;
    this.state.pinnedMessageId = messageId;
    return true;
  }

  /**
   * Clears the pin, or with `messageId` only when that message is the
   * pinned one (unsending it). Returns whether there was a pin to clear.
   */
  unpin(messageId?: string): boolean {
    if (
      this.state.pinnedMessageId === null ||
      (messageId !== undefined && this.state.pinnedMessageId !== messageId)
    )
      return false;
    this.state.pinnedMessageId = null;
    return true;
  }

  /** `PATCH name`: groups only. */
  rename(name: string): void {
    if (this.state.type !== 'group')
      throw invalid('name', 'Only group chats have a name');
    this.state.name = name;
  }

  /**
   * `POST /chats/{id}/members`: groups only, at most `MAX_GROUP_MEMBERS`
   * after adding `added` people to `memberCount` members.
   */
  checkAddMembers(memberCount: number, added: number): void {
    if (this.state.type !== 'group')
      throw invalid('user_ids', 'Members can only be added to group chats');
    if (memberCount + added > MAX_GROUP_MEMBERS)
      throw new ValidationFailed([
        {
          path: ['user_ids'],
          code: 'too_big',
          message: `A group chat has at most ${MAX_GROUP_MEMBERS} members`,
        },
      ]);
  }

  /**
   * `POST /chats/{id}/leave`: groups only. A session chat's members follow
   * its participants, and a direct chat keeps its two.
   */
  checkLeave(): void {
    if (this.state.type !== 'group')
      throw invalid('id', 'Only group chats can be left');
  }
}

function invalid(field: string, message: string): ValidationFailed {
  return new ValidationFailed([{ path: [field], code: 'custom', message }]);
}

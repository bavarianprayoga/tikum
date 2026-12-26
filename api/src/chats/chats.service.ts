import { Injectable, OnApplicationBootstrap } from '@nestjs/common';
import { Kysely } from 'kysely';
import { invalid } from '../common/domain-error.js';
import { paginate } from '../common/pagination.js';
import type { Database, Executor } from '../database/executor.js';
import { lockPair } from '../database/pair-lock.js';
import { insertSystemMessage } from '../database/system-message.js';
import { FriendshipRepository } from '../friends/data/friendship.repository.js';
import {
  JobScheduler,
  type ChatMessagePushData,
} from '../jobs/job-scheduler.js';
import { JobsService } from '../jobs/jobs.service.js';
import { chatMessages } from '../notifications/domain/push.js';
import { NotificationsService } from '../notifications/notifications.service.js';
import { NotFriends } from '../sessions/domain/invitation.js';
import type { ChatMediaContentType } from '../uploads/domain/upload.js';
import {
  UploadsService,
  type SignedUrls,
  type Upload,
} from '../uploads/uploads.service.js';
import { UserNotFound } from '../users/domain/profile.js';
import {
  ChatRoomRepository,
  type Membership,
} from './data/chat-room.repository.js';
import {
  ChatQuery,
  type ChatRoomDetailView,
  type ChatRoomView,
  type ChatsCursor,
  type MediaCursor,
  type MediaView,
  type MessageView,
} from './data/chat.query.js';
import { type ChatsFilter } from '../read-models/chat-list.js';
import { MessageRepository } from './data/message.repository.js';
import {
  ChatNotFound,
  ChatRoom,
  hidesReads,
  MessageNotAllowed,
} from './domain/chat-room.js';
import {
  Message,
  MessageNotFound,
  type MentionRange,
  type MessageAttachmentState,
  type MessageLocation,
  type ReactionEmoji,
} from './domain/message.js';

export type NewChat =
  | { type: 'direct'; userId: string }
  | { type: 'group'; name: string; memberIds: string[] };

export interface ChatPatch {
  requestStatus?: 'accepted' | 'declined';
  isMuted?: boolean;
  name?: string;
  isPinned?: boolean;
  isArchivedForMe?: boolean;
}

/** `GET /chats/{id}/messages`: at most one of `before`, `after` and `around`; `q` not with `after` or `around`. */
export interface MessagesPage {
  before?: string;
  after?: string;
  around?: string;
  q?: string;
  limit: number;
}

/**
 * `403 NOT_FRIENDS` naming those of `userIds` that a group insert left out
 * (`inserted` lacks them): their `DELETE /me` committed while the insert
 * waited for it, and removed the friendship too.
 */
function checkLive(userIds: readonly string[], inserted: readonly string[]) {
  const deleted = userIds.filter((id) => !inserted.includes(id));
  if (deleted.length) throw new NotFriends(deleted);
}

/**
 * Chats: docs/backend/api/chats.md (UC-08, Fungsi 8). Every `/chats/{id}` operation answers `404 NOT_FOUND` unless the
 * caller is a member. The room row is the last lock taken (conventions.md
 * § Concurrency); creating a direct room takes the pair lock first. Also the
 * handler of `chat-message-push` (jobs.md), with the messages it reads.
 */
@Injectable()
export class ChatsService implements OnApplicationBootstrap {
  constructor(
    private readonly db: Kysely<Database>,
    private readonly rooms: ChatRoomRepository,
    private readonly messages: MessageRepository,
    private readonly query: ChatQuery,
    private readonly friendships: FriendshipRepository,
    private readonly uploads: UploadsService,
    private readonly scheduler: JobScheduler,
    private readonly jobs: JobsService,
    private readonly notifications: NotificationsService,
  ) {}

  async onApplicationBootstrap(): Promise<void> {
    await this.jobs.work<ChatMessagePushData>('chat-message-push', (data) =>
      this.pushMessage(data),
    );
  }

  /** `GET /chats`: one page of the list. */
  async list(
    viewerId: string,
    filter: ChatsFilter,
    page: { cursor: ChatsCursor | undefined; limit: number },
  ): Promise<{ items: ChatRoomView[]; nextCursor: string | null }> {
    const rows = await this.query.list(this.db, viewerId, filter, page);
    return paginate(rows, page.limit, (row): ChatsCursor => [
      filter,
      filter === 'active' ? row.pin_key : null,
      row.sort_key,
      row.id,
    ]);
  }

  /** `GET /chats/{id}`. Archived rooms stay readable. */
  async find(viewerId: string, id: string): Promise<ChatRoomDetailView> {
    return this.view(this.db, viewerId, id);
  }

  /**
   * `POST /chats`. `created` is `false` for the existing direct room of the
   * pair (`200`).
   */
  create(
    callerId: string,
    chat: NewChat,
  ): Promise<{ room: ChatRoomDetailView; created: boolean }> {
    return chat.type === 'direct'
      ? this.createDirect(callerId, chat.userId)
      : this.createGroup(callerId, chat.name, chat.memberIds);
  }

  /**
   * `PATCH /chats/{id}`: request decision, mute, group name, and the
   * caller's pin and archive, under the room lock. Pin and archive are
   * checked last, against the room as this request leaves it; pinning
   * takes the caller's pin lock before counting their pins.
   */
  update(
    callerId: string,
    id: string,
    patch: ChatPatch,
  ): Promise<ChatRoomDetailView> {
    return this.db.transaction().execute(async (trx) => {
      const { room, member } = await this.lock(trx, id, callerId);
      if (patch.requestStatus !== undefined)
        room.decide(callerId, patch.requestStatus);
      if (patch.name !== undefined) room.rename(patch.name);
      if (patch.requestStatus !== undefined || patch.name !== undefined)
        await this.rooms.update(trx, room);
      if (patch.isMuted !== undefined) member.mute(patch.isMuted);
      const organizes =
        patch.isPinned !== undefined || patch.isArchivedForMe !== undefined;
      if (organizes) {
        if (patch.isPinned) await this.rooms.lockPins(trx, callerId);
        member.organize(
          { isPinned: patch.isPinned, isArchivedForMe: patch.isArchivedForMe },
          await this.rooms.organization(trx, id, callerId),
          new Date(),
        );
      }
      if (patch.isMuted !== undefined || organizes)
        await this.rooms.updateMember(trx, member);
      return this.view(trx, callerId, id);
    });
  }

  /**
   * `POST /chats/{id}/members`: friends of the caller join a group, one
   * `member_added` message each. Existing members are skipped; the total
   * is checked under the room lock.
   */
  addMembers(
    callerId: string,
    id: string,
    userIds: string[],
  ): Promise<ChatRoomDetailView> {
    return this.db.transaction().execute(async (trx) => {
      const { room } = await this.lock(trx, id, callerId);
      if (userIds.includes(callerId))
        throw invalid('user_ids', 'user_ids must not include yourself');
      const members = new Set(await this.rooms.memberIds(trx, id));
      const added = userIds.filter((userId) => !members.has(userId));
      room.checkAddMembers(members.size, added.length);
      await this.checkFriends(trx, callerId, userIds);
      checkLive(added, await this.rooms.addMembers(trx, id, callerId, added));
      return this.view(trx, callerId, id);
    });
  }

  /** `POST /chats/{id}/leave`: the caller leaves a group, with a `left_group` message. */
  async leave(callerId: string, id: string): Promise<void> {
    await this.db.transaction().execute(async (trx) => {
      const { room } = await this.lock(trx, id, callerId);
      room.checkLeave();
      await this.rooms.removeMember(trx, id, callerId);
    });
  }

  /**
   * `POST /uploads` with `chat_media` (uploads.md): the caller may send to
   * the room, checked as in sending. `send` checks it again under the
   * room's row lock.
   */
  async createMediaUpload(
    userId: string,
    roomId: string,
    messageId: string,
    contentType: ChatMediaContentType,
  ): Promise<Upload> {
    const membership = await this.rooms.find(this.db, roomId, userId);
    if (!membership) throw new ChatNotFound();
    await this.checkSend(this.db, membership.room, userId);
    return this.uploads.createChatMediaUpload(roomId, messageId, contentType);
  }

  /**
   * `GET /chats/{id}/messages`: one page before or after a message of the
   * room, else the latest, optionally only the matches of `q`; or the
   * messages around one, oldest first, without `next_cursor`. Otherwise
   * `next_cursor` is the last item's id. `media` signs the page's
   * attachments.
   */
  async listMessages(
    viewerId: string,
    roomId: string,
    page: MessagesPage,
  ): Promise<{
    items: MessageView[];
    nextCursor: string | null;
    media: SignedUrls;
  }> {
    if (page.around !== undefined) {
      const items = await this.query.around(this.db, viewerId, roomId, {
        around: page.around,
        half: Math.floor(page.limit / 2),
      });
      if (!items.length) await this.checkEmptyPage(viewerId, roomId, page);
      return {
        items,
        nextCursor: null,
        media: await this.sign(items.flatMap((m) => m.attachments)),
      };
    }
    const rows = await this.query.messages(this.db, viewerId, roomId, page);
    if (!rows.length) await this.checkEmptyPage(viewerId, roomId, page);
    const items = rows.slice(0, page.limit);
    return {
      items,
      nextCursor: rows.length > page.limit ? items[page.limit - 1].id : null,
      media: await this.sign(items.flatMap((m) => m.attachments)),
    };
  }

  /**
   * `GET /chats/{id}/media`: one page of the room's attachments, newest
   * message first, archived rooms included. `media` signs them in one call.
   */
  async listMedia(
    viewerId: string,
    roomId: string,
    page: { cursor: MediaCursor | undefined; limit: number },
  ): Promise<{
    items: MediaView[];
    nextCursor: string | null;
    media: SignedUrls;
  }> {
    const rows = await this.query.media(this.db, viewerId, roomId, page);
    if (!rows.length && !(await this.rooms.isMember(this.db, roomId, viewerId)))
      throw new ChatNotFound();
    const { items, nextCursor } = paginate(
      rows,
      page.limit,
      (row): MediaCursor => [row.sort_key, row.message_id, row.position],
    );
    return { items, nextCursor, media: await this.sign(items) };
  }

  /**
   * `POST /chats/{id}/messages` (UC-08 steps 4–6), with the checks in the
   * order of chats.md: membership, the room's state under its row lock, the
   * `id`, then the reply and the mentions of a new message. An `id` already stored as the caller's identical message in
   * this room is a retry (`200`); any other use of it is `409
   * MESSAGE_ID_CONFLICT`. Concurrent sends to the room wait on its lock, so
   * an identical one finds the stored row. A new message queues its
   * `chat-message-push` in the transaction. In a direct room whose other
   * member blocked the caller, the message is stored hidden from them for
   * good, and the push skips them (chats.md § Blocks). The attachments'
   * files are checked in Storage before the transaction, which never waits
   * on HTTP, and signed after the commit.
   */
  async send(
    callerId: string,
    roomId: string,
    fields: {
      id: string;
      content: string | null;
      replyToId: string | null;
      isForwarded: boolean;
      mentionIds: string[];
      mentionRanges: MentionRange[];
      location: MessageLocation | null;
      attachments: MessageAttachmentState[];
    },
  ): Promise<{ message: MessageView; created: boolean; media: SignedUrls }> {
    const message = Message.text({
      id: fields.id,
      chatRoomId: roomId,
      senderId: callerId,
      content: fields.content,
      replyToId: fields.replyToId,
      isForwarded: fields.isForwarded,
      mentionIds: fields.mentionIds,
      mentionRanges: fields.mentionRanges,
      location: fields.location,
      attachments: fields.attachments,
    });
    await this.uploads.checkChatMedia(
      roomId,
      message.id,
      fields.attachments.map((a) => ({
        path: a.filePath,
        mediaType: a.mediaType,
      })),
      fields.attachments.flatMap((a) =>
        a.thumbnailPath === null ? [] : [a.thumbnailPath],
      ),
    );
    const sent = await this.db.transaction().execute(async (trx) => {
      const { room, member } = await this.lock(trx, roomId, callerId);
      const block = await this.checkSend(trx, room, callerId);
      // The insert reports a taken id. Only the reply and mention checks need
      // it earlier: a retry may come after the quoted message was unsent or a
      // mentioned member left.
      if (message.replyToId !== null || message.mentionIds.length) {
        const stored = await this.messages.find(trx, message.id);
        if (stored) return this.retried(trx, callerId, stored, message);
      }
      if (message.replyToId !== null)
        Message.checkQuotable(
          await this.messages.findInRoom(trx, roomId, message.replyToId),
        );
      if (message.mentionIds.length)
        message.checkMentions(
          room.type,
          await this.rooms.memberIds(trx, roomId),
        );
      const sentAt = await this.messages.insert(trx, message);
      if (sentAt === null)
        return this.retried(
          trx,
          callerId,
          (await this.messages.find(trx, message.id))!,
          message,
        );
      if (block.blockedBy)
        await this.messages.hide(trx, message.id, block.blockedBy);
      member.markReadAt(sentAt);
      await this.rooms.updateMember(trx, member);
      if (room.acceptOnReply(callerId)) await this.rooms.update(trx, room);
      await this.scheduler.pushMessage(trx, message.id);
      return {
        message: await this.query.message(trx, callerId, message.id),
        created: true,
      };
    });
    return { ...sent, media: await this.sign(sent.message.attachments) };
  }

  /**
   * `PATCH /chats/{id}/messages/{message_id}` (chats.md § Edit a message):
   * the caller's own text message that isn't unsent, within 15 minutes of
   * sending. Like sending: not in an archived room, and not in a direct room
   * where the caller blocked the other member or with a declined request.
   * The same text changes nothing. The `UPDATE` reaches open chats through
   * Realtime.
   */
  async edit(
    callerId: string,
    roomId: string,
    messageId: string,
    content: string,
    mentionRanges: MentionRange[],
  ): Promise<{ message: MessageView; media: SignedUrls }> {
    const edited = await this.db.transaction().execute(async (trx) => {
      const { room } = await this.lock(trx, roomId, callerId);
      const message = await this.messages.findInRoom(trx, roomId, messageId);
      if (!message) throw new MessageNotFound();
      message.checkEditable(callerId);
      await this.checkSend(trx, room, callerId);
      if (message.edit(content, mentionRanges, new Date()))
        await this.messages.edit(trx, message);
      return this.query.message(trx, callerId, messageId);
    });
    return { message: edited, media: await this.sign(edited.attachments) };
  }

  /**
   * `DELETE /chats/{id}/messages/{message_id}`: the sender's own text
   * message, not in an archived room. Repeating it changes nothing.
   * Unsending the pinned message clears the pin. The attachments' Storage
   * objects are deleted after the commit; a failure leaves orphans
   * (storage.md § Retention and cleanup).
   */
  async unsend(
    callerId: string,
    roomId: string,
    messageId: string,
  ): Promise<void> {
    const removed = await this.db.transaction().execute(async (trx) => {
      const { room } = await this.lock(trx, roomId, callerId);
      const message = await this.messages.findInRoom(trx, roomId, messageId);
      if (!message) throw new MessageNotFound();
      const paths = message.mediaPaths;
      const changed = message.unsend(callerId, new Date());
      room.checkWritable();
      if (changed) {
        await this.messages.end(trx, message);
        if (room.unpin(messageId)) await this.rooms.update(trx, room);
      }
      return paths;
    });
    if (removed.length) await this.uploads.removeChatMedia(removed);
  }

  /**
   * Removes a reported message in the caller's transaction (social.md §
   * Reviewing reports), in an archived room too: as `unsend`, but the chat
   * says Tikum did it. The pin is cleared when the message is pinned. Returns
   * the attachments' Storage paths, to delete after the commit; none when the
   * message was already unsent.
   */
  async removeMessage(
    trx: Executor,
    messageId: string,
    at: Date,
  ): Promise<string[]> {
    const { chatRoomId } = (await this.messages.find(
      trx,
      messageId,
    ))!.toState();
    await this.rooms.lock(trx, chatRoomId);
    // After the lock: its sender may have unsent it meanwhile.
    const message = (await this.messages.find(trx, messageId))!;
    const paths = message.mediaPaths;
    if (!message.remove(at)) return [];
    await this.messages.end(trx, message);
    await this.rooms.clearPin(trx, chatRoomId, messageId);
    return paths;
  }

  /**
   * `PUT /chats/{id}/messages/{message_id}/reaction`: the caller's reaction,
   * replacing their earlier one. Like sending: not in an archived room, and
   * not in a direct room where the caller blocked the other member or with
   * a declined request; the recipient's reaction accepts a pending request,
   * as a reply does. A change touches the room's `chat_room_changes` row for
   * Realtime, unless the other member of a direct room blocked the caller:
   * they don't see the reaction (chats.md § Blocks).
   */
  react(
    callerId: string,
    roomId: string,
    messageId: string,
    emoji: ReactionEmoji,
  ): Promise<void> {
    return this.db.transaction().execute(async (trx) => {
      const { room } = await this.lock(trx, roomId, callerId);
      const message = await this.messages.findInRoom(trx, roomId, messageId);
      if (!message) throw new MessageNotFound();
      message.checkLive();
      const block = await this.checkSend(trx, room, callerId);
      if (room.acceptOnReply(callerId)) await this.rooms.update(trx, room);
      if (
        (await this.messages.react(trx, messageId, callerId, emoji)) &&
        !block.blockedBy
      )
        await this.rooms.touch(trx, roomId);
    });
  }

  /** `DELETE /chats/{id}/messages/{message_id}/reaction`: not in an archived room. `204` also without a reaction. */
  unreact(callerId: string, roomId: string, messageId: string): Promise<void> {
    return this.db.transaction().execute(async (trx) => {
      const { room } = await this.lock(trx, roomId, callerId);
      if (!(await this.messages.findInRoom(trx, roomId, messageId)))
        throw new MessageNotFound();
      room.checkWritable();
      if (await this.messages.unreact(trx, messageId, callerId))
        await this.rooms.touch(trx, roomId);
    });
  }

  /**
   * `PUT /chats/{id}/pinned-message` (chats.md § Pinned message): a text
   * message of the room that isn't unsent replaces the earlier pin. In a
   * session chat only the host pins. Like sending: not in an archived room,
   * and not in a direct room where the caller blocked the other member or
   * with a declined request. A new pin by the recipient of a pending request
   * accepts it, as a reaction does. In group and session chats a new pin adds
   * a `message_pinned` line, which Realtime passes to open chats. In a direct
   * room it touches `chat_room_changes` instead.
   */
  pin(callerId: string, roomId: string, messageId: string): Promise<void> {
    return this.db.transaction().execute(async (trx) => {
      const { room } = await this.lock(trx, roomId, callerId);
      room.checkPinner(callerId);
      const message = await this.messages.findInRoom(trx, roomId, messageId);
      if (!message) throw new MessageNotFound();
      message.checkLive();
      await this.checkSend(trx, room, callerId);
      if (!room.pin(messageId)) return;
      room.acceptOnReply(callerId);
      await this.rooms.update(trx, room);
      if (room.type === 'direct') await this.rooms.touch(trx, roomId);
      else await insertSystemMessage(trx, roomId, callerId, 'message_pinned');
    });
  }

  /**
   * `DELETE /chats/{id}/pinned-message`: in a session chat the host only,
   * not in an archived room. `204` also without a pin. A removal touches
   * `chat_room_changes`.
   */
  unpin(callerId: string, roomId: string): Promise<void> {
    return this.db.transaction().execute(async (trx) => {
      const { room } = await this.lock(trx, roomId, callerId);
      room.checkPinner(callerId);
      room.checkWritable();
      if (!room.unpin()) return;
      await this.rooms.update(trx, room);
      await this.rooms.touch(trx, roomId);
    });
  }

  /**
   * `POST /chats/{id}/messages/{message_id}/hide` ("Delete for me"): any
   * text message of the room, archived rooms too. The others keep it.
   */
  async hide(
    callerId: string,
    roomId: string,
    messageId: string,
  ): Promise<void> {
    if (!(await this.rooms.isMember(this.db, roomId, callerId)))
      throw new ChatNotFound();
    const message = await this.messages.findInRoom(this.db, roomId, messageId);
    if (!message) throw new MessageNotFound();
    message.checkHideable();
    await this.messages.hide(this.db, messageId, callerId);
  }

  /**
   * `chat-message-push` (notifications.md § Chat messages): a message that
   * is gone or unsent, or in a request declined since, sends nothing, and a
   * pending message request pushes its first message only, as "Kevin wants
   * to send you a message".
   */
  async pushMessage(data: ChatMessagePushData): Promise<void> {
    const message = await this.messages.findForPush(this.db, data.message_id);
    if (!message) return;
    if (message.pendingRequest && !message.first) return;
    const tokens = await this.messages.pushTokens(this.db, message.id);
    await this.notifications.push(
      chatMessages(
        { ...message, opensRequest: message.pendingRequest },
        tokens,
      ),
    );
  }

  /**
   * `POST /chats/{id}/read`. Archived rooms too. Reading others' new
   * messages touches the room's `chat_room_changes` row, so their read
   * receipts update through Realtime; reading nothing new doesn't, or two
   * open chats would keep waking each other. Nor does a request's
   * recipient reading it, unless they accepted it: that stays hidden
   * (chats.md § Message requests).
   */
  markRead(callerId: string, roomId: string): Promise<void> {
    return this.db.transaction().execute(async (trx) => {
      const read = await this.rooms.markRead(trx, roomId, callerId);
      if (!read) throw new ChatNotFound();
      if (
        read.readNew &&
        !hidesReads(read.requestStatus, read.createdBy, callerId)
      )
        await this.rooms.touch(trx, roomId);
    });
  }

  /**
   * A direct chat (chats.md § POST /chats): under the pair lock, a block
   * either way refuses it, the pair's existing room is returned whatever
   * `message_permission` says now, and otherwise the recipient's
   * `message_permission` decides between a chat and a message request.
   */
  private createDirect(
    callerId: string,
    userId: string,
  ): Promise<{ room: ChatRoomDetailView; created: boolean }> {
    if (userId === callerId)
      throw invalid('user_id', "You can't start a chat with yourself");
    return this.db.transaction().execute(async (trx) => {
      await lockPair(trx, callerId, userId);
      const recipient = await this.rooms.directRecipient(trx, callerId, userId);
      if (!recipient) throw new UserNotFound();
      if (recipient.blocked) throw new MessageNotAllowed();
      const existing = await this.rooms.findDirect(trx, callerId, userId);
      if (existing)
        return {
          room: await this.view(trx, callerId, existing),
          created: false,
        };
      const requestStatus = ChatRoom.openDirect({
        messagePermission: recipient.message_permission,
        isFriend: recipient.is_friend,
        blocked: recipient.blocked,
      });
      const id = await this.rooms.insertDirect(
        trx,
        callerId,
        userId,
        requestStatus,
      );
      return { room: await this.view(trx, callerId, id), created: true };
    });
  }

  /**
   * Why a page of messages is empty: `404` for a non-member, `400` for a
   * cursor that isn't a message of the room, else it has nothing to show.
   */
  private async checkEmptyPage(
    viewerId: string,
    roomId: string,
    page: MessagesPage,
  ): Promise<void> {
    if (!(await this.rooms.isMember(this.db, roomId, viewerId)))
      throw new ChatNotFound();
    const [param, cursor] =
      page.before !== undefined
        ? ['before', page.before]
        : page.after !== undefined
          ? ['after', page.after]
          : ['around', page.around];
    if (
      cursor !== undefined &&
      !(await this.messages.findInRoom(this.db, roomId, cursor))
    )
      throw invalid(param, 'The cursor is not a message of this chat');
  }

  /** A group chat of the caller and their friends (chats.md § POST /chats). */
  private createGroup(
    callerId: string,
    name: string,
    memberIds: string[],
  ): Promise<{ room: ChatRoomDetailView; created: boolean }> {
    if (memberIds.includes(callerId))
      throw invalid('member_ids', 'member_ids must not include yourself');
    return this.db.transaction().execute(async (trx) => {
      await this.checkFriends(trx, callerId, memberIds);
      const { id, members } = await this.rooms.insertGroup(
        trx,
        callerId,
        name,
        memberIds,
      );
      checkLive(memberIds, members);
      return { room: await this.view(trx, callerId, id), created: true };
    });
  }

  /** `403 NOT_FRIENDS` naming the ids that aren't accepted friends of the caller. */
  private async checkFriends(
    db: Executor,
    callerId: string,
    userIds: readonly string[],
  ): Promise<void> {
    const friends = new Set(
      await this.friendships.friendsAmong(db, callerId, userIds),
    );
    const others = userIds.filter((id) => !friends.has(id));
    if (others.length) throw new NotFriends(others);
  }

  /** The room under its row lock, with the caller's membership; `404` for a non-member. */
  private async lock(
    trx: Executor,
    roomId: string,
    userId: string,
  ): Promise<Membership> {
    const membership = await this.rooms.findForUpdate(trx, roomId, userId);
    if (!membership) throw new ChatNotFound();
    return membership;
  }

  /** `ChatRoom.checkSend` for the caller; returns the blocks it read. */
  private async checkSend(db: Executor, room: ChatRoom, userId: string) {
    const block = await this.rooms.directBlock(db, room, userId);
    room.checkSend({ blocked: block.blocking });
    return block;
  }

  /** The stored message for a retried send, or `409 MESSAGE_ID_CONFLICT`. */
  private async retried(
    trx: Executor,
    callerId: string,
    stored: Message,
    sent: Message,
  ): Promise<{ message: MessageView; created: boolean }> {
    stored.checkRetry(sent);
    return {
      message: await this.query.message(trx, callerId, stored.id),
      created: false,
    };
  }

  /** Signed URLs for every file and thumbnail of `attachments`, in one call. */
  private sign(
    attachments: { file_path: string; thumbnail_path: string | null }[],
  ): Promise<SignedUrls> {
    return this.uploads.signChatMedia(
      attachments.flatMap((a) =>
        a.thumbnail_path === null
          ? [a.file_path]
          : [a.file_path, a.thumbnail_path],
      ),
    );
  }

  private async view(
    db: Executor,
    viewerId: string,
    id: string,
  ): Promise<ChatRoomDetailView> {
    const view = await this.query.find(db, viewerId, id);
    if (!view) throw new ChatNotFound();
    return view;
  }
}

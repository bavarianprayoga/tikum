import { Injectable } from '@nestjs/common';
import { sql } from 'kysely';
import type { Executor } from '../../database/executor.js';
import { blockedEitherWay, isFriend } from '../../read-models/visibility.js';
import type { MessagePermission } from '../../users/domain/profile.js';
import { ChatMember, type OrganizationContext } from '../domain/chat-member.js';
import {
  ChatRoom,
  type ChatRoomType,
  type RequestStatus,
} from '../domain/chat-room.js';
import { inMessages, listedIn } from '../../read-models/chat-list.js';

/** A room and the caller's membership of it. */
export interface Membership {
  room: ChatRoom;
  member: ChatMember;
}

/**
 * Data Mapper for `ChatRoom` (`chat_rooms`) and `ChatMember`
 * (`chat_members`), and the rows creating a room, adding members or leaving
 * writes: the members and the `group_created` / `member_added` /
 * `left_group` / `message_pinned` system messages (chats.md § System
 * messages). The room row is the last lock of the lock order session →
 * participations → chat room (conventions.md § Concurrency).
 */
@Injectable()
export class ChatRoomRepository {
  /** The room and the caller's membership, or `null` when the caller isn't a member. Without a lock. */
  find(db: Executor, roomId: string, userId: string) {
    return this.load(db, roomId, userId);
  }

  /**
   * Locks the room row, in a statement of its own, then reads the room and
   * the caller's membership on a snapshot taken after the lock (as
   * `SessionRepository.findForUpdate` does). `null` when the caller isn't
   * a member.
   */
  async findForUpdate(
    db: Executor,
    roomId: string,
    userId: string,
  ): Promise<Membership | null> {
    await db
      .selectFrom('chat_rooms')
      .select('id')
      .where('id', '=', roomId)
      .forUpdate()
      .execute();
    return this.load(db, roomId, userId);
  }

  /** Whether the user has a `chat_members` row in the room. */
  async isMember(
    db: Executor,
    roomId: string,
    userId: string,
  ): Promise<boolean> {
    const row = await db
      .selectFrom('chat_members')
      .select('user_id')
      .where('chat_room_id', '=', roomId)
      .where('user_id', '=', userId)
      .executeTakeFirst();
    return row !== undefined;
  }

  /**
   * The blocks between `userId` and the other member of direct room
   * `roomId`: `blocking` when `userId` blocked them, and `blockedBy`, the
   * other member's id when they blocked `userId`, else `null`.
   */
  async directBlock(
    db: Executor,
    roomId: string,
    userId: string,
  ): Promise<{ blocking: boolean; blockedBy: string | null }> {
    const row = await db
      .selectFrom('chat_members as cm')
      .select((eb) => [
        'cm.user_id',
        eb
          .exists(
            eb
              .selectFrom('blocks as b')
              .select('b.id')
              .where('b.blocker_id', '=', userId)
              .whereRef('b.blocked_id', '=', 'cm.user_id'),
          )
          .$castTo<boolean>()
          .as('blocking'),
        eb
          .exists(
            eb
              .selectFrom('blocks as b')
              .select('b.id')
              .whereRef('b.blocker_id', '=', 'cm.user_id')
              .where('b.blocked_id', '=', userId),
          )
          .$castTo<boolean>()
          .as('blocked_by'),
      ])
      .where('cm.chat_room_id', '=', roomId)
      .where('cm.user_id', '<>', userId)
      .executeTakeFirstOrThrow();
    return {
      blocking: row.blocking,
      blockedBy: row.blocked_by ? row.user_id : null,
    };
  }

  /**
   * The recipient of a new direct chat from `senderId`, as the sender
   * relates to them: a live profile's `message_permission`, friendship
   * and blocks either way. `undefined` for an unknown or deleted user, also
   * one whose `DELETE /me` committed while this waited for its lock: the
   * profile is locked `FOR KEY SHARE`, so `deleted_at` is read again.
   */
  directRecipient(db: Executor, senderId: string, userId: string) {
    return db
      .selectFrom('profiles as u')
      .select([
        sql<MessagePermission>`u.message_permission`.as('message_permission'),
        isFriend('u.id', senderId).as('is_friend'),
        blockedEitherWay('u.id', senderId).as('blocked'),
      ])
      .where('u.id', '=', userId)
      .where('u.deleted_at', 'is', null)
      .forKeyShare('u')
      .executeTakeFirst();
  }

  /** The direct room between the two users, if any. Callers hold the pair lock. */
  async findDirect(db: Executor, a: string, b: string): Promise<string | null> {
    const row = await db
      .selectFrom('chat_rooms as r')
      .innerJoin('chat_members as ma', 'ma.chat_room_id', 'r.id')
      .innerJoin('chat_members as mb', 'mb.chat_room_id', 'r.id')
      .select('r.id')
      .where('r.type', '=', 'direct')
      .where('ma.user_id', '=', a)
      .where('mb.user_id', '=', b)
      .executeTakeFirst();
    return row?.id ?? null;
  }

  /** A direct room started by `createdBy`, with both members. */
  async insertDirect(
    db: Executor,
    createdBy: string,
    otherId: string,
    requestStatus: RequestStatus | null,
  ): Promise<string> {
    const { id } = await db
      .insertInto('chat_rooms')
      .values({
        type: 'direct',
        created_by: createdBy,
        request_status: requestStatus,
      })
      .returning('id')
      .executeTakeFirstOrThrow();
    await db
      .insertInto('chat_members')
      .values([
        { chat_room_id: id, user_id: createdBy },
        { chat_room_id: id, user_id: otherId },
      ])
      .execute();
    return id;
  }

  /**
   * A group of `createdBy` and those of `memberIds` whose account isn't
   * deleted, with its `group_created` message from the creator; `members`
   * are the ids inserted. The profiles are locked `FOR KEY SHARE`, as in
   * `addMembers`. The creator is inserted whatever `deleted_at` says: their
   * own concurrent `DELETE /me` isn't covered.
   */
  async insertGroup(
    db: Executor,
    createdBy: string,
    name: string,
    memberIds: readonly string[],
  ): Promise<{ id: string; members: string[] }> {
    const { id } = await db
      .insertInto('chat_rooms')
      .values({ type: 'group', name, created_by: createdBy })
      .returning('id')
      .executeTakeFirstOrThrow();
    const rows = await db
      .insertInto('chat_members')
      .columns(['chat_room_id', 'user_id'])
      .expression(
        sql`select ${id}::uuid, p.id from profiles p
          where p.id = any(${[createdBy, ...memberIds]}::uuid[])
            and (p.deleted_at is null or p.id = ${createdBy}::uuid)
          for key share`,
      )
      .returning('user_id')
      .execute();
    await db
      .insertInto('messages')
      .values({
        chat_room_id: id,
        sender_id: createdBy,
        kind: 'system',
        event: 'group_created',
      })
      .execute();
    return { id, members: rows.map((r) => r.user_id) };
  }

  /** The room's member ids. */
  async memberIds(db: Executor, roomId: string): Promise<string[]> {
    const rows = await db
      .selectFrom('chat_members')
      .select('user_id')
      .where('chat_room_id', '=', roomId)
      .execute();
    return rows.map((r) => r.user_id);
  }

  /**
   * Adds those of `userIds` whose account isn't deleted to the room, each
   * with a `member_added` message from the adder, in the order of
   * `userIds`, and returns their ids. Callers hold the room lock. Their
   * profiles are locked `FOR KEY SHARE`, the lock the foreign key check
   * takes anyway: an insert that waited for a concurrent `DELETE /me` reads
   * `deleted_at` again after it and leaves that user out, where the foreign
   * key check alone would pass on the anonymised row (me.md § DELETE /me).
   */
  async addMembers(
    db: Executor,
    roomId: string,
    addedBy: string,
    userIds: readonly string[],
  ): Promise<string[]> {
    if (userIds.length === 0) return [];
    const rows = await db
      .insertInto('chat_members')
      .columns(['chat_room_id', 'user_id'])
      .expression(
        sql`select ${roomId}::uuid, p.id
          from unnest(${userIds}::uuid[]) with ordinality as u(id, n)
          join profiles p on p.id = u.id
          where p.deleted_at is null
          order by u.n
          for key share of p`,
      )
      .returning('user_id')
      .execute();
    if (rows.length === 0) return [];
    await db
      .insertInto('messages')
      .values(
        rows.map(({ user_id }) => ({
          chat_room_id: roomId,
          sender_id: addedBy,
          kind: 'system',
          event: 'member_added',
          subject_id: user_id,
        })),
      )
      .execute();
    return rows.map((r) => r.user_id);
  }

  /** Leaving a group: the membership is deleted and a `left_group` message sent by the member. Callers hold the room lock. */
  async removeMember(
    db: Executor,
    roomId: string,
    userId: string,
  ): Promise<void> {
    await db
      .deleteFrom('chat_members')
      .where('chat_room_id', '=', roomId)
      .where('user_id', '=', userId)
      .execute();
    await db
      .insertInto('messages')
      .values({
        chat_room_id: roomId,
        sender_id: userId,
        kind: 'system',
        event: 'left_group',
      })
      .execute();
  }

  async update(db: Executor, room: ChatRoom): Promise<void> {
    const { id, name, requestStatus, pinnedMessageId } = room.toState();
    await db
      .updateTable('chat_rooms')
      .set({
        name,
        request_status: requestStatus,
        pinned_message_id: pinnedMessageId,
      })
      .where('id', '=', id)
      .execute();
  }

  /**
   * Clears the room's pin when it is the message: a report decision
   * removed it (social.md § Reviewing reports), as an unsend clears it.
   */
  async clearPin(db: Executor, roomId: string, messageId: string) {
    await db
      .updateTable('chat_rooms')
      .set({ pinned_message_id: null })
      .where('id', '=', roomId)
      .where('pinned_message_id', '=', messageId)
      .execute();
  }

  /** The `message_pinned` line of a group or session chat, from the member who pinned. Callers hold the room lock. */
  async insertPinnedLine(
    db: Executor,
    roomId: string,
    pinnedBy: string,
  ): Promise<void> {
    await db
      .insertInto('messages')
      .values({
        chat_room_id: roomId,
        sender_id: pinnedBy,
        kind: 'system',
        event: 'message_pinned',
      })
      .execute();
  }

  /**
   * Serialises the user's pin changes across rooms with a transaction-level
   * advisory lock on their id: the room lock doesn't, and the limit counts
   * the user's other rooms (chats.md § Pin and archive chats). Taken after
   * the room lock, before counting; released at commit or rollback.
   */
  async lockPins(db: Executor, userId: string): Promise<void> {
    await sql`select pg_advisory_xact_lock(hashtextextended('chat_pins:' || ${userId}::text, 0))`.execute(
      db,
    );
  }

  /**
   * Whether the room is one of the user's Messages, archived by them or not,
   * and how many other rooms of their active list they pinned.
   */
  async organization(
    db: Executor,
    roomId: string,
    userId: string,
  ): Promise<OrganizationContext> {
    const row = await db
      .selectFrom('chat_members as m')
      .innerJoin('chat_rooms as r', 'r.id', 'm.chat_room_id')
      .select([
        inMessages(userId).as('in_messages'),
        sql<number>`(
          select count(*)::int
          from chat_members m
          join chat_rooms r on r.id = m.chat_room_id
          where m.user_id = ${userId}::uuid
            and m.chat_room_id <> ${roomId}::uuid
            and m.pinned_at is not null
            and ${listedIn('active', userId)}
        )`.as('pinned_elsewhere'),
      ])
      .where('m.chat_room_id', '=', roomId)
      .where('m.user_id', '=', userId)
      .executeTakeFirstOrThrow();
    return {
      inMessages: row.in_messages,
      pinnedElsewhere: row.pinned_elsewhere,
    };
  }

  async updateMember(db: Executor, member: ChatMember): Promise<void> {
    const { chatRoomId, userId, isMuted, lastReadAt, pinnedAt, archivedAt } =
      member.toState();
    await db
      .updateTable('chat_members')
      .set({
        is_muted: isMuted,
        last_read_at: lastReadAt,
        pinned_at: pinnedAt,
        archived_at: archivedAt,
      })
      .where('chat_room_id', '=', chatRoomId)
      .where('user_id', '=', userId)
      .execute();
  }

  /**
   * `POST /chats/{id}/read`: read up to now. `readNew` says others' text
   * messages were unread until now, which changes their read receipts;
   * messages hidden from the user don't count. `requestStatus` and
   * `createdBy` tell whether the user is a pending request's recipient.
   * `null` when the user isn't a member.
   */
  async markRead(
    db: Executor,
    roomId: string,
    userId: string,
  ): Promise<{
    readNew: boolean;
    requestStatus: RequestStatus | null;
    createdBy: string;
  } | null> {
    // The room lock comes first, as in every chat write: a send (room
    // `FOR UPDATE`, then its member row) waits instead of deadlocking with
    // `touch`'s foreign key check on `chat_rooms`. Two reads by the same
    // user at once at worst touch twice.
    const member = await db
      .selectFrom('chat_rooms as r')
      .innerJoin('chat_members as m', (join) =>
        join.onRef('m.chat_room_id', '=', 'r.id').on('m.user_id', '=', userId),
      )
      .select(['m.last_read_at', 'r.request_status', 'r.created_by'])
      .where('r.id', '=', roomId)
      .forKeyShare('r')
      .executeTakeFirst();
    if (!member) return null;
    const since = member.last_read_at;
    const unread = await db
      .selectFrom('messages')
      .select('id')
      .where('chat_room_id', '=', roomId)
      .where('kind', '=', 'text')
      .where('sender_id', '<>', userId)
      .$if(since !== null, (q) => q.where('sent_at', '>', since!))
      .where((eb) =>
        eb.not(
          eb.exists(
            eb
              .selectFrom('message_hides as h')
              .select('h.message_id')
              .whereRef('h.message_id', '=', 'messages.id')
              .where('h.user_id', '=', userId),
          ),
        ),
      )
      .limit(1)
      .executeTakeFirst();
    await db
      .updateTable('chat_members')
      .set({ last_read_at: sql`now()` })
      .where('chat_room_id', '=', roomId)
      .where('user_id', '=', userId)
      .execute();
    return {
      readNew: unread !== undefined,
      requestStatus: member.request_status as RequestStatus | null,
      createdBy: member.created_by,
    };
  }

  /**
   * Touches the room's `chat_room_changes` row, which Realtime passes to the
   * members with the chat open (realtime.md): a reaction or the pin
   * changed, or someone read new messages. Taken last, after any room or member lock.
   */
  async touch(db: Executor, roomId: string): Promise<void> {
    await db
      .insertInto('chat_room_changes')
      .values({ chat_room_id: roomId })
      .onConflict((oc) =>
        oc.column('chat_room_id').doUpdateSet({ changed_at: sql`now()` }),
      )
      .execute();
  }

  private async load(
    db: Executor,
    roomId: string,
    userId: string,
  ): Promise<Membership | null> {
    const row = await db
      .selectFrom('chat_rooms as r')
      .innerJoin('chat_members as m', 'm.chat_room_id', 'r.id')
      .select([
        'r.id',
        'r.type',
        'r.name',
        'r.request_status',
        'r.is_archived',
        'r.created_by',
        'r.pinned_message_id',
        'm.is_muted',
        'm.last_read_at',
        'm.pinned_at',
        'm.archived_at',
      ])
      .where('r.id', '=', roomId)
      .where('m.user_id', '=', userId)
      .executeTakeFirst();
    if (!row) return null;
    return {
      room: ChatRoom.fromPersistence({
        id: row.id,
        type: row.type as ChatRoomType,
        name: row.name,
        requestStatus: row.request_status as RequestStatus | null,
        isArchived: row.is_archived,
        createdBy: row.created_by,
        pinnedMessageId: row.pinned_message_id,
      }),
      member: ChatMember.fromPersistence({
        chatRoomId: row.id,
        userId,
        isMuted: row.is_muted,
        lastReadAt: row.last_read_at,
        pinnedAt: row.pinned_at,
        archivedAt: row.archived_at,
      }),
    };
  }
}

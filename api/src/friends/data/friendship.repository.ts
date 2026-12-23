import { Injectable } from '@nestjs/common';
import { sql } from 'kysely';
import type { Executor } from '../../database/executor.js';
import { blockedEitherWay } from '../../sessions/data/session.query.js';
import { Friendship, type FriendshipStatus } from '../domain/friendship.js';

const COLUMNS = [
  'id',
  'requester_id',
  'addressee_id',
  'status',
  'created_at',
] as const;

function toFriendship(row: {
  id: string;
  requester_id: string;
  addressee_id: string;
  status: string;
  created_at: Date;
}): Friendship {
  return Friendship.fromPersistence({
    id: row.id,
    requesterId: row.requester_id,
    addresseeId: row.addressee_id,
    status: row.status as FriendshipStatus,
    createdAt: row.created_at,
  });
}

/**
 * Data Mapper for `Friendship` (`friendships`, one row per pair regardless
 * of direction through the unique (least, greatest) index, database.md
 * § friendships), and the accepted-friendship reads other modules check against.
 */
@Injectable()
export class FriendshipRepository {
  /** Whether `a` and `b` have an accepted friendship. */
  async areFriends(db: Executor, a: string, b: string): Promise<boolean> {
    const friends = await this.friendsAmong(db, a, [b]);
    return friends.length === 1;
  }

  /** Those of `userIds` with an accepted friendship with `userId`. */
  async friendsAmong(
    db: Executor,
    userId: string,
    userIds: readonly string[],
  ): Promise<string[]> {
    const rows = await db
      .selectFrom('friendships as f')
      .select(
        sql<string>`case when f.requester_id = ${userId}::uuid then f.addressee_id else f.requester_id end`.as(
          'friend_id',
        ),
      )
      .where('f.status', '=', 'accepted')
      .where((eb) =>
        eb.or([
          eb.and([
            eb('f.requester_id', '=', userId),
            eb('f.addressee_id', 'in', userIds),
          ]),
          eb.and([
            eb('f.addressee_id', '=', userId),
            eb('f.requester_id', 'in', userIds),
          ]),
        ]),
      )
      .execute();
    return rows.map((r) => r.friend_id);
  }

  /**
   * Whether `viewerId` may send `userId` a friend request: the profile
   * exists, isn't deleted, and neither blocked the other (social.md § Blocks
   * apply everywhere). The profile is locked `FOR KEY SHARE`, so a check
   * that waited for a concurrent `DELETE /me` reads `deleted_at` again
   * after it, and the request's foreign key check can't pass on the
   * anonymised row.
   */
  async isRequestable(
    db: Executor,
    viewerId: string,
    userId: string,
  ): Promise<boolean> {
    const row = await db
      .selectFrom('profiles as u')
      .select('u.id')
      .where('u.id', '=', userId)
      .where('u.deleted_at', 'is', null)
      .where((eb) => eb.not(blockedEitherWay('u.id', viewerId)))
      .forKeyShare('u')
      .executeTakeFirst();
    return row !== undefined;
  }

  /**
   * A `pending` request from `requesterId` to `addresseeId`, or `null` when
   * the pair already has a row. A concurrent insert for the pair, in either
   * direction, makes this wait for its commit and then do nothing.
   */
  async insertPending(
    db: Executor,
    requesterId: string,
    addresseeId: string,
  ): Promise<Friendship | null> {
    const row = await db
      .insertInto('friendships')
      .values({
        requester_id: requesterId,
        addressee_id: addresseeId,
        status: 'pending',
      })
      .onConflict((oc) =>
        oc
          .expression(
            sql`least(requester_id, addressee_id), greatest(requester_id, addressee_id)`,
          )
          .doNothing(),
      )
      .returning(COLUMNS)
      .executeTakeFirst();
    return row ? toFriendship(row) : null;
  }

  /** The pair's row, locked for the rest of the transaction. */
  async findPairForUpdate(
    db: Executor,
    a: string,
    b: string,
  ): Promise<Friendship | null> {
    const row = await db
      .selectFrom('friendships')
      .select(COLUMNS)
      .where(
        sql<boolean>`least(requester_id, addressee_id) = least(${a}::uuid, ${b}::uuid)`,
      )
      .where(
        sql<boolean>`greatest(requester_id, addressee_id) = greatest(${a}::uuid, ${b}::uuid)`,
      )
      .forUpdate()
      .executeTakeFirst();
    return row ? toFriendship(row) : null;
  }

  async find(db: Executor, id: string): Promise<Friendship | null> {
    const row = await db
      .selectFrom('friendships')
      .select(COLUMNS)
      .where('id', '=', id)
      .executeTakeFirst();
    return row ? toFriendship(row) : null;
  }

  async findForUpdate(db: Executor, id: string): Promise<Friendship | null> {
    const row = await db
      .selectFrom('friendships')
      .select(COLUMNS)
      .where('id', '=', id)
      .forUpdate()
      .executeTakeFirst();
    return row ? toFriendship(row) : null;
  }

  async update(db: Executor, friendship: Friendship): Promise<void> {
    const { id, status } = friendship.toState();
    await db
      .updateTable('friendships')
      .set({ status })
      .where('id', '=', id)
      .execute();
  }

  /**
   * The chat effect of becoming friends (chats.md § Message requests): the
   * pair's message request, unanswered or declined, becomes a normal chat.
   */
  async openDirectChat(db: Executor, a: string, b: string): Promise<void> {
    await db
      .updateTable('chat_rooms')
      .set({ request_status: null })
      .where('request_status', 'in', ['pending', 'declined'])
      .where('id', 'in', (eb) =>
        eb
          .selectFrom('chat_members as ma')
          .innerJoin('chat_members as mb', 'mb.chat_room_id', 'ma.chat_room_id')
          .select('ma.chat_room_id')
          .where('ma.user_id', '=', a)
          .where('mb.user_id', '=', b),
      )
      .execute();
  }

  /**
   * The session effect of ending a friendship (social.md § DELETE
   * /friends/{id}): the pair's invitations that could still be accepted,
   * `pending` or `declined`, to the `friend_only` sessions either of them
   * hosts expire. The sessions are locked first, in id order, as
   * `BlockRepository.releaseSessions` does, so an invitation or acceptance in
   * progress commits before the update reads.
   */
  async expireFriendOnlyInvitations(
    db: Executor,
    a: string,
    b: string,
  ): Promise<void> {
    const sessions = await db
      .selectFrom('sessions')
      .select('id')
      .where('host_id', 'in', [a, b])
      .where('privacy', '=', 'friend_only')
      .where('status', 'in', ['open', 'confirmed'])
      .orderBy('id')
      .forUpdate()
      .execute();
    if (sessions.length === 0) return;
    await db
      .updateTable('invitations')
      .set({ status: 'expired' })
      .where('status', 'in', ['pending', 'declined'])
      .where('user_id', 'in', [a, b])
      .where(
        'session_id',
        'in',
        sessions.map((s) => s.id),
      )
      .execute();
  }

  /** Declined, cancelled and removed friendships leave no row (social.md § DELETE /friends/{id}). */
  async delete(db: Executor, friendship: Friendship): Promise<void> {
    await db
      .deleteFrom('friendships')
      .where('id', '=', friendship.id)
      .execute();
  }
}

import { Injectable } from '@nestjs/common';
import { sql } from 'kysely';
import type { Executor } from '../../database/executor.js';
import {
  Participation,
  type ParticipationStatus,
} from '../domain/participation.js';

/**
 * Data Mapper for `Participation` (`participations`), plus the rows a
 * participation's change writes after it: the session chat membership and
 * its `joined_session` / `left_session` system message (chats.md § System
 * messages), in lock order participations → chat room. Callers hold the
 * session lock.
 */
@Injectable()
export class ParticipationRepository {
  async find(
    db: Executor,
    sessionId: string,
    userId: string,
  ): Promise<Participation | null> {
    const rows = await this.findMany(db, sessionId, [userId]);
    return rows[0] ?? null;
  }

  /** The participations of `userIds` in the session; users without one are left out. */
  async findMany(
    db: Executor,
    sessionId: string,
    userIds: readonly string[],
  ): Promise<Participation[]> {
    const rows = await db
      .selectFrom('participations')
      .select([
        'session_id',
        'user_id',
        'status',
        'joined_at',
        'requested_at',
        'attended',
      ])
      .where('session_id', '=', sessionId)
      .where('user_id', 'in', userIds)
      .execute();
    return rows.map((row) =>
      Participation.fromPersistence({
        sessionId: row.session_id,
        userId: row.user_id,
        status: row.status as ParticipationStatus,
        joinedAt: row.joined_at,
        requestedAt: row.requested_at,
        attended: row.attended,
      }),
    );
  }

  /** Inserts the row, or updates the one row per session and user (rejoining). */
  async save(db: Executor, participation: Participation): Promise<void> {
    const { sessionId, userId, status, joinedAt, requestedAt, attended } =
      participation.toState();
    await db
      .insertInto('participations')
      .values({
        session_id: sessionId,
        user_id: userId,
        status,
        joined_at: joinedAt,
        requested_at: requestedAt,
        attended,
      })
      .onConflict((oc) =>
        oc.columns(['session_id', 'user_id']).doUpdateSet({
          status,
          joined_at: joinedAt,
          requested_at: requestedAt,
          attended,
        }),
      )
      .execute();
  }

  /** A withdrawn request leaves no row (participation.md § Participation status). */
  async delete(db: Executor, participation: Participation): Promise<void> {
    const { sessionId, userId } = participation.toState();
    await db
      .deleteFrom('participations')
      .where('session_id', '=', sessionId)
      .where('user_id', '=', userId)
      .execute();
  }

  /** Joining: membership of the session chat and a `joined_session` message sent by the new participant. */
  async addToChat(
    db: Executor,
    sessionId: string,
    userId: string,
  ): Promise<void> {
    const room = await this.sessionRoom(db, sessionId);
    await db
      .insertInto('chat_members')
      .values({ chat_room_id: room, user_id: userId })
      .execute();
    await this.systemMessage(db, room, userId, 'joined_session');
  }

  /** Leaving: the membership is deleted and a `left_session` message sent by the participant. */
  async removeFromChat(
    db: Executor,
    sessionId: string,
    userId: string,
  ): Promise<void> {
    const room = await this.sessionRoom(db, sessionId);
    await db
      .deleteFrom('chat_members')
      .where('chat_room_id', '=', room)
      .where('user_id', '=', userId)
      .execute();
    await this.systemMessage(db, room, userId, 'left_session');
  }

  /** Whether `a` and `b` have an accepted friendship (one row per pair, design decision 13). */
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

  private async sessionRoom(db: Executor, sessionId: string): Promise<string> {
    const { id } = await db
      .selectFrom('chat_rooms')
      .select('id')
      .where('session_id', '=', sessionId)
      .executeTakeFirstOrThrow();
    return id;
  }

  private async systemMessage(
    db: Executor,
    room: string,
    senderId: string,
    event: 'joined_session' | 'left_session',
  ): Promise<void> {
    await db
      .insertInto('messages')
      .values({
        chat_room_id: room,
        sender_id: senderId,
        kind: 'system',
        event,
      })
      .execute();
  }
}

import { Injectable } from '@nestjs/common';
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
        'left_at',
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
        leftAt: row.left_at,
        attended: row.attended,
      }),
    );
  }

  /**
   * The `open` or `confirmed` sessions not yet started where the user is
   * `joined` (as host too) or `pending`, by id: the order `DELETE /me` locks
   * them in (me.md).
   */
  async upcomingSessionIds(
    db: Executor,
    userId: string,
    now: Date,
  ): Promise<string[]> {
    const rows = await db
      .selectFrom('participations as p')
      .innerJoin('sessions as s', 's.id', 'p.session_id')
      .select('s.id')
      .where('p.user_id', '=', userId)
      .where('p.status', 'in', ['joined', 'pending'])
      .where('s.status', 'in', ['open', 'confirmed'])
      .where('s.start_time', '>', now)
      .orderBy('s.id')
      .execute();
    return rows.map((r) => r.id);
  }

  /** Inserts the row, or updates the one row per session and user (rejoining). */
  async save(db: Executor, participation: Participation): Promise<void> {
    const {
      sessionId,
      userId,
      status,
      joinedAt,
      requestedAt,
      leftAt,
      attended,
    } = participation.toState();
    await db
      .insertInto('participations')
      .values({
        session_id: sessionId,
        user_id: userId,
        status,
        joined_at: joinedAt,
        requested_at: requestedAt,
        left_at: leftAt,
        attended,
      })
      .onConflict((oc) =>
        oc.columns(['session_id', 'user_id']).doUpdateSet({
          status,
          joined_at: joinedAt,
          requested_at: requestedAt,
          left_at: leftAt,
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

  /** Locks the session chat's row: messages are inserted under it (chats.md § GET /chats/{id}/messages). */
  private async sessionRoom(db: Executor, sessionId: string): Promise<string> {
    const { id } = await db
      .selectFrom('chat_rooms')
      .select('id')
      .where('session_id', '=', sessionId)
      .forUpdate()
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

import { Injectable } from '@nestjs/common';
import { sql } from 'kysely';
import type { Executor } from '../../database/executor.js';
import { insertSystemMessage } from '../../database/system-message.js';
import {
  involvedSessionIds,
  participationStatus,
  type ParticipationStatus,
} from '../../read-models/participation.js';
import { Participation } from '../domain/participation.js';

/**
 * Data Mapper for `Participation` (`participations`), plus the rows a
 * participation's change writes after it: the session chat membership and
 * its `joined_session` / `left_session` system message (chats.md § System
 * messages), in lock order participations → chat room. Callers hold the
 * session lock.
 */
@Injectable()
export class ParticipationRepository {
  /** The user's part in the session: their join request's status, or else their participation's. */
  async status(
    db: Executor,
    sessionId: string,
    userId: string,
  ): Promise<ParticipationStatus | null> {
    const { status } = await db
      .selectFrom('sessions as s')
      .select(participationStatus('s.id', userId).as('status'))
      .where('s.id', '=', sessionId)
      .executeTakeFirstOrThrow();
    return status;
  }

  /** The `joined` participation of the user in the session, if any. */
  async findJoined(
    db: Executor,
    sessionId: string,
    userId: string,
  ): Promise<Participation | null> {
    const rows = await this.findManyJoined(db, sessionId, [userId]);
    return rows[0] ?? null;
  }

  /** The `joined` participations of `userIds` in the session; users without one are left out. */
  async findManyJoined(
    db: Executor,
    sessionId: string,
    userIds: readonly string[],
  ): Promise<Participation[]> {
    const rows = await db
      .selectFrom('participations')
      .select(['session_id', 'user_id', 'joined_at', 'left_at', 'attended'])
      .where('session_id', '=', sessionId)
      .where('user_id', 'in', userIds)
      .where('status', '=', 'joined')
      .execute();
    return rows.map((row) =>
      Participation.fromPersistence({
        sessionId: row.session_id,
        userId: row.user_id,
        status: 'joined',
        joinedAt: row.joined_at,
        leftAt: row.left_at,
        attended: row.attended,
      }),
    );
  }

  /**
   * The `open` or `confirmed` sessions not yet started that the user has
   * joined (as host too) or asked to join, by id: the order `DELETE /me`
   * locks them in (me.md).
   */
  async upcomingSessionIds(
    db: Executor,
    userId: string,
    now: Date,
  ): Promise<string[]> {
    const rows = await db
      .selectFrom('sessions as s')
      .select('s.id')
      .where('s.id', 'in', involvedSessionIds(userId))
      .where('s.status', 'in', ['open', 'confirmed'])
      .where('s.start_time', '>', now)
      .orderBy('s.id')
      .execute();
    return rows.map((r) => r.id);
  }

  /**
   * Inserts a new participation, or updates the one row per session and user
   * (joining again). Joining ends the user's join request, whatever its
   * status, so the same statement deletes it.
   */
  async join(db: Executor, participation: Participation): Promise<void> {
    const { sessionId, userId, status, joinedAt, leftAt, attended } =
      participation.toState();
    await db
      .with('ended_request', (qb) =>
        qb
          .deleteFrom('join_requests')
          .where('session_id', '=', sessionId)
          .where('user_id', '=', userId),
      )
      .insertInto('participations')
      .values({
        session_id: sessionId,
        user_id: userId,
        status,
        joined_at: joinedAt,
        left_at: leftAt,
        attended,
      })
      .onConflict((oc) =>
        oc.columns(['session_id', 'user_id']).doUpdateSet({
          status,
          joined_at: joinedAt,
          left_at: leftAt,
          attended,
        }),
      )
      .execute();
  }

  /** Writes a leave. */
  async update(db: Executor, participation: Participation): Promise<void> {
    const { sessionId, userId, status, leftAt } = participation.toState();
    await db
      .updateTable('participations')
      .set({ status, left_at: leftAt })
      .where('session_id', '=', sessionId)
      .where('user_id', '=', userId)
      .execute();
  }

  /**
   * Writes the attendance marks of participations of one session in one
   * statement: the app saves the whole list at once.
   */
  async saveAttendance(
    db: Executor,
    sessionId: string,
    participations: readonly Participation[],
  ): Promise<void> {
    const marks = participations.map((p) => p.toState());
    await sql`
      update participations p
      set attended = m.attended
      from unnest(${marks.map((m) => m.userId)}::uuid[], ${marks.map((m) => m.attended)}::boolean[]) as m (user_id, attended)
      where p.session_id = ${sessionId} and p.user_id = m.user_id
    `.execute(db);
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
    await insertSystemMessage(db, room, userId, 'joined_session');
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
    await insertSystemMessage(db, room, userId, 'left_session');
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
}

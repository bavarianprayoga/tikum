import { Injectable } from '@nestjs/common';
import type { Executor } from '../../database/executor.js';
import { JoinRequest, type JoinRequestStatus } from '../domain/join-request.js';

/**
 * Data Mapper for `JoinRequest` (`join_requests`). Callers hold the session
 * lock. Joining deletes the request in `ParticipationRepository.join`, and
 * `SessionRepository.expirePending` expires those of a session.
 */
@Injectable()
export class JoinRequestRepository {
  async find(
    db: Executor,
    sessionId: string,
    userId: string,
  ): Promise<JoinRequest | null> {
    const row = await db
      .selectFrom('join_requests')
      .select(['status', 'requested_at'])
      .where('session_id', '=', sessionId)
      .where('user_id', '=', userId)
      .executeTakeFirst();
    return row
      ? JoinRequest.fromPersistence({
          sessionId,
          userId,
          status: row.status as JoinRequestStatus,
          requestedAt: row.requested_at,
        })
      : null;
  }

  /** Inserts the request, or updates the one row per session and user (asking again). */
  async save(db: Executor, request: JoinRequest): Promise<void> {
    const { sessionId, userId, status, requestedAt } = request.toState();
    await db
      .insertInto('join_requests')
      .values({
        session_id: sessionId,
        user_id: userId,
        status,
        requested_at: requestedAt,
      })
      .onConflict((oc) =>
        oc
          .columns(['session_id', 'user_id'])
          .doUpdateSet({ status, requested_at: requestedAt }),
      )
      .execute();
  }

  /** Withdraws the user's pending request, if they have one: it leaves no row (participation.md § Join requests). */
  async withdraw(
    db: Executor,
    sessionId: string,
    userId: string,
  ): Promise<void> {
    await db
      .deleteFrom('join_requests')
      .where('session_id', '=', sessionId)
      .where('user_id', '=', userId)
      .where('status', '=', 'pending')
      .execute();
  }
}

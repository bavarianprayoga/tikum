import { Injectable } from '@nestjs/common';
import { sql } from 'kysely';
import type { Executor } from '../../database/executor.js';
import {
  Invitation,
  type InvitationState,
  type InvitationStatus,
} from '../domain/invitation.js';

/**
 * Data Mapper for `Invitation` (`invitations`). At most one invitation per
 * session and user is `pending` (partial unique index); callers hold the
 * session lock, which serialises every write to a session's invitations.
 */
@Injectable()
export class InvitationRepository {
  async find(db: Executor, id: string): Promise<Invitation | null> {
    const row = await db
      .selectFrom('invitations')
      .select(['id', 'session_id', 'user_id', 'source', 'status', 'sent_at'])
      .where('id', '=', id)
      .executeTakeFirst();
    return row
      ? Invitation.fromPersistence({
          id: row.id,
          sessionId: row.session_id,
          userId: row.user_id,
          source: row.source as InvitationState['source'],
          status: row.status as InvitationStatus,
          sentAt: row.sent_at,
        })
      : null;
  }

  async update(db: Executor, invitation: Invitation): Promise<void> {
    await db
      .updateTable('invitations')
      .set({ status: invitation.status })
      .where('id', '=', invitation.id)
      .execute();
  }

  /**
   * `pending` invitations of `source` for those of `userIds` whose account
   * isn't deleted, as created, in the order of `userIds`. Their profiles are
   * locked `FOR KEY SHARE`, the lock the foreign key check takes anyway: an
   * invitation that waited for a concurrent `DELETE /me` reads `deleted_at`
   * again after it and leaves that user out, where the foreign key check
   * alone would pass on the anonymised row (me.md § DELETE /me).
   */
  insertInvitations(
    db: Executor,
    sessionId: string,
    source: InvitationState['source'],
    userIds: readonly string[],
  ) {
    return db
      .insertInto('invitations')
      .columns(['session_id', 'user_id', 'source', 'status'])
      .expression(
        sql`select ${sessionId}::uuid, p.id, ${source}, 'pending'
          from unnest(${userIds}::uuid[]) with ordinality as u(id, n)
          join profiles p on p.id = u.id
          where p.deleted_at is null
          order by u.n
          for key share of p`,
      )
      .returning(['id', 'session_id', 'user_id', 'source', 'status', 'sent_at'])
      .execute();
  }

  /**
   * Those of `userIds` that `POST /sessions/{id}/invitations` skips: already
   * joined, or with a pending join request or invitation.
   */
  async alreadyInvolved(
    db: Executor,
    sessionId: string,
    userIds: readonly string[],
  ): Promise<string[]> {
    const rows = await db
      .selectFrom('participations')
      .select('user_id')
      .where('session_id', '=', sessionId)
      .where('user_id', 'in', userIds)
      .where('status', '=', 'joined')
      .union(
        db
          .selectFrom('join_requests')
          .select('user_id')
          .where('session_id', '=', sessionId)
          .where('user_id', 'in', userIds)
          .where('status', '=', 'pending'),
      )
      .union(
        db
          .selectFrom('invitations')
          .select('user_id')
          .where('session_id', '=', sessionId)
          .where('user_id', 'in', userIds)
          .where('status', '=', 'pending'),
      )
      .execute();
    return rows.map((r) => r.user_id);
  }

  /** Whether the invited user has another `pending` invitation to the session: the host re-invited after a decline. */
  async hasOtherPending(
    db: Executor,
    invitation: Invitation,
  ): Promise<boolean> {
    const row = await db
      .selectFrom('invitations')
      .select('id')
      .where('session_id', '=', invitation.sessionId)
      .where('user_id', '=', invitation.userId)
      .where('status', '=', 'pending')
      .where('id', '<>', invitation.id)
      .executeTakeFirst();
    return row !== undefined;
  }

  /**
   * The user's `pending` invitation to the session, if any, becomes
   * `accepted`: joining answers it (participation.md § POST
   * /sessions/{id}/join). Returns whether there was one.
   */
  async acceptPending(
    db: Executor,
    sessionId: string,
    userId: string,
  ): Promise<boolean> {
    const rows = await db
      .updateTable('invitations')
      .set({ status: 'accepted' })
      .where('session_id', '=', sessionId)
      .where('user_id', '=', userId)
      .where('status', '=', 'pending')
      .returning('id')
      .execute();
    return rows.length > 0;
  }

  /**
   * The user's invitations to the session that could still be accepted,
   * `pending` or `declined`, expire: the host rejected their request
   * (participation.md § PATCH /sessions/{id}/participants/{user_id}).
   */
  async expireAcceptable(
    db: Executor,
    sessionId: string,
    userId: string,
  ): Promise<void> {
    await db
      .updateTable('invitations')
      .set({ status: 'expired' })
      .where('session_id', '=', sessionId)
      .where('user_id', '=', userId)
      .where('status', 'in', ['pending', 'declined'])
      .execute();
  }

  /**
   * The user's `pending` invitations expire: their account was deleted,
   * suspended or banned (me.md § DELETE /me).
   */
  async expirePendingOf(db: Executor, userId: string): Promise<void> {
    await db
      .updateTable('invitations')
      .set({ status: 'expired' })
      .where('user_id', '=', userId)
      .where('status', '=', 'pending')
      .execute();
  }
}

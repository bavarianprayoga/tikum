import { Injectable } from '@nestjs/common';
import { sql, type ExpressionBuilder } from 'kysely';
import { jsonObjectFrom } from 'kysely/helpers/postgres';
import type { Database, Executor } from '../../database/executor.js';
import {
  attendedCount,
  recordedCount,
} from '../../sessions/data/session.query.js';
import type { ParticipationStatus } from '../../read-models/participation.js';
import {
  mutualFriendsCount,
  relationshipTo,
} from '../../read-models/visibility.js';

/** The person of a Participant, `profiles as u`, as `viewerId` sees them. */
function person(
  eb: ExpressionBuilder<Database & { u: Database['profiles'] }, 'u'>,
  viewerId: string,
) {
  return [
    jsonObjectFrom(
      eb
        .selectFrom('profiles')
        .select([
          'profiles.id',
          'profiles.username',
          'profiles.name',
          'profiles.photo_path',
          relationshipTo('profiles.id', viewerId).as('relationship'),
        ])
        .whereRef('profiles.id', '=', 'u.id'),
    )
      .$notNull()
      .as('user'),
    // The overall record, as `attended_count` / `attendance_recorded_count`
    // of Me: participations in other people's sessions.
    attendedCount('u.id').as('attended_count'),
    recordedCount('u.id').as('recorded_count'),
    mutualFriendsCount('u.id', viewerId).as('mutual_friends_count'),
  ] as const;
}

/**
 * Read model for [Participant](docs/backend/api/objects.md#participant) and
 * the `invited` entries of `GET /sessions/{id}/participants`, one statement
 * per group.
 */
@Injectable()
export class ParticipantQuery {
  /**
   * The joined participants of the session as `viewerId` sees them, or those
   * of `userIds`: the host first, then by `joined_at`.
   */
  participants(
    db: Executor,
    sessionId: string,
    viewerId: string,
    userIds?: readonly string[],
  ) {
    return db
      .selectFrom('participations as p')
      .innerJoin('profiles as u', 'u.id', 'p.user_id')
      .innerJoin('sessions as s', 's.id', 'p.session_id')
      .select((eb) => [
        ...person(eb, viewerId),
        sql<ParticipationStatus>`p.status`.as('status'),
        'p.joined_at',
        'p.attended',
        sql<boolean>`p.user_id = s.host_id`.as('is_host'),
      ])
      .where('p.session_id', '=', sessionId)
      .where('p.status', '=', 'joined')
      .$if(userIds !== undefined, (q) => q.where('p.user_id', 'in', userIds!))
      .orderBy(sql`p.user_id = s.host_id`, 'desc')
      .orderBy('p.joined_at')
      .orderBy('u.username')
      .execute();
  }

  /** The pending join requests of the session, oldest first. */
  requests(db: Executor, sessionId: string, viewerId: string) {
    return this.selectRequests(db, sessionId, viewerId)
      .where('jr.status', '=', 'pending')
      .orderBy('jr.requested_at')
      .orderBy('u.username')
      .execute();
  }

  /** The join request of `userId`, just rejected. */
  rejected(db: Executor, sessionId: string, viewerId: string, userId: string) {
    return this.selectRequests(db, sessionId, viewerId)
      .where('jr.user_id', '=', userId)
      .executeTakeFirstOrThrow();
  }

  private selectRequests(db: Executor, sessionId: string, viewerId: string) {
    return db
      .selectFrom('join_requests as jr')
      .innerJoin('profiles as u', 'u.id', 'jr.user_id')
      .select((eb) => [
        ...person(eb, viewerId),
        sql<ParticipationStatus>`jr.status`.as('status'),
        sql<Date | null>`null::timestamptz`.as('joined_at'),
        sql<boolean | null>`null::boolean`.as('attended'),
        sql<boolean>`false`.as('is_host'),
      ])
      .where('jr.session_id', '=', sessionId);
  }

  /** `pending` invitations of the session with the invited user, oldest first. */
  invited(db: Executor, sessionId: string, viewerId: string) {
    return db
      .selectFrom('invitations as i')
      .innerJoin('profiles as u', 'u.id', 'i.user_id')
      .select([
        'i.id',
        'i.session_id',
        'i.source',
        'i.status',
        'i.sent_at',
        'u.id as user_id',
        'u.username',
        'u.name',
        'u.photo_path',
        relationshipTo('u.id', viewerId).as('relationship'),
      ])
      .where('i.session_id', '=', sessionId)
      .where('i.status', '=', 'pending')
      .orderBy('i.sent_at')
      .orderBy('i.id')
      .execute();
  }
}

export type ParticipantView = Awaited<
  ReturnType<ParticipantQuery['participants' | 'requests']>
>[number];
export type InvitedView = Awaited<
  ReturnType<ParticipantQuery['invited']>
>[number];

import { Injectable } from '@nestjs/common';
import { sql } from 'kysely';
import { jsonObjectFrom } from 'kysely/helpers/postgres';
import type { Executor } from '../../database/executor.js';
import { isFriend } from '../../sessions/data/session.query.js';

/** Which participations to read: a group of `GET /sessions/{id}/participants`, or given users. */
export type ParticipantFilter =
  { status: 'joined' | 'pending' } | { userIds: readonly string[] };

/**
 * Read model for [Participant](docs/backend/api/objects.md#participant) and
 * the `invited` entries of `GET /sessions/{id}/participants`, one statement
 * per group.
 */
@Injectable()
export class ParticipantQuery {
  /**
   * Participants of the session as `viewerId` sees them. Joined: the host
   * first, then by `joined_at`. Requests: oldest first, by `requested_at`.
   */
  participants(
    db: Executor,
    sessionId: string,
    viewerId: string,
    filter: ParticipantFilter,
  ) {
    let query = db
      .selectFrom('participations as p')
      .innerJoin('profiles as u', 'u.id', 'p.user_id')
      .innerJoin('sessions as s', 's.id', 'p.session_id')
      .select((eb) => [
        jsonObjectFrom(
          eb
            .selectFrom('profiles')
            .select([
              'profiles.id',
              'profiles.username',
              'profiles.name',
              'profiles.photo_path',
              isFriend('profiles.id', viewerId).as('is_friend'),
            ])
            .whereRef('profiles.id', '=', 'p.user_id'),
        )
          .$notNull()
          .as('user'),
        'p.status',
        'p.joined_at',
        'p.attended',
        sql<boolean>`p.user_id = s.host_id`.as('is_host'),
        // The overall record, as `attended_count` / `attendance_recorded_count`
        // of Me: participations in other people's sessions.
        sql<number>`(
          select count(*)::int from participations ap
          join sessions hs on hs.id = ap.session_id
          where ap.user_id = p.user_id and hs.host_id <> ap.user_id and ap.attended
        )`.as('attended_count'),
        sql<number>`(
          select count(*)::int from participations ap
          join sessions hs on hs.id = ap.session_id
          where ap.user_id = p.user_id and hs.host_id <> ap.user_id and ap.attended is not null
        )`.as('recorded_count'),
      ])
      .where('p.session_id', '=', sessionId);
    if ('userIds' in filter)
      query = query.where('p.user_id', 'in', filter.userIds);
    else query = query.where('p.status', '=', filter.status);
    return query
      .orderBy(sql`p.user_id = s.host_id`, 'desc')
      .orderBy('p.joined_at')
      .orderBy('p.requested_at')
      .orderBy('u.username')
      .execute();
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
        isFriend('u.id', viewerId).as('is_friend'),
      ])
      .where('i.session_id', '=', sessionId)
      .where('i.status', '=', 'pending')
      .orderBy('i.sent_at')
      .orderBy('i.id')
      .execute();
  }
}

export type ParticipantView = Awaited<
  ReturnType<ParticipantQuery['participants']>
>[number];
export type InvitedView = Awaited<
  ReturnType<ParticipantQuery['invited']>
>[number];

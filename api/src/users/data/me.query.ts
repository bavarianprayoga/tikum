import { Injectable } from '@nestjs/common';
import { sql, type ExpressionBuilder } from 'kysely';
import { jsonArrayFrom, jsonObjectFrom } from 'kysely/helpers/postgres';
import type { Database, Executor } from '../../database/executor.js';
import { blockedEitherWay } from '../../sessions/data/session.query.js';

/**
 * The interests and the computed counts that [Me](docs/backend/api/objects.md#me)
 * and [Profile](docs/backend/api/objects.md#profile) share, for `profiles as p`.
 */
export function profileRecord(
  eb: ExpressionBuilder<Database & { p: Database['profiles'] }, 'p'>,
) {
  return [
    jsonArrayFrom(
      eb
        .selectFrom('user_interests as ui')
        .innerJoin('categories as c', 'c.id', 'ui.category_id')
        .select(['c.id', 'c.name', 'c.slug'])
        .whereRef('ui.user_id', '=', 'p.id')
        .orderBy('c.id'),
    ).as('interests'),
    // Finished sessions hosted.
    eb
      .selectFrom('sessions as s')
      .select(sql<number>`count(*)::int`.as('n'))
      .whereRef('s.host_id', '=', 'p.id')
      .where('s.status', '=', 'finished')
      .as('hosted_count'),
    // Participations in other people's sessions: attended / recorded.
    eb
      .selectFrom('participations as pa')
      .innerJoin('sessions as s', 's.id', 'pa.session_id')
      .select(sql<number>`count(*)::int`.as('n'))
      .whereRef('pa.user_id', '=', 'p.id')
      .whereRef('s.host_id', '<>', 'p.id')
      .where('pa.attended', '=', true)
      .as('attended_count'),
    eb
      .selectFrom('participations as pa')
      .innerJoin('sessions as s', 's.id', 'pa.session_id')
      .select(sql<number>`count(*)::int`.as('n'))
      .whereRef('pa.user_id', '=', 'p.id')
      .whereRef('s.host_id', '<>', 'p.id')
      .where('pa.attended', 'is not', null)
      .as('attendance_recorded_count'),
    eb
      .selectFrom('friendships as f')
      .select(sql<number>`count(*)::int`.as('n'))
      .where('f.status', '=', 'accepted')
      .where((w) =>
        w.or([
          w('f.requester_id', '=', w.ref('p.id')),
          w('f.addressee_id', '=', w.ref('p.id')),
        ]),
      )
      .as('friends_count'),
  ] as const;
}

/**
 * Read model for [Me](docs/backend/api/objects.md#me): the profile, its
 * district and interests, and every computed count, in one statement.
 */
@Injectable()
export class MeQuery {
  find(db: Executor, userId: string) {
    return db
      .selectFrom('profiles as p')
      .select((eb) => [
        'p.id',
        'p.username',
        'p.name',
        'p.photo_path',
        'p.language',
        'p.text_size',
        'p.theme',
        'p.message_permission',
        'p.created_at',
        jsonObjectFrom(
          eb
            .selectFrom('districts as d')
            .select(['d.code', 'd.name', 'd.city', 'd.city_label'])
            .whereRef('d.code', '=', 'p.home_district_code'),
        ).as('home_district'),
        ...profileRecord(eb),
        eb
          .selectFrom('notifications as n')
          .select(sql<number>`count(*)::int`.as('n'))
          .whereRef('n.user_id', '=', 'p.id')
          .where('n.is_read', '=', false)
          // The feed's rule: a blocked actor's notifications don't count (social.md § Blocks apply everywhere).
          .where((w) => w.not(blockedEitherWay('n.actor_id', userId)))
          .as('unread_notification_count'),
        // Rooms of the Messages tab (GET /chats?filter=active: not archived, no
        // incoming pending or declined request) with a text message from
        // someone else after the caller's last_read_at.
        eb
          .selectFrom('chat_members as m')
          .innerJoin('chat_rooms as r', 'r.id', 'm.chat_room_id')
          .select(sql<number>`count(*)::int`.as('n'))
          .whereRef('m.user_id', '=', 'p.id')
          .where('r.is_archived', '=', false)
          .where(sql<boolean>`r.request_status is distinct from 'declined'`)
          .where(
            sql<boolean>`not (r.request_status = 'pending' and r.created_by <> p.id)`,
          )
          .where((w) =>
            w.exists(
              w
                .selectFrom('messages as msg')
                .select(sql`1`.as('one'))
                .whereRef('msg.chat_room_id', '=', 'r.id')
                .where('msg.kind', '=', 'text')
                .whereRef('msg.sender_id', '<>', 'p.id')
                .where(
                  sql<boolean>`(m.last_read_at is null or msg.sent_at > m.last_read_at)`,
                ),
            ),
          )
          .as('unread_chat_count'),
        // Incoming pending message requests that have a message (GET
        // /chats?filter=requests hides rooms without one).
        eb
          .selectFrom('chat_members as m')
          .innerJoin('chat_rooms as r', 'r.id', 'm.chat_room_id')
          .select(sql<number>`count(*)::int`.as('n'))
          .whereRef('m.user_id', '=', 'p.id')
          .where('r.request_status', '=', 'pending')
          .whereRef('r.created_by', '<>', 'p.id')
          .where((w) =>
            w.exists(
              w
                .selectFrom('messages as msg')
                .select(sql`1`.as('one'))
                .whereRef('msg.chat_room_id', '=', 'r.id'),
            ),
          )
          .as('message_request_count'),
      ])
      .where('p.id', '=', userId)
      .executeTakeFirst();
  }
}

export type MeView = NonNullable<Awaited<ReturnType<MeQuery['find']>>>;

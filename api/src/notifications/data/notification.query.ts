import { Injectable } from '@nestjs/common';
import { sql } from 'kysely';
import { jsonObjectFrom } from 'kysely/helpers/postgres';
import type { Executor } from '../../database/executor.js';
import {
  blockedEitherWay,
  hiddenByBlock,
  relationshipTo,
} from '../../read-models/visibility.js';
import { sessionSummary } from '../../read-models/session-summary.js';
import { TAB_TYPES, TABS, type Tab } from '../domain/notification.js';

/** The `sent_at` of the last item of a page and its id (keyset pagination). */
export type NotificationCursor = [sentAt: string, id: string];

export interface NotificationFilter {
  tab: Tab;
  /** `undefined` returns both groups. */
  needsAction: boolean | undefined;
}

/**
 * No later notification asks the recipient the same thing: when someone asks
 * or invites again, both match the same pending row, and only the last one
 * needs an answer.
 */
const isLastAsked = sql<boolean>`not exists (
  select 1 from notifications later
  where later.user_id = n.user_id and later.type = n.type
    and later.actor_id = n.actor_id
    and later.session_id is not distinct from n.session_id
    and (later.sent_at, later.id) > (n.sent_at, n.id)
)`;

/**
 * `needs_action` (objects.md § Notification) against the current state of
 * the rows the notification is about, on every read; never stored. A
 * pending invitation is valid as in `Session.acceptsParticipants`.
 * The request is a scalar subquery, looked up per notification: for an
 * `exists`, Postgres reads every pending request and session first.
 */
const needsAction = sql<boolean>`case n.type
  when 'join_request' then coalesce((
    select now() < s.confirmation_deadline from join_requests jr
    join sessions s on s.id = jr.session_id
    where jr.session_id = n.session_id and jr.user_id = n.actor_id
      and jr.status = 'pending'
  ), false) and ${isLastAsked}
  when 'invitation' then exists (
    select 1 from invitations i
    join sessions s on s.id = i.session_id
    where i.session_id = n.session_id and i.user_id = n.user_id
      and i.status = 'pending'
      and s.status in ('open', 'confirmed')
      and now() < s.start_time and now() < s.confirmation_deadline
      and (
        select count(*) from participations p
        where p.session_id = s.id and p.status = 'joined'
      ) + s.reserved_slots < s.max_participants
  ) and ${isLastAsked}
  when 'under_minimum' then exists (
    select 1 from sessions s
    where s.id = n.session_id and s.status = 'open' and now() < s.start_time
  )
  when 'friend_request' then exists (
    select 1 from friendships f
    where f.requester_id = n.actor_id and f.addressee_id = n.user_id
      and f.status = 'pending'
  ) and ${isLastAsked}
  else false
end`;

/**
 * `refs`: the ids to act on, only the keys that apply. `invitation_id` is
 * the recipient's pending invitation to the session, else the latest, as
 * `my_invitation`.
 */
const refs = sql<{
  requester_id?: string;
  invitation_id?: string;
  friendship_id?: string;
}>`case
  when n.type = 'join_request' then jsonb_build_object('requester_id', n.actor_id)
  when n.type = 'invitation' then coalesce((
    select jsonb_build_object('invitation_id', i.id) from invitations i
    where i.session_id = n.session_id and i.user_id = n.user_id
    order by (i.status = 'pending') desc, i.sent_at desc, i.id desc
    limit 1
  ), '{}'::jsonb)
  when n.type in ('friend_request', 'friend_accepted') then coalesce((
    select jsonb_build_object('friendship_id', f.id) from friendships f
    where least(f.requester_id, f.addressee_id) = least(n.actor_id, n.user_id)
      and greatest(f.requester_id, f.addressee_id) = greatest(n.actor_id, n.user_id)
  ), '{}'::jsonb)
  else '{}'::jsonb
end`;

/**
 * Read model for [Notification](docs/backend/api/objects.md#notification):
 * the row with its session, actor and the computed `needs_action` and
 * `refs`, in one statement per page. `tab` follows from `type`.
 */
@Injectable()
export class NotificationQuery {
  /** The caller's notification, or `undefined` when it isn't theirs or its actor is blocked either way. */
  find(db: Executor, userId: string, id: string) {
    return this.select(db, userId).where('n.id', '=', id).executeTakeFirst();
  }

  /**
   * `GET /notifications`: `limit + 1` rows of the tab from after `cursor`,
   * newest first, so the caller can tell whether another page follows.
   */
  list(
    db: Executor,
    userId: string,
    filter: NotificationFilter,
    page: { cursor: NotificationCursor | undefined; limit: number },
  ) {
    let query = this.select(db, userId)
      .where('n.type', 'in', TAB_TYPES[filter.tab])
      .orderBy('n.sent_at', 'desc')
      .orderBy('n.id', 'desc');
    if (filter.needsAction !== undefined)
      query = query.where(needsAction, '=', filter.needsAction);
    if (page.cursor)
      query = query.where(
        sql<boolean>`(n.sent_at, n.id) < (${page.cursor[0]}::timestamptz, ${page.cursor[1]}::uuid)`,
      );
    return query.limit(page.limit + 1).execute();
  }

  /** `unread_counts`: the caller's unread notifications per tab, from actors not blocked either way. */
  unreadCounts(db: Executor, userId: string): Promise<Record<Tab, number>> {
    return db
      .selectFrom('notifications as n')
      .select(
        TABS.map((tab) =>
          sql<number>`(count(*) filter (where n.type in (${sql.join(TAB_TYPES[tab])})))::int`.as(
            tab,
          ),
        ),
      )
      .where('n.user_id', '=', userId)
      .where('n.is_read', '=', false)
      .where((eb) => eb.not(blockedEitherWay('n.actor_id', userId)))
      .executeTakeFirstOrThrow();
  }

  /** A blocked actor's notifications are hidden, not deleted (social.md § Blocks apply everywhere). */
  private select(db: Executor, userId: string) {
    return db
      .selectFrom('notifications as n')
      .select((eb) => [
        'n.id',
        'n.type',
        'n.content',
        'n.is_read',
        'n.sent_at',
        // Cursor key with the column's full microsecond precision.
        sql<string>`to_char(n.sent_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"')`.as(
          'sent_at_key',
        ),
        // SessionSummary columns (objects.md § SessionSummary); `null` once a
        // block hides the session (sessions.md § Visibility).
        jsonObjectFrom(
          eb
            .selectFrom('sessions as s')
            .select(sessionSummary)
            .whereRef('s.id', '=', 'n.session_id')
            .where((w) => w.not(hiddenByBlock(userId))),
        ).as('session'),
        // ProfileSummary columns (objects.md § ProfileSummary).
        jsonObjectFrom(
          eb
            .selectFrom('profiles')
            .select([
              'profiles.id',
              'profiles.username',
              'profiles.name',
              'profiles.photo_path',
              relationshipTo('profiles.id', userId).as('relationship'),
            ])
            .whereRef('profiles.id', '=', 'n.actor_id'),
        ).as('actor'),
        needsAction.as('needs_action'),
        refs.as('refs'),
      ])
      .where('n.user_id', '=', userId)
      .where((eb) => eb.not(blockedEitherWay('n.actor_id', userId)));
  }
}

export type NotificationView = NonNullable<
  Awaited<ReturnType<NotificationQuery['find']>>
>;

import { Injectable } from '@nestjs/common';
import { sql } from 'kysely';
import { DatabaseError } from 'pg';
import { ValidationFailed } from '../../common/domain-error.js';
import type { Executor } from '../../database/executor.js';
import type { LatLng } from '../../reference/domain/places-provider.js';
import {
  Session,
  type DeadlineRecord,
  type FeeType,
  type Privacy,
  type ReminderKind,
  type SessionState,
  type SessionStatus,
} from '../domain/session.js';
import { blockedEitherWay, isFriend } from '../../read-models/visibility.js';

/** The radius of `session_recommended` around the recipient's home district centre. */
const RECOMMENDATION_METRES = 10_000;
/** The most `session_recommended` a user gets in 24 hours. */
const RECOMMENDATIONS_PER_DAY = 2;

/** The users whose pending request or invitation `expirePending` expired. */
export interface Expired {
  requesters: string[];
  invitees: string[];
}

function point(location: LatLng | null) {
  return location === null
    ? null
    : sql<string>`extensions.st_point(${location.lng}, ${location.lat}, 4326)::extensions.geography`;
}

/**
 * The only constraint a valid `Session` can still hit: a draft's `area_id`
 * without a pin isn't compared with the nearby areas, so an unknown id
 * reaches the foreign key.
 */
function toDomainError(error: unknown): unknown {
  if (
    error instanceof DatabaseError &&
    error.constraint === 'sessions_area_id_fkey'
  )
    return new ValidationFailed([
      {
        path: ['area_id'],
        code: 'custom',
        message: 'area_id is not a known area',
      },
    ]);
  return error;
}

function toRow(state: Readonly<SessionState>) {
  return {
    host_id: state.hostId,
    status: state.status,
    name: state.name,
    description: state.description,
    category_id: state.categoryId,
    custom_category: state.customCategory,
    cover_photo_path: state.coverPhotoPath,
    start_time: state.startTime,
    end_time: state.endTime,
    confirmation_deadline: state.confirmationDeadline,
    place_id: state.placeId,
    place_name: state.placeName,
    address: state.address,
    location: point(state.location),
    location_note: state.locationNote,
    area_id: state.areaId,
    fee_type: state.feeType,
    fee_amount: state.feeAmount,
    min_participants: state.minParticipants,
    max_participants: state.maxParticipants,
    reserved_slots: state.reservedSlots,
    privacy: state.privacy,
    auto_cancel: state.autoCancel,
    cancel_reason: state.cancelReason,
  };
}

/**
 * Data Mapper for `Session` (`sessions`), plus the rows a session's status
 * changes write: the host's participation, the session chat, and the
 * expiry of pending requests and invitations.
 */
@Injectable()
export class SessionRepository {
  /** The session as stored, or `null`, without a lock. */
  find(db: Executor, id: string): Promise<Session | null> {
    return this.load(db, id, false);
  }

  /** Locks the session row (lock order session → participations → chat room, conventions.md § Concurrency). */
  findForUpdate(db: Executor, id: string): Promise<Session | null> {
    return this.load(db, id, true);
  }

  /**
   * With `forUpdate`, the lock is taken in a statement of its own. Under
   * READ COMMITTED a statement that waits for a row lock re-reads only the
   * locked row afterwards; its subqueries keep the snapshot from before the
   * wait, so a `joined_count` counted in the locking statement would miss
   * the join committed by the transaction it waited for
   * ([PostgreSQL: Read Committed](https://www.postgresql.org/docs/current/transaction-iso.html#XACT-READ-COMMITTED)).
   * The count runs in the next statement, on a snapshot taken after the lock.
   */
  private async load(
    db: Executor,
    id: string,
    forUpdate: boolean,
  ): Promise<Session | null> {
    if (forUpdate)
      await db
        .selectFrom('sessions')
        .select('id')
        .where('id', '=', id)
        .forUpdate()
        .execute();
    const row = await db
      .selectFrom('sessions as s')
      .selectAll('s')
      .select([
        sql<number | null>`extensions.st_y(s.location::extensions.geometry)`.as(
          'lat',
        ),
        sql<number | null>`extensions.st_x(s.location::extensions.geometry)`.as(
          'lng',
        ),
        sql<number>`(select count(*)::int from participations p where p.session_id = s.id and p.status = 'joined')`.as(
          'joined_count',
        ),
      ])
      .where('s.id', '=', id)
      .executeTakeFirst();
    if (!row) return null;
    return Session.fromPersistence({
      id: row.id,
      hostId: row.host_id,
      status: row.status as SessionStatus,
      cancelReason: row.cancel_reason,
      joinedCount: row.joined_count,
      name: row.name,
      description: row.description,
      categoryId: row.category_id,
      customCategory: row.custom_category,
      coverPhotoPath: row.cover_photo_path,
      startTime: row.start_time,
      endTime: row.end_time,
      confirmationDeadline: row.confirmation_deadline,
      placeId: row.place_id,
      placeName: row.place_name,
      address: row.address,
      location:
        row.lat === null || row.lng === null
          ? null
          : { lat: row.lat, lng: row.lng },
      locationNote: row.location_note,
      areaId: row.area_id,
      feeType: row.fee_type as FeeType | null,
      feeAmount: row.fee_amount,
      minParticipants: row.min_participants,
      maxParticipants: row.max_participants,
      reservedSlots: row.reserved_slots,
      privacy: row.privacy as Privacy | null,
      autoCancel: row.auto_cancel,
    });
  }

  /**
   * `rescheduledFromId`: the session a reschedule replaces with this one.
   * `false` when the id is already stored, after waiting for a concurrent
   * insert of it to commit.
   */
  async insert(
    db: Executor,
    session: Session,
    rescheduledFromId: string | null = null,
  ): Promise<boolean> {
    try {
      const row = await db
        .insertInto('sessions')
        .values({
          id: session.id,
          ...toRow(session.toState()),
          rescheduled_from_id: rescheduledFromId,
        })
        .onConflict((oc) => oc.column('id').doNothing())
        .returning('id')
        .executeTakeFirst();
      return row !== undefined;
    } catch (error) {
      throw toDomainError(error);
    }
  }

  async update(db: Executor, session: Session): Promise<void> {
    try {
      await db
        .updateTable('sessions')
        .set({ ...toRow(session.toState()), updated_at: sql`now()` })
        .where('id', '=', session.id)
        .execute();
    } catch (error) {
      throw toDomainError(error);
    }
  }

  async delete(db: Executor, id: string): Promise<void> {
    await db.deleteFrom('sessions').where('id', '=', id).execute();
  }

  /**
   * Publishing (sessions.md § POST /sessions, effects 2–3): the host's
   * `joined` participation, the session chat created by the host, and the
   * host's membership.
   */
  async insertHostParticipationAndChat(
    db: Executor,
    session: Session,
  ): Promise<void> {
    await db
      .insertInto('participations')
      .values({
        session_id: session.id,
        user_id: session.hostId,
        status: 'joined',
        joined_at: sql`now()`,
      })
      .execute();
    const room = await db
      .insertInto('chat_rooms')
      .values({
        type: 'session',
        session_id: session.id,
        created_by: session.hostId,
      })
      .returning('id')
      .executeTakeFirstOrThrow();
    await db
      .insertInto('chat_members')
      .values({ chat_room_id: room.id, user_id: session.hostId })
      .execute();
  }

  /**
   * Records that the `kind` reminder due at `expectedAt` is sent, or with
   * `under_minimum` that the deadline at `expectedAt` left the session open
   * under the minimum and alerted the host; `false` when it already was, by
   * a run of the same job that committed (jobs.md § Idempotency).
   */
  async recordReminder(
    db: Executor,
    sessionId: string,
    kind: ReminderKind | 'under_minimum',
    expectedAt: Date,
  ): Promise<boolean> {
    const row = await db
      .insertInto('session_reminders')
      .values({ session_id: sessionId, kind, expected_at: expectedAt })
      .onConflict((oc) => oc.doNothing())
      .returning('session_id')
      .executeTakeFirst();
    return row !== undefined;
  }

  /** What the session's deadline is decided on besides its row (`DeadlineRecord`). */
  async deadlineRecord(
    db: Executor,
    sessionId: string,
  ): Promise<DeadlineRecord> {
    const row = await db
      .selectFrom('sessions as s')
      .select([
        sql<number>`(select count(*)::int from participations p where p.session_id = s.id and p.status = 'left' and p.attended = false)`.as(
          'left_since_deadline',
        ),
        sql<boolean>`exists (select 1 from session_reminders r where r.session_id = s.id and r.kind = 'under_minimum' and r.expected_at = s.confirmation_deadline)`.as(
          'under_minimum_sent',
        ),
      ])
      .where('s.id', '=', sessionId)
      .executeTakeFirstOrThrow();
    return {
      leftSinceDeadline: row.left_since_deadline,
      underMinimumSent: row.under_minimum_sent,
    };
  }

  /**
   * Whether a joined participant other than the host has no attendance mark
   * (`attended` null), for the `attendance` reminder.
   */
  async hasUnmarkedAttendance(
    db: Executor,
    sessionId: string,
  ): Promise<boolean> {
    const row = await db
      .selectFrom('participations as p')
      .innerJoin('sessions as s', 's.id', 'p.session_id')
      .select('p.user_id')
      .where('p.session_id', '=', sessionId)
      .where('p.status', '=', 'joined')
      .whereRef('p.user_id', '<>', 's.host_id')
      .where('p.attended', 'is', null)
      .limit(1)
      .executeTakeFirst();
    return row !== undefined;
  }

  /** User ids of the session's participations in `status` (`joined` includes the host). */
  async participantIds(
    db: Executor,
    sessionId: string,
    status: 'joined' | 'pending',
  ): Promise<string[]> {
    const rows = await db
      .selectFrom('participations')
      .select('user_id')
      .where('session_id', '=', sessionId)
      .where('status', '=', status)
      .execute();
    return rows.map((r) => r.user_id);
  }

  /**
   * Who hears about `session` as it's published (notifications.md §
   * Recommendations): the category in their interests, the centre of their
   * home district within 10 km of the venue, fewer than 2 recommendations
   * in the last 24 hours, not deleted, not the host, not blocked either way,
   * a friend of the host for a `friend_only` session, and not joined in the
   * session a reschedule replaces (they're invited instead). The
   * `recommendations` toggle decides only the push, at delivery.
   */
  async recommendationRecipients(
    db: Executor,
    session: Session,
  ): Promise<string[]> {
    const { id, hostId, privacy } = session.toState();
    const rows = await db
      .selectFrom('sessions as s')
      .innerJoin('user_interests as ui', 'ui.category_id', 's.category_id')
      .innerJoin('profiles as p', 'p.id', 'ui.user_id')
      .innerJoin('districts as d', 'd.code', 'p.home_district_code')
      .select('p.id')
      .where('s.id', '=', id)
      .where('p.id', '<>', hostId)
      .where('p.deleted_at', 'is', null)
      .where(
        sql<boolean>`extensions.st_dwithin(d.center, s.location, ${RECOMMENDATION_METRES})`,
      )
      .where((eb) => eb.not(blockedEitherWay('p.id', hostId)))
      .$if(privacy === 'friend_only', (q) => q.where(isFriend('p.id', hostId)))
      .where(
        sql<boolean>`not exists (
          select 1 from participations op
          where op.session_id = s.rescheduled_from_id
            and op.user_id = p.id and op.status = 'joined'
        )`,
      )
      // Not locked: two publishes committing at once can both pass the count
      // (notifications.md § Recommendations).
      .where(
        sql<boolean>`(
          select count(*) from notifications n
          where n.user_id = p.id and n.type = 'session_recommended'
            and n.sent_at > now() - interval '1 day'
        ) < ${RECOMMENDATIONS_PER_DAY}`,
      )
      .execute();
    return rows.map((r) => r.id);
  }

  /**
   * Pending participations and pending invitations become `expired`, in lock
   * order (participations before the chat room). Returns the requesters
   * whose participation expired and the invitees whose invitation expired.
   */
  async expirePending(db: Executor, sessionId: string): Promise<Expired> {
    const requesters = await db
      .updateTable('participations')
      .set({ status: 'expired' })
      .where('session_id', '=', sessionId)
      .where('status', '=', 'pending')
      .returning('user_id')
      .execute();
    const invitees = await db
      .updateTable('invitations')
      .set({ status: 'expired' })
      .where('session_id', '=', sessionId)
      .where('status', '=', 'pending')
      .returning('user_id')
      .execute();
    return {
      requesters: requesters.map((r) => r.user_id),
      invitees: invitees.map((r) => r.user_id),
    };
  }

  /**
   * Joined participants other than the host, and pending invitees, who
   * aren't blocked either way with the host: those a reschedule invites to
   * the replacement, which is hidden across a block (sessions.md § POST
   * /sessions/{id}/reschedule). Read before `close` expires the invitations.
   */
  async rescheduleInvitees(db: Executor, session: Session): Promise<string[]> {
    const rows = await db
      .selectFrom('participations')
      .select('user_id')
      .where('session_id', '=', session.id)
      .where('status', '=', 'joined')
      .where('user_id', '<>', session.hostId)
      .where((eb) => eb.not(blockedEitherWay('user_id', session.hostId)))
      .union(
        db
          .selectFrom('invitations')
          .select('user_id')
          .where('session_id', '=', session.id)
          .where('status', '=', 'pending')
          .where((eb) => eb.not(blockedEitherWay('user_id', session.hostId))),
      )
      .execute();
    return rows.map((r) => r.user_id);
  }

  /**
   * Closing a cancelled or rescheduled session (sessions.md § POST
   * /sessions/{id}/cancel, effects 2, 3 and 5; § POST
   * /sessions/{id}/reschedule, effect 4): pending requests and invitations
   * expire, then the session chat is archived. The host's cancellation or
   * reschedule adds the `cancelled` or `rescheduled` system message, sent by
   * the host (`message`). A system cancellation (`message` `null`) adds
   * none: it has no sender (chats.md § System messages). Returns who
   * `expirePending` expired.
   */
  async close(
    db: Executor,
    session: Session,
    message: { event: 'cancelled' | 'rescheduled'; senderId: string } | null,
  ): Promise<Expired> {
    const expired = await this.expirePending(db, session.id);
    const room = await db
      .updateTable('chat_rooms')
      .set({ is_archived: true })
      .where('session_id', '=', session.id)
      .returning('id')
      .executeTakeFirstOrThrow();
    if (message !== null)
      await db
        .insertInto('messages')
        .values({
          chat_room_id: room.id,
          sender_id: message.senderId,
          kind: 'system',
          event: message.event,
        })
        .execute();
    return expired;
  }
}

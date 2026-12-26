import { Injectable } from '@nestjs/common';
import { Kysely } from 'kysely';
import { randomUUID } from 'node:crypto';
import { paginate } from '../common/pagination.js';
import { startOfJakartaDay } from '../common/time.js';
import type { Database, Executor } from '../database/executor.js';
import { JobScheduler } from '../jobs/job-scheduler.js';
import { NotificationsService } from '../notifications/notifications.service.js';
import { InvitationRepository } from './data/invitation.repository.js';
import { AreaRepository } from '../reference/data/area.repository.js';
import { CategoryRepository } from '../reference/data/category.repository.js';
import { NEARBY_AREA_COUNT } from '../reference/reference.service.js';
import type { ImageContentType } from '../uploads/domain/upload.js';
import { UploadsService, type Upload } from '../uploads/uploads.service.js';
import {
  SessionQuery,
  type MySessionsScope,
  type SessionCursor,
  type SessionView,
  type Viewer,
} from './data/session.query.js';
import { SessionRepository } from './data/session.repository.js';
import {
  SessionSearchQuery,
  type SessionSearch,
} from './data/session-search.query.js';
import {
  LocationRequired,
  NotHost,
  REMINDER_KINDS,
  REMOVED,
  Session,
  SessionNotFound,
  type ReminderKind,
  type SessionPatch,
  type SessionUpdate,
} from './domain/session.js';

/** Whether the fields set the place, the pin or the area. */
const editsLocation = (fields: SessionPatch) =>
  fields.placeId !== undefined ||
  fields.location !== undefined ||
  fields.areaId !== undefined;

/**
 * Session use cases: docs/backend/api/sessions.md (UC-04, UC-06, UC-07) and
 * `GET /me/sessions`. Jobs and notifications are written in the transaction
 * of the change that causes them (architecture.md § Side effects).
 */
@Injectable()
export class SessionsService {
  constructor(
    private readonly db: Kysely<Database>,
    private readonly sessions: SessionRepository,
    private readonly query: SessionQuery,
    private readonly searchQuery: SessionSearchQuery,
    private readonly areas: AreaRepository,
    private readonly categories: CategoryRepository,
    private readonly uploads: UploadsService,
    private readonly scheduler: JobScheduler,
    private readonly notifications: NotificationsService,
    private readonly invitations: InvitationRepository,
  ) {}

  get(viewer: Viewer, id: string): Promise<SessionView> {
    return this.find(this.db, viewer, id);
  }

  /**
   * `POST /sessions`: a draft, or a published session with its host
   * participation and chat. An `id` already stored as the caller's identical
   * session is a retry (`200`); any other use of it is `409
   * SESSION_ID_CONFLICT`. It's looked up before the rules, whose answer to a
   * retry can differ (the clock). Concurrent requests with one `id`
   * meet at the insert, and the later one finds the stored row.
   */
  async create(
    hostId: string,
    id: string | undefined,
    status: 'draft' | 'open',
    fields: SessionPatch,
  ): Promise<{ session: SessionView; created: boolean }> {
    const viewer = { userId: hostId, origin: null };
    const retried = async (db: Executor, stored: Session) => {
      stored.checkRetry(hostId, status, fields);
      return {
        session: await this.find(db, viewer, stored.id),
        created: false,
      };
    };
    const stored =
      id === undefined ? null : await this.sessions.find(this.db, id);
    if (stored) return retried(this.db, stored);

    // Storage is asked before the transaction, which never waits on HTTP.
    if (typeof fields.coverPhotoPath === 'string')
      await this.uploads.checkCover(id, fields.coverPhotoPath);
    const rules = {
      now: new Date(),
      categories: await this.categories.list(this.db),
    };
    const session = Session.create(
      id ?? randomUUID(),
      hostId,
      status,
      fields,
      rules,
    );
    return this.db.transaction().execute(async (trx) => {
      await this.checkAreaNearPin(trx, session);
      if (!(await this.sessions.insert(trx, session)))
        return retried(trx, (await this.sessions.find(trx, session.id))!);
      if (session.status === 'open')
        await this.publish(trx, session, rules.now);
      return {
        session: await this.find(trx, viewer, session.id),
        created: true,
      };
    });
  }

  /** `PATCH /sessions/{id}`. A replaced or removed cover is deleted after the commit. */
  async update(
    userId: string,
    id: string,
    patch: SessionPatch & { status?: 'open' },
  ): Promise<SessionView> {
    // Storage is asked before the transaction, which never waits on HTTP.
    if (typeof patch.coverPhotoPath === 'string')
      await this.uploads.checkCover(id, patch.coverPhotoPath);
    const categories = await this.categories.list(this.db);

    const { view, removedCover } = await this.db
      .transaction()
      .execute(async (trx) => {
        const session = await this.lockAsHost(trx, userId, id);
        // After the lock: the deadline may have passed, and its job run,
        // while waiting for it.
        const now = new Date();
        const wasDraft = session.status === 'draft';
        const outcome = session.update(patch, { now, categories });
        // A published session's pin and area can't change (important
        // fields). A draft's stored pair was checked when it was saved.
        if (wasDraft && editsLocation(patch))
          await this.checkAreaNearPin(trx, session);
        await this.sessions.update(trx, session);
        if (!wasDraft) await this.recordEdit(trx, session, outcome, now);
        else if (patch.status === 'open') await this.publish(trx, session, now);
        return {
          view: await this.find(trx, { userId, origin: null }, id),
          removedCover: outcome.removedCover,
        };
      });

    if (removedCover) await this.uploads.removeCover(removedCover);
    return view;
  }

  /** `DELETE /sessions/{id}`: drafts only; the cover is deleted after the commit. */
  async delete(userId: string, id: string): Promise<void> {
    const cover = await this.db.transaction().execute(async (trx) => {
      const session = await this.lockAsHost(trx, userId, id);
      session.checkDeletable();
      await this.sessions.delete(trx, id);
      return session.coverPhotoPath;
    });
    if (cover) await this.uploads.removeCover(cover);
  }

  /** `POST /sessions/{id}/cancel`. */
  cancel(userId: string, id: string, reason: string): Promise<SessionView> {
    return this.db.transaction().execute(async (trx) => {
      const session = await this.lockAsHost(trx, userId, id);
      await this.cancelLocked(trx, session, reason, new Date());
      return this.find(trx, { userId, origin: null }, id);
    });
  }

  /**
   * Cancels a session the transaction has locked, as its host: `POST
   * /sessions/{id}/cancel`, and `DELETE /me` with `account_deleted`
   * (me.md).
   */
  async cancelLocked(
    trx: Executor,
    session: Session,
    reason: string,
    now: Date,
  ): Promise<void> {
    session.cancel(reason, now);
    await this.sessions.update(trx, session);
    await this.closeCancelled(trx, session, 'host');
  }

  /**
   * Cancels a session the transaction has locked as a removal by a report
   * decision (social.md § Reviewing reports): `cancel_reason = 'removed'`.
   * The caller checks `isBeforeStart` first.
   */
  async removeLocked(trx: Executor, session: Session, now: Date) {
    session.cancel(REMOVED, now);
    await this.sessions.update(trx, session);
    await this.closeCancelled(trx, session, 'removed');
  }

  /**
   * Closes a session cancelled `by` its host, by a report decision or under
   * the minimum, and sends `session_cancelled` to its joined participants and
   * to those whose pending request or invitation expired, `expiredInvitees`
   * just before. Only the host's cancellation has an actor and a system
   * message, and a removal leaves the host out.
   */
  async closeCancelled(
    trx: Executor,
    session: Session,
    by: 'host' | 'removed' | 'under_minimum',
    expiredInvitees: readonly string[] = [],
  ): Promise<void> {
    const { hostId } = session;
    const { requesters, invitees } = await this.sessions.close(
      trx,
      session,
      by === 'host' ? { event: 'cancelled', senderId: hostId } : null,
    );
    const joined = await this.sessions.participantIds(trx, session.id);
    await this.notifications.notify(
      trx,
      {
        type: 'session_cancelled',
        by,
        session: session.toNotice(),
        actorId: by === 'host' ? hostId : null,
      },
      [...joined, ...requesters, ...expiredInvitees, ...invitees].filter(
        (id) => by !== 'removed' || id !== hostId,
      ),
    );
  }

  /**
   * `POST /sessions/{id}/reschedule` (UC-07): a replacement published as by
   * `POST /sessions`, with the old fields merged with `fields`; the old
   * session `rescheduled` and closed; its joined participants and pending
   * invitees invited to the replacement. Order of checks: `404` / `403 NOT_HOST`, `409
   * SESSION_NOT_RESCHEDULABLE`, `400 VALIDATION_FAILED`, then the area rule
   * when `fields` sends the place, pin or area.
   */
  async reschedule(
    userId: string,
    id: string,
    fields: SessionPatch,
  ): Promise<SessionView> {
    const replacementId = randomUUID();
    // Storage is asked before the transaction, which never waits on HTTP,
    // from an unlocked read, and only for a session the transaction
    // would reschedule. The transaction checks again under the lock; a copy
    // it then doesn't reference is left for `storage-orphans`.
    const old = await this.sessions.find(this.db, id);
    const reschedulable =
      old?.hostId === userId && old.isBeforeStart(new Date());
    const cover =
      reschedulable && old.coverPhotoPath !== null
        ? await this.uploads.copyCover(old.coverPhotoPath, replacementId)
        : null;
    const categories = await this.categories.list(this.db);

    return this.db.transaction().execute(async (trx) => {
      const session = await this.lockAsHost(trx, userId, id);
      const now = new Date();
      const replaced = session.toNotice();
      const replacement = session.reschedule(replacementId, fields, cover, {
        now,
        categories,
      });
      // The old session's pin and area were checked when it was saved.
      if (editsLocation(fields)) await this.checkAreaNearPin(trx, replacement);
      await this.sessions.insert(trx, replacement, session.id);
      await this.publish(trx, replacement, now);
      await this.sessions.update(trx, session);
      const invitees = await this.sessions.rescheduleInvitees(trx, session);
      // The requesters whose request expires aren't notified (UC-07).
      await this.sessions.close(trx, session, {
        event: 'rescheduled',
        senderId: userId,
      });
      if (invitees.length > 0)
        await this.invitations.insertInvitations(
          trx,
          replacement.id,
          'reschedule',
          invitees,
        );
      await this.notifications.notify(
        trx,
        {
          type: 'invitation',
          source: 'reschedule',
          replaced: { name: replaced.name, startTime: replaced.startTime },
          session: replacement.toNotice(),
          actorId: userId,
        },
        invitees,
      );
      return this.find(trx, { userId, origin: null }, replacement.id);
    });
  }

  /**
   * `POST /uploads` with `purpose: session_cover`: the host, on a draft or an
   * editable session, or anyone for an id no session has yet, which the
   * caller is about to create. Saving the cover checks both again under the
   * session's lock.
   */
  async createCoverUpload(
    userId: string,
    id: string,
    contentType: ImageContentType,
  ): Promise<Upload> {
    const session = await this.sessions.find(this.db, id);
    if (session) {
      await this.checkHost(this.db, session, userId);
      session.checkCoverUploadable(new Date());
    }
    return this.uploads.createCoverUpload(id, contentType);
  }

  /** `GET /me/sessions`: one page of a scope (me.md). */
  async listMine(
    viewer: Viewer,
    scope: MySessionsScope,
    page: { cursor: SessionCursor | undefined; limit: number },
  ): Promise<{ items: SessionView[]; nextCursor: string | null }> {
    const rows = await this.query.listMine(
      this.db,
      viewer,
      scope,
      startOfJakartaDay(new Date()),
      page,
    );
    return paginate(rows, page.limit, (row): SessionCursor => [
      scope === 'drafts' ? row.updated_at_key : row.start_time_key,
      row.id,
    ]);
  }

  /**
   * `GET /sessions`: one page of the matches and their total. A distance
   * filter or sort needs an origin (`400 LOCATION_REQUIRED`).
   */
  async search(
    viewer: Viewer,
    filters: SessionSearch,
    page: { offset: number; limit: number },
  ): Promise<{ items: SessionView[]; total: number }> {
    if (
      (filters.maxDistanceKm !== undefined || filters.sort === 'distance') &&
      viewer.origin === null &&
      !(await this.query.hasOrigin(this.db, viewer))
    )
      throw new LocationRequired();
    return this.searchQuery.search(this.db, viewer, filters, page);
  }

  /**
   * Publishing (sessions.md § POST /sessions, effects 2–5): the host's
   * participation and the chat, then the deadline, start and end jobs and
   * the reminders still ahead (jobs.md § Queues), then `session_recommended`
   * to the users it suits (notifications.md § Recommendations). A
   * reschedule publishes its replacement here too.
   */
  private async publish(
    trx: Executor,
    session: Session,
    now: Date,
  ): Promise<void> {
    await this.sessions.insertHostParticipationAndChat(trx, session);
    const { id, confirmationDeadline, startTime, endTime } = session.toState();
    await this.scheduler.schedule(
      trx,
      'session-confirmation-deadline',
      id,
      confirmationDeadline!,
    );
    await this.scheduler.schedule(trx, 'session-start', id, startTime!);
    await this.scheduler.schedule(trx, 'session-end', id, endTime!);
    for (const kind of REMINDER_KINDS)
      await this.scheduleReminder(trx, session, kind, now);
    await this.notifications.notify(
      trx,
      {
        type: 'session_recommended',
        session: session.toNotice(),
        actorId: session.hostId,
      },
      await this.sessions.recommendationRecipients(trx, session),
    );
  }

  /** A reminder whose instant has passed isn't scheduled (jobs.md § session-reminder). */
  private async scheduleReminder(
    trx: Executor,
    session: Session,
    kind: ReminderKind,
    now: Date,
  ): Promise<void> {
    const at = session.reminderAt(kind);
    if (at > now)
      await this.scheduler.scheduleReminder(trx, session.id, kind, at);
  }

  /**
   * Effects of a regular edit (sessions.md § Published sessions): a moved
   * deadline moves the deadline job and its reminder. A stale reminder runs
   * as a no-op, because its `expected_at` no longer matches. Joined
   * participants and pending requesters get `session_updated`, unless the
   * edit changed nothing. An edit that confirms the session tells the joined
   * participants it's confirmed instead.
   */
  private async recordEdit(
    trx: Executor,
    session: Session,
    edit: SessionUpdate,
    now: Date,
  ): Promise<void> {
    if (edit.deadlineMoved) {
      await this.scheduler.schedule(
        trx,
        'session-confirmation-deadline',
        session.id,
        session.toState().confirmationDeadline!,
      );
      await this.scheduleReminder(trx, session, 'deadline_3h', now);
    }
    if (!edit.changed && !edit.confirmed) return;
    const notice = { session: session.toNotice(), actorId: session.hostId };
    const joined = await this.sessions.participantIds(trx, session.id);
    const pending = await this.sessions.requesterIds(trx, session.id);
    if (edit.confirmed)
      await this.notifications.notify(
        trx,
        { ...notice, type: 'session_updated', change: 'confirmed' },
        joined,
      );
    if (edit.changed)
      await this.notifications.notify(
        trx,
        { ...notice, type: 'session_updated', change: 'edited' },
        edit.confirmed ? pending : [...joined, ...pending],
      );
  }

  /** The joined participants, the host among them, get the confirmation `session_updated`. */
  async notifyConfirmed(trx: Executor, session: Session): Promise<void> {
    await this.notifications.notify(
      trx,
      {
        type: 'session_updated',
        change: 'confirmed',
        session: session.toNotice(),
        actorId: null,
      },
      await this.sessions.participantIds(trx, session.id),
    );
  }

  /**
   * The session as `viewer` sees it; `404 NOT_FOUND` when it doesn't exist
   * or is hidden (sessions.md § Visibility). `acrossBlock` as
   * `SessionQuery.find`.
   */
  async find(
    db: Executor,
    viewer: Viewer,
    id: string,
    acrossBlock = false,
  ): Promise<SessionView> {
    const view = await this.query.find(db, id, viewer, acrossBlock);
    if (!view) throw new SessionNotFound();
    return view;
  }

  /** Locks the session for a host-only operation. */
  async lockAsHost(
    trx: Executor,
    userId: string,
    id: string,
  ): Promise<Session> {
    const session = await this.sessions.findForUpdate(trx, id);
    if (!session) throw new SessionNotFound();
    await this.checkHost(trx, session, userId);
    return session;
  }

  /**
   * Someone else's draft, or a session across a block, is `404 NOT_FOUND`;
   * any other session of another host is `403 NOT_HOST` (conventions.md §
   * Errors: 403 vs 404).
   */
  private async checkHost(
    db: Executor,
    session: Session,
    userId: string,
  ): Promise<void> {
    if (session.hostId === userId) return;
    await this.find(db, { userId, origin: null }, session.id);
    throw new NotHost();
  }

  /** Locks a session the caller can see; `404 NOT_FOUND` otherwise (sessions.md § Visibility). */
  async lockVisible(
    trx: Executor,
    userId: string,
    id: string,
  ): Promise<Session> {
    const session = await this.sessions.findForUpdate(trx, id);
    if (!session) throw new SessionNotFound();
    if (session.hostId !== userId)
      await this.find(trx, { userId, origin: null }, id);
    return session;
  }

  /** `400 AREA_NOT_NEAR_PIN` unless the area is one of the 6 nearest the pin; checked when both are set. */
  private async checkAreaNearPin(
    db: Executor,
    session: Session,
  ): Promise<void> {
    if (session.location === null || session.areaId === null) return;
    const nearby = await this.areas.nearby(
      db,
      session.location,
      NEARBY_AREA_COUNT,
    );
    session.checkAreaNearPin(nearby.map((a) => a.id));
  }
}

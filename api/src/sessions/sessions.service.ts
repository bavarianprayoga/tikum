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
import type { LatLng } from '../reference/domain/places-provider.js';
import {
  NEARBY_AREA_COUNT,
  ReferenceService,
} from '../reference/reference.service.js';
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
  type PlaceArea,
  type ReminderKind,
  type SessionPatch,
  type SessionRules,
  type SessionUpdate,
} from './domain/session.js';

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
    private readonly reference: ReferenceService,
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
   * retry can differ (the clock, Google). Concurrent requests with one `id`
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
    const rules = await this.rules();
    const session = Session.create(
      id ?? randomUUID(),
      hostId,
      status,
      fields,
      rules,
    );
    const place = await this.lookUpPlaceArea(session);
    return this.db.transaction().execute(async (trx) => {
      await this.checkAreaNearPin(trx, session, place);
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
    // Storage and Google are asked before the transaction, which never
    // waits on HTTP.
    if (typeof patch.coverPhotoPath === 'string')
      await this.uploads.checkCover(id, patch.coverPhotoPath);
    const editsLocation =
      patch.placeId !== undefined ||
      patch.location !== undefined ||
      patch.areaId !== undefined;
    const place = editsLocation
      ? await this.lookUpPlaceAreaForEdit(userId, id, patch)
      : null;
    const rules = await this.rules();

    const { view, removedCover } = await this.db
      .transaction()
      .execute(async (trx) => {
        const session = await this.lockAsHost(trx, userId, id);
        const wasDraft = session.status === 'draft';
        const outcome = session.update(patch, rules);
        // A published session's pin and area can't change (important
        // fields). A draft's stored pair was checked when it was saved.
        if (wasDraft && editsLocation)
          await this.checkAreaNearPin(trx, session, place);
        await this.sessions.update(trx, session);
        if (!wasDraft) await this.recordEdit(trx, session, outcome, rules.now);
        else if (patch.status === 'open')
          await this.publish(trx, session, rules.now);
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
    // Read as they expire: they're notified with the joined participants.
    const { requesters, invitees } = await this.sessions.close(trx, session, {
      event: 'cancelled',
      senderId: session.hostId,
    });
    const joined = await this.sessions.participantIds(
      trx,
      session.id,
      'joined',
    );
    await this.notifications.notify(
      trx,
      {
        type: 'session_cancelled',
        by: 'host',
        session: session.toNotice(),
        actorId: session.hostId,
      },
      [...joined, ...requesters, ...invitees],
    );
  }

  /**
   * Cancels a session the transaction has locked as a removal by a report
   * decision (social.md § Reviewing reports): `cancel_reason = 'removed'`,
   * closed like a system cancellation, without a system message, because
   * there's no actor. The joined participants, the former pending
   * requesters and the former pending invitees get `session_cancelled`; the
   * host doesn't. The caller checks `isBeforeStart` first.
   */
  async removeLocked(trx: Executor, session: Session, now: Date) {
    session.cancel(REMOVED, now);
    await this.sessions.update(trx, session);
    const { requesters, invitees } = await this.sessions.close(
      trx,
      session,
      null,
    );
    const joined = await this.sessions.participantIds(
      trx,
      session.id,
      'joined',
    );
    await this.notifications.notify(
      trx,
      {
        type: 'session_cancelled',
        by: 'removed',
        session: session.toNotice(),
        actorId: null,
      },
      [...joined, ...requesters, ...invitees].filter(
        (id) => id !== session.hostId,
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
    const editsLocation =
      fields.placeId !== undefined ||
      fields.location !== undefined ||
      fields.areaId !== undefined;
    // Storage and Google are asked before the transaction, which never waits
    // on HTTP, from an unlocked read, and only for a session the transaction
    // would reschedule. The transaction checks again under the lock; a copy
    // it then doesn't reference is left for `storage-orphans`.
    const old = await this.sessions.find(this.db, id);
    const reschedulable =
      old?.hostId === userId && old.isBeforeStart(new Date());
    const place =
      reschedulable && editsLocation
        ? await this.lookUpPlaceArea({
            placeId:
              fields.placeId === undefined ? old.placeId : fields.placeId,
            location:
              fields.location === undefined ? old.location : fields.location,
            areaId: fields.areaId === undefined ? old.areaId : fields.areaId,
          })
        : null;
    const cover =
      reschedulable && old.coverPhotoPath !== null
        ? await this.uploads.copyCover(old.coverPhotoPath, replacementId)
        : null;
    const rules = await this.rules();

    return this.db.transaction().execute(async (trx) => {
      const session = await this.lockAsHost(trx, userId, id);
      const replaced = session.toNotice();
      const replacement = session.reschedule(
        replacementId,
        fields,
        cover,
        rules,
      );
      // The old session's pin and area were checked when it was saved.
      if (editsLocation) await this.checkAreaNearPin(trx, replacement, place);
      await this.sessions.insert(trx, replacement, session.id);
      await this.publish(trx, replacement, rules.now);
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
   * caller is about to create.
   */
  async createCoverUpload(
    userId: string,
    id: string,
    contentType: ImageContentType,
  ): Promise<Upload> {
    await this.db.transaction().execute(async (trx) => {
      if (!(await this.sessions.find(trx, id))) return;
      const session = await this.lockAsHost(trx, userId, id);
      session.checkCoverUploadable(new Date());
    });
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
    const { rows, total } = await this.searchQuery.search(
      this.db,
      viewer,
      filters,
      page,
    );
    return { items: rows, total };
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
    const joined = await this.sessions.participantIds(
      trx,
      session.id,
      'joined',
    );
    const pending = await this.sessions.participantIds(
      trx,
      session.id,
      'pending',
    );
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

  private async rules(): Promise<SessionRules> {
    return { now: new Date(), categories: await this.categories.list(this.db) };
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

  /**
   * Locks the session for a host-only operation. Someone else's draft, or a
   * session across a block, is `404 NOT_FOUND`; any other session of
   * another host is `403 NOT_HOST` (conventions.md § Errors: 403 vs 404).
   */
  async lockAsHost(
    trx: Executor,
    userId: string,
    id: string,
  ): Promise<Session> {
    const session = await this.sessions.findForUpdate(trx, id);
    if (!session) throw new SessionNotFound();
    if (session.hostId !== userId) {
      await this.find(trx, { userId, origin: null }, id);
      throw new NotHost();
    }
    return session;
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

  /**
   * `400 AREA_NOT_NEAR_PIN` unless the area is one of the 6 nearest the pin
   * or `place`'s area with the pin on the place; checked when both are set.
   */
  private async checkAreaNearPin(
    db: Executor,
    session: Session,
    place: PlaceArea | null,
  ): Promise<void> {
    if (session.location === null || session.areaId === null) return;
    const nearby = await this.areas.nearby(
      db,
      session.location,
      NEARBY_AREA_COUNT,
    );
    session.checkAreaNearPin(
      nearby.map((a) => a.id),
      place,
    );
  }

  /**
   * Google's location and area for the session's place, which
   * `checkAreaNearPin` needs only when the area isn't one of the 6 nearest
   * the pin. `null` without a place, pin or area, or when Google knows no
   * area for the place.
   */
  private async lookUpPlaceArea(s: {
    placeId: string | null;
    location: LatLng | null;
    areaId: number | null;
  }): Promise<PlaceArea | null> {
    if (s.placeId === null || s.location === null || s.areaId === null)
      return null;
    const nearby = await this.areas.nearby(
      this.db,
      s.location,
      NEARBY_AREA_COUNT,
    );
    if (nearby.some((a) => a.id === s.areaId)) return null;
    const match = await this.reference.matchPlaceArea(s.placeId);
    return (
      match && {
        placeId: s.placeId,
        location: match.location,
        areaId: match.area.id,
      }
    );
  }

  /**
   * `lookUpPlaceArea` for the caller's draft with the edit applied, read
   * without a lock; the transaction checks again under it. `null` for
   * anything the transaction rejects anyway (not found, not the host, not a
   * draft).
   */
  private async lookUpPlaceAreaForEdit(
    userId: string,
    id: string,
    patch: SessionPatch,
  ): Promise<PlaceArea | null> {
    const draft = await this.sessions.find(this.db, id);
    if (draft?.hostId !== userId || draft.status !== 'draft') return null;
    return this.lookUpPlaceArea({
      placeId: patch.placeId === undefined ? draft.placeId : patch.placeId,
      location: patch.location === undefined ? draft.location : patch.location,
      areaId: patch.areaId === undefined ? draft.areaId : patch.areaId,
    });
  }
}

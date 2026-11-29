import { Injectable } from '@nestjs/common';
import { Kysely } from 'kysely';
import { randomUUID } from 'node:crypto';
import { paginate } from '../common/pagination.js';
import { startOfJakartaDay } from '../common/time.js';
import type { Database, Executor } from '../database/executor.js';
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
  NotHost,
  Session,
  SessionNotFound,
  type PlaceArea,
  type SessionPatch,
  type SessionRules,
} from './domain/session.js';

/** Session use cases: docs/backend/api/sessions.md (UC-04, UC-06) and `GET /me/sessions`. */
@Injectable()
export class SessionsService {
  constructor(
    private readonly db: Kysely<Database>,
    private readonly sessions: SessionRepository,
    private readonly query: SessionQuery,
    private readonly areas: AreaRepository,
    private readonly categories: CategoryRepository,
    private readonly reference: ReferenceService,
    private readonly uploads: UploadsService,
  ) {}

  get(viewer: Viewer, id: string): Promise<SessionView> {
    return this.find(this.db, viewer, id);
  }

  /** `POST /sessions`: a draft, or a published session with its host participation and chat. */
  async create(
    hostId: string,
    status: 'draft' | 'open',
    fields: SessionPatch,
  ): Promise<SessionView> {
    const session = Session.create(
      randomUUID(),
      hostId,
      status,
      fields,
      await this.rules(),
    );
    const place = await this.lookUpPlaceArea(session);
    return this.db.transaction().execute(async (trx) => {
      await this.checkAreaNearPin(trx, session, place);
      await this.sessions.insert(trx, session);
      if (session.status === 'open')
        await this.sessions.insertHostParticipationAndChat(trx, session);
      return this.find(trx, { userId: hostId, origin: null }, session.id);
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
        const removedCover = session.update(patch, rules);
        // A published session's pin and area can't change (important
        // fields). A draft's stored pair was checked when it was saved.
        if (wasDraft && editsLocation)
          await this.checkAreaNearPin(trx, session, place);
        await this.sessions.update(trx, session);
        if (wasDraft && patch.status === 'open')
          await this.sessions.insertHostParticipationAndChat(trx, session);
        return {
          view: await this.find(trx, { userId, origin: null }, id),
          removedCover,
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
      session.cancel(reason, new Date());
      await this.sessions.update(trx, session);
      await this.sessions.closeForCancel(trx, session);
      return this.find(trx, { userId, origin: null }, id);
    });
  }

  /** `POST /uploads` with `purpose: session_cover`: the host, on a draft or an editable session. */
  async createCoverUpload(
    userId: string,
    id: string,
    contentType: ImageContentType,
  ): Promise<Upload> {
    await this.db.transaction().execute(async (trx) => {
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

  private async rules(): Promise<SessionRules> {
    return { now: new Date(), categories: await this.categories.list(this.db) };
  }

  private async find(
    db: Executor,
    viewer: Viewer,
    id: string,
  ): Promise<SessionView> {
    const view = await this.query.find(db, id, viewer);
    if (!view) throw new SessionNotFound();
    return view;
  }

  /**
   * Locks the session for a host-only operation. Someone else's draft, or a
   * session across a block, is `404 NOT_FOUND`; any other session of
   * another host is `403 NOT_HOST` (conventions.md § Errors: 403 vs 404).
   */
  private async lockAsHost(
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

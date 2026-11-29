import { INestApplication } from '@nestjs/common';
import { Test } from '@nestjs/testing';
import { StorageClient } from '@supabase/storage-js';
import { Kysely, sql } from 'kysely';
import { randomUUID } from 'node:crypto';
import request from 'supertest';
import { App } from 'supertest/types.js';
import { AppModule } from '../src/app.module.js';
import { setupApp } from '../src/app.setup.js';
import type { Database } from '../src/database/executor.js';
import {
  PlaceNotFound,
  PlacesProvider,
  UpstreamUnavailable,
} from '../src/reference/domain/places-provider.js';
import { SessionJobsService } from '../src/sessions/session-jobs.service.js';

const SUPABASE_URL = process.env.SUPABASE_URL!;
const SECRET_KEY = process.env.SUPABASE_SECRET_KEY!;
const storage = new StorageClient(`${SUPABASE_URL}/storage/v1`, {
  apikey: SECRET_KEY,
});
const HOUR = 60 * 60 * 1000;
// The contract's example pin in Pondok Aren. Pondok Jaya (seed code
// 36.74.03.1004) is the nearest area; Ciater in Serpong (36.74.01.1001) isn't
// among the 6 nearest.
const PIN = { lat: -6.2722, lng: 106.7183 };
// Place Details for a place at PIN whose address names Ciater.
const CIATER_PLACE = {
  location: PIN,
  areas: {
    city: 'Kota Tangerang Selatan',
    district: 'Kecamatan Serpong',
    kelurahan: 'Ciater',
  },
};

interface TestUser {
  id: string;
  token: string;
}

/** Creates a confirmed user through the Auth admin API and signs it in. */
async function signUp(): Promise<TestUser> {
  const email = `e2e-${randomUUID()}@example.com`;
  const password = `pw-${randomUUID()}`;
  const headers = { apikey: SECRET_KEY, 'content-type': 'application/json' };
  const created = await fetch(`${SUPABASE_URL}/auth/v1/admin/users`, {
    method: 'POST',
    headers,
    body: JSON.stringify({ email, password, email_confirm: true }),
  }).then((r) => r.json() as Promise<{ id: string }>);
  const session = await fetch(
    `${SUPABASE_URL}/auth/v1/token?grant_type=password`,
    { method: 'POST', headers, body: JSON.stringify({ email, password }) },
  ).then((r) => r.json() as Promise<{ access_token: string }>);
  return { id: created.id, token: session.access_token };
}

describe('Sessions (e2e)', () => {
  let app: INestApplication<App>;
  let db: Kysely<Database>;
  let jobs: SessionJobsService;
  let nearArea: number;
  let farArea: number;
  const users: TestUser[] = [];
  const places = {
    autocomplete: vi.fn<PlacesProvider['autocomplete']>(),
    details: vi.fn<PlacesProvider['details']>(),
    locate: vi.fn<PlacesProvider['locate']>(),
  };

  function as(caller: TestUser) {
    const agent = request(app.getHttpServer());
    const auth = { Authorization: `Bearer ${caller.token}` };
    return {
      get: (url: string) => agent.get(url).set(auth),
      post: (url: string, body?: object) =>
        agent.post(url).set(auth).send(body),
      patch: (url: string, body: object) =>
        agent.patch(url).set(auth).send(body),
      delete: (url: string) => agent.delete(url).set(auth),
    };
  }

  async function onboarded(): Promise<TestUser> {
    const caller = await signUp();
    users.push(caller);
    await as(caller)
      .post('/v1/me', { username: `s${caller.id.slice(0, 8)}`, name: 'Test' })
      .expect(201);
    return caller;
  }

  /** The contract's example body, starting in 3 days. */
  function body(overrides: object = {}) {
    const start = new Date(Date.now() + 72 * HOUR);
    start.setUTCMinutes(0, 0, 0);
    return {
      status: 'open',
      name: 'Badminton Doubles',
      description: 'Friendly doubles, all levels welcome.',
      category_id: 1,
      custom_category: null,
      start_time: start.toISOString(),
      end_time: new Date(start.getTime() + 2 * HOUR).toISOString(),
      confirmation_deadline: null,
      place_id: 'ChIJexample',
      place_name: 'GOR Bintaro',
      address:
        'Jl. Bintaro Utama 3A, Pondok Karya, Pondok Aren, Tangerang Selatan',
      location: PIN,
      location_note: 'Court 3',
      area_id: nearArea,
      fee_type: 'split_total',
      fee_amount: 500000,
      min_participants: 5,
      max_participants: 10,
      reserved_slots: 0,
      privacy: 'request',
      auto_cancel: false,
      ...overrides,
    };
  }

  async function create(host: TestUser, overrides: object = {}) {
    const { body: session } = await as(host)
      .post('/v1/sessions', body(overrides))
      .expect(201);
    return session as { id: string; [key: string]: unknown };
  }

  async function uploadCover(host: TestUser, sessionId: string) {
    const { body: upload } = await as(host)
      .post('/v1/uploads', {
        purpose: 'session_cover',
        content_type: 'image/png',
        session_id: sessionId,
      })
      .expect(201);
    expect(upload.bucket).toBe('session-covers');
    expect(upload.path).toMatch(
      new RegExp(`^${sessionId}/[0-9a-f-]{36}\\.png$`),
    );
    const { error } = await storage
      .from(upload.bucket)
      .uploadToSignedUrl(
        upload.path,
        upload.token,
        new Blob([new Uint8Array(8)], { type: 'image/png' }),
        { contentType: 'image/png' },
      );
    expect(error).toBeNull();
    return upload.path as string;
  }

  const coverExists = async (path: string) =>
    (await storage.from('session-covers').exists(path)).data;

  async function participate(
    sessionId: string,
    user: TestUser,
    status: 'joined' | 'pending',
  ) {
    await db
      .insertInto('participations')
      .values({
        session_id: sessionId,
        user_id: user.id,
        status,
        joined_at: status === 'joined' ? new Date() : null,
      })
      .execute();
  }

  const speaks = (user: TestUser, language: 'en' | 'id') =>
    db
      .updateTable('profiles')
      .set({ language })
      .where('id', '=', user.id)
      .execute();

  const notificationsOf = (sessionId: string) =>
    db
      .selectFrom('notifications')
      .select(['user_id', 'actor_id', 'type', 'content'])
      .where('session_id', '=', sessionId)
      .orderBy('type')
      .orderBy('user_id')
      .execute();

  const sessionJobs = (sessionId: string) =>
    sql<{ name: string; singleton_key: string; start_after: Date }>`
      select name, singleton_key, start_after from pgboss.job
      where data->>'session_id' = ${sessionId} order by name, singleton_key
    `
      .execute(db)
      .then((result) => result.rows);

  const statusOf = (sessionId: string) =>
    db
      .selectFrom('sessions')
      .select(['status', 'cancel_reason'])
      .where('id', '=', sessionId)
      .executeTakeFirstOrThrow();

  beforeAll(async () => {
    const moduleFixture = await Test.createTestingModule({
      imports: [AppModule],
    })
      .overrideProvider(PlacesProvider)
      .useValue(places)
      .compile();
    app = moduleFixture.createNestApplication();
    setupApp(app);
    await app.init();
    db = app.get(Kysely);
    jobs = app.get(SessionJobsService);
    const area = (code: string) =>
      db
        .selectFrom('areas')
        .select('id')
        .where('code', '=', code)
        .executeTakeFirstOrThrow()
        .then((a) => a.id);
    nearArea = await area('36.74.03.1004');
    farArea = await area('36.74.01.1001');
  });

  beforeEach(() => {
    places.locate.mockReset();
    places.locate.mockRejectedValue(new PlaceNotFound());
  });

  afterAll(async () => {
    const ids = users.map((u) => u.id);
    const sessions = (
      await db
        .selectFrom('sessions')
        .select('id')
        .where('host_id', 'in', ids)
        .execute()
    ).map((s) => s.id);
    await db
      .deleteFrom('notifications')
      .where((eb) =>
        eb.or([
          eb('user_id', 'in', ids),
          ...(sessions.length ? [eb('session_id', 'in', sessions)] : []),
        ]),
      )
      .execute();
    if (sessions.length) {
      await sql`delete from pgboss.job where data->>'session_id' in (${sql.join(sessions)})`.execute(
        db,
      );
      const rooms = db
        .selectFrom('chat_rooms')
        .select('id')
        .where('session_id', 'in', sessions);
      await db
        .deleteFrom('messages')
        .where('chat_room_id', 'in', rooms)
        .execute();
      await db
        .deleteFrom('chat_rooms')
        .where('session_id', 'in', sessions)
        .execute();
      await db
        .deleteFrom('participations')
        .where('session_id', 'in', sessions)
        .execute();
      await db
        .deleteFrom('invitations')
        .where('session_id', 'in', sessions)
        .execute();
      await db.deleteFrom('sessions').where('id', 'in', sessions).execute();
      const covers = (
        await Promise.all(
          sessions.map((id) => storage.from('session-covers').list(id)),
        )
      ).flatMap((l, i) =>
        (l.data ?? []).map((f) => `${sessions[i]}/${f.name}`),
      );
      if (covers.length) await storage.from('session-covers').remove(covers);
    }
    await db.deleteFrom('blocks').where('blocker_id', 'in', ids).execute();
    await db.deleteFrom('participations').where('user_id', 'in', ids).execute();
    await db
      .deleteFrom('notification_settings')
      .where('user_id', 'in', ids)
      .execute();
    for (const id of ids)
      await fetch(`${SUPABASE_URL}/auth/v1/admin/users/${id}`, {
        method: 'DELETE',
        headers: { apikey: SECRET_KEY },
      });
    await app.close();
  });

  describe('POST /sessions', () => {
    it('publishes with the host joined, the session chat and the host as member', async () => {
      const host = await onboarded();
      const input = body();
      const { body: session } = await as(host)
        .post('/v1/sessions', input)
        .expect(201);

      expect(session).toMatchObject({
        status: 'open',
        name: 'Badminton Doubles',
        category: { id: 1, name: 'Sports', slug: 'sports' },
        start_time: input.start_time,
        confirmation_deadline: new Date(
          new Date(input.start_time).getTime() - HOUR,
        ).toISOString(),
        location: PIN,
        area: {
          id: nearArea,
          name: 'Pondok Jaya',
          district: 'Pondok Aren',
          district_code: '36.74.03',
          city: 'Tangerang Selatan',
          city_label: 'South Tangerang',
        },
        cover_photo_path: null,
        cover_photo_url: null,
        cancel_reason: null,
        host: { id: host.id, is_friend: false },
        joined_count: 1,
        available_slots: 9,
        fee_per_person: { min: 50000, max: 100000, current: 100000 },
        is_host: true,
        my_participation_status: 'joined',
        my_invitation: null,
        friends_going: [],
        friends_going_count: 0,
        participants_preview: [expect.objectContaining({ id: host.id })],
        chat_room_id: expect.any(String),
        rescheduled_to: null,
        rescheduled_from: null,
        replacement_changes: null,
      });

      await expect(
        db
          .selectFrom('participations')
          .select(['user_id', 'status', 'joined_at'])
          .where('session_id', '=', session.id)
          .execute(),
      ).resolves.toEqual([
        { user_id: host.id, status: 'joined', joined_at: expect.any(Date) },
      ]);
      await expect(
        db
          .selectFrom('chat_rooms')
          .select(['id', 'type', 'created_by', 'is_archived'])
          .where('session_id', '=', session.id)
          .execute(),
      ).resolves.toEqual([
        {
          id: session.chat_room_id,
          type: 'session',
          created_by: host.id,
          is_archived: false,
        },
      ]);
      await expect(
        db
          .selectFrom('chat_members')
          .select('user_id')
          .where('chat_room_id', '=', session.chat_room_id)
          .execute(),
      ).resolves.toEqual([{ user_id: host.id }]);
    });

    it('answers 400 VALIDATION_FAILED with every failing rule on its path', async () => {
      const host = await onboarded();
      const { body: error } = await as(host)
        .post(
          '/v1/sessions',
          body({
            name: null,
            category_id: 7,
            start_time: new Date(Date.now() + HOUR / 2).toISOString(),
            end_time: new Date(Date.now() + 2 * HOUR).toISOString(),
            fee_type: 'per_person',
            fee_amount: 500,
            min_participants: 8,
            max_participants: 6,
            reserved_slots: 6,
          }),
        )
        .expect(400);
      expect(error.code).toBe('VALIDATION_FAILED');
      expect(error.issues.map((i: { path: string[] }) => i.path[0])).toEqual([
        'name',
        'custom_category',
        'start_time',
        'fee_amount',
        'min_participants',
        'reserved_slots',
      ]);

      await as(host)
        .post('/v1/sessions', body({ max_participant: 3 }))
        .expect(400)
        .expect(({ body }) =>
          expect(body.issues[0].code).toBe('unrecognized_keys'),
        );
    });

    it('answers 400 AREA_NOT_NEAR_PIN for an area outside the 6 nearest, after the other rules', async () => {
      const host = await onboarded();
      await as(host)
        .post('/v1/sessions', body({ area_id: farArea }))
        .expect(400)
        .expect(({ body }) => expect(body.code).toBe('AREA_NOT_NEAR_PIN'));
      // Drafts are checked when both the pin and the area are set.
      await as(host)
        .post('/v1/sessions', {
          status: 'draft',
          location: PIN,
          area_id: farArea,
        })
        .expect(400)
        .expect(({ body }) => expect(body.code).toBe('AREA_NOT_NEAR_PIN'));
      await as(host)
        .post('/v1/sessions', body({ area_id: farArea, name: null }))
        .expect(400)
        .expect(({ body }) => expect(body.code).toBe('VALIDATION_FAILED'));
      // Google knows no place 'ChIJexample' (the default mock).
      expect(places.locate).toHaveBeenCalledWith('ChIJexample');
    });

    it('accepts the area Google matches for the place while the pin is on it', async () => {
      const host = await onboarded();
      // An area among the 6 nearest needs no Google call.
      await create(host);
      expect(places.locate).not.toHaveBeenCalled();

      places.locate.mockResolvedValue(CIATER_PLACE);
      const session = await create(host, { area_id: farArea });
      expect(session.area).toMatchObject({ id: farArea, name: 'Ciater' });
      expect(places.locate).toHaveBeenCalledWith('ChIJexample');

      // A dropped pin, a pin dragged about 22 m off the place, and an area
      // other than the place's.
      const otherFar = await db
        .selectFrom('areas')
        .select('id')
        .where('code', '=', '36.74.01.1002')
        .executeTakeFirstOrThrow();
      for (const overrides of [
        { place_id: null, area_id: farArea },
        { location: { lat: -6.2724, lng: 106.7183 }, area_id: farArea },
        { area_id: otherFar.id },
      ])
        await as(host)
          .post('/v1/sessions', body(overrides))
          .expect(400)
          .expect(({ body }) => expect(body.code).toBe('AREA_NOT_NEAR_PIN'));

      places.locate.mockRejectedValue(new UpstreamUnavailable());
      await as(host)
        .post('/v1/sessions', body({ area_id: farArea }))
        .expect(502)
        .expect(({ body }) => expect(body.code).toBe('UPSTREAM_UNAVAILABLE'));
    });

    it('checks a draft’s place area when an edit moves the pin, the area or the place', async () => {
      const host = await onboarded();
      const draft = await create(host, { status: 'draft' });

      places.locate.mockResolvedValue(CIATER_PLACE);
      await as(host)
        .patch(`/v1/sessions/${draft.id}`, { area_id: farArea })
        .expect(200);
      expect(places.locate).toHaveBeenCalledTimes(1);

      // Other edits and publishing keep the checked pair without asking again.
      places.locate.mockClear();
      await as(host)
        .patch(`/v1/sessions/${draft.id}`, { name: 'Renamed', status: 'open' })
        .expect(200)
        .expect(({ body }) => expect(body.area.id).toBe(farArea));
      expect(places.locate).not.toHaveBeenCalled();

      const other = await create(host, { status: 'draft' });
      await as(host)
        .patch(`/v1/sessions/${other.id}`, { place_id: null, area_id: farArea })
        .expect(400)
        .expect(({ body }) => expect(body.code).toBe('AREA_NOT_NEAR_PIN'));
      expect(places.locate).not.toHaveBeenCalled();
    });

    it('saves a draft without chat or participation, hidden from others', async () => {
      const host = await onboarded();
      const other = await onboarded();
      const { body: draft } = await as(host)
        .post('/v1/sessions', { status: 'draft', name: 'Someday' })
        .expect(201);
      expect(draft).toMatchObject({
        status: 'draft',
        name: 'Someday',
        category: null,
        area: null,
        location: null,
        joined_count: 0,
        available_slots: null,
        fee_per_person: null,
        my_participation_status: null,
        chat_room_id: null,
      });
      await expect(
        db
          .selectFrom('chat_rooms')
          .select('id')
          .where('session_id', '=', draft.id)
          .execute(),
      ).resolves.toEqual([]);

      for (const call of [
        as(other).get(`/v1/sessions/${draft.id}`),
        as(other).patch(`/v1/sessions/${draft.id}`, { name: 'Mine' }),
        as(other).delete(`/v1/sessions/${draft.id}`),
        as(other).post('/v1/uploads', {
          purpose: 'session_cover',
          content_type: 'image/png',
          session_id: draft.id,
        }),
      ])
        await call
          .expect(404)
          .expect(({ body }) => expect(body.code).toBe('NOT_FOUND'));
    });
  });

  describe('GET /sessions/{id}', () => {
    it('answers 404 across a block in either direction and for unknown ids', async () => {
      const host = await onboarded();
      const blocked = await onboarded();
      const blocker = await onboarded();
      const session = await create(host);
      await db
        .insertInto('blocks')
        .values([
          { blocker_id: host.id, blocked_id: blocked.id },
          { blocker_id: blocker.id, blocked_id: host.id },
        ])
        .execute();

      await as(blocked).get(`/v1/sessions/${session.id}`).expect(404);
      await as(blocker).get(`/v1/sessions/${session.id}`).expect(404);
      await as(blocked)
        .patch(`/v1/sessions/${session.id}`, { name: 'X' })
        .expect(404);
      await as(host).get(`/v1/sessions/${randomUUID()}`).expect(404);
      await as(host)
        .get('/v1/sessions/not-a-uuid')
        .expect(400)
        .expect(({ body }) => expect(body.code).toBe('VALIDATION_FAILED'));
    });

    it('measures distance_km from lat/lng', async () => {
      const host = await onboarded();
      const viewer = await onboarded();
      const session = await create(host);
      const { body: seen } = await as(viewer)
        .get(`/v1/sessions/${session.id}?lat=-6.2722&lng=106.7273`)
        .expect(200);
      expect(seen).toMatchObject({
        distance_km: 1,
        is_host: false,
        my_participation_status: null,
        chat_room_id: null,
      });
      await as(viewer).get(`/v1/sessions/${session.id}?lat=-6.27`).expect(400);
    });
  });

  describe('PATCH /sessions/{id}', () => {
    it('publishes a draft on its merged state, with the effects of POST', async () => {
      const host = await onboarded();
      const { name: _name, status: _status, ...rest } = body();
      const { body: draft } = await as(host)
        .post('/v1/sessions', { status: 'draft', ...rest })
        .expect(201);

      await as(host)
        .patch(`/v1/sessions/${draft.id}`, { status: 'open' })
        .expect(400)
        .expect(({ body }) =>
          expect(body.issues).toEqual([
            expect.objectContaining({ path: ['name'], code: 'custom' }),
          ]),
        );
      await as(host)
        .get(`/v1/sessions/${draft.id}`)
        .expect(200)
        .expect(({ body }) => expect(body.status).toBe('draft'));

      const { body: published } = await as(host)
        .patch(`/v1/sessions/${draft.id}`, {
          name: 'Badminton Doubles',
          status: 'open',
        })
        .expect(200);
      expect(published).toMatchObject({
        id: draft.id,
        status: 'open',
        joined_count: 1,
        chat_room_id: expect.any(String),
      });
    });

    it('answers 409 IMPORTANT_CHANGE with the fields and saves nothing', async () => {
      const host = await onboarded();
      const session = await create(host);
      const { body: error } = await as(host)
        .patch(`/v1/sessions/${session.id}`, {
          name: 'Renamed',
          place_name: 'GOR Cilandak',
          address: 'Jl. Cilandak',
          location: { lat: -6.29, lng: 106.8 },
          max_participants: 8,
        })
        .expect(409);
      expect(error).toEqual({
        statusCode: 409,
        error: 'Conflict',
        code: 'IMPORTANT_CHANGE',
        message: 'These changes create a new session.',
        important_fields: [
          'place_name',
          'address',
          'location',
          'max_participants',
        ],
      });
      await as(host)
        .get(`/v1/sessions/${session.id}`)
        .expect(200)
        .expect(({ body }) =>
          expect(body).toMatchObject({
            name: 'Badminton Doubles',
            updated_at: session.updated_at,
          }),
        );
    });

    it('saves regular edits and treats current values as unchanged', async () => {
      const host = await onboarded();
      const session = await create(host);
      const { body: edited } = await as(host)
        .patch(`/v1/sessions/${session.id}`, {
          name: 'Doubles Night',
          location_note: 'Court 4',
          max_participants: 12,
          fee_amount: 400000,
          reserved_slots: 2,
          place_name: 'GOR Bintaro',
          location: PIN,
        })
        .expect(200);
      expect(edited).toMatchObject({
        name: 'Doubles Night',
        location_note: 'Court 4',
        max_participants: 12,
        fee_amount: 400000,
        reserved_slots: 2,
        available_slots: 9,
      });
      expect(new Date(edited.updated_at).getTime()).toBeGreaterThan(
        new Date(session.updated_at as string).getTime(),
      );
    });

    it('answers 409 DEADLINE_PASSED for a deadline edit after the deadline, and confirms on reaching the minimum', async () => {
      const host = await onboarded();
      const session = await create(host, {
        min_participants: 3,
        confirmation_deadline: new Date(Date.now() + 24 * HOUR).toISOString(),
      });
      await db
        .updateTable('sessions')
        .set({ confirmation_deadline: new Date(Date.now() - HOUR) })
        .where('id', '=', session.id)
        .execute();

      await as(host)
        .patch(`/v1/sessions/${session.id}`, {
          confirmation_deadline: new Date(Date.now() + 2 * HOUR).toISOString(),
        })
        .expect(409)
        .expect(({ body }) => expect(body.code).toBe('DEADLINE_PASSED'));
      await as(host)
        .patch(`/v1/sessions/${session.id}`, { reserved_slots: 2 })
        .expect(200)
        .expect(({ body }) => expect(body.status).toBe('confirmed'));
    });

    it('answers 403 NOT_HOST for another host’s session and 409 SESSION_NOT_EDITABLE once cancelled', async () => {
      const host = await onboarded();
      const other = await onboarded();
      const session = await create(host);
      for (const call of [
        as(other).patch(`/v1/sessions/${session.id}`, { name: 'Mine' }),
        as(other).post(`/v1/sessions/${session.id}/cancel`, { reason: 'No' }),
        as(other).delete(`/v1/sessions/${session.id}`),
        as(other).post('/v1/uploads', {
          purpose: 'session_cover',
          content_type: 'image/png',
          session_id: session.id,
        }),
      ])
        await call
          .expect(403)
          .expect(({ body }) => expect(body.code).toBe('NOT_HOST'));

      await as(host)
        .post(`/v1/sessions/${session.id}/cancel`, { reason: 'Rain' })
        .expect(200);
      await as(host)
        .patch(`/v1/sessions/${session.id}`, { name: 'Late' })
        .expect(409)
        .expect(({ body }) => expect(body.code).toBe('SESSION_NOT_EDITABLE'));
      await as(host)
        .post('/v1/uploads', {
          purpose: 'session_cover',
          content_type: 'image/png',
          session_id: session.id,
        })
        .expect(409)
        .expect(({ body }) => expect(body.code).toBe('SESSION_NOT_EDITABLE'));
    });
  });

  describe('POST /sessions/{id}/cancel', () => {
    it('cancels, archives the chat with a system message and expires pending requests and invitations', async () => {
      const host = await onboarded();
      const requester = await onboarded();
      const joined = await onboarded();
      const session = await create(host);
      await db
        .insertInto('participations')
        .values([
          { session_id: session.id, user_id: requester.id, status: 'pending' },
          {
            session_id: session.id,
            user_id: joined.id,
            status: 'joined',
            joined_at: new Date(),
          },
        ])
        .execute();
      await db
        .insertInto('invitations')
        .values({
          session_id: session.id,
          user_id: requester.id,
          source: 'friend',
          status: 'pending',
        })
        .execute();

      await as(host)
        .post(`/v1/sessions/${session.id}/cancel`, { reason: '' })
        .expect(400);
      const { body: cancelled } = await as(host)
        .post(`/v1/sessions/${session.id}/cancel`, {
          reason: 'Court flooded after the rain.',
        })
        .expect(200);
      expect(cancelled).toMatchObject({
        status: 'cancelled',
        cancel_reason: 'Court flooded after the rain.',
        distance_km: null,
        joined_count: 2,
      });

      await expect(
        db
          .selectFrom('participations')
          .select(['user_id', 'status'])
          .where('session_id', '=', session.id)
          .orderBy('status')
          .execute(),
      ).resolves.toEqual(
        expect.arrayContaining([
          { user_id: requester.id, status: 'expired' },
          { user_id: joined.id, status: 'joined' },
        ]),
      );
      await expect(
        db
          .selectFrom('invitations')
          .select('status')
          .where('session_id', '=', session.id)
          .execute(),
      ).resolves.toEqual([{ status: 'expired' }]);
      await expect(
        db
          .selectFrom('chat_rooms')
          .select('is_archived')
          .where('id', '=', session.chat_room_id as string)
          .executeTakeFirstOrThrow(),
      ).resolves.toEqual({ is_archived: true });
      await expect(
        db
          .selectFrom('messages')
          .select(['sender_id', 'kind', 'event', 'content'])
          .where('chat_room_id', '=', session.chat_room_id as string)
          .execute(),
      ).resolves.toEqual([
        {
          sender_id: host.id,
          kind: 'system',
          event: 'cancelled',
          content: null,
        },
      ]);

      // Joined participants and the former requester; not the host, who acted.
      await expect(notificationsOf(session.id)).resolves.toEqual(
        [requester, joined]
          .map((u) => ({
            user_id: u.id,
            actor_id: host.id,
            type: 'session_cancelled',
            content: 'The host cancelled Badminton Doubles.',
          }))
          .sort((a, b) => a.user_id.localeCompare(b.user_id)),
      );

      await as(host)
        .post(`/v1/sessions/${session.id}/cancel`, { reason: 'Again' })
        .expect(409)
        .expect(({ body }) =>
          expect(body.code).toBe('SESSION_NOT_CANCELLABLE'),
        );
    });
  });

  describe('jobs and notifications', () => {
    const byUser = <T extends { user_id: string }>(rows: T[]) =>
      [...rows].sort((a, b) => a.user_id.localeCompare(b.user_id));

    it('schedules the deadline, start and end jobs and the reminders still ahead when publishing', async () => {
      const host = await onboarded();
      const input = body();
      const start = new Date(input.start_time).getTime();
      const { body: draft } = await as(host)
        .post('/v1/sessions', { ...input, status: 'draft' })
        .expect(201);
      await expect(sessionJobs(draft.id)).resolves.toEqual([]);

      await as(host)
        .patch(`/v1/sessions/${draft.id}`, { status: 'open' })
        .expect(200);
      const at = (ms: number) => new Date(start + ms);
      await expect(sessionJobs(draft.id)).resolves.toEqual([
        {
          name: 'session-confirmation-deadline',
          singleton_key: draft.id,
          start_after: at(-HOUR),
        },
        {
          name: 'session-end',
          singleton_key: draft.id,
          start_after: at(2 * HOUR),
        },
        {
          name: 'session-reminder',
          singleton_key: `${draft.id}:deadline_3h`,
          start_after: at(-4 * HOUR),
        },
        {
          name: 'session-reminder',
          singleton_key: `${draft.id}:start_1h`,
          start_after: at(-HOUR),
        },
        {
          name: 'session-reminder',
          singleton_key: `${draft.id}:start_24h`,
          start_after: at(-24 * HOUR),
        },
        { name: 'session-start', singleton_key: draft.id, start_after: at(0) },
      ]);

      // Starting in 2 hours: the deadline is in 1 hour, so only start_1h is ahead.
      const soon = new Date(Date.now() + 2 * HOUR);
      const close = await create(host, {
        start_time: soon.toISOString(),
        end_time: new Date(soon.getTime() + HOUR).toISOString(),
      });
      const reminders = (await sessionJobs(close.id)).filter(
        (j) => j.name === 'session-reminder',
      );
      expect(reminders.map((j) => j.singleton_key)).toEqual([
        `${close.id}:start_1h`,
      ]);
    });

    it('moves the deadline job and its reminder when the deadline is edited', async () => {
      const host = await onboarded();
      const session = await create(host);
      const deadline = new Date(
        new Date(session.start_time as string).getTime() - 10 * HOUR,
      );
      await as(host)
        .patch(`/v1/sessions/${session.id}`, {
          confirmation_deadline: deadline.toISOString(),
        })
        .expect(200);

      const queued = await sessionJobs(session.id);
      expect(queued).toHaveLength(6);
      expect(queued).toEqual(
        expect.arrayContaining([
          {
            name: 'session-confirmation-deadline',
            singleton_key: session.id,
            start_after: deadline,
          },
          {
            name: 'session-reminder',
            singleton_key: `${session.id}:deadline_3h`,
            start_after: new Date(deadline.getTime() - 3 * HOUR),
          },
        ]),
      );
    });

    it('notifies joined participants and pending requesters of an edit in their language, not the host, and not for an edit that changes nothing', async () => {
      const host = await onboarded();
      const joined = await onboarded();
      const requester = await onboarded();
      await speaks(joined, 'id');
      const session = await create(host);
      await participate(session.id, joined, 'joined');
      await participate(session.id, requester, 'pending');

      await as(host)
        .patch(`/v1/sessions/${session.id}`, { name: 'Doubles Night' })
        .expect(200);
      const expected = byUser([
        {
          user_id: joined.id,
          actor_id: host.id,
          type: 'session_updated',
          content: 'Host memperbarui Doubles Night.',
        },
        {
          user_id: requester.id,
          actor_id: host.id,
          type: 'session_updated',
          content: 'The host updated Doubles Night.',
        },
      ]);
      await expect(notificationsOf(session.id)).resolves.toEqual(expected);

      await as(host)
        .patch(`/v1/sessions/${session.id}`, {
          name: 'Doubles Night',
          location: PIN,
        })
        .expect(200);
      await expect(notificationsOf(session.id)).resolves.toEqual(expected);
    });

    /** A published session with a joined participant and a requester, its deadline 1 minute ago. */
    async function pastDeadline(overrides: object = {}) {
      const host = await onboarded();
      const joined = await onboarded();
      const requester = await onboarded();
      const session = await create(host, overrides);
      await participate(session.id, joined, 'joined');
      await participate(session.id, requester, 'pending');
      const deadline = new Date(Date.now() - 60_000);
      await db
        .updateTable('sessions')
        .set({ confirmation_deadline: deadline })
        .where('id', '=', session.id)
        .execute();
      const data = {
        session_id: session.id,
        expected_at: deadline.toISOString(),
      };
      return { host, joined, requester, session, data };
    }

    it('confirms at the deadline, expires requests and notifies everyone joined, once', async () => {
      const { host, joined, requester, session, data } = await pastDeadline({
        min_participants: 2,
      });
      await speaks(requester, 'id');
      await jobs.confirmationDeadline(data);

      await expect(statusOf(session.id)).resolves.toEqual({
        status: 'confirmed',
        cancel_reason: null,
      });
      await expect(
        db
          .selectFrom('participations')
          .select('status')
          .where('user_id', '=', requester.id)
          .executeTakeFirstOrThrow(),
      ).resolves.toEqual({ status: 'expired' });
      const rows = await notificationsOf(session.id);
      expect(rows).toEqual([
        {
          user_id: requester.id,
          actor_id: null,
          type: 'request_expired',
          content:
            'Permintaanmu untuk bergabung ke Badminton Doubles kedaluwarsa.',
        },
        ...byUser(
          [host, joined].map((u) => ({
            user_id: u.id,
            actor_id: null,
            type: 'session_updated',
            content: expect.stringMatching(
              /^Badminton Doubles is confirmed for \w{3} \d{1,2} \w{3} at \d{2}:00\.$/,
            ),
          })),
        ),
      ]);

      await jobs.confirmationDeadline(data);
      await expect(notificationsOf(session.id)).resolves.toEqual(rows);
    });

    it('only expires requests when an edit confirmed the session before the deadline job ran', async () => {
      const { requester, session, data } = await pastDeadline({
        min_participants: 2,
      });
      await db
        .updateTable('sessions')
        .set({ status: 'confirmed' })
        .where('id', '=', session.id)
        .execute();
      await jobs.confirmationDeadline(data);

      await expect(
        db
          .selectFrom('participations')
          .select('status')
          .where('user_id', '=', requester.id)
          .executeTakeFirstOrThrow(),
      ).resolves.toEqual({ status: 'expired' });
      await expect(notificationsOf(session.id)).resolves.toEqual([
        expect.objectContaining({
          user_id: requester.id,
          type: 'request_expired',
        }),
      ]);
    });

    it('ignores a deadline job whose expected_at is stale', async () => {
      const { session, data } = await pastDeadline({ min_participants: 2 });
      await jobs.confirmationDeadline({
        ...data,
        expected_at: new Date(Date.now() - HOUR).toISOString(),
      });
      await expect(statusOf(session.id)).resolves.toMatchObject({
        status: 'open',
      });
      await expect(notificationsOf(session.id)).resolves.toEqual([]);
    });

    it('cancels below the minimum with auto_cancel, archiving the chat without a system message', async () => {
      const { host, joined, session, data } = await pastDeadline({
        auto_cancel: true,
      });
      await jobs.confirmationDeadline(data);

      await expect(statusOf(session.id)).resolves.toEqual({
        status: 'cancelled',
        cancel_reason: 'under_minimum',
      });
      await expect(
        db
          .selectFrom('chat_rooms')
          .select('is_archived')
          .where('id', '=', session.chat_room_id as string)
          .executeTakeFirstOrThrow(),
      ).resolves.toEqual({ is_archived: true });
      await expect(
        db
          .selectFrom('messages')
          .select('id')
          .where('chat_room_id', '=', session.chat_room_id as string)
          .execute(),
      ).resolves.toEqual([]);
      const cancelled = (await notificationsOf(session.id)).filter(
        (n) => n.type === 'session_cancelled',
      );
      expect(cancelled).toEqual(
        byUser(
          [host, joined].map((u) => ({
            user_id: u.id,
            actor_id: null,
            type: 'session_cancelled',
            content:
              "Badminton Doubles was cancelled because it didn't reach 5 participants.",
          })),
        ),
      );
    });

    it('keeps the session open below the minimum without auto_cancel and alerts the host', async () => {
      const { host, session, data } = await pastDeadline();
      await jobs.confirmationDeadline(data);

      await expect(statusOf(session.id)).resolves.toMatchObject({
        status: 'open',
      });
      const alerts = (await notificationsOf(session.id)).filter(
        (n) => n.type === 'under_minimum',
      );
      expect(alerts).toEqual([
        {
          user_id: host.id,
          actor_id: null,
          type: 'under_minimum',
          content:
            'Badminton Doubles has 2 of 5 minimum participants. Reschedule or cancel it.',
        },
      ]);
    });

    it('cancels a session still open at its start without a system message, and leaves a cancelled one', async () => {
      const host = await onboarded();
      const joined = await onboarded();
      const session = await create(host);
      await participate(session.id, joined, 'joined');
      const data = {
        session_id: session.id,
        expected_at: session.start_time as string,
      };
      await jobs.start(data);
      await jobs.start(data);

      await expect(statusOf(session.id)).resolves.toEqual({
        status: 'cancelled',
        cancel_reason: 'under_minimum',
      });
      await expect(
        db
          .selectFrom('messages')
          .select('id')
          .where('chat_room_id', '=', session.chat_room_id as string)
          .execute(),
      ).resolves.toEqual([]);
      await expect(notificationsOf(session.id)).resolves.toEqual(
        byUser(
          [host, joined].map((u) => ({
            user_id: u.id,
            actor_id: null,
            type: 'session_cancelled',
            content:
              "Badminton Doubles was cancelled because it didn't reach 5 participants.",
          })),
        ),
      );

      const byHost = await create(host);
      await as(host)
        .post(`/v1/sessions/${byHost.id}/cancel`, { reason: 'Rain' })
        .expect(200);
      await jobs.start({
        session_id: byHost.id,
        expected_at: byHost.start_time as string,
      });
      await expect(statusOf(byHost.id)).resolves.toEqual({
        status: 'cancelled',
        cancel_reason: 'Rain',
      });
    });

    it('finishes a confirmed session at its end', async () => {
      const host = await onboarded();
      const session = await create(host);
      const data = {
        session_id: session.id,
        expected_at: session.end_time as string,
      };
      await jobs.end(data);
      await expect(statusOf(session.id)).resolves.toMatchObject({
        status: 'open',
      });
      await db
        .updateTable('sessions')
        .set({ status: 'confirmed' })
        .where('id', '=', session.id)
        .execute();
      await jobs.end(data);
      await expect(statusOf(session.id)).resolves.toMatchObject({
        status: 'finished',
      });
    });

    it('reminds the host and joined participants once, and drops a reminder more than 15 minutes late', async () => {
      const host = await onboarded();
      const joined = await onboarded();
      await speaks(joined, 'id');
      const session = await create(host);
      await participate(session.id, joined, 'joined');
      // start_24h became due a minute ago.
      const start = new Date(Date.now() + 24 * HOUR - 60_000);
      await db
        .updateTable('sessions')
        .set({
          start_time: start,
          end_time: new Date(start.getTime() + 2 * HOUR),
          confirmation_deadline: new Date(start.getTime() - HOUR),
        })
        .where('id', '=', session.id)
        .execute();
      const data = {
        session_id: session.id,
        expected_at: new Date(start.getTime() - 24 * HOUR).toISOString(),
        kind: 'start_24h' as const,
      };

      await jobs.reminder(data, new Date(Date.now() + 16 * 60_000));
      await expect(notificationsOf(session.id)).resolves.toEqual([]);

      await jobs.reminder(data, new Date());
      await jobs.reminder(data, new Date());
      const rows = await notificationsOf(session.id);
      expect(rows).toEqual(
        byUser([
          {
            user_id: host.id,
            actor_id: null,
            type: 'session_reminder',
            content: expect.stringMatching(
              /^Badminton Doubles starts \w{3} \d{1,2} \w{3} at \d{2}:\d{2}\.$/,
            ),
          },
          {
            user_id: joined.id,
            actor_id: null,
            type: 'session_reminder',
            content: expect.stringMatching(
              /^Badminton Doubles dimulai \w{3}, \d{1,2} \w{3} pukul \d{2}\.\d{2}\.$/,
            ),
          },
        ]),
      );
    });
  });

  describe('DELETE /sessions/{id}', () => {
    it('answers 409 NOT_A_DRAFT for a published session and deletes a draft', async () => {
      const host = await onboarded();
      const session = await create(host);
      await as(host)
        .delete(`/v1/sessions/${session.id}`)
        .expect(409)
        .expect(({ body }) => expect(body.code).toBe('NOT_A_DRAFT'));

      const { body: draft } = await as(host)
        .post('/v1/sessions', { status: 'draft' })
        .expect(201);
      await as(host).delete(`/v1/sessions/${draft.id}`).expect(204);
      await as(host).get(`/v1/sessions/${draft.id}`).expect(404);
    });
  });

  describe('cover photos', () => {
    it('uploads a cover, sets it, deletes the replaced one and the draft’s cover on delete', async () => {
      const host = await onboarded();
      const other = await onboarded();
      const { body: draft } = await as(host)
        .post('/v1/sessions', { status: 'draft' })
        .expect(201);
      const first = await uploadCover(host, draft.id);

      const { body: withCover } = await as(host)
        .patch(`/v1/sessions/${draft.id}`, { cover_photo_path: first })
        .expect(200);
      expect(withCover).toMatchObject({
        cover_photo_path: first,
        cover_photo_url: `${SUPABASE_URL}/storage/v1/object/public/session-covers/${first}`,
      });
      expect((await fetch(withCover.cover_photo_url)).status).toBe(200);

      const second = await uploadCover(host, draft.id);
      await as(host)
        .patch(`/v1/sessions/${draft.id}`, { cover_photo_path: second })
        .expect(200);
      await expect(coverExists(first)).resolves.toBe(false);

      await as(host).delete(`/v1/sessions/${draft.id}`).expect(204);
      await expect(coverExists(second)).resolves.toBe(false);

      // Another session's folder, a missing object, a path outside the folder.
      const { body: otherDraft } = await as(other)
        .post('/v1/sessions', { status: 'draft' })
        .expect(201);
      const foreign = await uploadCover(other, otherDraft.id);
      const session = await create(host);
      for (const cover_photo_path of [
        foreign,
        `${session.id}/${randomUUID()}.png`,
        `${session.id}/../${foreign}`,
      ])
        await as(host)
          .patch(`/v1/sessions/${session.id}`, { cover_photo_path })
          .expect(400)
          .expect(({ body }) => expect(body.code).toBe('INVALID_FILE_PATH'));
    });
  });

  describe('GET /me/sessions', () => {
    it('lists upcoming, past and draft sessions with cursor pages', async () => {
      const host = await onboarded();
      const first = await create(host);
      const second = await create(host);
      const { body: draft } = await as(host)
        .post('/v1/sessions', { status: 'draft', name: 'Later' })
        .expect(201);

      const { body: page } = await as(host)
        .get('/v1/me/sessions?limit=1')
        .expect(200);
      expect(page.items).toHaveLength(1);
      expect(page.next_cursor).toEqual(expect.any(String));
      const { body: rest } = await as(host)
        .get(`/v1/me/sessions?limit=1&cursor=${page.next_cursor}`)
        .expect(200);
      expect(rest.next_cursor).toBeNull();
      expect(new Set([page.items[0].id, rest.items[0].id])).toEqual(
        new Set([first.id, second.id]),
      );

      await as(host)
        .get('/v1/me/sessions?scope=past')
        .expect(200, { items: [], next_cursor: null });
      await as(host)
        .get('/v1/me/sessions?scope=drafts')
        .expect(200)
        .expect(({ body }) =>
          expect(body.items.map((s: { id: string }) => s.id)).toEqual([
            draft.id,
          ]),
        );

      for (const query of ['cursor=garbage', 'limit=51', 'scope=all'])
        await as(host)
          .get(`/v1/me/sessions?${query}`)
          .expect(400)
          .expect(({ body }) => expect(body.code).toBe('VALIDATION_FAILED'));
    });
  });
});

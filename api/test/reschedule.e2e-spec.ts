import { INestApplication } from '@nestjs/common';
import { Test } from '@nestjs/testing';
import { StorageClient } from '@supabase/storage-js';
import { Kysely, sql } from 'kysely';
import { randomUUID } from 'node:crypto';
import request from 'supertest';
import { App } from 'supertest/types.js';
import { AppModule } from '../src/app.module.js';
import { setupApp } from '../src/app.setup.js';
import { ResponseSchemaInterceptor } from './response-schema.interceptor.js';
import type { Database } from '../src/database/executor.js';
import {
  PlaceNotFound,
  PlacesProvider,
} from '../src/reference/domain/places-provider.js';
import { SessionJobsService } from '../src/sessions/session-jobs.service.js';

const SUPABASE_URL = process.env.SUPABASE_URL!;
const SECRET_KEY = process.env.SUPABASE_SECRET_KEY!;
const storage = new StorageClient(`${SUPABASE_URL}/storage/v1`, {
  apikey: SECRET_KEY,
});
const HOUR = 60 * 60 * 1000;
// The contract's example pin in Pondok Aren. Pondok Jaya (36.74.03.1004) is
// the nearest area; Ciater in Serpong (36.74.01.1001) isn't among the 6
// nearest.
const PIN = { lat: -6.2722, lng: 106.7183 };
/** About 120 m from `PIN`, with the same nearest areas. */
const NEAR_PIN = { lat: -6.2731, lng: 106.719 };

interface TestUser {
  id: string;
  token: string;
}

interface SessionBody {
  id: string;
  [field: string]: unknown;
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

const formatOf = (locale: string) => ({
  date: new Intl.DateTimeFormat(locale, {
    timeZone: 'Asia/Jakarta',
    weekday: 'short',
    day: 'numeric',
    month: 'short',
  }),
  time: new Intl.DateTimeFormat(locale, {
    timeZone: 'Asia/Jakarta',
    hour: '2-digit',
    minute: '2-digit',
    hourCycle: 'h23',
  }),
});
const EN = formatOf('en-GB');
/** `{when}` of the notification templates: "Sun 15 Nov at 19:00". */
const when = (iso: string) => {
  const instant = new Date(iso);
  return `${EN.date.format(instant)} at ${EN.time.format(instant)}`;
};

describe('Reschedule (e2e)', () => {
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
      get: (url: string, query: object = {}) =>
        agent.get(url).query(query).set(auth),
      post: (url: string, body?: object) =>
        agent.post(url).set(auth).send(body),
      patch: (url: string, body: object) =>
        agent.patch(url).set(auth).send(body),
    };
  }

  async function onboarded(name = 'Test'): Promise<TestUser> {
    const caller = await signUp();
    users.push(caller);
    await as(caller)
      .post('/v1/me', { username: `r${caller.id.slice(0, 8)}`, name })
      .expect(201);
    return caller;
  }

  /** The contract's example body, starting in 3 days on the hour. */
  async function create(
    host: TestUser,
    overrides: object = {},
  ): Promise<SessionBody> {
    const start = new Date(Date.now() + 72 * HOUR);
    start.setUTCMinutes(0, 0, 0);
    const { body } = await as(host)
      .post('/v1/sessions', {
        status: 'open',
        name: 'Badminton Doubles',
        description: 'Friendly doubles, all levels welcome.',
        category_id: 1,
        start_time: start.toISOString(),
        end_time: new Date(start.getTime() + 2 * HOUR).toISOString(),
        place_id: null,
        place_name: 'GOR Bintaro',
        address: 'Jl. Bintaro Utama 3A, Pondok Karya, Pondok Aren',
        location: PIN,
        location_note: 'Court 3',
        area_id: nearArea,
        fee_type: 'split_total',
        fee_amount: 500000,
        min_participants: 5,
        max_participants: 10,
        reserved_slots: 1,
        privacy: 'request',
        auto_cancel: false,
        ...overrides,
      })
      .expect(201);
    return body as SessionBody;
  }

  const reschedule = (host: TestUser, id: string, body: object) =>
    as(host).post(`/v1/sessions/${id}/reschedule`, body);

  /** New times `days` days from now, on the hour, 3 hours long. */
  function times(days: number) {
    const start = new Date(Date.now() + days * 24 * HOUR);
    start.setUTCMinutes(0, 0, 0);
    return {
      start_time: start.toISOString(),
      end_time: new Date(start.getTime() + 3 * HOUR).toISOString(),
    };
  }

  const participate = (
    sessionId: string,
    user: TestUser,
    status: 'joined' | 'pending' | 'left',
  ) =>
    db
      .insertInto('participations')
      .values({
        session_id: sessionId,
        user_id: user.id,
        status,
        joined_at: status === 'pending' ? null : new Date(),
        requested_at: status === 'pending' ? new Date() : null,
      })
      .execute();

  const block = (blocker: TestUser, blocked: TestUser) =>
    db
      .insertInto('blocks')
      .values({ blocker_id: blocker.id, blocked_id: blocked.id })
      .execute();

  // session_recommended is left out: publishing sends it to whoever lives
  // near PIN with the interest, including other files' users
  // (notifications.e2e-spec.ts tests it on its own).
  const notificationsOf = (sessionId: string) =>
    db
      .selectFrom('notifications')
      .select(['user_id', 'actor_id', 'type', 'content'])
      .where('session_id', '=', sessionId)
      .where('type', '<>', 'session_recommended')
      .orderBy('type')
      .orderBy('user_id')
      .execute();

  const invitationsOf = (sessionId: string) =>
    db
      .selectFrom('invitations')
      .select(['user_id', 'source', 'status'])
      .where('session_id', '=', sessionId)
      .orderBy('user_id')
      .execute();

  const participationsOf = (sessionId: string) =>
    db
      .selectFrom('participations')
      .select(['user_id', 'status'])
      .where('session_id', '=', sessionId)
      .orderBy('user_id')
      .execute();

  const messagesOf = (roomId: string) =>
    db
      .selectFrom('messages')
      .select(['sender_id', 'kind', 'event', 'subject_id', 'content'])
      .where('chat_room_id', '=', roomId)
      .execute();

  const roomOf = (sessionId: string) =>
    db
      .selectFrom('chat_rooms')
      .select(['id', 'is_archived'])
      .where('session_id', '=', sessionId)
      .executeTakeFirstOrThrow();

  const membersOf = (roomId: string) =>
    db
      .selectFrom('chat_members')
      .select('user_id')
      .where('chat_room_id', '=', roomId)
      .orderBy('user_id')
      .execute()
      .then((rows) => rows.map((r) => r.user_id));

  const sessionJobs = (sessionId: string) =>
    sql<{ name: string; singleton_key: string }>`
      select name, singleton_key from pgboss.job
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

  const replacementsOf = (sessionId: string) =>
    db
      .selectFrom('sessions')
      .select('id')
      .where('rescheduled_from_id', '=', sessionId)
      .execute();

  const byId = (list: TestUser[]) =>
    [...list].map((u) => u.id).sort((a, b) => a.localeCompare(b));

  async function uploadCover(host: TestUser, sessionId: string) {
    const { body: upload } = await as(host)
      .post('/v1/uploads', {
        purpose: 'session_cover',
        content_type: 'image/png',
        session_id: sessionId,
      })
      .expect(201);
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

  beforeAll(async () => {
    const moduleFixture = await Test.createTestingModule({
      imports: [AppModule],
    })
      .overrideProvider(PlacesProvider)
      .useValue(places)
      .compile();
    app = moduleFixture.createNestApplication();
    setupApp(app);
    app.useGlobalInterceptors(new ResponseSchemaInterceptor());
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
      // Replacements reference the sessions they replaced.
      await db
        .updateTable('sessions')
        .set({ rescheduled_from_id: null })
        .where('id', 'in', sessions)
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
    await db
      .deleteFrom('blocks')
      .where((eb) =>
        eb.or([eb('blocker_id', 'in', ids), eb('blocked_id', 'in', ids)]),
      )
      .execute();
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

  it('reschedules under the minimum with new times, closing the old session and inviting its participants', async () => {
    const host = await onboarded('Lina');
    const joined = await onboarded();
    const alsoJoined = await onboarded();
    const left = await onboarded();
    const blockedByHost = await onboarded();
    const blocker = await onboarded();
    const old = await create(host, { min_participants: 8 });
    for (const user of [joined, alsoJoined, blockedByHost, blocker])
      await participate(old.id, user, 'joined');
    await participate(old.id, left, 'left');
    await block(host, blockedByHost);
    await block(blocker, host);

    // The deadline passes below the minimum and the host is asked to act.
    const deadline = new Date(Date.now() - 60_000);
    await db
      .updateTable('sessions')
      .set({ confirmation_deadline: deadline })
      .where('id', '=', old.id)
      .execute();
    await jobs.confirmationDeadline({
      session_id: old.id,
      expected_at: deadline.toISOString(),
    });
    const underMinimum = async () => {
      const { body } = await as(host)
        .get('/v1/notifications', { tab: 'sessions' })
        .expect(200);
      return (
        body.items as {
          type: string;
          needs_action: boolean;
          session: { id: string };
        }[]
      ).find((n) => n.type === 'under_minimum' && n.session.id === old.id)!
        .needs_action;
    };
    await expect(underMinimum()).resolves.toBe(true);
    const oldNotifications = await notificationsOf(old.id);

    const next = times(5);
    const { body: replacement } = await reschedule(host, old.id, {
      ...next,
      confirmation_deadline: null,
      auto_cancel: false,
    }).expect(201);
    expect(replacement).toMatchObject({
      ...next,
      confirmation_deadline: new Date(
        new Date(next.start_time).getTime() - 24 * HOUR,
      ).toISOString(),
      status: 'open',
      name: 'Badminton Doubles',
      place_name: 'GOR Bintaro',
      reserved_slots: 1,
      joined_count: 1,
      is_host: true,
      my_participation_status: 'joined',
      rescheduled_from_id: old.id,
      rescheduled_from: { id: old.id, start_time: old.start_time },
      rescheduled_to: null,
      replacement_changes: ['start_time', 'end_time', 'confirmation_deadline'],
    });

    const { body: closed } = await as(host)
      .get(`/v1/sessions/${old.id}`)
      .expect(200);
    expect(closed).toMatchObject({
      status: 'rescheduled',
      cancel_reason: null,
      rescheduled_to: { id: replacement.id, start_time: next.start_time },
      replacement_changes: ['start_time', 'end_time', 'confirmation_deadline'],
      joined_count: 5,
    });

    // The old chat is archived with one rescheduled line; the new one has the host.
    const oldRoom = await roomOf(old.id);
    expect(oldRoom.is_archived).toBe(true);
    await expect(messagesOf(oldRoom.id)).resolves.toEqual([
      {
        sender_id: host.id,
        kind: 'system',
        event: 'rescheduled',
        subject_id: null,
        content: null,
      },
    ]);
    const newRoom = await roomOf(replacement.id);
    expect(newRoom).toEqual({
      id: replacement.chat_room_id,
      is_archived: false,
    });
    await expect(membersOf(newRoom.id)).resolves.toEqual([host.id]);

    // The joined participants other than the host, without either block.
    await expect(invitationsOf(replacement.id)).resolves.toEqual(
      byId([joined, alsoJoined]).map((user_id) => ({
        user_id,
        source: 'reschedule',
        status: 'pending',
      })),
    );
    await expect(notificationsOf(replacement.id)).resolves.toEqual(
      byId([joined, alsoJoined]).map((user_id) => ({
        user_id,
        actor_id: host.id,
        type: 'invitation',
        content: `Lina rescheduled Badminton Doubles to ${when(next.start_time)}.`,
      })),
    );
    for (const hidden of [blocker, blockedByHost])
      await as(hidden).get(`/v1/sessions/${replacement.id}`).expect(404);

    // The new session's jobs; the old session's jobs find it rescheduled.
    expect((await sessionJobs(replacement.id)).map((j) => j.name)).toEqual([
      'session-confirmation-deadline',
      'session-end',
      ...Array<string>(5).fill('session-reminder'),
      'session-start',
    ]);
    const start = new Date(old.start_time as string);
    await jobs.confirmationDeadline({
      session_id: old.id,
      expected_at: deadline.toISOString(),
    });
    await jobs.start({
      session_id: old.id,
      expected_at: old.start_time as string,
    });
    await jobs.reminder(
      {
        session_id: old.id,
        expected_at: new Date(start.getTime() - HOUR).toISOString(),
        kind: 'start_1h',
      },
      new Date(start.getTime() - HOUR),
    );
    await expect(statusOf(old.id)).resolves.toEqual({
      status: 'rescheduled',
      cancel_reason: null,
    });
    await expect(notificationsOf(old.id)).resolves.toEqual(oldNotifications);
    await expect(underMinimum()).resolves.toBe(false);

    // The invitee acts on the notification and joins the new session.
    const { body: feed } = await as(joined)
      .get('/v1/notifications', { tab: 'sessions' })
      .expect(200);
    const invitation = (
      feed.items as {
        type: string;
        needs_action: boolean;
        refs: { invitation_id: string };
        session: { id: string };
      }[]
    ).find((n) => n.type === 'invitation')!;
    expect(invitation).toMatchObject({
      needs_action: true,
      session: { id: replacement.id },
    });
    const { body: invited } = await as(joined)
      .get(`/v1/sessions/${replacement.id}`)
      .expect(200);
    expect(invited.my_invitation).toMatchObject({
      id: invitation.refs.invitation_id,
      source: 'reschedule',
      status: 'pending',
      invited_by: null,
    });
    const { body: accepted } = await as(joined)
      .patch(`/v1/invitations/${invitation.refs.invitation_id}`, {
        status: 'accepted',
      })
      .expect(200);
    expect(accepted).toMatchObject({
      my_participation_status: 'joined',
      joined_count: 2,
      my_invitation: null,
    });
    await expect(membersOf(newRoom.id)).resolves.toEqual(byId([host, joined]));
  });

  it('replaces the session for an important edit, expiring pending requests and inviting the joined participants and pending invitees', async () => {
    const host = await onboarded('Lina');
    const joined = await onboarded();
    const requester = await onboarded();
    const invitee = await onboarded();
    const blockedInvitee = await onboarded();
    const left = await onboarded();
    const old = await create(host);
    await participate(old.id, joined, 'joined');
    await participate(old.id, requester, 'pending');
    await participate(old.id, left, 'left');
    await db
      .insertInto('invitations')
      .values(
        [invitee, blockedInvitee].map((user) => ({
          session_id: old.id,
          user_id: user.id,
          source: 'friend',
          status: 'pending',
        })),
      )
      .execute();
    await block(blockedInvitee, host);

    // The venue fields of the rejected PATCH, with the same start.
    const venue = {
      place_name: 'GOR Cilandak',
      address: 'Jl. Cilandak KKO',
      location: NEAR_PIN,
      area_id: nearArea,
    };
    await as(host)
      .patch(`/v1/sessions/${old.id}`, venue)
      .expect(409)
      .expect(({ body }) => expect(body.code).toBe('IMPORTANT_CHANGE'));
    const { body: replacement } = await reschedule(host, old.id, venue).expect(
      201,
    );
    const { area_id, ...shown } = venue;
    expect(replacement).toMatchObject({
      ...shown,
      area: { id: area_id },
      start_time: old.start_time,
      confirmation_deadline: old.confirmation_deadline,
      status: 'open',
      rescheduled_from: { id: old.id, start_time: old.start_time },
      replacement_changes: ['place_name', 'address', 'location'],
    });
    expect(places.locate).not.toHaveBeenCalled();

    await expect(participationsOf(old.id)).resolves.toEqual(
      expect.arrayContaining([
        { user_id: requester.id, status: 'expired' },
        { user_id: joined.id, status: 'joined' },
        { user_id: left.id, status: 'left' },
      ]),
    );
    const byUser = (a: { user_id: string }, b: { user_id: string }) =>
      a.user_id.localeCompare(b.user_id);
    await expect(invitationsOf(old.id)).resolves.toEqual(
      [invitee, blockedInvitee]
        .map((user) => ({
          user_id: user.id,
          source: 'friend',
          status: 'expired',
        }))
        .sort(byUser),
    );
    await expect(invitationsOf(replacement.id)).resolves.toEqual(
      [
        { user_id: joined.id, source: 'reschedule', status: 'pending' },
        { user_id: invitee.id, source: 'reschedule', status: 'pending' },
      ].sort(byUser),
    );
    // The joined participant and the invitee hear of it, not the invitee
    // blocked either way with the host: no request_expired.
    await expect(notificationsOf(old.id)).resolves.toEqual([]);
    await expect(notificationsOf(replacement.id)).resolves.toEqual(
      [joined, invitee]
        .map((user) => ({
          user_id: user.id,
          actor_id: host.id,
          type: 'invitation',
          content: 'Lina replaced Badminton Doubles with a new session.',
        }))
        .sort(byUser),
    );
    await expect(participationsOf(replacement.id)).resolves.toEqual([
      { user_id: host.id, status: 'joined' },
    ]);
  });

  it('copies the cover into the new session’s folder, and a session without one gets none', async () => {
    const host = await onboarded();
    const old = await create(host);
    const path = await uploadCover(host, old.id);
    await as(host)
      .patch(`/v1/sessions/${old.id}`, { cover_photo_path: path })
      .expect(200);

    // An empty body: the same details, which still pass validation.
    const { body: replacement } = await reschedule(host, old.id, {}).expect(
      201,
    );
    // Its own object under the same name.
    expect(replacement.cover_photo_path).toBe(
      `${replacement.id}/${path.split('/')[1]}`,
    );
    expect(replacement.replacement_changes).toEqual([]);
    const { body: closed } = await as(host)
      .get(`/v1/sessions/${old.id}`)
      .expect(200);
    expect(closed).toMatchObject({
      cover_photo_path: path,
      replacement_changes: [],
    });
    for (const url of [closed.cover_photo_url, replacement.cover_photo_url])
      expect((await fetch(url as string)).status).toBe(200);

    const bare = await create(host);
    const { body: bareReplacement } = await reschedule(host, bare.id, {
      name: 'Doubles Night',
    }).expect(201);
    expect(bareReplacement).toMatchObject({
      cover_photo_path: null,
      cover_photo_url: null,
      replacement_changes: ['name'],
    });
    expect(
      (await storage.from('session-covers').list(bareReplacement.id)).data,
    ).toEqual([]);
  });

  it('answers 404, 403 NOT_HOST and 409 SESSION_NOT_RESCHEDULABLE before validating the body', async () => {
    const host = await onboarded();
    const other = await onboarded();
    const blocked = await onboarded();
    const session = await create(host);
    const next = times(5);

    await reschedule(host, randomUUID(), next).expect(404);
    await reschedule(other, session.id, next)
      .expect(403)
      .expect(({ body }) => expect(body.code).toBe('NOT_HOST'));
    await block(host, blocked);
    await reschedule(blocked, session.id, next).expect(404);
    const { body: draft } = await as(host)
      .post('/v1/sessions', { status: 'draft', name: 'Draft' })
      .expect(201);
    await reschedule(other, draft.id, next).expect(404);

    const conflict = async (id: string) =>
      reschedule(host, id, { ...next, start_time: null })
        .expect(409)
        .expect(({ body }) =>
          expect(body.code).toBe('SESSION_NOT_RESCHEDULABLE'),
        );
    await conflict(draft.id);
    const cancelled = await create(host);
    await as(host)
      .post(`/v1/sessions/${cancelled.id}/cancel`, { reason: 'Rain' })
      .expect(200);
    await conflict(cancelled.id);
    const started = await create(host);
    const startedAt = new Date(Date.now() - 60_000);
    await db
      .updateTable('sessions')
      .set({
        start_time: startedAt,
        end_time: new Date(startedAt.getTime() + 2 * HOUR),
        confirmation_deadline: new Date(startedAt.getTime() - HOUR),
        status: 'confirmed',
      })
      .where('id', '=', started.id)
      .execute();
    await conflict(started.id);
    await reschedule(host, session.id, next).expect(201);
    await conflict(session.id);
    await expect(replacementsOf(session.id)).resolves.toHaveLength(1);
  });

  it('answers 400 for status or an unknown key, an invalid merged session and an area away from the pin, changing nothing', async () => {
    const host = await onboarded();
    const session = await create(host);

    for (const body of [{ status: 'open' }, { cover_photo_path: null }])
      await reschedule(host, session.id, body)
        .expect(400)
        .expect(({ body }) => expect(body.code).toBe('VALIDATION_FAILED'));

    const soon = new Date(Date.now() + 30 * 60_000);
    await reschedule(host, session.id, {
      start_time: soon.toISOString(),
      end_time: new Date(soon.getTime() + HOUR).toISOString(),
    })
      .expect(400)
      .expect(({ body }) =>
        expect(body.issues.map((i: { path: string[] }) => i.path)).toEqual([
          ['start_time'],
        ]),
      );
    await reschedule(host, session.id, { min_participants: 11 })
      .expect(400)
      .expect(({ body }) =>
        expect(body.issues.map((i: { path: string[] }) => i.path)).toEqual([
          ['min_participants'],
        ]),
      );

    // A pin and area sent with the body get the area rule of POST /sessions.
    await reschedule(host, session.id, { area_id: farArea })
      .expect(400)
      .expect(({ body }) => expect(body.code).toBe('AREA_NOT_NEAR_PIN'));
    // With a place, Google is asked for the place's area first.
    await reschedule(host, session.id, {
      place_id: 'ChIJunknown',
      area_id: farArea,
    })
      .expect(400)
      .expect(({ body }) => expect(body.code).toBe('AREA_NOT_NEAR_PIN'));
    expect(places.locate).toHaveBeenCalledTimes(1);

    await expect(statusOf(session.id)).resolves.toEqual({
      status: 'open',
      cancel_reason: null,
    });
    await expect(replacementsOf(session.id)).resolves.toEqual([]);
    expect((await roomOf(session.id)).is_archived).toBe(false);
  });

  it('lets exactly one of two concurrent reschedules through', async () => {
    const host = await onboarded();
    const session = await create(host);
    const next = times(5);
    const statuses = (
      await Promise.all([
        reschedule(host, session.id, next),
        reschedule(host, session.id, next),
      ])
    )
      .map((r) => r.status)
      .sort((a, b) => a - b);
    expect(statuses).toEqual([201, 409]);
    await expect(replacementsOf(session.id)).resolves.toHaveLength(1);
  });
});

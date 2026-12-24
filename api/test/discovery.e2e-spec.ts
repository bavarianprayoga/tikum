import { INestApplication } from '@nestjs/common';
import { Test } from '@nestjs/testing';
import { Kysely, sql } from 'kysely';
import { randomUUID } from 'node:crypto';
import request from 'supertest';
import { App } from 'supertest/types.js';
import { AppModule } from '../src/app.module.js';
import { setupApp } from '../src/app.setup.js';
import { ResponseSchemaInterceptor } from './response-schema.interceptor.js';
import type { Database } from '../src/database/executor.js';

const SUPABASE_URL = process.env.SUPABASE_URL!;
const SECRET_KEY = process.env.SUPABASE_SECRET_KEY!;
const HOUR = 60 * 60 * 1000;
const DAY = 24 * HOUR;
/** GOR Bintaro, in Pondok Aren (district 36.74.03). */
const PIN = { lat: -6.2722, lng: 106.7183 };
/** Bogor, about 37 km south of `PIN` and outside every district other suites use. */
const FAR = { lat: -6.595, lng: 106.816 };
/** About 8 km and 12 km south of `FAR`. */
const FAR_IN = { lat: -6.667, lng: 106.816 };
const FAR_OUT = { lat: -6.703, lng: 106.816 };
const PIN_DISTRICT = '36.74.03';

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

/** A tag unique to this run, for names that only this suite's searches match. */
const tag = () => `t${randomUUID().replace(/-/g, '').slice(0, 10)}`;

/** `time` (`HH:mm`) on the `Asia/Jakarta` date `date`, as an instant. */
const wib = (date: string, time: string) =>
  new Date(`${date}T${time}:00+07:00`);

/** The `Asia/Jakarta` calendar date `days` from now. */
const jakartaDate = (days: number) =>
  new Date(Date.now() + days * DAY + 7 * HOUR).toISOString().slice(0, 10);

const ids = (items: SessionBody[]) => items.map((s) => s.id);

describe('Discovery (e2e)', () => {
  let app: INestApplication<App>;
  let db: Kysely<Database>;
  const users: TestUser[] = [];

  function as(caller: TestUser) {
    const agent = request(app.getHttpServer());
    const auth = { Authorization: `Bearer ${caller.token}` };
    return {
      get: (url: string, query: object = {}) =>
        agent.get(url).query(query).set(auth),
      post: (url: string, body?: object) =>
        agent.post(url).set(auth).send(body),
    };
  }

  async function onboarded(
    profile: {
      home_district_code?: string;
      interest_category_ids?: number[];
    } = {},
  ): Promise<TestUser> {
    const caller = await signUp();
    users.push(caller);
    await as(caller)
      .post('/v1/me', {
        username: `d${caller.id.slice(0, 8)}`,
        name: 'Test',
        ...profile,
      })
      .expect(201);
    return caller;
  }

  /** The area nearest to `point`, which `POST /sessions` accepts for it. */
  const nearestArea = (point: { lat: number; lng: number }) =>
    db
      .selectFrom('areas')
      .select(['id', 'name', 'district', 'district_code'])
      .orderBy(
        sql`boundary operator(extensions.<->) extensions.st_point(${point.lng}, ${point.lat}, 4326)`,
      )
      .limit(1)
      .executeTakeFirstOrThrow();

  /**
   * An `open` session at `location` (default `PIN`), starting at `start`
   * (default 3 days from now, on the hour) for `hours`.
   */
  async function create(
    host: TestUser,
    options: {
      start?: Date;
      hours?: number;
      location?: { lat: number; lng: number };
      status?: 'open' | 'draft';
      [field: string]: unknown;
    } = {},
  ): Promise<SessionBody> {
    const {
      start: given,
      hours = 2,
      location = PIN,
      status = 'open',
      ...fields
    } = options;
    const start = given ?? new Date(Date.now() + 72 * HOUR);
    if (!given) start.setUTCMinutes(0, 0, 0);
    const area = await nearestArea(location);
    const { body } = await as(host)
      .post('/v1/sessions', {
        status,
        name: 'Badminton Doubles',
        category_id: 1,
        start_time: start.toISOString(),
        end_time: new Date(start.getTime() + hours * HOUR).toISOString(),
        place_name: 'GOR Bintaro',
        address: 'Jl. Bintaro Utama 3A, Pondok Karya, Pondok Aren',
        location,
        area_id: area.id,
        fee_type: 'free',
        min_participants: 2,
        max_participants: 12,
        privacy: 'open',
        auto_cancel: false,
        ...fields,
      })
      .expect(201);
    return body as SessionBody;
  }

  /** Moves a session in time, keeping its deadline an hour before the start. */
  const retime = (id: string, start: Date, end: Date, status?: string) =>
    db
      .updateTable('sessions')
      .set({
        start_time: start,
        end_time: end,
        confirmation_deadline: new Date(start.getTime() - HOUR),
        ...(status && { status }),
      })
      .where('id', '=', id)
      .execute();

  const setStatus = (id: string, status: string) =>
    db
      .updateTable('sessions')
      .set({
        status,
        cancel_reason: status === 'cancelled' ? 'Rain' : null,
      })
      .where('id', '=', id)
      .execute();

  const participate = (sessionId: string, user: TestUser, status: string) =>
    db
      .insertInto('participations')
      .values({
        session_id: sessionId,
        user_id: user.id,
        status,
        joined_at: new Date(),
      })
      .execute();

  const askToJoin = (sessionId: string, user: TestUser) =>
    db
      .insertInto('join_requests')
      .values({
        session_id: sessionId,
        user_id: user.id,
        status: 'pending',
        requested_at: new Date(),
      })
      .execute();

  const befriend = (a: TestUser, b: TestUser) =>
    db
      .insertInto('friendships')
      .values({ requester_id: a.id, addressee_id: b.id, status: 'accepted' })
      .execute();

  const block = (blocker: TestUser, blocked: TestUser) =>
    db
      .insertInto('blocks')
      .values({ blocker_id: blocker.id, blocked_id: blocked.id })
      .execute();

  const report = async (
    reporter: TestUser,
    sessionId: string,
    values: { hide_session: boolean; reviewed?: boolean },
  ) => {
    const { host_id } = await db
      .selectFrom('sessions')
      .select('host_id')
      .where('id', '=', sessionId)
      .executeTakeFirstOrThrow();
    const decision =
      values.reviewed &&
      (await db
        .insertInto('moderation_decisions')
        .values({ offender_id: host_id, decision: 'none', is_strike: false })
        .returning('id')
        .executeTakeFirstOrThrow());
    await db
      .insertInto('reports')
      .values({
        reporter_id: reporter.id,
        session_id: sessionId,
        offender_id: host_id,
        reason: 'spam',
        hide_session: values.hide_session,
        ...(decision && { status: 'reviewed', decision_id: decision.id }),
      })
      .execute();
  };

  /** `count` throwaway users joined to the session. */
  let extras: TestUser[] = [];
  const fill = async (sessionId: string, count: number) => {
    for (const extra of extras.slice(0, count))
      await participate(sessionId, extra, 'joined');
  };

  const home = async (caller: TestUser, query: object = {}) => {
    const { body } = await as(caller).get('/v1/home', query).expect(200);
    return body as {
      happening_now: SessionBody | null;
      near_district: { code: string } | null;
      sections: { key: string; items: SessionBody[] }[];
    };
  };

  const search = async (caller: TestUser, query: object) => {
    const { body } = await as(caller).get('/v1/sessions', query).expect(200);
    return body as { items: SessionBody[]; total: number };
  };

  beforeAll(async () => {
    const moduleFixture = await Test.createTestingModule({
      imports: [AppModule],
    }).compile();
    app = moduleFixture.createNestApplication();
    setupApp(app);
    app.useGlobalInterceptors(new ResponseSchemaInterceptor());
    await app.init();
    db = app.get(Kysely);
    extras = await Promise.all(Array.from({ length: 9 }, () => onboarded()));
  });

  afterAll(async () => {
    const userIds = users.map((u) => u.id);
    const sessions = (
      await db
        .selectFrom('sessions')
        .select('id')
        .where('host_id', 'in', userIds)
        .execute()
    ).map((s) => s.id);
    await db
      .deleteFrom('reports')
      .where('reporter_id', 'in', userIds)
      .execute();
    await db
      .deleteFrom('notifications')
      .where((eb) =>
        eb.or([eb('user_id', 'in', userIds), eb('actor_id', 'in', userIds)]),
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
        .deleteFrom('invitations')
        .where('session_id', 'in', sessions)
        .execute();
      await db
        .deleteFrom('participations')
        .where('session_id', 'in', sessions)
        .execute();
      await db
        .deleteFrom('join_requests')
        .where('session_id', 'in', sessions)
        .execute();
      await db.deleteFrom('sessions').where('id', 'in', sessions).execute();
    }
    await db
      .deleteFrom('friendships')
      .where((eb) =>
        eb.or([
          eb('requester_id', 'in', userIds),
          eb('addressee_id', 'in', userIds),
        ]),
      )
      .execute();
    await db
      .deleteFrom('blocks')
      .where((eb) =>
        eb.or([
          eb('blocker_id', 'in', userIds),
          eb('blocked_id', 'in', userIds),
        ]),
      )
      .execute();
    await db
      .deleteFrom('participations')
      .where('user_id', 'in', userIds)
      .execute();
    await db
      .deleteFrom('join_requests')
      .where('user_id', 'in', userIds)
      .execute();
    await db
      .deleteFrom('notification_settings')
      .where('user_id', 'in', userIds)
      .execute();
    for (const id of userIds)
      await fetch(`${SUPABASE_URL}/auth/v1/admin/users/${id}`, {
        method: 'DELETE',
        headers: { apikey: SECRET_KEY },
      });
    await app.close();
  });

  describe('GET /home', () => {
    it('answers happening_now with the earliest ongoing confirmed session the caller hosts or joined', async () => {
      const caller = await onboarded();
      const other = await onboarded();
      const now = Date.now();
      const hosted = await create(caller);
      await retime(
        hosted.id,
        new Date(now - HOUR),
        new Date(now + HOUR),
        'confirmed',
      );
      const joined = await create(other);
      await participate(joined.id, caller, 'joined');
      await retime(
        joined.id,
        new Date(now - 2 * HOUR),
        new Date(now + HOUR),
        'confirmed',
      );
      // Earlier still, but open, pending or over.
      const open = await create(other);
      await participate(open.id, caller, 'joined');
      await retime(open.id, new Date(now - 3 * HOUR), new Date(now + HOUR));
      const pending = await create(other);
      await askToJoin(pending.id, caller);
      await retime(
        pending.id,
        new Date(now - 3 * HOUR),
        new Date(now + HOUR),
        'confirmed',
      );
      const over = await create(other);
      await participate(over.id, caller, 'joined');
      await retime(
        over.id,
        new Date(now - 4 * HOUR),
        new Date(now - HOUR / 2),
        'confirmed',
      );

      const body = await home(caller);
      expect(body.happening_now).toMatchObject({
        id: joined.id,
        status: 'confirmed',
        my_participation_status: 'joined',
      });
      expect(body.sections.map((s) => s.key)).toEqual([
        'popular_nearby',
        'friends',
        'hosts_joined',
      ]);

      await setStatus(joined.id, 'cancelled');
      expect((await home(caller)).happening_now?.id).toBe(hosted.id);
      expect((await home(await onboarded())).happening_now).toBeNull();
    });

    it('sends recommended for a caller with interests: their categories, by start_time', async () => {
      const caller = await onboarded({ interest_category_ids: [3] });
      const host = await onboarded();
      const later = await create(host, {
        category_id: 3,
        start: new Date(Date.now() + 5 * DAY),
      });
      const sooner = await create(host, {
        category_id: 3,
        start: new Date(Date.now() + 4 * DAY),
      });
      const otherCategory = await create(host, { category_id: 6 });

      const [first] = (await home(caller)).sections;
      expect(first.key).toBe('recommended');
      expect(ids(first.items)).toEqual([sooner.id, later.id]);
      expect(ids(first.items)).not.toContain(otherCategory.id);
    });

    it('sends popular_nearby after recommended for a caller with interests, without the recommended items', async () => {
      const caller = await onboarded({ interest_category_ids: [4] });
      const host = await onboarded();
      // FAR_OUT, more than 10 km from FAR, so the next test's sessions
      // near FAR stay its own.
      const recommendedNear = await create(host, {
        location: FAR_OUT,
        category_id: 4,
        // Soon, so it's among the first 10 by start_time (at least 1 h ahead).
        start: new Date(Date.now() + 2 * HOUR),
      });
      await fill(recommendedNear.id, 5);
      const otherNear = await create(host, {
        location: FAR_OUT,
        category_id: 6,
      });

      const [recommended, popular] = (await home(caller, FAR_OUT)).sections;
      expect(recommended.key).toBe('recommended');
      expect(ids(recommended.items)).toContain(recommendedNear.id);
      expect(popular.key).toBe('popular_nearby');
      expect(ids(popular.items)).toContain(otherNear.id);
      expect(ids(popular.items)).not.toContain(recommendedNear.id);
    });

    it('sends popular_nearby without interests: within 10 km of the origin by joined_count, or anywhere without one', async () => {
      const host = await onboarded();
      const far = await create(host, { location: FAR, category_id: 6 });
      await fill(far.id, 3);
      const farIn = await create(host, { location: FAR_IN, category_id: 6 });
      await fill(farIn.id, 4);
      const farOut = await create(host, { location: FAR_OUT, category_id: 6 });
      await fill(farOut.id, 9);
      const pin = await create(host, { category_id: 6 });
      await fill(pin.id, 8);

      // lat/lng: around Bogor only.
      const traveller = await onboarded({ home_district_code: PIN_DISTRICT });
      const fromFar = await home(traveller, FAR);
      expect(fromFar.near_district).toBeNull();
      const [nearFar] = fromFar.sections;
      expect(nearFar.key).toBe('popular_nearby');
      expect(ids(nearFar.items)).toEqual([farIn.id, far.id]);
      expect(nearFar.items[1]).toMatchObject({
        joined_count: 4,
        distance_km: 0,
      });

      // The home district centre: Pondok Aren, not Bogor.
      const fromHome = await home(traveller);
      expect(fromHome.near_district).toMatchObject({ code: PIN_DISTRICT });
      const [nearHome] = fromHome.sections;
      expect(ids(nearHome.items)).toContain(pin.id);
      expect(ids(nearHome.items)).not.toContain(far.id);
      expect(ids(nearHome.items)).not.toContain(farOut.id);

      // No origin: no radius.
      const nowhere = await onboarded();
      const fromNowhere = await home(nowhere);
      expect(fromNowhere.near_district).toBeNull();
      const [anywhere] = fromNowhere.sections;
      const listed = ids(anywhere.items);
      expect(listed.indexOf(farOut.id)).toBeGreaterThanOrEqual(0);
      expect(listed.indexOf(farOut.id)).toBeLessThan(listed.indexOf(pin.id));
    });

    it('lists friends sessions, and hosts_joined without them', async () => {
      const caller = await onboarded();
      const friend = await onboarded();
      const pastHost = await onboarded();
      const leftHost = await onboarded();
      await befriend(friend, caller);
      const past = new Date(Date.now() - 3 * DAY);
      const finished = async (host: TestUser, status: string) => {
        const session = await create(host);
        await participate(session.id, caller, status);
        await retime(
          session.id,
          past,
          new Date(past.getTime() + 2 * HOUR),
          'finished',
        );
      };
      await finished(pastHost, 'joined');
      await finished(friend, 'joined');
      await finished(leftHost, 'left');

      const byFriend = await create(friend, {
        start: new Date(Date.now() + 4 * DAY),
      });
      const friendJoined = await create(pastHost, {
        start: new Date(Date.now() + 5 * DAY),
      });
      await participate(friendJoined.id, friend, 'joined');
      const byPastHost = await create(pastHost);
      await create(leftHost);

      const [, friends, hostsJoined] = (await home(caller)).sections;
      expect(friends.key).toBe('friends');
      expect(ids(friends.items)).toEqual([byFriend.id, friendJoined.id]);
      expect(friends.items[1]).toMatchObject({
        friends_going: [expect.objectContaining({ id: friend.id })],
        friends_going_count: 1,
      });
      expect(hostsJoined.key).toBe('hosts_joined');
      expect(ids(hostsJoined.items)).toEqual([byPastHost.id]);
    });

    it('leaves out the caller’s own, joined, pending, blocked, hidden, friend-only, draft, started and cancelled sessions', async () => {
      const caller = await onboarded({ interest_category_ids: [5] });
      const host = await onboarded();
      const friend = await onboarded();
      const blocker = await onboarded();
      const blocked = await onboarded();
      await befriend(caller, friend);
      await block(blocker, caller);
      await block(caller, blocked);
      const session = (h: TestUser, fields: object = {}) =>
        create(h, { category_id: 5, ...fields });

      const visible = await session(host);
      const left = await session(host);
      await participate(left.id, caller, 'left');
      const reportedNotHidden = await session(host);
      await report(caller, reportedNotHidden.id, { hide_session: false });
      const friendOnlyFriend = await session(friend, {
        privacy: 'friend_only',
      });
      const confirmed = await session(host);
      await setStatus(confirmed.id, 'confirmed');

      await session(caller);
      const joined = await session(host);
      await participate(joined.id, caller, 'joined');
      const pending = await session(host, { privacy: 'request' });
      await askToJoin(pending.id, caller);
      await session(blocker);
      await session(blocked);
      const hidden = await session(host);
      await report(caller, hidden.id, { hide_session: true });
      const hiddenReviewed = await session(host);
      await report(caller, hiddenReviewed.id, {
        hide_session: true,
        reviewed: true,
      });
      await session(host, { privacy: 'friend_only' });
      await session(host, { status: 'draft' });
      const started = await session(host);
      await retime(
        started.id,
        new Date(Date.now() - HOUR),
        new Date(Date.now() + HOUR),
      );
      const cancelled = await session(host);
      await setStatus(cancelled.id, 'cancelled');

      const [recommended] = (await home(caller)).sections;
      expect(ids(recommended.items).sort()).toEqual(
        [
          visible.id,
          left.id,
          reportedNotHidden.id,
          friendOnlyFriend.id,
          confirmed.id,
        ].sort(),
      );
    });

    it('lists at most 10 sessions per section', async () => {
      const caller = await onboarded({ interest_category_ids: [2] });
      const host = await onboarded();
      const created: SessionBody[] = [];
      for (let i = 0; i < 11; i++)
        created.push(
          await create(host, {
            category_id: 2,
            start: new Date(Date.now() + (10 + i) * DAY),
          }),
        );

      const [recommended] = (await home(caller)).sections;
      expect(ids(recommended.items)).toEqual(ids(created.slice(0, 10)));
    });

    it('answers 400 VALIDATION_FAILED for only one of lat/lng or an unknown parameter', async () => {
      const caller = await onboarded();
      await as(caller).get('/v1/home', { lat: PIN.lat }).expect(400);
      await as(caller).get('/v1/home', { page: 1 }).expect(400);
    });
  });

  describe('GET /sessions', () => {
    const searchTag = tag();
    const day = jakartaDate(50);
    const dayBefore = jakartaDate(49);
    let host: TestUser;
    let searcher: TestUser;
    let farArea: { name: string; district: string; district_code: string };
    // On `day` unless named otherwise, in start order.
    let early: SessionBody; // 00:00–01:00, free
    let far: SessionBody; // 10:00–12:00 in Bogor, free
    let full: SessionBody; // 12:00–14:00, no free spot, free
    let evening: SessionBody; // 18:00–20:00, Rp 20 000 per person, Food & Drinks
    let night: SessionBody; // 22:00–01:00, Rp 100 000 split by 3–7
    let prevLate: SessionBody; // the day before, 23:30–00:30

    beforeAll(async () => {
      host = await onboarded();
      searcher = await onboarded();
      farArea = await nearestArea(FAR);
      const at = (date: string, time: string, hours: number, fields = {}) =>
        create(host, {
          name: `Session ${searchTag}`,
          start: wib(date, time),
          hours,
          ...fields,
        });
      early = await at(day, '00:00', 1);
      far = await at(day, '10:00', 2, { location: FAR });
      full = await at(day, '12:00', 2, {
        max_participants: 2,
        reserved_slots: 1,
      });
      evening = await at(day, '18:00', 2, {
        category_id: 4,
        fee_type: 'per_person',
        fee_amount: 20000,
      });
      night = await at(day, '22:00', 3, {
        fee_type: 'split_total',
        fee_amount: 100000,
        min_participants: 3,
        max_participants: 7,
      });
      prevLate = await at(dayBefore, '23:30', 1);
    });

    const tagged = (query: object = {}, caller = searcher) =>
      search(caller, { q: searchTag, limit: 50, ...query }).then((body) =>
        ids(body.items),
      );

    it('matches the Asia/Jakarta date of the start', async () => {
      expect(await tagged({ date: day })).toEqual([
        early.id,
        far.id,
        full.id,
        evening.id,
        night.id,
      ]);
      expect(await tagged({ date: dayBefore })).toEqual([prevLate.id]);
    });

    it('matches sessions that start from time_from and end by time_to on their start date', async () => {
      expect(
        await tagged({ date: day, time_from: '18:00', time_to: '20:00' }),
      ).toEqual([evening.id]);
      expect(
        await tagged({ date: day, time_from: '18:01', time_to: '20:00' }),
      ).toEqual([]);
      expect(
        await tagged({ date: day, time_from: '18:00', time_to: '19:59' }),
      ).toEqual([]);
      // Past midnight: only without an end bound.
      expect(await tagged({ date: day, time_from: '21:00' })).toEqual([
        night.id,
      ]);
      expect(
        await tagged({ date: day, time_from: '21:00', time_to: '23:59' }),
      ).toEqual([]);
      expect(await tagged({ time_from: '23:30' })).toEqual([prevLate.id]);
      expect(await tagged({ date: day, time_to: '01:00' })).toEqual([early.id]);
    });

    it('matches fee_per_person ranges that overlap [fee_min, fee_max]', async () => {
      // night's range is [⌈100000 / 7⌉, ⌈100000 / 3⌉] = [14286, 33334].
      expect(await tagged({ date: day, fee_min: 0, fee_max: 0 })).toEqual([
        early.id,
        far.id,
        full.id,
      ]);
      expect(await tagged({ date: day, fee_max: 14285 })).toEqual([
        early.id,
        far.id,
        full.id,
      ]);
      expect(await tagged({ date: day, fee_max: 14286 })).toEqual([
        early.id,
        far.id,
        full.id,
        night.id,
      ]);
      expect(
        await tagged({ date: day, fee_min: 20000, fee_max: 20000 }),
      ).toEqual([evening.id, night.id]);
      expect(await tagged({ date: day, fee_min: 33334 })).toEqual([night.id]);
      expect(await tagged({ date: day, fee_min: 33335 })).toEqual([]);
    });

    it('filters on free spots only for has_slots=true', async () => {
      expect(await tagged({ date: day, has_slots: 'true' })).not.toContain(
        full.id,
      );
      expect(await tagged({ date: day, has_slots: 'false' })).toContain(
        full.id,
      );
    });

    it('matches any of the categories and districts, combined with distance using AND', async () => {
      expect(await tagged({ category_id: 4 })).toEqual([evening.id]);
      expect(await tagged({ category_id: [4, 1], date: day })).toHaveLength(5);
      expect(await tagged({ district_code: farArea.district_code })).toEqual([
        far.id,
      ]);
      expect(
        await tagged({
          district_code: [farArea.district_code, PIN_DISTRICT],
          date: day,
        }),
      ).toHaveLength(5);
      const nearPin = { ...PIN, date: day, max_distance_km: 5 };
      expect(await tagged(nearPin)).toEqual([
        early.id,
        full.id,
        evening.id,
        night.id,
      ]);
      expect(
        await tagged({ ...nearPin, district_code: farArea.district_code }),
      ).toEqual([]);
      expect(await tagged({ ...nearPin, max_distance_km: 50 })).toHaveLength(5);
    });

    it('sorts by start_time, or by distance then start_time', async () => {
      expect(await tagged({ date: day, sort: 'distance', ...FAR })).toEqual([
        far.id,
        early.id,
        full.id,
        evening.id,
        night.id,
      ]);
      const { items } = await search(searcher, {
        q: searchTag,
        date: day,
        sort: 'start_time',
        ...FAR,
      });
      expect(ids(items)[0]).toBe(early.id);
      expect(items[1]).toMatchObject({ id: far.id, distance_km: 0 });
    });

    it('pages with offset and limit, with the total', async () => {
      expect(
        await search(searcher, { q: searchTag, offset: 2, limit: 2 }),
      ).toMatchObject({ total: 6, items: [{ id: far.id }, { id: full.id }] });
      expect(
        await search(searcher, { q: searchTag, offset: 10 }),
      ).toMatchObject({ total: 6, items: [] });
    });

    it('matches q case-insensitively on name, custom category, place, category, kelurahan and kecamatan', async () => {
      const columns = tag();
      const byPlace = await create(host, {
        name: 'Plain',
        place_name: `Hall ${columns}p`,
      });
      const byCustom = await create(host, {
        name: 'Plain',
        category_id: 7,
        custom_category: `${columns}c`,
      });
      const q = (value: string, query: object = {}) =>
        search(searcher, { q: value, limit: 50, ...query }).then((body) =>
          ids(body.items),
        );
      expect(await q(`${columns}P`)).toEqual([byPlace.id]);
      expect(await q(`${columns}C`)).toEqual([byCustom.id]);
      expect(await q(searchTag.toUpperCase())).toHaveLength(6);
      // Category, kelurahan and kecamatan, on `day`.
      expect(await q('food', { date: day })).toContain(evening.id);
      expect(await q('food', { date: day })).not.toContain(early.id);
      expect(await q(farArea.name, { date: day })).toContain(far.id);
      expect(await q(farArea.name, { date: day })).not.toContain(early.id);
      expect(await q(farArea.district, { date: day })).toContain(far.id);
      expect(await q('pondok aren', { date: day })).toContain(early.id);
      expect(await q('pondok aren', { date: day })).not.toContain(far.id);
    });

    it('matches %, _ and \\ in q literally', async () => {
      const wild = tag();
      const percent = await create(host, { name: `${wild}%a` });
      await create(host, { name: `${wild}xa` });
      const underscore = await create(host, { name: `${wild}_b` });
      await create(host, { name: `${wild}yb` });
      const backslash = await create(host, { name: `${wild}\\c` });
      await create(host, { name: `${wild}c` });
      const q = (value: string) =>
        search(searcher, { q: value }).then((body) => ids(body.items));
      expect(await q(`${wild}%a`)).toEqual([percent.id]);
      expect(await q(`${wild}_b`)).toEqual([underscore.id]);
      expect(await q(`${wild}\\c`)).toEqual([backslash.id]);
    });

    it('includes the caller’s joined sessions and leaves out the always-excluded ones', async () => {
      const excluded = tag();
      const caller = await onboarded();
      const other = await onboarded();
      const friend = await onboarded();
      const blocker = await onboarded();
      const blocked = await onboarded();
      await befriend(friend, caller);
      await block(blocker, caller);
      await block(caller, blocked);
      const session = (h: TestUser, fields: object = {}) =>
        create(h, { name: `Session ${excluded}`, ...fields });

      const visible = await session(other);
      const joined = await session(other);
      await participate(joined.id, caller, 'joined');
      const friendOnly = await session(friend, { privacy: 'friend_only' });

      await session(caller);
      await session(blocker);
      await session(blocked);
      const hidden = await session(other);
      await report(caller, hidden.id, { hide_session: true });
      await session(other, { privacy: 'friend_only' });
      await session(other, { status: 'draft' });
      const started = await session(other);
      await retime(
        started.id,
        new Date(Date.now() - HOUR),
        new Date(Date.now() + HOUR),
      );
      const cancelled = await session(other);
      await setStatus(cancelled.id, 'cancelled');

      const body = await search(caller, { q: excluded });
      expect(ids(body.items).sort()).toEqual(
        [visible.id, joined.id, friendOnly.id].sort(),
      );
      expect(body.total).toBe(3);
      expect(body.items.find((s) => s.id === joined.id)).toMatchObject({
        my_participation_status: 'joined',
        joined_count: 2,
        fee_per_person: { min: 0, max: 0, current: 0 },
      });
    });

    it('answers 400 LOCATION_REQUIRED for a distance filter or sort without any origin', async () => {
      for (const query of [{ sort: 'distance' }, { max_distance_km: 5 }]) {
        const { body } = await as(searcher)
          .get('/v1/sessions', query)
          .expect(400);
        expect(body.code).toBe('LOCATION_REQUIRED');
        await as(searcher)
          .get('/v1/sessions', { ...query, ...PIN })
          .expect(200);
      }
      const local = await onboarded({ home_district_code: PIN_DISTRICT });
      await as(local).get('/v1/sessions', { sort: 'distance' }).expect(200);
    });

    it.each([
      [{ page: 1 }, []],
      [{ q: '   ' }, ['q']],
      [{ q: 'x'.repeat(101) }, ['q']],
      [{ q: ['a', 'b'] }, ['q']],
      [{ category_id: 'sports' }, ['category_id']],
      [{ date: '15-11-2026' }, ['date']],
      [{ time_from: '9:00' }, ['time_from']],
      [{ time_to: '24:00' }, ['time_to']],
      [{ time_from: '20:00', time_to: '18:00' }, ['time_to']],
      [{ max_distance_km: 0, ...PIN }, ['max_distance_km']],
      [{ fee_min: -1 }, ['fee_min']],
      [{ fee_max: 1.5 }, ['fee_max']],
      [{ fee_min: 2, fee_max: 1 }, ['fee_max']],
      [{ has_slots: 'yes' }, ['has_slots']],
      [{ sort: 'nearest' }, ['sort']],
      [{ offset: -1 }, ['offset']],
      [{ limit: 51 }, ['limit']],
      [{ lat: PIN.lat }, ['lng']],
    ])('answers 400 VALIDATION_FAILED for %j', async (query, path) => {
      const { body } = await as(searcher)
        .get('/v1/sessions', query)
        .expect(400);
      expect(body.code).toBe('VALIDATION_FAILED');
      expect(body.issues[0].path).toEqual(path);
    });
  });
});

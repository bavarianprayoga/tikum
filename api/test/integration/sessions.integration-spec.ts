import { sql, type Insertable, type Transaction } from 'kysely';
import { PgBoss } from 'pg-boss';
import { paginate } from '../../src/common/pagination.js';
import { startOfJakartaDay } from '../../src/common/time.js';
import type { Database, Executor } from '../../src/database/executor.js';
import { PgBossJobScheduler } from '../../src/jobs/infra/pg-boss-job-scheduler.js';
import { JobsService } from '../../src/jobs/jobs.service.js';
import {
  SessionQuery,
  type MySessionsScope,
  type Viewer,
} from '../../src/sessions/data/session.query.js';
import { mySessionsQuerySchema } from '../../src/sessions/http/session.schemas.js';
import { ParticipantQuery } from '../../src/participants/data/participant.query.js';
import { createUser, db, rolledBack } from './database.js';

// Fixtures in province 99, which doesn't exist, around (0, 90) in the Indian
// Ocean, far from every seeded area. Along the equator 0.01° of longitude is
// 1.113 km (WGS 84).
const point = (lng: number) =>
  sql<string>`extensions.st_point(${lng}, 0, 4326)::extensions.geography`;
const DISTRICT = '99.96.01';
type SessionOverrides = Partial<
  Omit<Insertable<Database['sessions']>, 'location'>
> & { location?: ReturnType<typeof point> };
const query = new SessionQuery();

async function fixtureArea(trx: Transaction<Database>): Promise<number> {
  await trx
    .insertInto('districts')
    .values({
      code: DISTRICT,
      name: 'Kecamatan Uji',
      city: 'Kota Uji',
      city_type: 'kota',
      city_label: 'Test City',
      center: point(90),
    })
    .execute();
  const { id } = await trx
    .insertInto('areas')
    .values({
      code: `${DISTRICT}.1001`,
      district_code: DISTRICT,
      name: 'Kelurahan Uji',
      district: 'Kecamatan Uji',
      city: 'Kota Uji',
      boundary: sql<string>`extensions.st_multi(extensions.st_expand(${point(90)}::extensions.geometry, 0.01))`,
    })
    .returning('id')
    .executeTakeFirstOrThrow();
  return id;
}

/** A complete published session at (0, 90.01), with its host as the last to join; returns its id. */
async function insertSession(
  trx: Transaction<Database>,
  host_id: string,
  area_id: number,
  overrides: SessionOverrides = {},
): Promise<string> {
  const start = new Date(overrides.start_time ?? '2036-12-20T09:00:00Z');
  const { id } = await trx
    .insertInto('sessions')
    .values({
      host_id,
      status: 'open',
      name: 'Padel for Beginners',
      category_id: 1,
      area_id,
      start_time: start,
      end_time: new Date(start.getTime() + 2 * 3600e3),
      confirmation_deadline: new Date(start.getTime() - 3600e3),
      place_name: 'Padel Point',
      address: 'Jl. Uji 1',
      location: point(90.01),
      fee_type: 'split_total',
      fee_amount: 300000,
      min_participants: 2,
      max_participants: 10,
      privacy: 'open',
      ...overrides,
    })
    .returning('id')
    .executeTakeFirstOrThrow();
  if (overrides.status !== 'draft')
    await join(trx, id, host_id, 'joined', '2026-11-10T07:00:00Z');
  return id;
}

async function join(
  trx: Transaction<Database>,
  session_id: string,
  user_id: string,
  status: 'joined' | 'left' = 'joined',
  joined_at = '2026-11-10T00:00:00Z',
): Promise<void> {
  await trx
    .insertInto('participations')
    .values({ session_id, user_id, status, joined_at })
    .execute();
}

async function askToJoin(
  trx: Transaction<Database>,
  session_id: string,
  user_id: string,
): Promise<void> {
  await trx
    .insertInto('join_requests')
    .values({
      session_id,
      user_id,
      status: 'pending',
      requested_at: '2026-11-10T00:00:00Z',
    })
    .execute();
}

async function befriend(
  trx: Transaction<Database>,
  a: string,
  b: string,
): Promise<void> {
  await trx
    .insertInto('friendships')
    .values({ requester_id: a, addressee_id: b, status: 'accepted' })
    .execute();
}

const as = (userId: string, origin: Viewer['origin'] = null): Viewer => ({
  userId,
  origin,
});

afterAll(() => db.destroy());

describe('SessionQuery', () => {
  it('computes counts, friends, the preview order, membership and the caller’s status', () =>
    rolledBack(async (trx) => {
      const area = await fixtureArea(trx);
      const [host, me, f1, f2, f3, f4, stranger, requester] = await Promise.all(
        [
          'host',
          'myself',
          'friend1',
          'friend2',
          'friend3',
          'friend4',
          'stranger',
          'requester',
        ].map((u) => createUser(trx, u)),
      );
      const id = await insertSession(trx, host, area, { reserved_slots: 1 });
      // joined_at order: f2, stranger, f1, f4, f3, me, host.
      await join(trx, id, f2, 'joined', '2026-11-10T01:00:00Z');
      await join(trx, id, stranger, 'joined', '2026-11-10T02:00:00Z');
      await join(trx, id, f1, 'joined', '2026-11-10T03:00:00Z');
      await join(trx, id, f4, 'joined', '2026-11-10T04:00:00Z');
      await join(trx, id, f3, 'joined', '2026-11-10T05:00:00Z');
      await join(trx, id, me, 'joined', '2026-11-10T06:00:00Z');
      await askToJoin(trx, id, requester);
      for (const friend of [f1, f2, f3, f4]) await befriend(trx, me, friend);
      // A pending friendship isn't a friend.
      await trx
        .insertInto('friendships')
        .values({ requester_id: stranger, addressee_id: me, status: 'pending' })
        .execute();
      const room = await trx
        .insertInto('chat_rooms')
        .values({ type: 'session', session_id: id, created_by: host })
        .returning('id')
        .executeTakeFirstOrThrow();
      await trx
        .insertInto('chat_members')
        .values([
          { chat_room_id: room.id, user_id: host },
          { chat_room_id: room.id, user_id: me },
        ])
        .execute();

      const view = (await query.find(trx, id, as(me)))!;
      const ids = (people: { id: string }[]) => people.map((p) => p.id);
      expect(view).toMatchObject({
        joined_count: 7,
        is_host: false,
        my_participation_status: 'joined',
        friends_going_count: 4,
        chat_room_id: room.id,
        host: { id: host, relationship: 'none' },
      });
      expect(ids(view.friends_going)).toEqual([f2, f1, f4]);
      expect(
        view.friends_going.every((p) => p.relationship === 'friends'),
      ).toBe(true);
      expect(ids(view.participants_preview)).toEqual([
        me,
        host,
        f2,
        stranger,
        f1,
        f4,
      ]);

      // A joined participant who isn't in the chat has no chat_room_id; the
      // host reads joined; a requester reads pending.
      await expect(query.find(trx, id, as(stranger))).resolves.toMatchObject({
        chat_room_id: null,
        my_participation_status: 'joined',
        participants_preview: expect.arrayContaining([
          expect.objectContaining({ id: stranger, relationship: 'none' }),
        ]),
      });
      const asHost = (await query.find(trx, id, as(host)))!;
      expect(asHost).toMatchObject({
        is_host: true,
        my_participation_status: 'joined',
        chat_room_id: room.id,
      });
      expect(asHost.participants_preview[0].id).toBe(host);
      await expect(query.find(trx, id, as(requester))).resolves.toMatchObject({
        my_participation_status: 'pending',
        chat_room_id: null,
      });
    }));

  it('returns the pending invitation, else the latest, while it is pending, declined or expired and the session joinable', () =>
    rolledBack(async (trx) => {
      const area = await fixtureArea(trx);
      const host = await createUser(trx, 'host');
      const guest = await createUser(trx, 'guest');
      // Joinable means before the start and the deadline (now() in SQL), so
      // the session starts three weeks after the test runs, not on a date.
      const id = await insertSession(trx, host, area, {
        start_time: new Date(Date.now() + 21 * 86400e3),
      });
      const invite = (status: string, sent_at: string) =>
        trx
          .insertInto('invitations')
          .values({
            session_id: id,
            user_id: guest,
            source: 'friend',
            status,
            sent_at,
          })
          .returning('id')
          .executeTakeFirstOrThrow();
      const latest = async () =>
        (await query.find(trx, id, as(guest)))!.my_invitation;

      const expired = await invite('expired', '2026-11-10T00:00:00Z');
      await expect(latest()).resolves.toMatchObject({
        id: expired.id,
        status: 'expired',
      });
      const declined = await invite('declined', '2026-11-11T00:00:00Z');
      await expect(latest()).resolves.toMatchObject({
        id: declined.id,
        status: 'declined',
        source: 'friend',
      });

      // An undone decline is pending again, before a later declined one: the
      // join would accept it.
      const later = await invite('declined', '2026-11-11T12:00:00Z');
      const setStatus = (invitation: string, status: string) =>
        trx
          .updateTable('invitations')
          .set({ status })
          .where('id', '=', invitation)
          .execute();
      await setStatus(declined.id, 'pending');
      await expect(latest()).resolves.toMatchObject({ id: declined.id });
      await setStatus(declined.id, 'declined');
      await expect(latest()).resolves.toMatchObject({ id: later.id });

      const pending = await invite('pending', '2026-11-12T00:00:00Z');
      await expect(latest()).resolves.toMatchObject({ id: pending.id });

      await setStatus(pending.id, 'accepted');
      // The latest is accepted: the older declined one doesn't show.
      await expect(latest()).resolves.toBeNull();

      await invite('pending', '2026-11-13T00:00:00Z');
      await trx
        .updateTable('sessions')
        .set({ status: 'cancelled', cancel_reason: 'Rain' })
        .where('id', '=', id)
        .execute();
      await expect(latest()).resolves.toBeNull();
    }));

  it('measures distance_km from the request point, else the home district, and not for ended sessions', () =>
    rolledBack(async (trx) => {
      const area = await fixtureArea(trx);
      const host = await createUser(trx, 'host');
      const me = await createUser(trx, 'myself');
      const id = await insertSession(trx, host, area);
      const distance = async (origin: Viewer['origin']) =>
        (await query.find(trx, id, as(me, origin)))!.distance_km;

      await expect(distance(null)).resolves.toBeNull();
      await trx
        .updateTable('profiles')
        .set({ home_district_code: DISTRICT })
        .where('id', '=', me)
        .execute();
      // Home district centre (0, 90) → pin (0, 90.01).
      await expect(distance(null)).resolves.toBe(1.1);
      await expect(distance({ lat: 0, lng: 90.04 })).resolves.toBe(3.3);

      for (const status of ['finished', 'cancelled', 'rescheduled']) {
        await trx
          .updateTable('sessions')
          .set({
            status,
            cancel_reason: status === 'cancelled' ? 'Rain' : null,
          })
          .where('id', '=', id)
          .execute();
        await expect(distance({ lat: 0, lng: 90.04 })).resolves.toBeNull();
      }
    }));

  it('reads a draft whose start has passed without its times', () =>
    rolledBack(async (trx) => {
      const host = await createUser(trx, 'host');
      const { id } = await trx
        .insertInto('sessions')
        .values({
          host_id: host,
          status: 'draft',
          start_time: '2026-01-01T09:00:00Z',
          end_time: '2026-01-01T11:00:00Z',
          confirmation_deadline: '2026-01-01T08:00:00Z',
        })
        .returning('id')
        .executeTakeFirstOrThrow();

      await expect(query.find(trx, id, as(host))).resolves.toMatchObject({
        status: 'draft',
        start_time: null,
        end_time: null,
        confirmation_deadline: null,
        joined_count: 0,
        my_participation_status: null,
        category: null,
        area: null,
      });
    }));

  describe('listMine', () => {
    // 05:00 UTC on 15 Nov is 12:00 WIB; the Jakarta day began at 17:00 UTC on 14 Nov.
    const todayStart = startOfJakartaDay(new Date('2026-11-15T05:00:00Z'));

    async function list(
      trx: Transaction<Database>,
      userId: string,
      scope: MySessionsScope,
      limit = 50,
    ): Promise<string[]> {
      const ids: string[] = [];
      let cursor: string | undefined;
      do {
        const parsed = mySessionsQuerySchema.parse({
          scope,
          limit: String(limit),
          cursor,
        });
        const rows = await query.listMine(trx, as(userId), scope, todayStart, {
          cursor: parsed.cursor,
          limit: parsed.limit,
        });
        const page = paginate(rows, parsed.limit, (row) => [
          scope === 'drafts' ? row.updated_at_key : row.start_time_key,
          row.id,
        ]);
        ids.push(...page.items.map((s) => s.id));
        cursor = page.nextCursor ?? undefined;
      } while (cursor);
      return ids;
    }

    it('splits hosted, joined and pending sessions at the start of the Jakarta day, and lists drafts by updated_at', () =>
      rolledBack(async (trx) => {
        const area = await fixtureArea(trx);
        const me = await createUser(trx, 'myself');
        const other = await createUser(trx, 'other');
        const at = (start_time: string, extra: SessionOverrides = {}) => ({
          start_time,
          ...extra,
        });

        // 00:30 WIB on 15 Nov: today, so upcoming, although already past.
        const earlyToday = await insertSession(
          trx,
          me,
          area,
          at('2026-11-14T17:30:00Z'),
        );
        // 23:30 WIB on 14 Nov: yesterday.
        const lateYesterday = await insertSession(
          trx,
          me,
          area,
          at('2026-11-14T16:30:00Z', { status: 'finished' }),
        );
        const joined = await insertSession(
          trx,
          other,
          area,
          at('2026-11-20T09:00:00Z'),
        );
        await join(trx, joined, me);
        const pending = await insertSession(
          trx,
          other,
          area,
          at('2026-11-19T09:00:00Z'),
        );
        await askToJoin(trx, pending, me);
        const left = await insertSession(
          trx,
          other,
          area,
          at('2026-11-18T09:00:00Z'),
        );
        await join(trx, left, me, 'left');
        const cancelledJoined = await insertSession(
          trx,
          other,
          area,
          at('2026-11-01T09:00:00Z', {
            status: 'cancelled',
            cancel_reason: 'Rain',
          }),
        );
        await join(trx, cancelledJoined, me);
        // Someone else's session the caller has no part in.
        await insertSession(trx, other, area, at('2026-11-21T09:00:00Z'));
        const olderDraft = await insertSession(trx, me, area, {
          status: 'draft',
          updated_at: '2026-11-10T00:00:00Z',
        });
        const newerDraft = await insertSession(trx, me, area, {
          status: 'draft',
          updated_at: '2026-11-12T00:00:00Z',
        });
        // Other people's drafts never show.
        await insertSession(trx, other, area, { status: 'draft' });

        await expect(list(trx, me, 'upcoming')).resolves.toEqual([
          earlyToday,
          pending,
          joined,
        ]);
        await expect(list(trx, me, 'past')).resolves.toEqual([
          lateYesterday,
          cancelledJoined,
        ]);
        await expect(list(trx, me, 'drafts')).resolves.toEqual([
          newerDraft,
          olderDraft,
        ]);
      }));

    it('pages through equal sort keys without duplicates or gaps', () =>
      rolledBack(async (trx) => {
        const area = await fixtureArea(trx);
        const me = await createUser(trx, 'myself');
        const starts = [
          '2026-11-20T09:00:00.000001Z',
          '2026-11-20T09:00:00Z',
          '2026-11-20T09:00:00Z',
          '2026-11-20T09:00:00Z',
          '2026-11-21T09:00:00Z',
          '2026-11-16T09:00:00Z',
          '2026-11-01T09:00:00Z',
          '2026-11-02T09:00:00Z',
          '2026-11-02T09:00:00Z',
        ];
        for (const start_time of starts)
          await insertSession(trx, me, area, { start_time });
        const drafts = [];
        for (let i = 0; i < 5; i++)
          drafts.push(
            await insertSession(trx, me, area, {
              status: 'draft',
              updated_at: '2026-11-12T00:00:00Z',
            }),
          );

        for (const scope of ['upcoming', 'past', 'drafts'] as const) {
          const all = await list(trx, me, scope);
          for (const limit of [1, 2, 3])
            await expect(list(trx, me, scope, limit)).resolves.toEqual(all);
        }
        await expect(list(trx, me, 'upcoming')).resolves.toHaveLength(6);
        await expect(list(trx, me, 'past')).resolves.toHaveLength(3);
        expect(new Set(await list(trx, me, 'drafts', 2))).toEqual(
          new Set(drafts),
        );
      }));
  });
});

describe('ParticipantQuery', () => {
  const participants = new ParticipantQuery();

  it('lists the host first, then by joined_at, as the caller relates to them', () =>
    rolledBack(async (trx) => {
      const area = await fixtureArea(trx);
      const [host, early, late, me] = await Promise.all(
        ['host', 'early', 'late', 'myself'].map((u) => createUser(trx, u)),
      );
      const id = await insertSession(trx, host, area);
      await join(trx, id, late, 'joined', '2026-11-10T03:00:00Z');
      await join(trx, id, early, 'joined', '2026-11-10T02:00:00Z');
      await befriend(trx, me, early);

      await expect(
        participants.participants(trx, id, me),
      ).resolves.toMatchObject([
        { user: { id: host } },
        { user: { id: early, relationship: 'friends' } },
        { user: { id: late, relationship: 'none' } },
      ]);
      await expect(
        participants.participants(trx, id, host, [late, host]),
      ).resolves.toMatchObject([
        { user: { id: host } },
        { user: { id: late } },
      ]);
    }));

  it('lists pending invitations oldest first with the invited user', () =>
    rolledBack(async (trx) => {
      const area = await fixtureArea(trx);
      const [host, first, second, declined] = await Promise.all(
        ['host', 'first', 'second', 'declined'].map((u) => createUser(trx, u)),
      );
      const id = await insertSession(trx, host, area);
      await befriend(trx, host, second);
      const invite = (user_id: string, status: string, sent_at: string) =>
        trx
          .insertInto('invitations')
          .values({
            session_id: id,
            user_id,
            source: 'friend',
            status,
            sent_at,
          })
          .execute();
      await invite(second, 'pending', '2026-11-12T00:00:00Z');
      await invite(first, 'pending', '2026-11-11T00:00:00Z');
      await invite(declined, 'declined', '2026-11-10T00:00:00Z');

      const invited = await participants.invited(trx, id, host);
      expect(invited.map((i) => [i.user.id, i.user.relationship])).toEqual([
        [first, 'none'],
        [second, 'friends'],
      ]);
      expect(invited[0]).toMatchObject({
        session_id: id,
        source: 'friend',
        status: 'pending',
        user: { username: 'first' },
      });
    }));
});

describe('PgBossJobScheduler', () => {
  const boss = new PgBoss({
    connectionString: process.env.DATABASE_URL!,
    schema: 'pgboss',
  });
  const jobs = new JobsService(boss);
  const scheduler = new PgBossJobScheduler(boss);
  beforeAll(() => jobs.onModuleInit());
  afterAll(() => jobs.beforeApplicationShutdown());

  const jobsOf = (executor: Executor, sessionId: string) =>
    sql<{
      name: string;
      singleton_key: string;
      start_after: Date;
      data: Record<string, string>;
    }>`
      select name, singleton_key, start_after, data from pgboss.job
      where data->>'session_id' = ${sessionId} order by name, singleton_key
    `
      .execute(executor)
      .then((result) => result.rows);

  it('writes the job in the caller’s transaction, so it rolls back with the session', async () => {
    let sessionId = '';
    await rolledBack(async (trx) => {
      const area = await fixtureArea(trx);
      const host = await createUser(trx, 'host');
      sessionId = await insertSession(trx, host, area);
      const deadline = new Date('2026-12-20T08:00:00Z');
      await scheduler.schedule(
        trx,
        'session-confirmation-deadline',
        sessionId,
        deadline,
      );

      await expect(jobsOf(trx, sessionId)).resolves.toEqual([
        {
          name: 'session-confirmation-deadline',
          singleton_key: sessionId,
          start_after: deadline,
          data: { session_id: sessionId, expected_at: deadline.toISOString() },
        },
      ]);
      // Not committed yet: other connections don't see it.
      await expect(jobsOf(db, sessionId)).resolves.toEqual([]);
    });
    await expect(jobsOf(db, sessionId)).resolves.toEqual([]);
  });

  // Without NOTIFY the delivery workers poll every 0.5 s, which was most of
  // the hosted project's egress (jobs.md § Setup).
  it('wakes the queues whose jobs run at once by NOTIFY, on queues created before it too', async () => {
    await sql`
      update pgboss.queue set notify = false
      where name in ('notification-delivery', 'chat-message-push', 'auth-user-delete', 'storage-orphans')
    `.execute(db);
    // pg-boss has started, so this only creates and updates the queues again.
    await jobs.onModuleInit();
    const { rows } = await sql<{ name: string; notify: boolean }>`
      select name, notify from pgboss.queue
      where name in ('notification-delivery', 'chat-message-push', 'auth-user-delete', 'storage-orphans', 'session-start')
      order by name
    `.execute(db);
    expect(rows).toEqual([
      { name: 'auth-user-delete', notify: true },
      { name: 'chat-message-push', notify: true },
      { name: 'notification-delivery', notify: true },
      { name: 'session-start', notify: false },
      { name: 'storage-orphans', notify: true },
    ]);
  });

  // A delivery job that expires while firebase-admin is still retrying is
  // sent again; the hosted queues were created with a 60 s expiry.
  it('applies the delivery and auth-user-delete policies to queues created before them', async () => {
    await sql`
      update pgboss.queue set expire_seconds = 60
      where name in ('notification-delivery', 'chat-message-push')
    `.execute(db);
    await sql`
      update pgboss.queue set retry_limit = 2, retry_delay_max = null
      where name = 'auth-user-delete'
    `.execute(db);
    await jobs.onModuleInit();
    const { rows } = await sql`
      select name, retry_limit, retry_delay, retry_backoff, retry_delay_max, expire_seconds
      from pgboss.queue
      where name in ('notification-delivery', 'chat-message-push', 'auth-user-delete')
      order by name
    `.execute(db);
    const delivery = {
      retry_limit: 3,
      retry_delay: 10,
      retry_backoff: true,
      retry_delay_max: null,
      expire_seconds: 360,
    };
    expect(rows).toEqual([
      {
        name: 'auth-user-delete',
        retry_limit: 18,
        retry_delay: 30,
        retry_backoff: true,
        retry_delay_max: 3600,
        expire_seconds: 60,
      },
      { name: 'chat-message-push', ...delivery },
      { name: 'notification-delivery', ...delivery },
    ]);
  });
});

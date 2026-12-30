import { randomUUID } from 'node:crypto';
import { sql } from 'kysely';
import { ChatsService } from '../../src/chats/chats.service.js';
import { JobScheduler } from '../../src/jobs/job-scheduler.js';
import {
  PushSender,
  type PushMessage,
} from '../../src/notifications/domain/push.js';
import { NotificationsService } from '../../src/notifications/notifications.service.js';
import { SessionJobsService } from '../../src/sessions/session-jobs.service.js';
import {
  app,
  as,
  askToJoin,
  befriend,
  createSession,
  db,
  HOUR,
  invite,
  inviteFriend,
  notificationsOf,
  onboarded,
  participate,
  startApp,
  stopApp,
  times,
  type TestUser,
} from '../harness.js';
import { longest } from './requests.js';
import { fieldsOf, routes } from './routes.js';

/** The jobs of a session, in the order they are due. */
const DUE = [
  'deadline_3h',
  'start_24h',
  'deadline',
  'start',
  'end',
  'attendance',
] as const;
type Job = (typeof DUE)[number];

/**
 * How else the same jobs can run: a retry repeats one, jobs due at one
 * instant come in any order, and after an outage each queue catches up on its
 * own (jobs.md § Idempotency).
 */
const RUNS: Record<string, Job[]> = {
  'each twice': DUE.flatMap((job) => [job, job]),
  'the reminders of one instant the other way round': [
    'start_24h',
    'deadline_3h',
    'deadline',
    'start',
    'attendance',
    'end',
  ],
  'the deadline after the start': [
    'deadline_3h',
    'start_24h',
    'start',
    'deadline',
    'end',
    'attendance',
  ],
  'the deadline last': [
    'deadline_3h',
    'start_24h',
    'start',
    'end',
    'attendance',
    'deadline',
  ],
  'the end first': [
    'deadline_3h',
    'start_24h',
    'end',
    'start',
    'deadline',
    'attendance',
  ],
  'the end before the start': [
    'deadline_3h',
    'start_24h',
    'deadline',
    'end',
    'start',
    'attendance',
  ],
};

const SESSIONS = {
  'at its minimum': { min_participants: 2 },
  'under its minimum': { min_participants: 5 },
  'under its minimum with auto-cancel': {
    min_participants: 5,
    auto_cancel: true,
  },
};

describe('Jobs that run late, twice or out of order (e2e)', () => {
  let host: TestUser;
  let guests: TestUser[];
  const pushed: PushMessage[] = [];

  beforeAll(async () => {
    await startApp([
      PushSender,
      {
        sendEach: (messages: PushMessage[]) => {
          pushed.push(...messages);
          return Promise.resolve(messages.map(() => null));
        },
      },
    ]);
    [host, ...guests] = await Promise.all(
      Array.from({ length: 4 }, () => onboarded()),
    );
  });
  afterAll(stopApp);

  /** A session's outcome after `jobs`: its row, who is in it and who was told what. */
  async function outcome(overrides: object, jobs: readonly Job[]) {
    const at = times(72);
    const start = new Date(at.start_time);
    // `deadline_3h` and `start_24h` are due at the same instant.
    const deadline = new Date(start.getTime() - 21 * HOUR);
    const { id } = await createSession(host, {
      ...at,
      confirmation_deadline: deadline.toISOString(),
      ...overrides,
    });
    const [joined, asking, invited] = guests;
    await participate(id, joined);
    await askToJoin(id, asking);
    await invite(id, invited);

    const service = app.get(SessionJobsService);
    const due = (instant: Date) => ({
      session_id: id,
      expected_at: instant.toISOString(),
    });
    const reminder = (
      kind: 'deadline_3h' | 'start_24h' | 'attendance',
      instant: Date,
    ) => service.reminder({ ...due(instant), kind }, instant);
    const day = new Date(start.getTime() - 24 * HOUR);
    const end = new Date(at.end_time);
    const run: Record<Job, () => Promise<void>> = {
      deadline_3h: () => reminder('deadline_3h', day),
      start_24h: () => reminder('start_24h', day),
      deadline: () => service.confirmationDeadline(due(deadline)),
      start: () => service.start(due(start)),
      end: () => service.end(due(end)),
      attendance: () => reminder('attendance', end),
    };
    for (const job of jobs) await run[job]();

    const { rows } = await sql`
      select s.status, s.cancel_reason,
        (select status from join_requests where session_id = s.id) as request,
        (select status from invitations where session_id = s.id) as invitation
      from sessions s where s.id = ${id}`.execute(db);
    const told = await notificationsOf(id);
    return {
      ...(rows[0] as object),
      told: told
        .filter(({ user_id }) => [host.id, joined.id].includes(user_id))
        // Moot once the session is cancelled, which the host is told.
        .filter(({ type }) => type !== 'under_minimum')
        .map(({ user_id, type, content }) => `${user_id} ${type} ${content}`)
        .sort(),
      // That it wasn't accepted, or that the session was cancelled.
      answers: told.filter(({ user_id }) => user_id === asking.id).length,
      alerts: told.filter(({ type }) => type === 'under_minimum').length > 1,
    };
  }

  describe.each(Object.entries(SESSIONS))('a session %s', (_, overrides) => {
    let expected: Awaited<ReturnType<typeof outcome>>;
    beforeAll(async () => {
      expected = await outcome(overrides, DUE);
    });

    it.each(Object.entries(RUNS))('ends the same with %s', async (_, jobs) => {
      expect(await outcome(overrides, jobs)).toEqual(expected);
    });
  });

  it('fits every push in the 4,096 bytes FCM takes, however long its texts', async () => {
    const text = (route: string, field: string) =>
      longest(
        fieldsOf(routes(app).find((r) => `${r.verb} ${r.path}` === route)!)[
          field
        ],
      );
    const sender = await onboarded({ name: text('post /v1/me', 'name') });
    const reader = await onboarded();
    await as(reader).put('/v1/me/device-token', { token: reader.id });
    await befriend(sender, reader);
    const { body: group } = await as(sender)
      .post('/v1/chats', {
        type: 'group',
        name: text('post /v1/chats', 'name'),
        member_ids: [reader.id],
      })
      .expect(201);
    const { body: message } = await as(sender)
      .post(`/v1/chats/${group.id}/messages`, {
        id: randomUUID(),
        // The most Message takes (chats.md § POST /chats/{id}/messages).
        content: '€'.repeat(4_000),
      })
      .expect(201);
    const session = await createSession(sender, {
      name: text('post /v1/sessions', 'name'),
    });
    await inviteFriend(sender, session.id, reader);
    await participate(session.id, reader);
    await as(sender)
      .post(`/v1/sessions/${session.id}/cancel`, {
        reason: text('post /v1/sessions/:id/cancel', 'reason'),
      })
      .expect(200);

    pushed.length = 0;
    await app.get(ChatsService).pushMessage({ message_id: message.id });
    const told = await db
      .selectFrom('notifications')
      .select('id')
      .where('user_id', '=', reader.id)
      .execute();
    for (const { id } of told)
      await app.get(NotificationsService).deliver({ notification_id: id });
    const sizes = pushed
      .filter(({ token }) => token === reader.id)
      .map((push) =>
        Buffer.byteLength(JSON.stringify({ ...push, token: undefined })),
      );
    // The message, the invitation and the cancellation; a worker may add its own.
    expect(sizes.length).toBeGreaterThanOrEqual(3);
    expect(Math.max(...sizes)).toBeLessThanOrEqual(4_096);
  });

  it('delivers a burst at once, not one job a poll', async () => {
    const ids = Array.from({ length: 150 }, () => randomUUID());
    await db
      .transaction()
      .execute((trx) => app.get(JobScheduler).deliverNotifications(trx, ids));
    await vi.waitFor(
      async () => {
        const { rows } = await sql`
          select 1 from pgboss.job where state <> 'completed'
            and data->>'notification_id' = any(${ids})`.execute(db);
        expect(rows).toHaveLength(0);
      },
      { timeout: 5_000, interval: 50 },
    );
  });
});

import { ConfigService } from '@nestjs/config';
import { close, getClient } from '@sentry/nestjs';
import { sql } from 'kysely';
import { randomUUID } from 'node:crypto';
import type request from 'supertest';
import { initErrorTracking } from '../src/common/error-tracking.js';
import type { AppConfigService } from '../src/config/env.js';
import type { Executor } from '../src/database/executor.js';
import type { AccountWithdrawalData } from '../src/jobs/job-scheduler.js';
import { SafetyService } from '../src/safety/safety.service.js';
import { AuthAdmin } from '../src/users/domain/auth-admin.js';
import { UsersService } from '../src/users/users.service.js';
import {
  app,
  as,
  askToJoin,
  befriend,
  code,
  createSession,
  db,
  HOUR,
  invite,
  onboarded,
  pair,
  roomOf,
  SECRET_KEY,
  softDelete,
  startApp,
  stopApp,
  SUPABASE_URL,
  type TestUser,
  untilBlockedBy,
} from './harness.js';

describe('Blocks and reports (e2e)', () => {
  let safety: SafetyService;
  let usersService: UsersService;

  /** Closes the report as a review that found nothing. */
  const closeReport = (executor: Executor, id: string) =>
    executor
      .with('decision', (qb) =>
        qb
          .insertInto('moderation_decisions')
          .columns(['offender_id', 'decision', 'is_strike'])
          .expression((eb) =>
            eb
              .selectFrom('reports')
              .select([
                'offender_id',
                sql.lit('none').as('decision'),
                sql.lit(false).as('is_strike'),
              ])
              .where('id', '=', id),
          )
          .returning('id'),
      )
      .updateTable('reports')
      .set((eb) => ({
        status: 'reviewed',
        decision_id: eb.selectFrom('decision').select('id'),
      }))
      .where('id', '=', id)
      .execute();

  const statusIn =
    (table: 'participations' | 'join_requests') =>
    (sessionId: string, user: TestUser) =>
      db
        .selectFrom(table)
        .select('status')
        .where('session_id', '=', sessionId)
        .where('user_id', '=', user.id)
        .executeTakeFirst()
        .then((row) => row?.status ?? null);
  const participation = statusIn('participations');
  const joinRequest = statusIn('join_requests');

  const invitation = (sessionId: string, user: TestUser) =>
    db
      .selectFrom('invitations')
      .select('status')
      .where('session_id', '=', sessionId)
      .where('user_id', '=', user.id)
      .executeTakeFirst()
      .then((i) => i?.status ?? null);

  const blocks = (blocker: TestUser) =>
    db
      .selectFrom('blocks')
      .select('blocked_id')
      .where('blocker_id', '=', blocker.id)
      .execute()
      .then((rows) => rows.map((r) => r.blocked_id));

  beforeAll(async () => {
    await startApp();
    safety = app.get(SafetyService);
    usersService = app.get(UsersService);
  });

  afterAll(stopApp);

  describe('POST /blocks', () => {
    it('blocks silently, removing the friendship, invitations and pending requests between the two', async () => {
      const caller = await onboarded();
      const target = await onboarded({ name: 'Bima' });
      const other = await onboarded();
      await befriend(target, caller);

      // The caller's sessions: the target's request, invitation and spot.
      const requested = await createSession(caller);
      await askToJoin(requested.id, target);
      const invited = await createSession(caller);
      await invite(invited.id, target);
      const joined = await createSession(caller);
      await as(target).post(`/v1/sessions/${joined.id}/join`).expect(200);
      // The target's sessions: the caller's request and invitation.
      const theirs = await createSession(target);
      await askToJoin(theirs.id, caller);
      const theirInvite = await createSession(target);
      await invite(theirInvite.id, caller);
      // Someone else's session is untouched.
      const elsewhere = await createSession(other);
      await askToJoin(elsewhere.id, target);
      await invite(elsewhere.id, caller);
      const notifications = await db
        .selectFrom('notifications')
        .select(sql<number>`count(*)::int`.as('n'))
        .where('user_id', 'in', [caller.id, target.id])
        .executeTakeFirstOrThrow();

      const { body } = await as(caller)
        .post('/v1/blocks', { user_id: target.id })
        .expect(201);
      expect(body).toEqual({
        user: {
          id: target.id,
          username: target.username,
          name: 'Bima',
          photo_path: null,
          photo_url: null,
          relationship: 'blocked',
        },
        created_at: expect.any(String),
      });

      expect(await blocks(caller)).toEqual([target.id]);
      expect(await pair(caller, target)).toEqual([]);
      expect(await joinRequest(requested.id, target)).toBe('rejected');
      expect(await invitation(invited.id, target)).toBe('expired');
      expect(await participation(joined.id, target)).toBe('joined');
      expect(await joinRequest(theirs.id, caller)).toBeNull();
      expect(await invitation(theirInvite.id, caller)).toBe('expired');
      expect(await joinRequest(elsewhere.id, target)).toBe('pending');
      expect(await invitation(elsewhere.id, caller)).toBe('pending');
      // The session chat stays shared.
      const member = await db
        .selectFrom('chat_members as m')
        .innerJoin('chat_rooms as r', 'r.id', 'm.chat_room_id')
        .select('m.user_id')
        .where('r.session_id', '=', joined.id)
        .where('m.user_id', '=', target.id)
        .executeTakeFirst();
      expect(member).toBeDefined();
      // Nobody is notified.
      expect(
        await db
          .selectFrom('notifications')
          .select(sql<number>`count(*)::int`.as('n'))
          .where('user_id', 'in', [caller.id, target.id])
          .executeTakeFirstOrThrow(),
      ).toEqual(notifications);

      // A repeat is 200 with the same block, and runs no effects.
      const again = await createSession(caller);
      await askToJoin(again.id, target);
      const { body: repeat } = await as(caller)
        .post('/v1/blocks', { user_id: target.id })
        .expect(200);
      expect(repeat).toEqual(body);
      expect(await joinRequest(again.id, target)).toBe('pending');

      // Unblocking brings nothing back, and repeats as 204.
      await as(caller).delete(`/v1/blocks/${target.id}`).expect(204);
      await as(caller).delete(`/v1/blocks/${target.id}`).expect(204);
      expect(await blocks(caller)).toEqual([]);
      expect(await pair(caller, target)).toEqual([]);
      expect(await joinRequest(requested.id, target)).toBe('rejected');
      expect(await invitation(invited.id, target)).toBe('expired');
      expect(await joinRequest(theirs.id, caller)).toBeNull();
    });

    it('does not bring a declined invitation back to life after an unblock', async () => {
      const host = await onboarded();
      const guest = await onboarded();
      const session = await createSession(host);
      await invite(session.id, guest);
      const { id } = await db
        .updateTable('invitations')
        .set({ status: 'declined' })
        .where('session_id', '=', session.id)
        .returning('id')
        .executeTakeFirstOrThrow();

      await as(host).post('/v1/blocks', { user_id: guest.id }).expect(201);
      await as(host).delete(`/v1/blocks/${guest.id}`).expect(204);

      await as(guest)
        .patch(`/v1/invitations/${id}`, { status: 'accepted' })
        .expect(409)
        .expect(code('INVALID_TRANSITION'));
      expect(await participation(session.id, guest)).toBeNull();
    });

    it('keeps the session visible to a joined participant across a block either way, until they leave', async () => {
      const host = await onboarded();
      const blockedByHost = await onboarded();
      const blockingHost = await onboarded();
      const outsider = await onboarded();
      const session = await createSession(host);
      for (const user of [blockedByHost, blockingHost])
        await as(user).post(`/v1/sessions/${session.id}/join`).expect(200);
      for (const user of [blockedByHost, outsider])
        await as(host).post('/v1/blocks', { user_id: user.id }).expect(201);
      await as(blockingHost)
        .post('/v1/blocks', { user_id: host.id })
        .expect(201);

      for (const user of [blockedByHost, blockingHost]) {
        const { body } = await as(user)
          .get(`/v1/sessions/${session.id}`)
          .expect(200);
        expect(body.my_participation_status).toBe('joined');
        const { body: mine } = await as(user)
          .get('/v1/me/sessions?scope=upcoming')
          .expect(200);
        expect(mine.items.map((s: { id: string }) => s.id)).toContain(
          session.id,
        );
      }
      // Not joined: the block hides it, and joining stays refused.
      await as(outsider).get(`/v1/sessions/${session.id}`).expect(404);
      await as(outsider)
        .post(`/v1/sessions/${session.id}/join`)
        .expect(404)
        .expect(code('NOT_FOUND'));

      const { body: left } = await as(blockedByHost)
        .post(`/v1/sessions/${session.id}/leave`, { reason: 'Blocked.' })
        .expect(200);
      expect(left.my_participation_status).toBe('left');
      expect(await participation(session.id, blockedByHost)).toBe('left');
      await as(blockedByHost).get(`/v1/sessions/${session.id}`).expect(404);
    });

    it('lets a blocked user block the blocker back, one block per direction', async () => {
      const a = await onboarded();
      const b = await onboarded();
      await as(a).post('/v1/blocks', { user_id: b.id }).expect(201);
      await as(b).post('/v1/blocks', { user_id: a.id }).expect(201);
      expect(await blocks(a)).toEqual([b.id]);
      expect(await blocks(b)).toEqual([a.id]);
      await as(b).delete(`/v1/blocks/${a.id}`).expect(204);
      expect(await blocks(a)).toEqual([b.id]);
    });

    it('refuses the caller, unknown and deleted users, and bad bodies', async () => {
      const caller = await onboarded();
      // UUIDs are case-insensitive: the API lowercases them.
      for (const id of [caller.id, caller.id.toUpperCase()])
        await as(caller)
          .post('/v1/blocks', { user_id: id })
          .expect(400)
          .expect(code('VALIDATION_FAILED'));
      const deleted = await onboarded();
      await softDelete(deleted);
      for (const id of [randomUUID(), deleted.id])
        await as(caller)
          .post('/v1/blocks', { user_id: id })
          .expect(404)
          .expect(code('NOT_FOUND'));
      for (const body of [
        {},
        { user_id: 'nope' },
        { user_id: deleted.id, x: 1 },
      ])
        await as(caller)
          .post('/v1/blocks', body)
          .expect(400)
          .expect(code('VALIDATION_FAILED'));
      expect(await blocks(caller)).toEqual([]);
    });

    it.each([
      ['an invitation', 'invitations', 'expired'],
      ['a join request', 'join_requests', 'rejected'],
    ] as const)(
      'releases %s that commits while the block waits for the session',
      async (_what, table, released) => {
        const caller = await onboarded();
        const target = await onboarded();
        const session = await createSession(caller);
        let response!: Promise<request.Response>;
        // A join or invitation in progress holds the session lock, and its
        // row isn't committed yet.
        await db.transaction().execute(async (trx) => {
          await trx
            .selectFrom('sessions')
            .select('id')
            .where('id', '=', session.id)
            .forUpdate()
            .execute();
          if (table === 'invitations')
            await trx
              .insertInto('invitations')
              .values({
                session_id: session.id,
                user_id: target.id,
                source: 'friend',
                status: 'pending',
              })
              .execute();
          else
            await trx
              .insertInto('join_requests')
              .values({
                session_id: session.id,
                user_id: target.id,
                status: 'pending',
                requested_at: new Date(),
              })
              .execute();
          response = as(caller)
            .post('/v1/blocks', { user_id: target.id })
            .then((r) => r);
          await untilBlockedBy(trx);
        });

        expect((await response).status).toBe(201);
        const row = await db
          .selectFrom(table)
          .select('status')
          .where('session_id', '=', session.id)
          .where('user_id', '=', target.id)
          .executeTakeFirstOrThrow();
        expect(row.status).toBe(released);
      },
    );

    it('leaves no friendship when a friend request and a block of the pair race', async () => {
      const results = await Promise.all(
        Array.from({ length: 4 }, async (_, i) => {
          const blocker = await onboarded();
          const blocked = await onboarded();
          // Alternate who sends the request: the blocker or the blocked user.
          const [from, to] = i % 2 ? [blocker, blocked] : [blocked, blocker];
          const [friend, block] = await Promise.all([
            as(from).post('/v1/friends', { user_id: to.id }),
            as(blocker).post('/v1/blocks', { user_id: blocked.id }),
          ]);
          return {
            friend: friend.status,
            block: block.status,
            rows: await pair(blocker, blocked),
          };
        }),
      );
      for (const r of results) {
        expect([201, 404]).toContain(r.friend);
        expect(r.block).toBe(201);
        expect(r.rows).toEqual([]);
      }
    });
  });

  describe('GET /blocks', () => {
    it('lists the caller’s blocks newest first, page by page, deleted profiles included', async () => {
      const caller = await onboarded();
      const first = await onboarded();
      const second = await onboarded();
      const third = await onboarded();
      for (const user of [first, second, third])
        await as(caller).post('/v1/blocks', { user_id: user.id }).expect(201);
      await softDelete(first);
      // Someone else's block isn't listed.
      await as(third).post('/v1/blocks', { user_id: caller.id }).expect(201);

      const page1 = await as(caller).get('/v1/blocks?limit=2').expect(200);
      expect(
        page1.body.items.map((i: { user: { id: string } }) => i.user.id),
      ).toEqual([third.id, second.id]);
      expect(page1.body.items[0]).toEqual({
        user: expect.objectContaining({
          id: third.id,
          relationship: 'blocked',
        }),
        created_at: expect.any(String),
      });
      expect(page1.body.next_cursor).toEqual(expect.any(String));
      const page2 = await as(caller)
        .get(`/v1/blocks?limit=2&cursor=${page1.body.next_cursor}`)
        .expect(200);
      expect(
        page2.body.items.map((i: { user: { id: string } }) => i.user.id),
      ).toEqual([first.id]);
      expect(page2.body.next_cursor).toBeNull();

      for (const query of ['cursor=nope', 'limit=0', 'x=1'])
        await as(caller)
          .get(`/v1/blocks?${query}`)
          .expect(400)
          .expect(code('VALIDATION_FAILED'));
    });
  });

  /** The caller's reports, oldest first. */
  const reportsOf = (caller: TestUser) =>
    db
      .selectFrom('reports')
      .selectAll()
      .where('reporter_id', '=', caller.id)
      .orderBy('created_at')
      .execute();

  describe('POST /reports', () => {
    it('reports a visible session, and a repeat while pending leaves it unchanged', async () => {
      const caller = await onboarded();
      const host = await onboarded();
      const session = await createSession(host);

      await as(caller)
        .post('/v1/reports', {
          session_id: session.id,
          reason: 'misleading_or_fake',
          details: "The venue doesn't exist.",
          hide_session: true,
        })
        .expect(204);
      const reports = await reportsOf(caller);
      expect(reports).toMatchObject([
        {
          session_id: session.id,
          message_id: null,
          user_id: null,
          reason: 'misleading_or_fake',
          details: "The venue doesn't exist.",
          hide_session: true,
          status: 'pending',
        },
      ]);

      await as(caller)
        .post('/v1/reports', {
          session_id: session.id,
          reason: 'spam_or_advertising',
        })
        .expect(204);
      expect(await reportsOf(caller)).toEqual(reports);

      // Once reviewed, the same target can be reported again.
      await closeReport(db, reports[0].id);
      await as(caller)
        .post('/v1/reports', {
          session_id: session.id,
          reason: 'wrong_category',
        })
        .expect(204);
      expect(await reportsOf(caller)).toMatchObject([
        { id: reports[0].id },
        { reason: 'wrong_category', details: null, hide_session: false },
      ]);
    });

    // A report used to wait until someone happened to run list-reports.
    it('tells the team of a new report through Sentry, at most once a minute', async () => {
      const caller = await onboarded();
      const [first, second, third] = await Promise.all([
        onboarded(),
        onboarded(),
        onboarded(),
      ]);
      const file = (user: TestUser) =>
        as(caller)
          .post('/v1/reports', {
            user_id: user.id,
            reason: 'harassment_or_unsafe_behaviour',
            details: 'Followed me home.',
          })
          .expect(204);
      // Port 9 of the loopback address: nothing is listening.
      initErrorTracking(
        new ConfigService({
          SENTRY_DSN: 'http://key@127.0.0.1:9/1',
        }) as AppConfigService,
      );
      const events: object[] = [];
      getClient()!.on('beforeSendEvent', (event) => {
        events.push({
          message: event.exception!.values![0].value,
          fingerprint: event.fingerprint,
        });
      });
      const event = (id: string) => ({
        message: `Report ${id} is waiting for review`,
        fingerprint: ['report', id],
      });

      vi.useFakeTimers({ toFake: ['Date'] });
      try {
        // Past the minute of the other tests' reports.
        vi.setSystemTime(Date.now() + 2 * 60_000);
        await file(first);
        // A repeat isn't new, and the next one is within the minute.
        await file(first);
        await file(second);
        vi.setSystemTime(Date.now() + 61_000);
        await file(first);
        await file(third);
      } finally {
        vi.useRealTimers();
        await close(500);
      }
      const reports = await reportsOf(caller);
      const idFor = (user: TestUser) =>
        reports.find((r) => r.user_id === user.id)!.id;
      expect(events).toEqual([event(idFor(first)), event(idFor(third))]);
    });

    it('hides the session on a repeat report, and a later one without it keeps it hidden', async () => {
      const caller = await onboarded();
      const session = await createSession(await onboarded());
      const file = async (extra: object) => {
        await as(caller)
          .post('/v1/reports', {
            session_id: session.id,
            reason: 'something_else',
            ...extra,
          })
          .expect(204);
        return (await reportsOf(caller)).map((r) => r.hide_session);
      };
      expect(await file({})).toEqual([false]);
      expect(await file({ hide_session: true })).toEqual([true]);
      expect(await file({})).toEqual([true]);
    });

    it('settles simultaneous reports of one target on one report', async () => {
      const caller = await onboarded();
      const host = await onboarded();
      const session = await createSession(host);
      await Promise.all(
        [0, 1, 2].map(() =>
          as(caller)
            .post('/v1/reports', {
              session_id: session.id,
              reason: 'something_else',
            })
            .expect(204),
        ),
      );
      expect(await reportsOf(caller)).toHaveLength(1);
    });

    it('answers 404 for sessions the caller may not see', async () => {
      const caller = await onboarded();
      const host = await onboarded();
      const blocker = await onboarded();
      const blocked = await onboarded();
      const { body: draft } = await as(host)
        .post('/v1/sessions', {
          id: randomUUID(),
          status: 'draft',
          name: 'Draft',
        })
        .expect(201);
      const byBlocker = await createSession(blocker);
      const byBlocked = await createSession(blocked);
      await as(blocker).post('/v1/blocks', { user_id: caller.id }).expect(201);
      await as(caller).post('/v1/blocks', { user_id: blocked.id }).expect(201);
      for (const id of [draft.id, byBlocker.id, byBlocked.id, randomUUID()])
        await as(caller)
          .post('/v1/reports', { session_id: id, reason: 'something_else' })
          .expect(404)
          .expect(code('NOT_FOUND'));
    });

    it('refuses a session the caller hosts, on session_id', async () => {
      const host = await onboarded();
      const { body: draft } = await as(host)
        .post('/v1/sessions', {
          id: randomUUID(),
          status: 'draft',
          name: 'Draft',
        })
        .expect(201);
      const session = await createSession(host);
      for (const id of [draft.id, session.id]) {
        const { body } = await as(host)
          .post('/v1/reports', { session_id: id, reason: 'something_else' })
          .expect(400)
          .expect(code('VALIDATION_FAILED'));
        expect(body.issues).toEqual([
          expect.objectContaining({ path: ['session_id'] }),
        ]);
      }
    });

    it('reports users the caller may see, including one the caller blocked', async () => {
      const caller = await onboarded();
      const user = await onboarded();
      const blockedByCaller = await onboarded();
      const blocker = await onboarded();
      const deleted = await onboarded();
      await softDelete(deleted);
      await as(caller)
        .post('/v1/blocks', { user_id: blockedByCaller.id })
        .expect(201);
      await as(blocker).post('/v1/blocks', { user_id: caller.id }).expect(201);

      for (const target of [user, blockedByCaller])
        await as(caller)
          .post('/v1/reports', {
            user_id: target.id,
            reason: 'asked_for_more_than_listed_fee',
          })
          .expect(204);
      for (const id of [blocker.id, deleted.id, randomUUID()])
        await as(caller)
          .post('/v1/reports', { user_id: id, reason: 'something_else' })
          .expect(404)
          .expect(code('NOT_FOUND'));
      for (const id of [caller.id, caller.id.toUpperCase()]) {
        const { body } = await as(caller)
          .post('/v1/reports', { user_id: id, reason: 'something_else' })
          .expect(400)
          .expect(code('VALIDATION_FAILED'));
        expect(body.issues).toEqual([
          expect.objectContaining({ path: ['user_id'] }),
        ]);
      }
    });

    it('with block_user, blocks the user too, also on a repeat report', async () => {
      const caller = await onboarded();
      const user = await onboarded();
      await befriend(caller, user);
      const session = await createSession(caller);
      await askToJoin(session.id, user);

      await as(caller)
        .post('/v1/reports', {
          user_id: user.id,
          reason: 'harassment_or_unsafe_behaviour',
        })
        .expect(204);
      expect(await blocks(caller)).toEqual([]);

      await as(caller)
        .post('/v1/reports', {
          user_id: user.id,
          reason: 'something_else',
          block_user: true,
        })
        .expect(204);
      expect(await reportsOf(caller)).toMatchObject([
        { user_id: user.id, reason: 'harassment_or_unsafe_behaviour' },
      ]);
      expect(await blocks(caller)).toEqual([user.id]);
      expect(await pair(caller, user)).toEqual([]);
      expect(await joinRequest(session.id, user)).toBe('rejected');

      // A new report with block_user on a user already blocked.
      const other = await onboarded();
      await as(caller)
        .post('/v1/reports', {
          user_id: other.id,
          reason: 'misleading_session_details',
          block_user: true,
        })
        .expect(204);
      expect(await reportsOf(caller)).toMatchObject([
        { user_id: user.id },
        { user_id: other.id },
      ]);
      expect((await blocks(caller)).sort()).toEqual([user.id, other.id].sort());
      await as(caller)
        .post('/v1/reports', {
          user_id: other.id,
          reason: 'something_else',
          block_user: true,
        })
        .expect(204);
      expect(await blocks(caller)).toHaveLength(2);
    });

    it('reports a message in a room the caller belongs to, not their own', async () => {
      const host = await onboarded();
      const sender = await onboarded();
      const outsider = await onboarded();
      const session = await createSession(host);
      await as(sender).post(`/v1/sessions/${session.id}/join`).expect(200);
      const room = await db
        .selectFrom('chat_rooms')
        .select('id')
        .where('session_id', '=', session.id)
        .executeTakeFirstOrThrow();
      const message = await db
        .insertInto('messages')
        .values({
          id: randomUUID(),
          chat_room_id: room.id,
          sender_id: sender.id,
          content: 'Transfer me first',
        })
        .returning('id')
        .executeTakeFirstOrThrow();

      await as(host)
        .post('/v1/reports', {
          message_id: message.id,
          reason: 'asks_for_personal_or_payment_details',
        })
        .expect(204);
      expect(await reportsOf(host)).toMatchObject([
        {
          message_id: message.id,
          message_content: 'Transfer me first',
          session_id: null,
          user_id: null,
        },
      ]);
      // The report keeps the text it was made on (social.md § POST /reports).
      await as(sender)
        .patch(`/v1/chats/${room.id}/messages/${message.id}`, {
          content: 'See you there',
        })
        .expect(200);
      expect(await reportsOf(host)).toMatchObject([
        { message_content: 'Transfer me first' },
      ]);
      for (const [caller, id] of [
        [outsider, message.id],
        [host, randomUUID()],
      ] as const)
        await as(caller)
          .post('/v1/reports', { message_id: id, reason: 'spam_or_scam' })
          .expect(404)
          .expect(code('NOT_FOUND'));
      const { body: own } = await as(sender)
        .post('/v1/reports', { message_id: message.id, reason: 'spam_or_scam' })
        .expect(400)
        .expect(code('VALIDATION_FAILED'));
      expect(own.issues).toEqual([
        expect.objectContaining({ path: ['message_id'] }),
      ]);
    });

    it('answers 404 for system lines and unsent messages', async () => {
      const host = await onboarded();
      const sender = await onboarded();
      const session = await createSession(host);
      await as(sender).post(`/v1/sessions/${session.id}/join`).expect(200);
      const room = await db
        .selectFrom('chat_rooms')
        .select('id')
        .where('session_id', '=', session.id)
        .executeTakeFirstOrThrow();
      const joined = await db
        .selectFrom('messages')
        .select('id')
        .where('chat_room_id', '=', room.id)
        .where('event', '=', 'joined_session')
        .executeTakeFirstOrThrow();
      const id = randomUUID();
      await as(sender)
        .post(`/v1/chats/${room.id}/messages`, { id, content: 'Transfer me' })
        .expect(201);
      await as(sender)
        .delete(`/v1/chats/${room.id}/messages/${id}`)
        .expect(204);
      for (const messageId of [joined.id, id])
        await as(host)
          .post('/v1/reports', {
            message_id: messageId,
            reason: 'spam_or_scam',
          })
          .expect(404)
          .expect(code('NOT_FOUND'));
    });

    it('validates the target, reason, details and options', async () => {
      const caller = await onboarded();
      const user = await onboarded();
      const session = await createSession(user);
      const id = randomUUID();
      const cases: [object, PropertyKey[]][] = [
        [{ reason: 'something_else' }, []],
        [
          {
            session_id: session.id,
            user_id: user.id,
            reason: 'something_else',
          },
          ['user_id'],
        ],
        [{ session_id: session.id, reason: 'spam_or_scam' }, ['reason']],
        [{ user_id: user.id, reason: 'wrong_category' }, ['reason']],
        [{ user_id: user.id }, ['reason']],
        [
          {
            session_id: session.id,
            reason: 'something_else',
            details: 'x'.repeat(501),
          },
          ['details'],
        ],
        [
          { session_id: session.id, reason: 'something_else', details: '   ' },
          ['details'],
        ],
        [
          { user_id: user.id, reason: 'something_else', hide_session: true },
          ['hide_session'],
        ],
        [
          {
            session_id: session.id,
            reason: 'something_else',
            block_user: true,
          },
          ['block_user'],
        ],
        [
          { message_id: id, reason: 'spam_or_scam', block_user: true },
          ['block_user'],
        ],
        [{ user_id: 'nope', reason: 'something_else' }, ['user_id']],
        [{ user_id: user.id, reason: 'something_else', x: 1 }, []],
      ];
      for (const [body, path] of cases) {
        const res = await as(caller)
          .post('/v1/reports', body)
          .expect(400)
          .expect(code('VALIDATION_FAILED'));
        expect(res.body.issues).toContainEqual(
          expect.objectContaining({ path }),
        );
      }
      // details at the limit is fine once trimmed, and is stored trimmed.
      await as(caller)
        .post('/v1/reports', {
          session_id: session.id,
          reason: 'something_else',
          details: ` ${'x'.repeat(500)}\n`,
        })
        .expect(204);
      expect(await reportsOf(caller)).toMatchObject([
        { details: 'x'.repeat(500) },
      ]);
    });
  });

  describe('reviewing a report (cli.ts review-report)', () => {
    const fileReport = async (
      caller: TestUser,
      target: object,
      reason = 'something_else',
    ) => {
      await as(caller)
        .post('/v1/reports', { ...target, reason })
        .expect(204);
      return (await reportsOf(caller)).at(-1)!.id;
    };

    const noticesOf = (user: TestUser) =>
      db
        .selectFrom('notifications')
        .select(['type', 'session_id', 'actor_id', 'content'])
        .where('user_id', '=', user.id)
        .orderBy('sent_at')
        // Notices of one transaction have the same `sent_at`.
        .orderBy('type')
        .execute();

    const reportRow = (id: string) =>
      db
        .selectFrom('reports as r')
        .leftJoin('moderation_decisions as d', 'd.id', 'r.decision_id')
        .select(['r.status', 'd.id as decision_id', 'd.decision'])
        .where('r.id', '=', id)
        .executeTakeFirstOrThrow();

    const profileOf = (user: TestUser) =>
      db
        .selectFrom('profiles')
        .select(['username', 'deleted_at'])
        .where('id', '=', user.id)
        .executeTakeFirstOrThrow();

    /** Whether each decision on the user is a strike, oldest first. */
    const strikesOf = async (user: TestUser) =>
      (
        await db
          .selectFrom('moderation_decisions')
          .select('is_strike')
          .where('offender_id', '=', user.id)
          .orderBy('decided_at')
          .execute()
      ).map((d) => d.is_strike);

    const sessionRow = (id: string) =>
      db
        .selectFrom('sessions')
        .select(['status', 'cancel_reason'])
        .where('id', '=', id)
        .executeTakeFirstOrThrow();

    it('closes every pending report on the target with none and notifies each reporter once', async () => {
      const first = await onboarded();
      const second = await onboarded();
      const user = await onboarded();
      const other = await onboarded();
      const id = await fileReport(first, { user_id: user.id });
      const sibling = await fileReport(second, { user_id: user.id });
      const elsewhere = await fileReport(first, { user_id: other.id });

      await expect(safety.reviewReport(id, { type: 'none' })).resolves.toEqual({
        outcome: 'reviewed',
        closed: 2,
        offenderDeleted: false,
      });
      // One decision closes both.
      const closed = await reportRow(id);
      expect(closed).toEqual({
        status: 'reviewed',
        decision_id: expect.any(String),
        decision: 'none',
      });
      expect(await reportRow(sibling)).toEqual(closed);
      expect(await reportRow(elsewhere)).toMatchObject({
        status: 'pending',
        decision: null,
      });
      for (const reporter of [first, second])
        await expect(noticesOf(reporter)).resolves.toEqual([
          {
            type: 'report_reviewed',
            session_id: null,
            actor_id: null,
            content: "We've reviewed your report.",
          },
        ]);
      await expect(noticesOf(user)).resolves.toEqual([]);
      await expect(strikesOf(user)).resolves.toEqual([false]);
      expect((await safety.showReport(id))!.report.strike_count).toBe(0);

      await expect(
        safety.reviewReport(sibling, { type: 'warn' }),
      ).resolves.toEqual({ outcome: 'already_reviewed' });
      await expect(noticesOf(second)).resolves.toHaveLength(1);
      await expect(noticesOf(user)).resolves.toEqual([]);
      await expect(
        safety.reviewReport(randomUUID(), { type: 'none' }),
      ).resolves.toEqual({ outcome: 'not_found' });
    });

    it('reviews a deleted reporter’s report without a notice', async () => {
      const caller = await onboarded();
      const user = await onboarded();
      const id = await fileReport(caller, { user_id: user.id });
      await softDelete(caller);

      await expect(
        safety.reviewReport(id, { type: 'none' }),
      ).resolves.toMatchObject({ outcome: 'reviewed', closed: 1 });
      expect((await reportRow(id)).status).toBe('reviewed');
      await expect(noticesOf(caller)).resolves.toEqual([]);
    });

    it('removes a warned message and its pin, adds a strike and warns its sender', async () => {
      const host = await onboarded();
      const sender = await onboarded();
      const session = await createSession(host);
      await as(sender).post(`/v1/sessions/${session.id}/join`).expect(200);
      const room = await roomOf(session.id);
      const messageId = randomUUID();
      await as(sender)
        .post(`/v1/chats/${room.id}/messages`, {
          id: messageId,
          content: 'Transfer me first',
        })
        .expect(201);
      await db
        .insertInto('message_attachments')
        .values({
          message_id: messageId,
          position: 0,
          file_path: `${room.id}/${messageId}/photo.jpg`,
          media_type: 'photo',
        })
        .execute();
      await db
        .updateTable('chat_rooms')
        .set({ pinned_message_id: messageId })
        .where('id', '=', room.id)
        .execute();
      const id = await fileReport(
        host,
        { message_id: messageId },
        'spam_or_scam',
      );

      await expect(safety.reviewReport(id, { type: 'warn' })).resolves.toEqual({
        outcome: 'reviewed',
        closed: 1,
        offenderDeleted: false,
      });
      expect(
        await db
          .selectFrom('messages')
          .select(['content', 'unsent_at', 'is_removed'])
          .where('id', '=', messageId)
          .executeTakeFirstOrThrow(),
      ).toEqual({
        content: null,
        unsent_at: expect.any(Date),
        is_removed: true,
      });
      // The chat and the chat list both say who took it away.
      const { body: history } = await as(host)
        .get(`/v1/chats/${room.id}/messages`)
        .expect(200);
      expect(
        history.items.find((m: { id: string }) => m.id === messageId),
      ).toMatchObject({ content: null, is_removed: true });
      const { body: chat } = await as(host)
        .get(`/v1/chats/${room.id}`)
        .expect(200);
      expect(chat.last_message).toMatchObject({
        id: messageId,
        is_removed: true,
      });
      expect(
        await db
          .selectFrom('chat_rooms')
          .select('pinned_message_id')
          .where('id', '=', room.id)
          .executeTakeFirstOrThrow(),
      ).toEqual({ pinned_message_id: null });
      expect(
        await db
          .selectFrom('message_attachments')
          .select('id')
          .where('message_id', '=', messageId)
          .execute(),
      ).toEqual([]);
      await expect(strikesOf(sender)).resolves.toEqual([true]);
      expect((await safety.showReport(id))!.report.strike_count).toBe(1);
      await expect(noticesOf(sender)).resolves.toEqual([
        {
          type: 'account_warning',
          session_id: null,
          actor_id: null,
          content: 'You got a warning for spam or scams.',
        },
      ]);
    });

    it('cancels a warned session as a removal: participants are notified, the host is warned, no system message', async () => {
      const host = await onboarded();
      const guest = await onboarded();
      const invitee = await onboarded();
      const session = await createSession(host);
      await as(guest).post(`/v1/sessions/${session.id}/join`).expect(200);
      await invite(session.id, invitee);
      const id = await fileReport(
        guest,
        { session_id: session.id },
        'misleading_or_fake',
      );

      await expect(
        safety.reviewReport(id, { type: 'warn' }),
      ).resolves.toMatchObject({ outcome: 'reviewed', closed: 1 });
      expect(await sessionRow(session.id)).toEqual({
        status: 'cancelled',
        cancel_reason: 'removed',
      });
      const room = await roomOf(session.id);
      expect(
        await db
          .selectFrom('messages')
          .select('event')
          .where('chat_room_id', '=', room.id)
          .where('kind', '=', 'system')
          .execute(),
      ).toEqual([{ event: 'joined_session' }]);
      expect(await invitation(session.id, invitee)).toBe('expired');
      const removal = {
        type: 'session_cancelled',
        session_id: session.id,
        actor_id: null,
        content: 'The session was cancelled.',
      };
      await expect(noticesOf(guest)).resolves.toEqual([
        expect.objectContaining({ type: 'report_reviewed' }),
        removal,
      ]);
      await expect(noticesOf(invitee)).resolves.toEqual([removal]);
      expect(
        (await noticesOf(host)).filter((n) => n.type !== 'participant_joined'),
      ).toEqual([
        {
          type: 'account_warning',
          session_id: null,
          actor_id: null,
          content: 'You got a warning for misleading or fake details.',
        },
      ]);
      await expect(strikesOf(host)).resolves.toEqual([true]);
    });

    it('suspends: requests answer 403 until unsuspended, tokens go, hosted sessions are removed and joined ones left', async () => {
      const offender = await onboarded({ name: 'Bima' });
      const guest = await onboarded();
      const otherHost = await onboarded();
      const reporter = await onboarded();
      const hosted = await createSession(offender);
      await as(guest).post(`/v1/sessions/${hosted.id}/join`).expect(200);
      const joined = await createSession(otherHost);
      await as(offender).post(`/v1/sessions/${joined.id}/join`).expect(200);
      await db
        .insertInto('device_tokens')
        .values({ user_id: offender.id, token: `token-${offender.id}` })
        .execute();
      const id = await fileReport(
        reporter,
        { user_id: offender.id },
        'harassment_or_unsafe_behaviour',
      );

      await expect(
        safety.reviewReport(id, { type: 'suspend', days: 7 }),
      ).resolves.toMatchObject({ outcome: 'reviewed', closed: 1 });
      const { body } = await as(offender)
        .get('/v1/me')
        .expect(403)
        .expect(code('ACCOUNT_SUSPENDED'));
      const until = Date.parse(body.suspended_until as string);
      expect(Math.abs(until - (Date.now() + 7 * 24 * HOUR))).toBeLessThan(
        60_000,
      );
      expect(
        await db
          .selectFrom('device_tokens')
          .select('token')
          .where('user_id', '=', offender.id)
          .execute(),
      ).toEqual([]);
      expect(await sessionRow(hosted.id)).toEqual({
        status: 'cancelled',
        cancel_reason: 'removed',
      });
      expect(
        (await noticesOf(guest)).filter((n) => n.type === 'session_cancelled'),
      ).toEqual([
        expect.objectContaining({ content: 'The session was cancelled.' }),
      ]);
      expect(await participation(joined.id, offender)).toBe('left');
      expect(
        (await noticesOf(otherHost)).filter(
          (n) => n.type === 'participant_left',
        ),
      ).toEqual([expect.objectContaining({ content: 'Bima left.' })]);
      await expect(strikesOf(offender)).resolves.toEqual([true]);
      expect(
        (await noticesOf(offender)).filter((n) => n.type === 'account_warning'),
      ).toEqual([]);

      await expect(usersService.unsuspend(offender.id)).resolves.toBe(true);
      await as(offender).get('/v1/me').expect(200);
      await expect(usersService.unsuspend(offender.id)).resolves.toBe(false);
      // The decision keeps the end it set.
      const { suspended_until } = await db
        .selectFrom('moderation_decisions')
        .select('suspended_until')
        .where('offender_id', '=', offender.id)
        .executeTakeFirstOrThrow();
      expect(suspended_until!.getTime()).toBe(until);
    });

    it('shows a suspension only while it lasts', async () => {
      const offender = await onboarded();
      const id = await fileReport(await onboarded(), { user_id: offender.id });
      const suspended = async (until: string) => {
        await db
          .updateTable('profiles')
          .set({ suspended_until: until })
          .where('id', '=', offender.id)
          .execute();
        return (await safety.showReport(id))!.report.suspended_until;
      };
      await expect(suspended('2036-01-01T00:00:00Z')).resolves.toEqual(
        new Date('2036-01-01T00:00:00Z'),
      );
      await expect(suspended('2026-01-01T00:00:00Z')).resolves.toBeNull();
    });

    it('bans: the profile is deleted and the Auth user banned, not soft-deleted', async () => {
      const offender = await onboarded();
      const reporter = await onboarded();
      const authAdmin = app.get(AuthAdmin);
      const ban = vi.spyOn(authAdmin, 'banUser');
      const softDelete = vi.spyOn(authAdmin, 'softDeleteUser');
      const id = await fileReport(
        reporter,
        { user_id: offender.id },
        'harassment_or_unsafe_behaviour',
      );

      try {
        await expect(
          safety.reviewReport(id, { type: 'ban' }),
        ).resolves.toMatchObject({ outcome: 'reviewed', closed: 1 });
        expect(ban).toHaveBeenCalledExactlyOnceWith(offender.id);
        expect(softDelete).not.toHaveBeenCalled();
        const { rows: queued } = await sql`
          select id from pgboss.job
          where name = 'auth-user-delete' and data->>'user_id' = ${offender.id}
        `.execute(db);
        expect(queued).toEqual([]);
      } finally {
        ban.mockRestore();
        softDelete.mockRestore();
      }
      expect(await profileOf(offender)).toMatchObject({
        username: `deleted-${offender.id.replaceAll('-', '').slice(0, 12)}`,
        deleted_at: expect.any(Date),
      });
      const authUser = await fetch(
        `${SUPABASE_URL}/auth/v1/admin/users/${offender.id}`,
        { headers: { apikey: SECRET_KEY } },
      ).then((r) => r.json() as Promise<{ banned_until: string }>);
      expect(Date.parse(authUser.banned_until)).toBeGreaterThan(
        Date.now() + 50 * 365 * 24 * HOUR,
      );
      await as(offender).get('/v1/me').expect(401);
    });

    describe('requests ProfileGuard let through before the user is barred', () => {
      const review =
        (decision: Parameters<SafetyService['reviewReport']>[1]) =>
        async (offender: TestUser) => {
          const id = await fileReport(await onboarded(), {
            user_id: offender.id,
          });
          await expect(
            safety.reviewReport(id, decision),
          ).resolves.toMatchObject({ outcome: 'reviewed' });
        };

      /**
       * Bars a user while their requests to publish a session, join one and
       * register a device token wait for `hold`, past the guard. They finish
       * once `bar` has committed.
       */
      const barDuringRequests = async (
        bar: (offender: TestUser) => Promise<unknown>,
      ) => {
        const offender = await onboarded({ name: 'Bima' });
        const joined = await createSession(await onboarded());
        const hosted = randomUUID();
        const token = `token-${offender.id}`;
        const other = await onboarded();
        const hold = await db.startTransaction().execute();
        let requests: Promise<unknown>;
        try {
          await hold
            .insertInto('sessions')
            .values({ id: hosted, host_id: other.id, status: 'draft' })
            .execute();
          await hold
            .insertInto('device_tokens')
            .values({ user_id: other.id, token })
            .execute();
          await sql`select 1 from sessions where id = ${joined.id} for update`.execute(
            hold,
          );
          requests = Promise.all([
            createSession(offender, { id: hosted }),
            as(offender).post(`/v1/sessions/${joined.id}/join`).expect(200),
            as(offender).put('/v1/me/device-token', { token }).expect(204),
          ]);
          await untilBlockedBy(hold, 3);
          await bar(offender);
        } finally {
          await hold.rollback().execute();
        }
        await requests;
        const session = async () => {
          const { status, cancel_reason } = await sessionRow(hosted);
          return { status, cancel_reason };
        };
        const left = async () => ({
          hosted: await session(),
          joined: await participation(joined.id, offender),
          tokens: await db
            .selectFrom('device_tokens')
            .select('token')
            .where('user_id', '=', offender.id)
            .execute(),
        });
        // The first cleanup came too early for them.
        await expect(left()).resolves.toEqual({
          hosted: { status: 'open', cancel_reason: null },
          joined: 'joined',
          tokens: [{ token }],
        });
        return { offender, left };
      };

      it.each([
        {
          by: 'suspend',
          bar: review({ type: 'suspend', days: 7 }),
          reason: 'removed',
        },
        { by: 'ban', bar: review({ type: 'ban' }), reason: 'removed' },
        {
          by: 'DELETE /me',
          bar: (user: TestUser) => as(user).delete('/v1/me').expect(204),
          reason: 'account_deleted',
        },
      ])('$by: account-withdrawal undoes them', async ({ bar, reason }) => {
        const { offender, left } = await barDuringRequests(bar);
        const { rows: queued } = await sql<{
          wait: number;
          data: AccountWithdrawalData;
        }>`
          select extract(epoch from start_after - created_on)::int as wait, data
          from pgboss.job
          where name = 'account-withdrawal' and data->>'user_id' = ${offender.id}
        `.execute(db);
        expect(queued).toMatchObject([{ wait: 60 }]);

        // Twice, as after a retry.
        await usersService.withdrawAgain(queued[0].data);
        await usersService.withdrawAgain(queued[0].data);
        await expect(left()).resolves.toEqual({
          hosted: { status: 'cancelled', cancel_reason: reason },
          joined: 'left',
          tokens: [],
        });
      });

      it('leaves someone unsuspended since alone', async () => {
        const { offender, left } = await barDuringRequests(
          review({ type: 'suspend', days: 7 }),
        );
        await usersService.unsuspend(offender.id);
        const before = await left();
        await usersService.withdrawAgain({
          user_id: offender.id,
          hosted: 'removed',
        });
        await expect(left()).resolves.toEqual(before);
      });
    });

    it('leaves a message its sender unsends meanwhile unsent', async () => {
      const host = await onboarded();
      const sender = await onboarded();
      const session = await createSession(host);
      await as(sender).post(`/v1/sessions/${session.id}/join`).expect(200);
      const room = await roomOf(session.id);
      const messageId = randomUUID();
      await as(sender)
        .post(`/v1/chats/${room.id}/messages`, {
          id: messageId,
          content: 'Transfer me first',
        })
        .expect(201);
      const id = await fileReport(host, { message_id: messageId });
      const unsend = await db.startTransaction().execute();
      try {
        await sql`select 1 from chat_rooms where id = ${room.id} for update`.execute(
          unsend,
        );
        const review = safety.reviewReport(id, { type: 'warn' });
        await untilBlockedBy(unsend);
        await unsend
          .updateTable('messages')
          .set({ content: null, unsent_at: new Date() })
          .where('id', '=', messageId)
          .execute();
        await unsend.commit().execute();
        await expect(review).resolves.toMatchObject({ outcome: 'reviewed' });
      } finally {
        if (!unsend.isCommitted) await unsend.rollback().execute();
      }
      await expect(
        db
          .selectFrom('messages')
          .select('is_removed')
          .where('id', '=', messageId)
          .executeTakeFirstOrThrow(),
      ).resolves.toEqual({ is_removed: false });
    });

    it('lets others join and report the offender’s session while Auth bans', async () => {
      const offender = await onboarded();
      const session = await createSession(offender);
      const id = await fileReport(await onboarded(), { user_id: offender.id });
      const guest = await onboarded();
      const ban = vi
        .spyOn(app.get(AuthAdmin), 'banUser')
        .mockImplementation(async () => {
          await as(guest).post(`/v1/sessions/${session.id}/join`).expect(200);
          await fileReport(guest, { session_id: session.id });
        });
      try {
        await expect(
          safety.reviewReport(id, { type: 'ban' }),
        ).resolves.toMatchObject({ outcome: 'reviewed' });
      } finally {
        ban.mockRestore();
      }
      await expect(sessionRow(session.id)).resolves.toEqual({
        status: 'cancelled',
        cancel_reason: 'removed',
      });
    });

    it('doesn’t ban anyone when another review closes the report first', async () => {
      const offender = await onboarded();
      const id = await fileReport(await onboarded(), { user_id: offender.id });
      const ban = vi.spyOn(app.get(AuthAdmin), 'banUser');
      const other = await db.startTransaction().execute();
      try {
        // The other review holds the report's lock until it commits.
        await closeReport(other, id);
        const review = safety.reviewReport(id, { type: 'ban' });
        await untilBlockedBy(other);
        await other.commit().execute();
        await expect(review).resolves.toEqual({ outcome: 'already_reviewed' });
        expect(ban).not.toHaveBeenCalled();
      } finally {
        if (!other.isCommitted) await other.rollback().execute();
        ban.mockRestore();
      }
    });

    it('records a decision on a deleted account without a strike or a ban', async () => {
      const offender = await onboarded();
      const id = await fileReport(await onboarded(), { user_id: offender.id });
      await softDelete(offender);
      const ban = vi.spyOn(app.get(AuthAdmin), 'banUser');
      try {
        await expect(
          safety.reviewReport(id, { type: 'ban' }),
        ).resolves.toMatchObject({ offenderDeleted: true });
        expect(ban).not.toHaveBeenCalled();
      } finally {
        ban.mockRestore();
      }
      expect((await reportRow(id)).decision).toBe('ban');
      await expect(strikesOf(offender)).resolves.toEqual([false]);
    });
  });

  describe('the notification feed across a block', () => {
    it('leaves out the session of a notice without an actor once a block hides the session', async () => {
      const [host, guest] = await Promise.all([onboarded(), onboarded()]);
      const { id: sessionId } = await createSession(host);
      await as(guest).post(`/v1/sessions/${sessionId}/join`).expect(200);
      // As the deadline job confirms a session: no actor.
      const { id } = await db
        .insertInto('notifications')
        .values({
          user_id: guest.id,
          session_id: sessionId,
          type: 'session_updated',
          content: 'Confirmed',
        })
        .returning('id')
        .executeTakeFirstOrThrow();
      const embedded = () =>
        as(guest)
          .get('/v1/notifications')
          .expect(200)
          .then(
            ({ body }) =>
              body.items.find((n: { id: string }) => n.id === id).session,
          );

      // A joined participant still sees the session across the block.
      await as(host).post('/v1/blocks', { user_id: guest.id }).expect(201);
      expect(await embedded()).toMatchObject({ id: sessionId });

      await as(guest)
        .post(`/v1/sessions/${sessionId}/leave`, { reason: 'Busy' })
        .expect(200);
      expect(await embedded()).toBeNull();
    });

    it('hides a blocked actor’s notifications from items, counts and marking, until unblocked', async () => {
      const caller = await onboarded();
      const actor = await onboarded({ name: 'Andre' });
      const blocker = await onboarded();
      // A notification from each, and one without an actor.
      await as(actor).post('/v1/friends', { user_id: caller.id }).expect(201);
      await as(blocker).post('/v1/friends', { user_id: caller.id }).expect(201);
      await db
        .insertInto('notifications')
        .values({
          user_id: caller.id,
          type: 'terms_updated',
          content: 'Terms updated',
        })
        .execute();
      const feed = () =>
        as(caller)
          .get('/v1/notifications?tab=friends')
          .expect(200)
          .then((r) => r.body);
      const meCount = () =>
        as(caller)
          .get('/v1/me')
          .expect(200)
          .then((r) => r.body.unread_notification_count as number);
      const before = await feed();
      expect(before.items).toHaveLength(2);
      expect(before.unread_counts.friends).toBe(2);
      expect(await meCount()).toBe(3);
      const fromActor = before.items.find(
        (n: { actor: { id: string } }) => n.actor.id === actor.id,
      ).id;

      // The caller blocks one actor, and the other blocks the caller.
      await as(caller).post('/v1/blocks', { user_id: actor.id }).expect(201);
      await as(blocker).post('/v1/blocks', { user_id: caller.id }).expect(201);
      const hidden = await feed();
      expect(hidden.items).toEqual([]);
      expect(hidden.unread_counts.friends).toBe(0);
      expect(await meCount()).toBe(1);
      await as(caller)
        .patch(`/v1/notifications/${fromActor}`, { is_read: true })
        .expect(404)
        .expect(code('NOT_FOUND'));
      await as(caller).post('/v1/notifications/read').expect(204);
      expect(await meCount()).toBe(0);
      const rows = await db
        .selectFrom('notifications')
        .select(['actor_id', 'is_read'])
        .where('user_id', '=', caller.id)
        .execute();
      expect(rows).toHaveLength(3);
      for (const row of rows) expect(row.is_read).toBe(row.actor_id === null);

      // Unblocking brings them back, still unread.
      await as(caller).delete(`/v1/blocks/${actor.id}`).expect(204);
      await as(blocker).delete(`/v1/blocks/${caller.id}`).expect(204);
      const back = await feed();
      expect(back.items).toHaveLength(2);
      expect(back.unread_counts.friends).toBe(2);
      expect(await meCount()).toBe(2);
      await as(caller)
        .patch(`/v1/notifications/${fromActor}`, { is_read: true })
        .expect(204);
    });
  });
});

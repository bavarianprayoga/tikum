import { sql } from 'kysely';
import { AsyncLocalStorage } from 'node:async_hooks';
import { randomUUID } from 'node:crypto';
import type { IncomingMessage } from 'node:http';
import pg from 'pg';
import type { Test } from 'supertest';
import { PushSender } from '../../src/notifications/domain/push.js';
import {
  app,
  as,
  befriend,
  createSession,
  db,
  onboarded,
  startApp,
  stopApp,
  type TestUser,
} from '../harness.js';

/** Two people, what is between them, and a third one who is in it too. */
interface World {
  host: TestUser;
  guest: TestUser;
  session: string;
  direct: string;
  group: string;
}

/** A request, and what must be there for it. */
interface Action {
  send: (world: World) => Test;
  /** What the pair starts with, beyond a session and a group chat. */
  needs?: ('friends' | 'direct' | 'request' | 'invitation' | 'joined')[];
}

const session = (w: World) => `/v1/sessions/${w.session}`;
const text = () => ({ id: randomUUID(), content: 'Hi' });

const ACTIONS: Record<string, Action> = {
  'guest deletes the account': {
    send: ({ guest }) => as(guest).delete('/v1/me'),
  },
  'guest renames': {
    send: ({ guest }) => as(guest).patch('/v1/me', { name: 'Renamed' }),
  },
  'guest changes interests': {
    send: ({ guest }) =>
      as(guest).patch('/v1/me', { interest_category_ids: [1, 2] }),
  },
  'host befriends guest': {
    send: ({ host, guest }) =>
      as(host).post('/v1/friends', { user_id: guest.id }),
  },
  'host blocks guest': {
    send: ({ host, guest }) =>
      as(host).post('/v1/blocks', { user_id: guest.id }),
  },
  'guest blocks host': {
    send: ({ host, guest }) =>
      as(guest).post('/v1/blocks', { user_id: host.id }),
  },
  'host reports guest': {
    send: ({ host, guest }) =>
      as(host).post('/v1/reports', {
        user_id: guest.id,
        reason: 'something_else',
        block_user: true,
      }),
  },
  'host opens a chat': {
    send: ({ host, guest }) =>
      as(host).post('/v1/chats', { type: 'direct', user_id: guest.id }),
  },
  'host starts a group': {
    needs: ['friends'],
    send: ({ host, guest }) =>
      as(host).post('/v1/chats', {
        type: 'group',
        name: 'Crew',
        member_ids: [guest.id],
      }),
  },
  'host adds guest to the group': {
    needs: ['friends'],
    send: ({ host, guest, group }) =>
      as(host).post(`/v1/chats/${group}/members`, { user_ids: [guest.id] }),
  },
  'host invites guest': {
    needs: ['friends'],
    send: (w) =>
      as(w.host).post(`${session(w)}/invitations`, { user_ids: [w.guest.id] }),
  },
  'guest joins': { send: (w) => as(w.guest).post(`${session(w)}/join`) },
  'guest leaves': {
    needs: ['joined'],
    send: (w) => as(w.guest).post(`${session(w)}/leave`, { reason: 'Rain' }),
  },
  'host reserves the free spots': {
    send: (w) => as(w.host).patch(session(w), { reserved_slots: 2 }),
  },
  'host cancels': {
    send: (w) => as(w.host).post(`${session(w)}/cancel`, { reason: 'Rain' }),
  },
  'host writes in the session chat': {
    send: (w) => as(w.host).post(`/v1/chats/${w.direct}/messages`, text()),
  },
};

/** What commits first, with what waits for it or runs into it. */
const RACES: Record<string, string[]> = {
  // Not the guest's own join, which may commit after the deletion (me.md §
  // DELETE /me, Concurrent requests to the user).
  'guest deletes the account': [
    'guest renames',
    'guest deletes the account',
    'host befriends guest',
    'host blocks guest',
    'host reports guest',
    'host opens a chat',
    'host starts a group',
    'host adds guest to the group',
    'host invites guest',
  ],
  'guest changes interests': ['guest renames', 'guest deletes the account'],
  'guest renames': ['guest changes interests'],
  'guest joins': [
    'host reserves the free spots',
    'host blocks guest',
    'guest blocks host',
    'host cancels',
    'host invites guest',
    'host writes in the session chat',
    'guest deletes the account',
  ],
  'host invites guest': [
    'guest blocks host',
    'host blocks guest',
    'guest joins',
    'host cancels',
  ],
  'host befriends guest': ['guest blocks host', 'host opens a chat'],
  'host opens a chat': ['guest blocks host', 'host befriends guest'],
  'host reserves the free spots': ['guest joins', 'host invites guest'],
  'host cancels': [
    'guest joins',
    'host reserves the free spots',
    'guest leaves',
  ],
  'guest leaves': ['host writes in the session chat', 'host cancels'],
  'host blocks guest': [
    'guest joins',
    'host invites guest',
    'guest blocks host',
  ],
};

/**
 * Holds a request until `release` and says which backend waits: right after
 * its transaction began, so the other one overtakes it, or before the commit,
 * so the other one meets its locks.
 */
interface Hold {
  at: 'begin' | 'commit';
  reached: (pid: number) => void;
  released: Promise<void>;
}

describe('Two requests at once (e2e)', () => {
  const held = new AsyncLocalStorage<Hold>();
  const holds = new Map<string, Hold>();
  // eslint-disable-next-line @typescript-eslint/unbound-method
  const query = pg.Client.prototype.query as (...args: unknown[]) => unknown;

  beforeAll(async () => {
    await startApp([
      PushSender,
      { sendEach: (m: unknown[]) => Promise.resolve(m.map(() => null)) },
    ]);
    pg.Client.prototype.query = function (
      this: pg.Client & { processID: number },
      ...args: unknown[]
    ) {
      const hold = held.getStore();
      if (!hold || args[0] !== hold.at) return query.apply(this, args);
      const wait = () => {
        hold.reached(this.processID);
        return hold.released;
      };
      if (hold.at === 'commit')
        return wait().then(() => query.apply(this, args));
      return (query.apply(this, args) as Promise<unknown>).then(
        async (began) => {
          await wait();
          return began;
        },
      );
    } as typeof pg.Client.prototype.query;
    const server = app.getHttpServer() as unknown as {
      emit: (event: string, ...args: unknown[]) => boolean;
    };
    const emit = server.emit.bind(server);
    server.emit = (event, ...args) => {
      const hold =
        event === 'request' &&
        holds.get((args[0] as IncomingMessage).headers['x-hold'] as string);
      return hold
        ? held.run(hold, () => emit(event, ...args))
        : emit(event, ...args);
    };
  });
  afterAll(async () => {
    pg.Client.prototype.query = query as typeof pg.Client.prototype.query;
    await stopApp();
  });

  async function world(needs: string[]): Promise<World> {
    const [host, guest] = await Promise.all([onboarded(), onboarded()]);
    const { id } = await createSession(host, { max_participants: 3 });
    const friends = needs.includes('friends');
    if (friends) await befriend(host, guest);
    if (needs.includes('joined'))
      await as(guest).post(`/v1/sessions/${id}/join`).expect(200);
    const group = await db
      .insertInto('chat_rooms')
      .values({ type: 'group', name: 'Old', created_by: host.id })
      .returning('id')
      .executeTakeFirstOrThrow();
    await db
      .insertInto('chat_members')
      .values({ chat_room_id: group.id, user_id: host.id })
      .execute();
    const { id: direct } = await db
      .selectFrom('chat_rooms')
      .select('id')
      .where('session_id', '=', id)
      .executeTakeFirstOrThrow();
    return { host, guest, session: id, direct, group: group.id };
  }

  /** Everything the two have, without ids and times. */
  async function rowsOf({ host, guest, session }: World): Promise<unknown> {
    const both = sql`(${host.id}, ${guest.id})`;
    const { rows } = await sql<{ rows: unknown }>`select jsonb_build_object(
      'profiles', (select jsonb_agg(jsonb_build_array(p.name, p.deleted_at is null) order by p.id = ${host.id}::uuid) from profiles p where p.id in ${both}),
      'interests', (select jsonb_agg(i.category_id order by i.category_id) from user_interests i where i.user_id = ${guest.id}),
      'friendships', (select jsonb_agg(f.status) from friendships f where f.requester_id in ${both}),
      'blocks', (select count(*) from blocks b where b.blocker_id in ${both}),
      'reports', (select count(*) from reports r where r.reporter_id in ${both}),
      'session', (select jsonb_build_array(s.status, s.reserved_slots, s.max_participants) from sessions s where s.id = ${session}),
      'participations', (select jsonb_agg(p.status order by p.status) from participations p where p.session_id = ${session}),
      'invitations', (select jsonb_agg(i.status order by i.status) from invitations i where i.session_id = ${session}),
      'chats', (select jsonb_agg(jsonb_build_array(r.type, r.request_status, (select count(*) from chat_members m where m.chat_room_id = r.id)) order by r.type, r.name) from chat_rooms r where r.created_by in ${both})
    ) as rows`.execute(db);
    return rows[0].rows;
  }

  const messagesOf = ({ direct }: World) =>
    db
      .selectFrom('messages')
      .select(['id', 'sent_at'])
      .where('chat_room_id', '=', direct)
      .execute();

  /** `first` stops at `at` until `second` waits for it or has its answer. */
  async function race(first: string, second: string, at: Hold['at']) {
    const w = await world(needsOf(first, second));
    const id = randomUUID();
    let release!: () => void;
    const reached = new Promise<number>((resolve) => {
      holds.set(id, {
        at,
        reached: resolve,
        released: new Promise((done) => (release = done)),
      });
    });
    const one = ACTIONS[first]
      .send(w)
      .set('x-hold', id)
      .then((r) => r.status);
    const pid = await Promise.race([reached, one.then(() => null)]);
    let answered = false;
    const two = ACTIONS[second].send(w).then((r) => {
      answered = true;
      return r.status;
    });
    if (pid)
      await vi.waitFor(async () => {
        if (answered) return;
        const { rows } =
          await sql`select 1 from pg_stat_activity where ${pid} = any(pg_blocking_pids(pid))`.execute(
            db,
          );
        expect(rows).not.toEqual([]);
      });
    const read = await messagesOf(w);
    release();
    const statuses = await Promise.all([one, two]);
    const last = Math.max(0, ...read.map((m) => m.sent_at.getTime()));
    const missed = (await messagesOf(w)).filter(
      (m) =>
        m.sent_at.getTime() < last && !read.some((seen) => seen.id === m.id),
    );
    return { statuses, rows: await rowsOf(w), missed: missed.length };
  }

  async function inTurn(first: string, second: string, swap = false) {
    const w = await world(needsOf(first, second));
    const order = swap ? [second, first] : [first, second];
    const statuses: number[] = [];
    for (const name of order)
      statuses.push((await ACTIONS[name].send(w)).status);
    return {
      statuses: swap ? statuses.reverse() : statuses,
      rows: await rowsOf(w),
      missed: 0,
    };
  }

  const needsOf = (...names: string[]) =>
    names.flatMap((name) => ACTIONS[name].needs ?? []);

  it('end as if they had come one after the other', async () => {
    const pairs = Object.entries(RACES).flatMap(([first, seconds]) =>
      seconds.map((second) => [first, second]),
    );
    const broken: unknown[] = [];
    const work = async () => {
      for (let pair = pairs.shift(); pair; pair = pairs.shift()) {
        const [first, second] = pair;
        // The deletion may overtake the guest's own join (me.md § DELETE /me,
        // Concurrent requests to the user).
        const known =
          first === 'guest joins' && second === 'guest deletes the account';
        const [turns, swapped] = await Promise.all([
          inTurn(first, second),
          inTurn(first, second, true),
        ]);
        // One at a time: each holds a connection of the pool.
        const raced = [await race(first, second, 'commit')];
        if (!known) raced.push(await race(first, second, 'begin'));
        const orders = [turns, swapped].map((turn) => JSON.stringify(turn));
        for (const outcome of raced)
          if (!orders.includes(JSON.stringify(outcome)))
            broken.push({ first, second, outcome, turns, swapped });
      }
    };
    await Promise.all(Array.from({ length: 4 }, work));
    expect(broken).toEqual([]);
  }, 60_000);
});

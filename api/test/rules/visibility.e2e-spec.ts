import { randomUUID } from 'node:crypto';
import request from 'supertest';
import { PlacesProvider } from '../../src/reference/domain/places-provider.js';
import {
  app,
  as,
  befriend,
  block,
  createSession,
  db,
  HOUR,
  onboarded,
  participate,
  PIN,
  startApp,
  stopApp,
  type TestUser,
} from '../harness.js';
import { defOf, fieldsOf, routes, type Route } from './routes.js';

const PRIVACIES = ['open', 'request', 'friend_only'] as const;
/** When the sessions of a host take place, and what became of them. */
const PHASES = ['soon', 'past', 'draft', 'cancelled', 'removed'] as const;
/** Who hosts, by what they are to the viewer. */
const HOSTS = ['friend', 'stranger', 'blocked', 'blocker', 'deleted'] as const;

interface Session {
  id: string;
  host: (typeof HOSTS)[number];
  privacy: (typeof PRIVACIES)[number];
  phase: (typeof PHASES)[number];
}

/**
 * Every session in every state from every kind of host, and what one viewer
 * and a visitor without an account are shown of them. The rules are those
 * of sessions.md § Visibility, social.md § Blocks apply everywhere and
 * me.md § DELETE /me, whichever route answers.
 */
describe('What a viewer is shown (e2e)', () => {
  let viewer: TestUser;
  let hosts: Record<(typeof HOSTS)[number], TestUser>;
  const sessions: Session[] = [];
  /** Every answer to the viewer, with the route it came from. */
  const shown: { route: Route; url: string; text: string }[] = [];

  beforeAll(async () => {
    await startApp([
      PlacesProvider,
      { reverseGeocode: () => Promise.resolve(null) },
    ]);
    const people = await Promise.all(
      ['viewer', ...HOSTS].map((name) => onboarded({ name: `is ${name}` })),
    );
    viewer = people[0];
    hosts = Object.fromEntries(
      HOSTS.map((host, i) => [host, people[i + 1]]),
    ) as typeof hosts;
    await seed();
    await crawl();
  }, 30_000);
  afterAll(stopApp);

  async function seed(): Promise<void> {
    const { friend, stranger, blocked, blocker, deleted } = hosts;
    await befriend(viewer, friend);
    // Their list shows people the viewer may not see.
    for (const other of [stranger, blocked, blocker])
      await befriend(friend, other);
    const { id: like } = await createSession(friend);
    const template = await db
      .selectFrom('sessions')
      .selectAll()
      .where('id', '=', like)
      .executeTakeFirstOrThrow();
    let order = 0;
    for (const host of HOSTS)
      for (const privacy of PRIVACIES)
        for (const phase of PHASES) {
          const id = randomUUID();
          sessions.push({ id, host, privacy, phase });
          // The hidden ones come first, so a list of the next one shows them.
          const isHidden =
            host === 'blocked' ||
            host === 'blocker' ||
            (privacy === 'friend_only' && host !== 'friend');
          const start =
            Date.now() +
            (phase === 'past' ? -30 : isHidden ? 5 : 50) * HOUR +
            ++order * 60_000;
          await db
            .insertInto('sessions')
            .values({
              ...template,
              id,
              host_id: hosts[host].id,
              name: `${host} ${privacy} ${phase}`,
              privacy,
              status:
                phase === 'draft'
                  ? 'draft'
                  : phase === 'past'
                    ? 'finished'
                    : phase === 'soon'
                      ? 'open'
                      : 'cancelled',
              cancel_reason:
                phase === 'removed'
                  ? 'removed'
                  : phase === 'cancelled'
                    ? 'Rain'
                    : null,
              start_time: new Date(start),
              end_time: new Date(start + HOUR),
              confirmation_deadline: new Date(start - 2 * HOUR),
            })
            .execute();
          if (phase === 'draft') continue;
          await db
            .insertInto('chat_rooms')
            .values({
              type: 'session',
              session_id: id,
              created_by: hosts[host].id,
            })
            .execute();
          await participate(id, hosts[host]);
          if (host !== 'friend') await participate(id, friend);
          await db
            .insertInto('notifications')
            .values({
              user_id: viewer.id,
              type: 'session_cancelled',
              content: 'About a session',
              session_id: id,
            })
            .execute();
        }
    // Each of them wrote to the viewer and asked for something first.
    for (const host of [stranger, blocked, blocker, deleted]) {
      const { body: room } = await as(host)
        .post('/v1/chats', { type: 'direct', user_id: viewer.id })
        .expect(201);
      await as(host)
        .post(`/v1/chats/${room.id}/messages`, {
          id: randomUUID(),
          content: 'Hi',
        })
        .expect(201);
      await as(host).post('/v1/friends', { user_id: viewer.id }).expect(201);
    }
    await block(viewer, blocked);
    await block(blocker, viewer);
    await db
      .deleteFrom('friendships')
      .where('requester_id', 'in', [blocked.id, blocker.id])
      .where('addressee_id', '=', viewer.id)
      .execute();
    await as(deleted).delete('/v1/me').expect(204);
  }

  /** Reads every GET route for every person, session and room, with every value of its filters. */
  async function crawl(): Promise<void> {
    const rooms = await db
      .selectFrom('chat_members')
      .select('chat_room_id')
      .where('user_id', '=', viewer.id)
      .execute();
    const ids: Record<string, string[]> = {
      sessions: sessions.map((s) => s.id),
      s: sessions.map((s) => s.id),
      users: [viewer, ...Object.values(hosts)].map((user) => user.id),
      u: Object.values(hosts).map((user) => user.id),
      chats: rooms.map((room) => room.chat_room_id),
    };
    const urls = routes(app)
      .filter((route) => route.verb === 'get')
      .flatMap((route) => {
        const named = /\/(\w+)\/:id/.exec(route.path)?.[1];
        const paths = named
          ? ids[named].map((id) => route.path.replace(':id', id))
          : route.path.includes(':')
            ? []
            : [route.path];
        return paths.flatMap((path) =>
          filtersOf(route).map((query) => ({ route, url: path + query })),
        );
      });
    const work = async () => {
      for (let next = urls.shift(); next; next = urls.shift()) {
        const signedOut = !next.url.startsWith('/v1');
        const { text, status } = signedOut
          ? await request(app.getHttpServer()).get(next.url)
          : await as(viewer).get(next.url);
        if (status < 300) shown.push({ ...next, text });
      }
    };
    await Promise.all(Array.from({ length: 6 }, work));
  }

  /** The query strings that show most: every value of one enum, with the other required fields. */
  function filtersOf(route: Route): string[] {
    const fields = fieldsOf(route);
    const values: Record<string, string> = {
      q: 'is ',
      lat: String(PIN.lat),
      lng: String(PIN.lng),
    };
    const base = Object.keys(fields)
      .filter((name) => name in values)
      .map((name) => `${name}=${values[name]}`);
    const choices = Object.entries(fields).flatMap(([name, schema]) => {
      let def = defOf(schema);
      while (def.innerType) def = defOf(def.innerType);
      const options = def.type === 'enum' ? Object.values(def.entries!) : [];
      return options.map((option) => `${name}=${option as string}`);
    });
    if ('limit' in fields) base.push('limit=50');
    return (choices.length ? choices : ['']).map(
      (choice) => `?${[...base, choice].filter(Boolean).join('&')}`,
    );
  }

  const friendly = (s: Session) =>
    s.host === 'friend' || s.privacy !== 'friend_only';
  /** Which answers show one of these sessions. */
  const leaks = (hidden: Session[], where: (route: Route) => boolean) =>
    shown
      .filter(({ route }) => where(route))
      .flatMap(({ url, text }) =>
        hidden
          .filter((s) => text.includes(s.id) || text.includes(nameOf(s)))
          .map((s) => `${url} shows ${nameOf(s)}`),
      );
  const nameOf = (s: Session) => `${s.host} ${s.privacy} ${s.phase}`;
  const isPublic = (route: Route) => !route.path.startsWith('/v1');

  it('reads every kind of list', () => {
    expect(new Set(shown.map((a) => a.route.handler)).size).toBeGreaterThan(20);
  });

  it('shows no draft of someone else, and no session across a block', () => {
    const hidden = sessions.filter(
      (s) =>
        s.phase === 'draft' || s.host === 'blocked' || s.host === 'blocker',
    );
    expect(leaks(hidden, (route) => !isPublic(route))).toEqual([]);
  });

  it('lists a friend_only session only to friends of its host', () => {
    const lists = (route: Route) =>
      !isPublic(route) &&
      !route.path.startsWith('/v1/sessions/:id') &&
      // A notice about a session the viewer has to do with.
      !route.path.startsWith('/v1/notifications');
    expect(
      leaks(
        sessions.filter((s) => !friendly(s)),
        lists,
      ),
    ).toEqual([]);
  });

  it('shows a visitor nothing of a session that is not public', () => {
    const hidden = sessions.filter(
      (s) =>
        s.privacy === 'friend_only' ||
        s.phase === 'draft' ||
        s.phase === 'removed' ||
        s.host === 'deleted',
    );
    // The page names its own id, whatever it knows of the session.
    const named = shown
      .filter(({ route }) => isPublic(route))
      .flatMap(({ url, text }) =>
        hidden.filter((s) => text.includes(nameOf(s))).map(() => url),
      );
    expect(named).toEqual([]);
  });

  it('shows nobody across a block, but in chats they already had', () => {
    // Whom the viewer blocked is in their own list and profile, to unblock.
    const own = ['/v1/blocks', '/v1/users/:id'];
    const across = shown.filter(({ route, text }) => {
      if (isPublic(route)) return false;
      const { blocked, blocker } = hosts;
      return (
        (text.includes(blocker.id) && !route.path.startsWith('/v1/chats')) ||
        (text.includes(blocked.id) &&
          !own.includes(route.path) &&
          !route.path.startsWith('/v1/chats/:id'))
      );
    });
    expect(across.map(({ url }) => url)).toEqual([]);
  });

  it('shows the name of a deleted account nowhere', () => {
    expect(
      shown
        .filter(({ text }) => text.includes('is deleted'))
        .map(({ url }) => url),
    ).toEqual([]);
  });

  it('counts what the lists show', async () => {
    const { body: me } = await as(viewer).get('/v1/me').expect(200);
    const list = (url: string) => {
      const answer = shown.find((a) => a.url.startsWith(url))!;
      return (JSON.parse(answer.text) as { items: unknown[] }).items.length;
    };
    expect(me.message_request_count).toBe(
      list('/v1/chats?limit=50&filter=requests'),
    );
  });
});

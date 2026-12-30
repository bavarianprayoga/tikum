import { sql } from 'kysely';
import { AsyncLocalStorage } from 'node:async_hooks';
import { randomUUID } from 'node:crypto';
import { ChatsService } from '../../src/chats/chats.service.js';
import {
  PushSender,
  type PushMessage,
} from '../../src/notifications/domain/push.js';
import { NotificationsService } from '../../src/notifications/notifications.service.js';
import { SessionJobsService } from '../../src/sessions/session-jobs.service.js';
import {
  app,
  as,
  befriend,
  createSession,
  db,
  onboarded,
  startAppWithoutWorkers,
  stopApp,
  type TestUser,
} from '../harness.js';

/** How many pairs take steps at once, and how many each before it starts again. */
const PAIRS = 16;
const LENGTH = 3;

/** Two people, and a session the first one hosts. */
interface Walk {
  users: [TestUser, TestUser];
  session: string;
  start: Start;
  /** Where it's going: a step nobody took yet, and the first one towards it. */
  way?: { from: string; first: string; aim: string };
  /** What was done and answered, to read a broken rule by. */
  done: string[];
  /** The guest reported the session to hide it. */
  hidden: boolean;
}

/** The step a walk took in a round. */
interface Done {
  /** The state it was taken in, and the step with who took it. */
  from: string;
  first: string;
  name: string;
  by: string;
  ok: boolean;
  /** Nobody took it from there before. */
  isNew: boolean;
}

/** What stands between the two, read before every step. */
interface Between {
  friendship: { id: string; status: string; requester_id: string } | null;
  blockers: string[];
  room: {
    id: string;
    request_status: string | null;
    created_by: string;
    /** When its members were last signalled to read it again. */
    changed_at: string | null;
  } | null;
  /** Somebody was told of a friend request. */
  asked: boolean;
  invitation: { id: string; status: string } | null;
  request: string | null;
  joined: boolean;
  /** Whether the guest's report of the session, not looked at yet, hides it. */
  reported: boolean | null;
  /** The session's confirmation deadline, until its job has decided it. */
  deadline: string | null;
  /** Each user's last message that isn't unsent; `marked` with a reaction or a pin. */
  last: Record<string, { id: string; withheld: boolean; marked: boolean }>;
}

/** The steps that are tried in every order. */
const AREAS = {
  request: [
    'befriend',
    'accept friend',
    'end friend request',
    'open chat',
    'send',
    'accept chat',
    'decline chat',
  ],
  report: ['report session', 'hide session', 'join', 'leave'],
  'message request': [
    'open chat',
    'send',
    'quote',
    'read',
    'react',
    'pin',
    'accept chat',
    'decline chat',
    'archive',
    'block',
    'unblock',
  ],
  chat: ['send', 'quote own', 'react', 'pin', 'unsend'],
  'block in a chat': ['send', 'quote own', 'unsend', 'block', 'unblock'],
  invitation: [
    'befriend',
    'accept friend',
    'unfriend',
    'block',
    'unblock',
    'invite',
    'decline invitation',
    'join',
    'leave',
  ],
  session: [
    'unfriend',
    'invite',
    'accept invitation',
    'decline invitation',
    'join',
    'leave',
    'approve',
    'reject',
    'deadline',
  ],
};

type Area = keyof typeof AREAS;
/** The areas with steps in a session; the others are about friends and chats. */
export const IN_SESSION: Area[] = ['report', 'invitation', 'session'];
export const IN_CHATS: Area[] = [
  'request',
  'message request',
  'chat',
  'block in a chat',
];

interface Start {
  area: Area;
  friends: boolean;
  privacy: string;
  /** The steps that led there. */
  after: string[];
  /** `stateOf` there. */
  state?: string;
}
const TALKING = ['host open chat', 'host send', 'guest send'];
const STARTS: Start[] = [
  { area: 'request', friends: false, privacy: 'open', after: [] },
  { area: 'report', friends: false, privacy: 'open', after: [] },
  { area: 'message request', friends: false, privacy: 'open', after: [] },
  { area: 'chat', friends: true, privacy: 'open', after: TALKING },
  { area: 'block in a chat', friends: true, privacy: 'open', after: TALKING },
  {
    area: 'block in a chat',
    friends: true,
    privacy: 'open',
    after: [...TALKING, 'host block'],
  },
  { area: 'invitation', friends: true, privacy: 'request', after: [] },
  { area: 'invitation', friends: true, privacy: 'friend_only', after: [] },
  { area: 'session', friends: true, privacy: 'open', after: [] },
  { area: 'session', friends: true, privacy: 'request', after: [] },
  {
    area: 'session',
    friends: true,
    privacy: 'request',
    after: ['host invite'],
  },
  { area: 'session', friends: true, privacy: 'friend_only', after: [] },
];

type Answer = PromiseLike<{ status: number; body?: unknown }>;
type Step = (() => Answer) | false | '' | null | undefined;

/** What `me` can do about `other` now, by name; the host of the session is `host`. */
function stepsOf(
  walk: Walk,
  me: TestUser,
  other: TestUser,
  now: Between,
): Record<string, Step> {
  const call = as(me);
  const { friendship: f, room, invitation: inv, last } = now;
  const isHost = me === walk.users[0];
  const session = `/v1/sessions/${walk.session}`;
  const chat = room && `/v1/chats/${room.id}`;
  const text = { id: randomUUID(), content: `Text ${randomUUID()}` };
  const theirs = last[other.id]?.id;
  const mine = last[me.id]?.id;
  const asked = room?.request_status === 'pending' && room.created_by !== me.id;
  return {
    befriend: !f && (() => call.post('/v1/friends', { user_id: other.id })),
    'accept friend':
      f?.status === 'pending' &&
      f.requester_id === other.id &&
      (() => call.patch(`/v1/friends/${f.id}`, { status: 'accepted' })),
    // As a screen that still shows the request, whatever became of it.
    'end friend request':
      f && (() => call.delete(`/v1/friends/${f.id}?status=pending`)),
    unfriend:
      f?.status === 'accepted' && (() => call.delete(`/v1/friends/${f.id}`)),
    block:
      !now.blockers.length &&
      (() => call.post('/v1/blocks', { user_id: other.id })),
    unblock:
      now.blockers.includes(me.id) &&
      (() => call.delete(`/v1/blocks/${other.id}`)),
    // The first of the two; the other would do the same.
    'open chat':
      isHost &&
      !room &&
      (() => call.post('/v1/chats', { type: 'direct', user_id: other.id })),
    send: chat && (() => call.post(`${chat}/messages`, text)),
    quote:
      chat &&
      theirs &&
      (() => call.post(`${chat}/messages`, { ...text, reply_to_id: theirs })),
    'quote own':
      chat &&
      mine &&
      (() => call.post(`${chat}/messages`, { ...text, reply_to_id: mine })),
    read: chat && (() => call.post(`${chat}/read`)),
    react:
      chat &&
      theirs &&
      (() => call.put(`${chat}/messages/${theirs}/reaction`, { emoji: '👍' })),
    pin:
      chat &&
      theirs &&
      (() => call.put(`${chat}/pinned-message`, { message_id: theirs })),
    unsend: chat && mine && (() => call.delete(`${chat}/messages/${mine}`)),
    'accept chat':
      asked && (() => call.patch(chat!, { request_status: 'accepted' })),
    'decline chat':
      asked && (() => call.patch(chat!, { request_status: 'declined' })),
    archive: chat && (() => call.patch(chat, { is_archived_for_me: true })),
    invite:
      isHost &&
      f?.status === 'accepted' &&
      !now.joined &&
      inv?.status !== 'pending' &&
      (() => call.post(`${session}/invitations`, { user_ids: [other.id] })),
    approve:
      isHost &&
      now.request === 'pending' &&
      (() =>
        call.patch(`${session}/participants/${other.id}`, {
          status: 'joined',
        })),
    reject:
      isHost &&
      now.request === 'pending' &&
      (() =>
        call.patch(`${session}/participants/${other.id}`, {
          status: 'rejected',
        })),
    join: !isHost && !now.joined && (() => call.post(`${session}/join`)),
    leave:
      !isHost &&
      (now.joined || now.request === 'pending') &&
      (() => call.post(`${session}/leave`, { reason: 'Rain' })),
    'accept invitation':
      !isHost &&
      inv &&
      (() => call.patch(`/v1/invitations/${inv.id}`, { status: 'accepted' })),
    'decline invitation':
      !isHost &&
      inv?.status === 'pending' &&
      (() => call.patch(`/v1/invitations/${inv.id}`, { status: 'declined' })),
    // Whether or not it's reached; the job acts on the deadline it was made for.
    deadline:
      isHost &&
      now.deadline &&
      (async () => {
        await app.get(SessionJobsService).confirmationDeadline({
          session_id: walk.session,
          expected_at: now.deadline!,
        });
        return { status: 204 };
      }),
    'report session':
      !isHost &&
      (() =>
        call.post('/v1/reports', {
          session_id: walk.session,
          reason: 'something_else',
        })),
    'hide session':
      !isHost &&
      !walk.hidden &&
      (() =>
        call.post('/v1/reports', {
          session_id: walk.session,
          reason: 'something_else',
          hide_session: true,
        })),
  };
}

/**
 * Tests that no sequence of steps between two people in `areas` breaks a rule.
 * In two files: together they take longer than all the other rule tests.
 */
export const describeWalks = (areas: Area[]) =>
  describe('Any sequence of steps between two people (e2e)', () => {
    const broken = new Set<string>();
    let pairs: Walk['users'][];
    let walks: Walk[];
    /** Where each step led, by the state it was taken in; `null` until it's taken. */
    const map = new Map<string, Map<string, string | null>>();
    const read = new Set<string>();
    /** The pushes of a job run by hand. */
    const late = new AsyncLocalStorage<PushMessage[]>();

    beforeAll(async () => {
      await startAppWithoutWorkers([
        PushSender,
        {
          sendEach: (messages: PushMessage[]) => {
            late.getStore()?.push(...messages);
            return Promise.resolve(messages.map(() => null));
          },
        },
      ]);
      pairs = await Promise.all(Array.from({ length: PAIRS }, newPair));
    });
    afterAll(stopApp);

    async function newPair(): Promise<Walk['users']> {
      const users = await Promise.all([onboarded(), onboarded()]);
      await Promise.all(
        users.map((user) =>
          as(user).put('/v1/me/device-token', { token: `of ${user.id}` }),
        ),
      );
      return users;
    }

    /**
     * Takes every sequence of `LENGTH` steps from `starts`. A step from where
     * another walk took it already isn't tried again.
     */
    async function explore(starts: Start[]): Promise<void> {
      await part(pairs.flat());
      walks = await Promise.all(
        pairs.map((users, i) => begin(starts[i % starts.length], users)),
      );
      let now = await readBetween(walks);
      for (;;) {
        walks.forEach((walk, i) => look(walk, now[i]));
        const again = walks.map((walk, i) => {
          if (head(walk, [stateOf(walk, now[i])], taken(walk))) return;
          const from = head(
            walk,
            starts.map(({ state }) => state!),
            0,
          );
          return starts.find(({ state }) => state === from);
        });
        if (!walks.some(({ way }) => way)) return;
        await part(walks.flatMap(({ users }, i) => (again[i] ? users : [])));
        await Promise.all(
          again.map(async (start, i) => {
            const { users, way } = walks[i];
            if (start) walks[i] = { ...(await begin(start, users)), way };
          }),
        );
        if (again.some(Boolean)) now = await readBetween(walks);
        const steps = await Promise.all(
          walks.map(async (walk, i) =>
            walk.way ? take(walk, now[i]) : undefined,
          ),
        );
        const after = await readBetween(walks);
        await checkRows();
        await Promise.all(
          walks.map(async (walk, i) => {
            const step = steps[i];
            if (!step) return;
            checkChange(walk, step, now[i], after[i]);
            const state = stateOf(walk, after[i]);
            map.get(step.from)!.set(step.first, state);
            // Both read where nobody stood before, and else the other one does.
            const sides = read.has(state)
              ? step.isNew && step.ok
                ? [walk.users.findIndex(({ id }) => id !== step.by)]
                : []
              : [0, 1];
            read.add(state);
            for (const side of sides) await checkReads(walk, after[i], side);
          }),
        );
        now = after;
      }
    }

    /** Deletes all there is between them. */
    async function part(users: TestUser[]): Promise<void> {
      if (!users.length) return;
      const ids = users.map((user) => user.id);
      const rooms = db
        .selectFrom('chat_rooms')
        .select('id')
        .where('type', '=', 'direct')
        .where('created_by', 'in', ids);
      await db.deleteFrom('reports').where('reporter_id', 'in', ids).execute();
      await db
        .deleteFrom('notifications')
        .where('user_id', 'in', ids)
        .execute();
      await db
        .deleteFrom('messages')
        .where('chat_room_id', 'in', rooms)
        .execute();
      await db.deleteFrom('chat_rooms').where('id', 'in', rooms).execute();
      await db.deleteFrom('blocks').where('blocker_id', 'in', ids).execute();
      await db
        .deleteFrom('friendships')
        .where('requester_id', 'in', ids)
        .execute();
    }

    async function begin(start: Start, users: Walk['users']): Promise<Walk> {
      if (start.friends) await befriend(...users);
      const id = randomUUID();
      if (IN_SESSION.includes(start.area))
        await createSession(users[0], {
          id,
          name: `Session ${id}`,
          privacy: start.privacy,
        });
      const walk: Walk = { users, session: id, start, done: [], hidden: false };
      for (const step of start.after) {
        const [now] = await readBetween([walk]);
        await possible(walk, now).get(step)!.run();
        walk.done.push(step);
      }
      return walk;
    }

    /** The steps since the start. */
    const taken = ({ done, start }: Walk) => done.length - start.after.length;

    const fail = (rule: string, walk: Walk) =>
      void broken.add(`${rule}: ${walk.done.slice(-8).join(', ')}`);

    /** What stands between the two of each walk, in their order. */
    async function readBetween(of: Walk[]): Promise<Between[]> {
      const { rows } = await sql<Between>`select
          (select to_jsonb(f) from friendships f where least(f.requester_id, f.addressee_id) = least(w.host, w.guest)
            and greatest(f.requester_id, f.addressee_id) = greatest(w.host, w.guest)) as friendship,
          array(select b.blocker_id::text from blocks b where b.blocker_id in (w.host, w.guest)) as blockers,
          (select to_jsonb(r) || jsonb_build_object('changed_at', (select max(c.changed_at) from chat_room_changes c where c.chat_room_id = r.id)) from chat_rooms r where r.type = 'direct' and r.created_by in (w.host, w.guest)) as room,
          exists (select 1 from notifications n where n.type = 'friend_request' and n.user_id in (w.host, w.guest)) as asked,
          (select to_jsonb(i) from invitations i where i.session_id = w.session_id order by (i.status = 'pending') desc, i.sent_at desc limit 1) as invitation,
          (select jr.status from join_requests jr where jr.session_id = w.session_id order by jr.requested_at desc limit 1) as request,
          exists (select 1 from participations p where p.session_id = w.session_id and p.user_id = w.guest and p.status = 'joined') as joined,
          (select r.hide_session from reports r where r.session_id = w.session_id and r.reporter_id = w.guest and r.status = 'pending') as reported,
          (select s.confirmation_deadline from sessions s where s.id = w.session_id and s.status in ('open', 'confirmed') and s.deadline_outcome is null) as deadline,
          coalesce((select jsonb_object_agg(sender_id, jsonb_build_object('id', id, 'withheld', withheld, 'marked', marked)) from (
            select distinct on (m.sender_id) m.sender_id, m.id, exists (select 1 from message_hides h where h.message_id = m.id) as withheld,
              r.pinned_message_id = m.id or exists (select 1 from message_reactions x where x.message_id = m.id) as marked from messages m
            join chat_rooms r on r.id = m.chat_room_id
            where r.type = 'direct' and r.created_by in (w.host, w.guest) and m.unsent_at is null
            order by m.sender_id, m.sent_at desc
          ) l), '{}') as last
        from unnest(${of.map((w) => w.users[0].id)}::uuid[], ${of.map((w) => w.users[1].id)}::uuid[], ${of.map((w) => w.session)}::uuid[])
          with ordinality as w(host, guest, session_id, n)
        order by w.n`.execute(db);
      return rows;
    }

    /** Where the two stand, without the ids. */
    function stateOf(walk: Walk, now: Between): string {
      const { users, start } = walk;
      const who = (id?: string) => users.findIndex((user) => user.id === id);
      const { friendship, room, invitation } = now;
      return [
        start.area,
        start.privacy,
        friendship && `${friendship.status} ${who(friendship.requester_id)}`,
        now.asked,
        now.blockers.map(who),
        room && `${room.request_status} ${who(room.created_by)}`,
        ...users.map(({ id }) => {
          const { withheld, marked } = now.last[id] ?? {};
          return `${withheld} ${marked}`;
        }),
        invitation?.status,
        now.request,
        now.joined,
        now.reported,
        now.deadline === null,
        walk.hidden,
      ].join();
    }

    /** What the two can do now, by who and name. */
    function possible(walk: Walk, now: Between) {
      return new Map(
        walk.users.flatMap((me, i) =>
          Object.entries(stepsOf(walk, me, walk.users[1 - i], now)).flatMap(
            ([name, run]) =>
              run
                ? [
                    [
                      `${i ? 'guest' : 'host'} ${name}`,
                      { name, by: me.id, run },
                    ],
                  ]
                : [],
          ),
        ),
      );
    }

    /** Writes down what can be done where it stands. */
    function look(walk: Walk, now: Between): void {
      const state = stateOf(walk, now);
      walk.start.state ??= state;
      if (!map.has(state))
        map.set(
          state,
          new Map(
            [...possible(walk, now)]
              .filter(([, { name }]) => AREAS[walk.start.area].includes(name))
              .map(([step]) => [step, null]),
          ),
        );
    }

    /**
     * Sends the walk the shortest way from one of `states`, after `taken` steps,
     * to a step nobody took and no other walk is heading for; answers where from.
     */
    function head(walk: Walk, states: string[], taken: number) {
      walk.way = undefined;
      const aims = new Set(walks.map(({ way }) => way?.aim));
      const seen = new Set<string>();
      let ways = states.map((at) => ({ from: at, first: '', at }));
      for (let steps = taken; steps < LENGTH; steps++) {
        const next: typeof ways = [];
        for (const { from, first, at } of ways) {
          if (seen.has(at)) continue;
          seen.add(at);
          for (const [name, to] of map.get(at) ?? []) {
            const aim = `${at} ${name}`;
            if (to !== null) next.push({ from, first: first || name, at: to });
            else if (!aims.has(aim)) {
              walk.way = { from, first: first || name, aim };
              return from;
            }
          }
        }
        ways = next;
      }
    }

    async function take(walk: Walk, now: Between): Promise<Done> {
      const { first } = walk.way!;
      const from = stateOf(walk, now);
      const isNew = map.get(from)!.get(first) === null;
      const { name, by, run } = possible(walk, now).get(first)!;
      const { status, body } = await run();
      walk.done.push(`${first} ${status}`);
      if (status >= 500) fail(`500 ${JSON.stringify(body)}`, walk);
      if (name === 'hide session' && status < 300) walk.hidden = true;
      return { from, first, name, by, ok: status < 300, isNew };
    }

    /** Rules on what one step may change. */
    function checkChange(
      walk: Walk,
      { name, by, ok }: Done,
      before: Between,
      after: Between,
    ): void {
      if (
        before.friendship?.status === 'accepted' &&
        after.friendship?.id !== before.friendship.id &&
        !['unfriend', 'block'].includes(name)
      )
        fail('a friendship ended that nobody ended', walk);
      const { room } = before;
      if (
        name === 'read' &&
        room &&
        room.created_by !== by &&
        ['pending', 'declined'].includes(room.request_status!) &&
        after.room?.changed_at !== room.changed_at
      )
        fail('the sender of a request is signalled that it was read', walk);
      if (
        name === 'reject' &&
        ok &&
        ['pending', 'declined'].includes(after.invitation?.status ?? '')
      )
        fail('someone rejected can still accept an invitation', walk);
    }

    /** Rules on the rows, whatever led to them. */
    async function checkRows(): Promise<void> {
      const hosts = walks.map((walk) => walk.users[0].id);
      const { rows } = await sql<{ rule: string; host: string }>`
      with pairs as (
        select g.host, g.guest, g.session_id, s.privacy
        from unnest(${hosts}::uuid[], ${walks.map((w) => w.users[1].id)}::uuid[], ${walks.map((w) => w.session)}::uuid[]) as g(host, guest, session_id)
        left join sessions s on s.id = g.session_id
      ),
      blocked as (
        select p.* from pairs p where exists (
          select 1 from blocks b where (b.blocker_id = p.host and b.blocked_id = p.guest)
            or (b.blocker_id = p.guest and b.blocked_id = p.host))
      ),
      friends as (
        select p.* from pairs p join friendships f on f.status = 'accepted'
          and f.requester_id in (p.host, p.guest) and f.addressee_id in (p.host, p.guest)
      ),
      rooms as (
        select p.host, p.guest, r.* from pairs p
        join chat_rooms r on r.type = 'direct' and r.created_by in (p.host, p.guest)
      )
      select 'a block leaves a friendship' as rule, p.host from blocked p
        join friendships f on f.requester_id in (p.host, p.guest) and f.addressee_id in (p.host, p.guest)
      union all select 'a block leaves an invitation that can be accepted', p.host from blocked p
        join invitations i on i.session_id = p.session_id and i.user_id = p.guest and i.status in ('pending', 'declined')
      union all select 'a block leaves a join request', p.host from blocked p
        join join_requests jr on jr.session_id = p.session_id and jr.user_id = p.guest and jr.status = 'pending'
      union all select 'a friend_only session invites someone who is no friend', p.host from pairs p
        join invitations i on i.session_id = p.session_id and i.user_id = p.guest and i.status in ('pending', 'declined')
        where p.privacy = 'friend_only' and p.host not in (select host from friends)
      union all select 'friends have a message request', p.host from friends p
        join rooms r on r.host = p.host where r.request_status in ('pending', 'declined')
      union all select 'the recipient answered a message request that is still pending', r.host from rooms r
        where r.request_status = 'pending' and (
          exists (select 1 from messages m where m.chat_room_id = r.id and m.sender_id <> r.created_by)
          or exists (select 1 from message_reactions x join messages m on m.id = x.message_id where m.chat_room_id = r.id and x.user_id <> r.created_by)
          or r.pinned_message_id is not null)
      union all select 'an unsent message keeps something', r.host from rooms r
        join messages m on m.chat_room_id = r.id and m.unsent_at is not null
        where m.content is not null or r.pinned_message_id = m.id
          or exists (select 1 from message_reactions x where x.message_id = m.id)
      union all select 'the session chat and the participants differ', p.host from pairs p
        join chat_rooms r on r.session_id = p.session_id
        where exists (select 1 from participations x where x.session_id = p.session_id and x.user_id = p.guest and x.status = 'joined')
          <> exists (select 1 from chat_members c where c.chat_room_id = r.id and c.user_id = p.guest)
      union all select 'someone is told twice about friend requests in a day', n.user_id from notifications n
        where n.type = 'friend_request' and n.user_id = any(${walks.flatMap((w) => w.users.map((u) => u.id))}::uuid[])
        group by n.user_id, n.actor_id having count(*) > 1
    `.execute(db);
      for (const { rule, host } of rows)
        fail(
          rule,
          walks.find((w) => w.users.some((u) => u.id === host))!,
        );
    }

    /** Rules on what one of the two reads. */
    async function checkReads(
      walk: Walk,
      now: Between,
      side: number,
    ): Promise<void> {
      const me = walk.users[side];
      const other = walk.users[1 - side];
      const { area } = walk.start;
      const chats = IN_CHATS.includes(area);
      const inSession = IN_SESSION.includes(area);
      const notified = inSession || area === 'request';
      const get = async (path: string) => (await as(me).get(`/v1${path}`)).body;
      const list = (of: boolean, path: string) =>
        of ? get(path) : Promise.resolve({ items: [] });
      const [self, active, archived, requests, sessions, friends] =
        await Promise.all([
          get('/me'),
          list(chats, '/chats?filter=active'),
          list(chats, '/chats?filter=archived'),
          list(chats, '/chats?filter=requests'),
          list(notified, '/notifications?tab=sessions&limit=50'),
          list(notified, '/notifications?tab=friends&limit=50'),
        ]);
      const check = (rule: string, holds: boolean) => {
        if (!holds) fail(`${side ? 'guest' : 'host'}: ${rule}`, walk);
      };
      check(
        'unread_chat_count is the unread chats of the list',
        !chats ||
          self.unread_chat_count ===
            active.items.filter((r: { unread_count: number }) => r.unread_count)
              .length,
      );
      check(
        'message_request_count is the length of the list',
        !chats || self.message_request_count === requests.items.length,
      );
      const feed = [...sessions.items, ...friends.items] as {
        id: string;
        type: string;
        is_read: boolean;
        needs_action: boolean;
        actor: { id: string } | null;
        session: { id: string } | null;
      }[];
      check(
        'the requests are from nobody the reader blocked',
        !now.blockers.includes(me.id) ||
          !requests.items.some(
            (r: { other_user: { id: string } }) => r.other_user.id === other.id,
          ),
      );
      check(
        'unread_notification_count is the unread notifications of the feed',
        self.unread_notification_count ===
          feed.filter((n) => !n.is_read).length,
      );
      const asked = feed
        .filter((n) => n.needs_action)
        .map((n) => `${n.type} ${n.actor?.id} ${n.session?.id}`);
      check(
        'one notification asks for each answer',
        new Set(asked).size === asked.length,
      );
      if (now.blockers.length)
        check(
          'the feed shows nothing of someone across a block',
          !feed.some((n) => n.actor?.id === other.id),
        );
      if (inSession) {
        const { status, body: session } = await as(me).get(
          `/v1/sessions/${walk.session}`,
        );
        if (now.joined || side === 0 || !now.blockers.length)
          check('the session is shown to who may see it', status === 200);
        else check('a block hides the session', status === 404);
        if (status === 404)
          check(
            'the feed shows no session a block hides',
            !feed.some((n) => n.session?.id === walk.session),
          );
        if (side && status === 200)
          check(
            'an invitation shows whatever became of it',
            now.invitation?.status === 'accepted' ||
              session.my_invitation?.id === now.invitation?.id,
          );
        if (side && walk.hidden) {
          const { items } = await get(`/sessions?q=Session ${walk.session}`);
          check('a hidden session is out of the search', items.length === 0);
        }
      }
      // A push job may run late: it sends only what its reader can open then.
      const listed = [active, archived, requests].flatMap(({ items }) => items);
      const pushes = await latePushes(me);
      check(
        'a late push is about a notification of the feed',
        pushes.every(
          ({ notification_id: id }) => !id || feed.some((n) => n.id === id),
        ),
      );
      if (!now.room) return;
      const [room, page] = await Promise.all([
        get(`/chats/${now.room.id}`),
        get(`/chats/${now.room.id}/messages?limit=100`),
      ]);
      const theirs = room.members.find(
        (m: { user: { id: string } }) => m.user.id === other.id,
      );
      if (
        now.room.created_by === me.id &&
        ['pending', 'declined'].includes(now.room.request_status!)
      )
        check(
          'the sender of a request sees no sign that it was read',
          theirs.last_read_at === null,
        );
      const shown = new Set(page.items.map((m: { id: string }) => m.id));
      check(
        'a reply quotes no message its reader never got',
        page.items.every(
          (m: { reply_to: { id: string } | null }) =>
            !m.reply_to || shown.has(m.reply_to.id),
        ),
      );
      check(
        'a late push is about a message the reader can open',
        pushes.every(
          ({ message_id: id }) =>
            !id ||
            (shown.has(id) && listed.some((chat) => chat.id === now.room!.id)),
        ),
      );
    }

    /** What reaches someone when the push jobs of the last they were sent run now. */
    async function latePushes(me: TestUser): Promise<PushMessage['data'][]> {
      const [messages, notifications] = await Promise.all([
        db
          .selectFrom('messages as m')
          .innerJoin('chat_members as c', 'c.chat_room_id', 'm.chat_room_id')
          .select('m.id')
          .where('c.user_id', '=', me.id)
          .where('m.sender_id', '!=', me.id)
          .where('m.event', 'is', null)
          .orderBy('m.sent_at', 'desc')
          .limit(4)
          .execute(),
        db
          .selectFrom('notifications')
          .select('id')
          .where('user_id', '=', me.id)
          .orderBy('sent_at', 'desc')
          .limit(4)
          .execute(),
      ]);
      const pushes: PushMessage[] = [];
      await late.run(pushes, () =>
        Promise.all([
          ...messages.map(({ id }) =>
            app.get(ChatsService).pushMessage({ message_id: id }),
          ),
          ...notifications.map(({ id }) =>
            app.get(NotificationsService).deliver({ notification_id: id }),
          ),
        ]),
      );
      return pushes
        .filter(({ token }) => token === `of ${me.id}`)
        .map(({ data }) => data);
    }

    it.each(areas)(
      'breaks no rule: %s',
      async (area) => {
        broken.clear();
        await explore(STARTS.filter((start) => start.area === area));
        expect([...broken]).toEqual([]);
      },
      60_000,
    );
  });

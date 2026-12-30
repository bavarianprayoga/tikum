import { randomUUID } from 'node:crypto';
import request from 'supertest';
import { z } from 'zod';
import { PushSender } from '../src/notifications/domain/push.js';
import { PlacesProvider } from '../src/reference/domain/places-provider.js';
import {
  app,
  as,
  befriend,
  createSession,
  db,
  HOUR,
  inviteFriend,
  onboarded,
  participate,
  PIN,
  sessionBody,
  setSession,
  startApp,
  stopApp,
  type TestUser,
} from './harness.js';
import { routes, type Input, type Route } from './routes.js';

type Json = Record<string, unknown>;
/** Real things of one caller, for the ids a route takes. */
type Scene = Record<
  | 'user_id'
  | 'sessions'
  | 'chats'
  | 'messages'
  | 'invitations'
  | 'friends'
  | 'notifications',
  string
>;
/** One request field with a value a client could send, and the rest valid. */
interface Attack {
  field: string;
  value: unknown;
  whole: unknown;
}

interface Parts {
  param: Json;
  query?: unknown;
  body?: unknown;
}

const LONG = 'x'.repeat(10_000);
/** Characters that show as nothing: a zero-width space, the Hangul filler and the braille blank. */
const INVISIBLE = '\u200b\u3164\u2800';
const NUL = 'a\0b';
/** Text to find again in the logs. */
const MARKER = `marker${randomUUID()}`;
const STRINGS = ['', '   ', INVISIBLE, NUL, LONG, MARKER];
const NUMBERS = [
  0,
  -1,
  1.5,
  2 ** 31,
  Number.MAX_SAFE_INTEGER,
  Number.MAX_VALUE,
];
const TIMES = ['0000-01-01T00:00:00.000Z', '9999-12-31T23:59:59.999Z'];

type Def = {
  type: string;
  shape?: Record<string, z.ZodType>;
  element?: z.ZodType;
  innerType?: z.ZodType;
  in?: z.ZodType;
  out?: z.ZodType;
  options?: z.ZodType[];
  values?: unknown[];
  entries?: Record<string, unknown>;
  format?: string;
  checks?: { _zod: { def: { format?: string } } }[];
};
const defOf = (schema: z.ZodType) => schema._zod.def as unknown as Def;
const formatOf = ({ format, checks }: Def) =>
  format ?? checks?.map((c) => c._zod.def.format).find((f) => f);
const accepts = (schema: z.ZodType, value: unknown) =>
  schema.safeParse(value).success;

/** Every field below `schema` in turn with every value of `STRINGS`, `NUMBERS` and the like. */
function attacks(
  schema: z.ZodType,
  name: string,
  valid: (name: string, schema: z.ZodType) => unknown,
): Attack[] {
  const def = defOf(schema);
  const leaf = (values: unknown[]) =>
    values.map((value) => ({ field: name, value, whole: value }));
  switch (def.type) {
    case 'object': {
      const base = valid(name, schema) as Json;
      return Object.entries(def.shape!).flatMap(([key, field]) =>
        attacks(field, key, valid).map(({ field: at, value, whole }) => ({
          field: name ? `${name}.${at}` : at,
          value,
          whole: { ...base, [key]: whole },
        })),
      );
    }
    case 'array': {
      const one = valid(name, def.element!);
      return [
        ...leaf([[], [one, one], Array(1_000).fill(one)]),
        ...attacks(def.element!, name, valid).map((attack) => ({
          ...attack,
          whole: [attack.whole],
        })),
      ];
    }
    case 'nullable':
      return [...leaf([null]), ...attacks(def.innerType!, name, valid)];
    case 'optional':
    case 'default':
      return attacks(def.innerType!, name, valid);
    case 'union':
      return def.options!.flatMap((option) => attacks(option, name, valid));
    case 'pipe':
      return [
        ...attacks(def.in!, name, valid),
        // A number in a query string.
        ...(def.out && holdsNumber(def.out) ? leaf(NUMBERS.map(String)) : []),
      ];
    case 'number':
      return leaf(NUMBERS);
    case 'string':
      switch (formatOf(def)) {
        case 'uuid':
          return leaf([(valid(name, schema) as string).toUpperCase()]);
        case 'datetime':
          return leaf(TIMES);
        case 'date':
          return leaf(TIMES.map((time) => time.slice(0, 10)));
        default:
          return leaf(STRINGS);
      }
    case 'enum':
      return leaf(Object.values(def.entries!));
    case 'boolean':
      return leaf([true, false]);
    default:
      return [];
  }
}

/** The top-level fields of a route's query and body. */
const fieldsOf = (route: Route): Record<string, z.ZodType> =>
  Object.assign({}, ...route.inputs.map((input) => shapeOf(input.schema)));

function shapeOf(schema: z.ZodType): Record<string, z.ZodType> {
  const def = defOf(schema);
  if (def.shape) return def.shape;
  return Object.assign(
    {},
    ...[def.innerType, def.in, ...(def.options ?? [])]
      .filter((inner) => inner !== undefined)
      .map(shapeOf),
  );
}

function holdsNumber(schema: z.ZodType): boolean {
  const def = defOf(schema);
  return def.type === 'number' || (!!def.out && holdsNumber(def.out));
}

describe('Every route (e2e)', () => {
  const logged: string[] = [];
  /** Reading changes nothing, so those routes share one world. */
  let reads: ReturnType<typeof world>;
  /** What each request of the sweep answered. */
  const answers: {
    route: Route;
    input: Input;
    attack: Attack;
    status: number;
  }[] = [];
  const show = ({ route, attack, status }: (typeof answers)[number]) =>
    `${route.verb} ${route.path} ${attack.field}=${JSON.stringify(attack.value)?.slice(0, 40)} → ${status}`;

  beforeAll(async () => {
    await startApp(
      [
        PlacesProvider,
        {
          autocomplete: () => Promise.resolve([]),
          reverseGeocode: () => Promise.resolve(null),
          details: () =>
            Promise.resolve({
              placeId: 'ChIJ',
              name: 'GOR',
              address: 'Jl. Uji 1',
              location: PIN,
            }),
        },
      ],
      [
        PushSender,
        { sendEach: (m: unknown[]) => Promise.resolve(m.map(() => null)) },
      ],
    );
    const log = (...line: unknown[]) => void logged.push(line.join(' '));
    app.useLogger({ log, warn: log, error: log, fatal: log });
    await sweep();
  }, 60_000);
  afterAll(stopApp);

  /**
   * A caller, a friend and what `route` names. The two scenes hold a session
   * still to come and one under way, and a group and a direct chat.
   */
  async function world(
    route?: Route,
  ): Promise<{ caller: TestUser; scenes: Scene[] }> {
    const names =
      route && `${route.path} ${Object.keys(fieldsOf(route)).join(' ')}`;
    const [caller, other] = await Promise.all([onboarded(), onboarded()]);
    const shared = {
      user_id: other.id,
      friends: await befriend(caller, other),
      invitations: '',
      notifications: '',
    };
    const scenes: Scene[] = [
      { ...shared, sessions: '', chats: '', messages: '' },
      { ...shared, sessions: '', chats: '', messages: '' },
    ];
    const needs = (what: RegExp) => !names || what.test(names);
    await Promise.all([
      needs(/session/) &&
        Promise.all(
          scenes.map(async (scene, past) => {
            scene.sessions = (await createSession(caller)).id;
            if (!past) return;
            await participate(scene.sessions, other);
            await setSession(scene.sessions, {
              status: 'confirmed',
              confirmation_deadline: new Date(Date.now() - 2 * HOUR),
              start_time: new Date(Date.now() - HOUR),
              end_time: new Date(Date.now() + HOUR),
            });
          }),
        ),
      needs(/chat|message/) &&
        Promise.all(
          scenes.map(async (scene, direct) => {
            const { body: room } = await as(caller).post(
              '/v1/chats',
              direct
                ? { type: 'direct', user_id: other.id }
                : { type: 'group', name: 'Crew', member_ids: [other.id] },
            );
            scene.chats = room.id;
            const { body: message } = await as(direct ? other : caller).post(
              `/v1/chats/${room.id}/messages`,
              { id: randomUUID(), content: 'Hi' },
            );
            scene.messages = message.id;
          }),
        ),
      needs(/invitations\/|notifications\//) &&
        createSession(other).then(async ({ id }) => {
          const invitations = await inviteFriend(other, id, caller);
          const { body } = await as(caller).get('/v1/notifications');
          for (const scene of scenes)
            Object.assign(scene, {
              invitations,
              notifications: body.items[0].id,
            });
        }),
    ]);
    return { caller, scenes };
  }

  /** Sends every attack on every route that takes input, and a valid request last. */
  async function sweep(): Promise<void> {
    reads = world();
    const queue = routes(app).filter((route) => route.inputs.length);
    const work = async () => {
      for (let route = queue.shift(); route; route = queue.shift())
        await attackRoute(
          route,
          await (route.verb === 'get' ? reads : world(route)),
        );
    };
    await Promise.all(Array.from({ length: 6 }, work));
  }

  async function attackRoute(
    route: Route,
    { caller, scenes }: Awaited<ReturnType<typeof world>>,
  ): Promise<void> {
    for (const [i, scene] of scenes.entries()) {
      const valid = validIn(route, scene);
      const base: Parts = { param: {} };
      for (const { in: at, name, schema } of route.inputs)
        if (at === 'param') base.param[name!] = valid(name!, schema);
        else base[at] = valid('', schema);
      const session = await db
        .selectFrom('sessions')
        .selectAll()
        .where('id', '=', scene.sessions || null)
        .executeTakeFirst();
      const answer = async (input: Input, attack: Attack, parts: Parts) => {
        const { status } = await send(route, caller, parts);
        answers.push({ route, input, attack, status });
        // The next request finds the session as this one did.
        if (session && route.verb !== 'get' && status < 300) {
          await db
            .updateTable('sessions')
            .set({ rescheduled_from_id: null })
            .where('rescheduled_from_id', '=', session.id)
            .execute();
          await setSession(session.id, session);
        }
      };
      // A route that names no session and no chat is the same in both scenes.
      const { sessions, chats, messages } = scene;
      const used = JSON.stringify(base);
      if (
        i &&
        ![sessions, chats, messages].some((id) => id && used.includes(id))
      )
        break;
      for (const input of route.inputs)
        for (const attack of attacks(input.schema, input.name ?? '', valid)) {
          // The pipe refuses a null character after the schema took it.
          if (!accepts(input.schema, attack.whole) && attack.value !== NUL)
            continue;
          // A client's id names one thing: the next needs its own.
          if (base.body && 'id' in (base.body as Json) && attack.field !== 'id')
            attack.whole = { ...(attack.whole as Json), id: randomUUID() };
          await answer(
            input,
            attack,
            input.in === 'param'
              ? {
                  ...base,
                  param: { ...base.param, [input.name!]: attack.whole },
                }
              : { ...base, [input.in]: attack.whole },
          );
        }
      await answer(
        route.inputs[0],
        { field: 'valid', value: base, whole: base },
        base,
      );
    }
  }

  /** A valid value for the field `name` of `route`, from the scene where it names something. */
  const validIn = (route: Route, scene: Scene) =>
    function valid(name: string, schema: z.ZodType): unknown {
      const segments = route.path.split('/');
      const named: Json = {
        user_id: scene.user_id,
        user_ids: scene.user_id,
        member_ids: scene.user_id,
        mentions: scene.user_id,
        session_id: scene.sessions,
        chat_room_id: scene.chats,
        message_id: scene.messages,
        reply_to_id: scene.messages,
        before: scene.messages,
        after: scene.messages,
        around: scene.messages,
        reason: route.path === '/v1/reports' ? 'something_else' : 'Rain',
        username: `v${randomUUID().slice(0, 8)}`,
        email: 'someone@example.com',
        time_from: '10:00',
        time_to: '20:00',
        lat: PIN.lat,
        lng: PIN.lng,
      };
      const def = defOf(schema);
      switch (def.type) {
        case 'object': {
          const wholes: Record<string, Json> = {
            'post /v1/sessions': sessionBody(),
            'post /v1/reports': { user_id: scene.user_id },
            [`post /v1/chats/:id/messages`]: { content: 'Hi' },
          };
          return {
            ...Object.fromEntries(
              Object.entries(def.shape!)
                .filter(([, field]) => !accepts(field, undefined))
                .map(([key, field]) => [key, valid(key, field)]),
            ),
            ...(name ? {} : wholes[`${route.verb} ${route.path}`]),
          };
        }
        case 'array':
          return [valid(name, def.element!)];
        case 'optional':
        case 'nullable':
        case 'default':
          return valid(name, def.innerType!);
        case 'union':
          return valid(name, def.options![0]);
        case 'pipe':
          return def.out && holdsNumber(def.out)
            ? String((named[name] as number | undefined) ?? 2)
            : valid(name, def.in!);
        case 'enum':
          return Object.values(def.entries!)[0];
        case 'literal':
          return def.values![0];
        case 'boolean':
          return true;
        case 'number':
          return named[name] ?? 2;
      }
      if (name in named) return named[name];
      // `:id` names what the segment before it lists.
      const listed = segments[segments.indexOf(`:${name}`) - 1];
      if (listed === 'users') return scene.user_id;
      if (listed in scene) return scene[listed as keyof Scene];
      return formatOf(def) === 'uuid' ? randomUUID() : 'Sample';
    };

  async function send(route: Route, caller: TestUser, parts: Parts) {
    const path = route.path.replace(/:(\w+)/g, (_, name: string) =>
      encodeURIComponent(String(parts.param[name])),
    );
    const sent = request(app.getHttpServer())
      [route.verb](path)
      .set({ Authorization: `Bearer ${caller.token}` });
    if (parts.query) void sent.query(parts.query as object);
    if (parts.body !== undefined) void sent.send(parts.body as object);
    return sent;
  }

  it('answers no request with 500, whatever a field holds', () => {
    expect(answers.filter((a) => a.status >= 500).map(show)).toEqual([]);
  });

  it('accepts the valid request of every route', () => {
    // Else the sweep never gets past the validation of that route.
    const valid = answers.filter((a) => a.attack.field === 'valid');
    const accepted = new Set(
      valid.filter((a) => a.status !== 400).map((a) => a.route.handler),
    );
    expect(
      valid
        .filter((a) => !accepted.has(a.route.handler))
        .map((a) => `${show(a)} ${JSON.stringify(a.attack.value)}`),
    ).toEqual([]);
  });

  it('reads an id in capitals as the id Postgres has', () => {
    const inCapitals = answers.filter(
      ({ input, attack: { value, whole } }) =>
        /^[0-9A-F-]{36}$/.test(value as string) &&
        JSON.stringify(input.schema.parse(whole)).includes(value as string),
    );
    expect(inCapitals.map(show)).toEqual([]);
  });

  it('answers no cursor of its own with 500, whatever its key holds', async () => {
    const { caller, scenes } = await reads;
    const lists = routes(app).filter((route) => 'cursor' in fieldsOf(route));
    const read = async (route: Route, query: Json) => {
      const param = Object.fromEntries(
        route.inputs
          .filter((input) => input.in === 'param')
          .map(({ name, schema }) => [
            name,
            validIn(route, scenes[0])(name!, schema),
          ]),
      );
      return send(route, caller, { param, query });
    };
    const answered: string[] = [];
    for (const route of lists) {
      const query = validIn(route, scenes[0])(
        '',
        route.inputs.find((input) => input.in === 'query')!.schema,
      ) as Json;
      const { body } = await read(route, { ...query, limit: 1 });
      if (!body.next_cursor) continue;
      const key = JSON.parse(
        Buffer.from(body.next_cursor, 'base64url').toString(),
      ) as unknown[];
      for (const [i, part] of key.entries())
        for (const value of [
          ...(typeof part === 'number' ? NUMBERS : [...TIMES, NUL, LONG]),
          null,
        ]) {
          const cursor = Buffer.from(
            JSON.stringify(key.with(i, value)),
          ).toString('base64url');
          const { status } = await read(route, { ...query, cursor });
          if (status >= 500)
            answered.push(
              `${route.path} cursor[${i}]=${JSON.stringify(value)?.slice(0, 40)} → ${status}`,
            );
        }
    }
    expect(answered).toEqual([]);
  });

  it('logs no free text of a request', () => {
    expect(answers.some(({ attack }) => attack.value === MARKER)).toBe(true);
    // Google's place ids say nothing about anyone.
    expect(
      logged.filter(
        (line) => line.includes(MARKER) && !line.includes('/v1/places/'),
      ),
    ).toEqual([]);
  });

  it('accepts no blank text and no text of 10,000 characters', () => {
    const taken = answers.filter(
      ({ input, attack, status }) =>
        status < 300 &&
        ((input.in !== 'param' &&
          // Blank, those two are null (chats.md § Share a location).
          !['location.name', 'location.address'].includes(attack.field) &&
          ['', '   '].includes(attack.value as string)) ||
          (input.in === 'body' && attack.value === LONG) ||
          (attack.field === 'name' && attack.value === INVISIBLE)),
    );
    expect(taken.map(show)).toEqual([]);
  });
});

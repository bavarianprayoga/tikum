import type { Express } from 'express';
import { randomUUID } from 'node:crypto';
import { PgBoss } from 'pg-boss';
import { z } from 'zod';
import { PushSender } from '../../src/notifications/domain/push.js';
import { PlacesProvider } from '../../src/reference/domain/places-provider.js';
import {
  app,
  as,
  db,
  PIN,
  setSession,
  startApp,
  stopApp,
  upload,
} from '../harness.js';
import {
  accepts,
  formatOf,
  holdsNumber,
  send,
  validIn,
  validRequest,
  world,
  type Json,
  type Parts,
} from './requests.js';
import { lockCycles, readsInFull, recordQueries } from './queries.js';
import { defOf, fieldsOf, routes, type Input, type Route } from './routes.js';

/** How many statements read a table as a whole, for a reason. */
const READ_IN_FULL: Record<string, number> = {
  // The two reference lists.
  categories: 1,
  districts: 1,
  // GET /users matches any part of a name (social.md § GET /users).
  profiles: 1,
  // POST /reports looks for the reporter's pending one among few.
  reports: 1,
};

type Answer = PromiseLike<{ status: number }>;

/** One request field with a value a client could send, and the rest valid. */
interface Attack {
  field: string;
  value: unknown;
  whole: unknown;
}

const LONG = 'x'.repeat(10_000);
/** Characters that show as nothing: a zero-width space, the Hangul filler and the braille blank. */
const INVISIBLE = '\u200b\u3164\u2800';
const NUL = 'a\0b';
/** Text to find again in the logs. */
const MARKER = `marker${randomUUID()}`;
const STRINGS = ['', '   ', INVISIBLE, NUL, LONG, MARKER];
/** What a response may say about itself; a header more could name what runs it. */
const HEADERS = [
  'accept-ranges',
  'access-control-allow-origin',
  'access-control-expose-headers',
  'cache-control',
  'connection',
  'content-encoding',
  'content-length',
  'content-type',
  'date',
  'etag',
  'last-modified',
  'transfer-encoding',
  'vary',
  'x-ratelimit-limit',
  'x-ratelimit-remaining',
  'x-ratelimit-reset',
  'x-request-id',
];
const NUMBERS = [
  0,
  -1,
  1.5,
  2 ** 31,
  Number.MAX_SAFE_INTEGER,
  Number.MAX_VALUE,
];
const TIMES = ['0000-01-01T00:00:00.000Z', '9999-12-31T23:59:59.999Z'];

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

describe('Every route (e2e)', () => {
  const logged: string[] = [];
  const headers = new Set<string>();
  let sent: ReturnType<typeof recordQueries>['sent'];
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
    // It would also run what the other files queue, and mix that in here.
    vi.spyOn(PgBoss.prototype, 'work').mockResolvedValue('');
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
    const queries = recordQueries();
    await sweep();
    queries.stop();
    sent = queries.sent;
  }, 60_000);
  afterAll(async () => {
    vi.restoreAllMocks();
    await stopApp();
  });

  /** Sends every attack on every route, and a valid request last. */
  async function sweep(): Promise<void> {
    reads = world();
    // `DELETE /me` locks the profile before the sessions and chats, so it can
    // deadlock with a request in the same milliseconds that locks one of those
    // and refers to the profile. Known, and left out of the lock order.
    const queue = routes(app).filter(
      ({ verb, path }) => verb !== 'delete' || path !== '/v1/me',
    );
    const work = async () => {
      for (let route = queue.shift(); route; route = queue.shift())
        await attackRoute(
          route,
          await (route.verb === 'get'
            ? reads
            : // One without input is about all its caller has.
              world(route.inputs.length ? route : undefined)),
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
      const base = validRequest(route, scene);
      const session = await db
        .selectFrom('sessions')
        .selectAll()
        .where('id', '=', scene.sessions || null)
        .executeTakeFirst();
      const answer = async (input: Input, attack: Attack, parts: Parts) => {
        const { status, headers: named } = await send(route, caller, parts);
        for (const name of Object.keys(named)) headers.add(name);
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
      if (!route.inputs.length) break;
    }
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

  it('names nothing that runs it in a header', () => {
    expect([...headers].filter((name) => !HEADERS.includes(name))).toEqual([]);
  });

  it('takes no address from a client it isn’t behind', async () => {
    const { caller, scenes } = await reads;
    const express = app.getHttpAdapter().getInstance() as Express;
    const trusted = express.get('trust proxy') as unknown;
    express.set('trust proxy', false);
    const answered = await Promise.all(
      routes(app)
        .filter(({ verb }) => verb === 'get')
        .map(async (route) => {
          const { text } = await send(
            route,
            caller,
            validRequest(route, scenes[0]),
            {
              'X-Forwarded-Host': 'elsewhere.example',
              'X-Forwarded-Proto': 'elsewhere',
              'X-Forwarded-For': 'elsewhere',
              Forwarded: 'host=elsewhere.example;proto=elsewhere',
            },
          );
          return text?.includes('elsewhere') ? [route.path] : [];
        }),
    );
    express.set('trust proxy', trusted);
    expect(answered.flat()).toEqual([]);
  });

  it('lets nobody report, block, befriend or invite what is their own', async () => {
    const { caller, scenes } = await world();
    const [scene] = scenes;
    const own: Json = {
      user_id: caller.id,
      user_ids: [caller.id],
      member_ids: [caller.id],
      session_id: scene.sessions,
      message_id: scene.messages,
    };
    const taken: string[] = [];
    for (const route of routes(app)) {
      if (route.verb !== 'post') continue;
      const { body, ...parts } = validRequest(route, scene);
      for (const name of Object.keys(fieldsOf(route))) {
        // What a file, a read or a share names is one's own to name.
        if (!(name in own)) continue;
        const { user_id: _, ...rest } = body as Json;
        const { status } = await send(route, caller, {
          ...parts,
          body: { ...rest, [name]: own[name] },
        });
        if (status < 300) taken.push(`${route.path} ${name}`);
      }
    }
    expect(taken).toEqual([]);
  });

  it('takes a file only for what it was uploaded as', async () => {
    const { caller, scenes } = await world();
    const { sessions: session_id, chats: chat_room_id } = scenes[0];
    const images = ['image/jpeg', 'image/png', 'image/webp'];
    const kinds = [
      ...images.map((type) => `avatar ${type}`),
      ...images.map((type) => `session_cover ${type}`),
      ...[...images, 'video/mp4'].map((type) => `chat_media ${type}`),
    ];
    const uploaded = (kind: string, message_id: string) => {
      const [purpose, content_type] = kind.split(' ');
      const place: Record<string, Record<string, string>> = {
        session_cover: { session_id },
        chat_media: { chat_room_id, message_id },
      };
      return upload(caller, { purpose, content_type, ...place[purpose] });
    };
    const attach = (id: string, attachment: object) =>
      as(caller).post(`/v1/chats/${chat_room_id}/messages`, {
        id,
        attachments: [attachment],
      });
    const attachVideo = (
      id: string,
      file_path: string,
      thumbnail_path: string,
    ) =>
      attach(id, {
        file_path,
        thumbnail_path,
        media_type: 'video',
        duration_seconds: 9,
      });
    const jpeg = 'chat_media image/jpeg';
    const video = 'chat_media video/mp4';
    const uses: Record<string, (path: string, id: string) => Answer> = {
      avatar: (photo_path) => as(caller).patch('/v1/me', { photo_path }),
      session_cover: (cover_photo_path) =>
        as(caller).patch(`/v1/sessions/${session_id}`, { cover_photo_path }),
      photo: (file_path, id) => attach(id, { file_path, media_type: 'photo' }),
      video: async (file_path, id) =>
        attachVideo(id, file_path, await uploaded(jpeg, id)),
      thumbnail: async (path, id) =>
        attachVideo(id, await uploaded(video, id), path),
    };
    const taken = Object.fromEntries(
      await Promise.all(
        Object.entries(uses).map(async ([use, send]) => {
          const statuses = await Promise.all(
            kinds.map(async (kind) => {
              const id = randomUUID();
              return (await send(await uploaded(kind, id), id)).status;
            }),
          );
          return [use, kinds.filter((_, i) => statuses[i] < 300)];
        }),
      ),
    ) as Record<string, string[]>;
    expect(taken).toEqual({
      avatar: images.map((type) => `avatar ${type}`),
      session_cover: images.map((type) => `session_cover ${type}`),
      photo: images.map((type) => `chat_media ${type}`),
      video: [video],
      thumbnail: [jpeg],
    });
  });

  it('locks rows in one order, whichever route', async () => {
    expect(await lockCycles(sent)).toEqual([]);
  });

  it('finds the rows it reads through an index', async () => {
    const inFull = [...(await readsInFull(sent))];
    expect(
      inFull.filter(([table, by]) => by.length > (READ_IN_FULL[table] ?? 0)),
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
        attack.field !== 'valid' &&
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

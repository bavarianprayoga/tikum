import { sql } from 'kysely';
import { ConfigService } from '@nestjs/config';
import { randomUUID } from 'node:crypto';
import pg from 'pg';
import { supabaseKeySet } from '../../src/auth/auth.module.js';
import { JWKS } from '../../src/auth/jwt-auth.guard.js';
import type { AppConfigService } from '../../src/config/env.js';
import {
  app,
  as,
  db,
  onboarded,
  PIN,
  startAppWithoutWorkers,
  stopApp,
  SUPABASE_URL,
  type TestUser,
} from '../harness.js';
import {
  send,
  validRequest,
  world,
  type Json,
  type Parts,
  type Scene,
} from './requests.js';
import { routes, type Route } from './routes.js';

const answer = (status: number, body: string) => () =>
  Promise.resolve(new Response(body, { status }));

/** The ways a service the API calls can fail. */
const FAILURES: Record<string, (init?: RequestInit) => Promise<Response>> = {
  'never answers': (init) =>
    new Promise((_, reject) => {
      init?.signal?.addEventListener('abort', () =>
        reject(init.signal!.reason as Error),
      );
    }),
  'refuses connections': () =>
    Promise.reject(
      new TypeError('fetch failed', { cause: new Error('ECONNREFUSED') }),
    ),
  'answers 500': answer(500, '{"message":"Internal error"}'),
  'refuses the key': answer(
    400,
    '{"error":{"code":400,"message":"API key not valid.","status":"INVALID_ARGUMENT"}}',
  ),
  'answers a page': answer(503, '<html><title>Error</title></html>'),
};

/** What Google answers when all is well. */
function google(url: URL): Response {
  if (url.pathname.endsWith(':autocomplete')) return Response.json({});
  if (url.hostname === 'maps.googleapis.com')
    return Response.json({
      status: 'OK',
      results: [{ formatted_address: 'Jl. Uji 1' }],
    });
  return Response.json({
    id: 'ChIJ',
    displayName: { text: 'GOR' },
    formattedAddress: 'Jl. Uji 1',
    location: { latitude: PIN.lat, longitude: PIN.lng },
  });
}

describe('A service the API calls is down (e2e)', () => {
  const realFetch = globalThis.fetch;
  let failure: string | null = null;
  /** The outside calls since it was last emptied, as `POST https://…/path`. */
  const calls: string[] = [];
  let keySet: ReturnType<typeof supabaseKeySet>;
  /** The routes that call a service, with the status they answer when it's up. */
  const dependent: { route: Route; status: number; calls: string[] }[] = [];
  let caller: TestUser;
  let scene: Scene;

  beforeAll(async () => {
    vi.stubGlobal(
      'fetch',
      (input: string | URL | Request, init?: RequestInit) => {
        const url = new URL(input instanceof Request ? input.url : input);
        calls.push(`${init?.method ?? 'GET'} ${url.origin}${url.pathname}`);
        if (failure) return FAILURES[failure](init);
        return url.origin === SUPABASE_URL
          ? realFetch(input, init)
          : Promise.resolve(google(url));
      },
    );
    // A service has seconds to answer; here a hundredth of that.
    const timeout = AbortSignal.timeout.bind(AbortSignal);
    vi.spyOn(AbortSignal, 'timeout').mockImplementation((ms) =>
      timeout(ms / 100),
    );
    await startAppWithoutWorkers([
      JWKS as unknown as object,
      Object.assign((...args: Parameters<typeof keySet>) => keySet(...args), {
        reload: () => Promise.resolve(),
      }),
    ]);
    keySet = supabaseKeySet(app.get<AppConfigService>(ConfigService));
    app.useLogger(false);

    ({
      caller,
      scenes: [scene],
    } = await world());
    for (const route of routes(app)) {
      if (route.path === '/v1/me' && route.verb === 'delete') continue;
      calls.length = 0;
      const { status } = await send(route, caller, withFiles(route));
      if (calls.length) dependent.push({ route, status, calls: [...calls] });
    }
  }, 30_000);
  afterAll(async () => {
    failure = null;
    vi.unstubAllGlobals();
    vi.restoreAllMocks();
    await stopApp();
  });

  /** A valid request that also names an uploaded file, which the API looks up. */
  function withFiles(route: Route): Parts {
    const parts = validRequest(route, scene);
    const file = `${randomUUID()}.jpg`;
    const body = (parts.body ?? {}) as Json;
    const files: Record<string, Json> = {
      'patch /v1/me': { photo_path: `${caller.id}/${file}` },
      'post /v1/sessions': { cover_photo_path: `${body.id as string}/${file}` },
      'patch /v1/sessions/:id': {
        cover_photo_path: `${scene.sessions}/${file}`,
      },
      'post /v1/chats/:id/messages': {
        attachments: [
          {
            file_path: `${scene.chats}/${body.id as string}/${file}`,
            media_type: 'photo',
          },
        ],
      },
    };
    const named = files[`${route.verb} ${route.path}`];
    return named ? { ...parts, body: { ...body, ...named } } : parts;
  }

  it('finds the routes that call one', () => {
    expect(dependent.length).toBeGreaterThan(5);
  });

  it.each(Object.keys(FAILURES))(
    'answers in time, and never blames the caller, when it %s',
    async (how) => {
      // Fetches the key set. During the failure it would fail first, and every
      // route would answer 502 for that alone.
      await as(caller).get('/v1/me').expect(200);
      failure = how;
      const answers = await Promise.all(
        dependent.map(async ({ route, status: healthy }) => {
          const late = new Promise<{ status: number }>((resolve) =>
            setTimeout(() => resolve({ status: 0 }), 3_000),
          );
          const { status } = await Promise.race([
            send(route, caller, withFiles(route)),
            late,
          ]);
          // Storage's own error answers are 500 (storage.md § Failures).
          const answered =
            how.startsWith('answers') || how.startsWith('refuses the');
          return status === healthy ||
            status === 502 ||
            (answered && status === 500)
            ? []
            : [
                `${route.verb} ${route.path} → ${status}, ${healthy} when it's up`,
              ];
        }),
      );
      failure = null;
      expect(answers.flat()).toEqual([]);
    },
  );

  it.each(Object.keys(FAILURES))(
    'signs nobody out when the key set’s server %s',
    async (how) => {
      keySet = supabaseKeySet(app.get<AppConfigService>(ConfigService));
      failure = how;
      const { status } = await as(caller).get('/v1/me');
      failure = null;
      expect(status).toBe(502);
    },
  );

  // Google bills each call.
  it('lets no account call Google without end', async () => {
    const paid = dependent.filter(({ calls: made }) =>
      made.some((call) => call.includes('googleapis')),
    );
    expect(paid).not.toEqual([]);
    // Not `caller`: the other tests would find its limits used up.
    const eager = await onboarded();
    for (const { route } of paid) {
      const statuses = await Promise.all(
        Array.from({ length: 100 }, () =>
          send(route, eager, validRequest(route, scene)),
        ),
      );
      expect(
        statuses.some(({ status }) => status === 429),
        route.path,
      ).toBe(true);
    }
  });

  it('queues what a request that succeeds leaves to it', async () => {
    // Not `caller`: the other tests still need it.
    const leaver = await onboarded();
    await as(leaver).get('/v1/me').expect(200);
    failure = 'refuses connections';
    await as(leaver).delete('/v1/me').expect(204);
    failure = null;
    const { rows } = await sql<{ name: string }>`
      select name from pgboss.job where data::text like ${`%${leaver.id}%`}
    `.execute(db);
    expect(rows).not.toEqual([]);
  });
});

describe('The database hangs (e2e)', () => {
  let caller: TestUser;

  beforeAll(async () => {
    // Its limits in milliseconds, a twentieth of what they are.
    const { query } = pg.Client.prototype as unknown as {
      query: (...args: unknown[]) => unknown;
    };
    vi.spyOn(pg.Client.prototype, 'query').mockImplementation(function (
      this: pg.Client,
      ...[text, ...rest]: unknown[]
    ) {
      const short =
        typeof text === 'string'
          ? text.replace(
              /(timeout\s*=\s*')(\d+)s'/g,
              (_, set: string, seconds: string) => `${set}${+seconds * 50}ms'`,
            )
          : text;
      return query.call(this, short, ...rest);
    } as typeof pg.Client.prototype.query);
    await startAppWithoutWorkers();
    const { options } = app.get(pg.Pool);
    options.connectionTimeoutMillis! /= 20;
    app.useLogger(false);
    caller = await onboarded();
  });
  afterAll(async () => {
    vi.restoreAllMocks();
    await stopApp();
  });

  it('answers every request in time, more of them than it has connections', async () => {
    const other = new pg.Client(process.env.DATABASE_URL);
    await other.connect();
    await other.query('begin; lock table profiles in access exclusive mode');
    const late = new Promise<string>((resolve) =>
      setTimeout(() => resolve('late'), 5_000),
    );
    const answered = await Promise.all(
      Array.from({ length: 30 }, () =>
        Promise.race([
          as(caller)
            .get('/v1/me')
            .then(({ status }) => status),
          late,
        ]),
      ),
    );
    await other.end();
    expect(answered).not.toContain('late');
    await as(caller).get('/v1/me').expect(200);
  });
});

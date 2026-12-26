import { Controller, Logger } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { Reflector } from '@nestjs/core';
import { ExecutionContextHost } from '@nestjs/core/helpers/execution-context-host.js';
import {
  createLocalJWKSet,
  createRemoteJWKSet,
  customFetch,
  exportJWK,
  generateKeyPair,
  SignJWT,
  type CryptoKey,
  type FetchImplementation,
  type JSONWebKeySet,
  type JWTVerifyGetKey,
} from 'jose';
import type { AppConfigService } from '../config/env.js';
import { Public, type AuthenticatedRequest } from './auth.decorators.js';
import { AuthModule, supabaseKeySet } from './auth.module.js';
import {
  JwtAuthGuard,
  KeySetUnavailable,
  Unauthenticated,
} from './jwt-auth.guard.js';

const SUPABASE_URL = 'http://127.0.0.1:54321';
const ISSUER = `${SUPABASE_URL}/auth/v1`;
const USER_ID = '0b9f7a52-6d1e-4c8a-9d0f-3f2e1a6b7c8d';

@Controller()
class TestController {
  guarded() {}

  @Public()
  open() {}
}

let projectKey: CryptoKey;
let otherKey: CryptoKey;
let keySet: JSONWebKeySet;
let jwks: JWTVerifyGetKey;

beforeAll(async () => {
  const project = await generateKeyPair('ES256');
  projectKey = project.privateKey;
  otherKey = (await generateKeyPair('ES256')).privateKey;
  keySet = {
    keys: [
      { ...(await exportJWK(project.publicKey)), kid: 'project', alg: 'ES256' },
    ],
  };
  jwks = createLocalJWKSet(keySet);
});

/** The app's key set, with `fetch` replaced; `timeoutDuration` 1 ms makes a hanging fetch time out. */
function remoteJwks(fetchImpl: FetchImplementation): JWTVerifyGetKey {
  return createRemoteJWKSet(new URL(`${ISSUER}/.well-known/jwks.json`), {
    [customFetch]: fetchImpl,
    timeoutDuration: 1,
  });
}

function sign(
  overrides: { iss?: string; aud?: string; role?: string; exp?: number } = {},
  key = projectKey,
  kid = 'project',
) {
  return new SignJWT({
    email: 'dina@example.com',
    role: overrides.role ?? 'authenticated',
  })
    .setProtectedHeader({ alg: 'ES256', kid })
    .setSubject(USER_ID)
    .setIssuer(overrides.iss ?? ISSUER)
    .setAudience(overrides.aud ?? 'authenticated')
    .setIssuedAt()
    .setExpirationTime(overrides.exp ?? '1h')
    .sign(key);
}

function run(
  authorization: string | undefined,
  handler: 'guarded' | 'open' = 'guarded',
  keys = jwks,
) {
  const guard = new JwtAuthGuard(
    new Reflector(),
    keys,
    new ConfigService({ SUPABASE_URL }),
  );
  const request = { headers: { authorization } } as AuthenticatedRequest;
  const context = new ExecutionContextHost(
    [request, {}, () => {}],
    TestController,
    TestController.prototype[handler],
  );
  return { request, result: guard.canActivate(context) };
}

describe('JwtAuthGuard', () => {
  it('accepts a valid token and puts the caller on the request', async () => {
    const { request, result } = run(`Bearer ${await sign()}`);
    await expect(result).resolves.toBe(true);
    expect(request.user).toEqual({ id: USER_ID, email: 'dina@example.com' });
  });

  it.each([
    ['a missing header', async () => undefined],
    ['a non-Bearer scheme', async () => `Basic ${await sign()}`],
    ['a malformed token', async () => 'Bearer not-a-jwt'],
    [
      'an expired token',
      async () =>
        `Bearer ${await sign({ exp: Math.floor(Date.now() / 1000) - 60 })}`,
    ],
    [
      'a wrong issuer',
      async () =>
        `Bearer ${await sign({ iss: 'https://evil.example/auth/v1' })}`,
    ],
    ['a wrong audience', async () => `Bearer ${await sign({ aud: 'anon' })}`],
    [
      'a role other than authenticated',
      async () => `Bearer ${await sign({ role: 'anon' })}`,
    ],
    [
      'a token signed by another key',
      async () => `Bearer ${await sign({}, otherKey)}`,
    ],
  ])('rejects %s with UNAUTHENTICATED', async (_case, header) => {
    const { request, result } = run(await header());
    await expect(result).rejects.toBeInstanceOf(Unauthenticated);
    expect(request.user).toBeUndefined();
  });

  it.each<[string, FetchImplementation]>([
    [
      'a network error',
      () =>
        Promise.reject(
          new TypeError('fetch failed', { cause: new Error('ECONNREFUSED') }),
        ),
    ],
    ['a non-200 response', async () => new Response(null, { status: 503 })],
    ['an unparseable response', async () => new Response('<html>')],
    [
      'a timeout',
      (_url, { signal }) =>
        new Promise((_resolve, reject) =>
          signal.addEventListener('abort', () => reject(signal.reason)),
        ),
    ],
  ])(
    'answers a valid token with UPSTREAM_UNAVAILABLE and logs the cause when fetching the key set fails with %s',
    async (_case, fetchImpl) => {
      const warn = vi.spyOn(Logger.prototype, 'warn').mockReturnValue();
      onTestFinished(() => warn.mockRestore());
      const { request, result } = run(
        `Bearer ${await sign()}`,
        'guarded',
        remoteJwks(fetchImpl),
      );
      await expect(result).rejects.toBeInstanceOf(KeySetUnavailable);
      expect(request.user).toBeUndefined();
      expect(warn).toHaveBeenCalledWith(
        expect.stringMatching(/^Key set fetch failed: \w/),
      );
    },
  );

  it.each([
    ['an unknown kid', () => sign({}, otherKey, 'rotated')],
    ['a token signed by another key', () => sign({}, otherKey)],
  ])(
    'still rejects %s with UNAUTHENTICATED after fetching the key set',
    async (_case, token) => {
      const keys = remoteJwks(async () => Response.json(keySet));
      await expect(
        run(`Bearer ${await sign()}`, 'guarded', keys).result,
      ).resolves.toBe(true);
      await expect(
        run(`Bearer ${await token()}`, 'guarded', keys).result,
      ).rejects.toBeInstanceOf(Unauthenticated);
    },
  );

  it('lets @Public() routes through without a token', async () => {
    await expect(run(undefined, 'open').result).resolves.toBe(true);
  });
});

describe('AuthModule key set refresh', () => {
  const config: AppConfigService = new ConfigService({ SUPABASE_URL });
  let fetchMock: ReturnType<typeof vi.fn<typeof fetch>>;
  let keys: ReturnType<typeof supabaseKeySet>;
  let module: AuthModule;

  /** Starts the app's key set and refresh, and waits for the startup load. */
  async function start() {
    vi.useFakeTimers({ toFake: ['setInterval', 'clearInterval', 'Date'] });
    vi.stubGlobal('fetch', fetchMock);
    keys = supabaseKeySet(config);
    module = new AuthModule(keys);
    module.onApplicationBootstrap();
    // Joins the startup fetch rather than starting another (jose: `reload`).
    await keys.reload();
  }

  beforeEach(() => {
    fetchMock = vi.fn<typeof fetch>(async () => Response.json(keySet));
  });

  afterEach(() => {
    module.onApplicationShutdown();
    vi.useRealTimers();
    vi.unstubAllGlobals();
    vi.restoreAllMocks();
  });

  it('answers from the cached key set while the 10-minute refresh is still fetching', async () => {
    await start();
    fetchMock.mockReturnValueOnce(new Promise<Response>(() => {}));

    vi.advanceTimersByTime(600_000);
    expect(fetchMock).toHaveBeenCalledTimes(2);

    await expect(
      run(`Bearer ${await sign()}`, 'guarded', keys).result,
    ).resolves.toBe(true);
  });

  it('keeps the current keys and logs a warning when a refresh fails', async () => {
    const warn = vi
      .spyOn(Logger.prototype, 'warn')
      .mockImplementation(() => {});
    await start();
    fetchMock.mockRejectedValueOnce(new TypeError('fetch failed'));

    vi.advanceTimersByTime(600_000);
    await vi.waitFor(() => expect(warn).toHaveBeenCalledOnce());

    await expect(
      run(`Bearer ${await sign()}`, 'guarded', keys).result,
    ).resolves.toBe(true);
    expect(fetchMock).toHaveBeenCalledTimes(2);
  });

  it('still refetches the key set for an unknown kid', async () => {
    const rotated = await generateKeyPair('ES256');
    await start();
    fetchMock.mockResolvedValueOnce(
      Response.json({
        keys: [
          ...keySet.keys,
          {
            ...(await exportJWK(rotated.publicKey)),
            kid: 'rotated',
            alg: 'ES256',
          },
        ],
      }),
    );

    // jose refetches for an unknown `kid` only after its 30 s cooldown.
    vi.advanceTimersByTime(31_000);
    await expect(
      run(
        `Bearer ${await sign({}, rotated.privateKey, 'rotated')}`,
        'guarded',
        keys,
      ).result,
    ).resolves.toBe(true);
    expect(fetchMock).toHaveBeenCalledTimes(2);
  });
});

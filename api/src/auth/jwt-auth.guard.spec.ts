import { Controller } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { Reflector } from '@nestjs/core';
import { ExecutionContextHost } from '@nestjs/core/helpers/execution-context-host.js';
import {
  createLocalJWKSet,
  exportJWK,
  generateKeyPair,
  SignJWT,
  type CryptoKey,
  type JWTVerifyGetKey,
} from 'jose';
import { Public, type AuthenticatedRequest } from './auth.decorators.js';
import { JwtAuthGuard, Unauthenticated } from './jwt-auth.guard.js';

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
let jwks: JWTVerifyGetKey;

beforeAll(async () => {
  const project = await generateKeyPair('ES256');
  projectKey = project.privateKey;
  otherKey = (await generateKeyPair('ES256')).privateKey;
  jwks = createLocalJWKSet({
    keys: [
      { ...(await exportJWK(project.publicKey)), kid: 'project', alg: 'ES256' },
    ],
  });
});

function sign(
  overrides: { iss?: string; aud?: string; role?: string; exp?: number } = {},
  key = projectKey,
) {
  return new SignJWT({
    email: 'dina@example.com',
    role: overrides.role ?? 'authenticated',
  })
    .setProtectedHeader({ alg: 'ES256', kid: 'project' })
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
) {
  const guard = new JwtAuthGuard(
    new Reflector(),
    jwks,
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

  it('lets @Public() routes through without a token', async () => {
    await expect(run(undefined, 'open').result).resolves.toBe(true);
  });
});

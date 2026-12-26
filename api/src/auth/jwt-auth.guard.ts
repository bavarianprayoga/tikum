import {
  CanActivate,
  ExecutionContext,
  Inject,
  Injectable,
  Logger,
} from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { Reflector } from '@nestjs/core';
import { errors, jwtVerify, type JWTVerifyGetKey } from 'jose';
import { DomainError } from '../common/domain-error.js';
import type { AppConfigService } from '../config/env.js';
import { IS_PUBLIC, type AuthenticatedRequest } from './auth.decorators.js';

/** The Supabase project's key set: the remote JWKS in the app, a local one in tests. */
export const JWKS = Symbol('JWKS');

export class Unauthenticated extends DomainError {
  constructor() {
    super(401, 'UNAUTHENTICATED', 'Missing or invalid access token');
  }
}

/**
 * `502 UPSTREAM_UNAVAILABLE` (conventions.md § Error codes): Supabase Auth's
 * key set couldn't be fetched or read, so the token can't be checked.
 */
export class KeySetUnavailable extends DomainError {
  constructor() {
    super(
      502,
      'UPSTREAM_UNAVAILABLE',
      'The Supabase Auth key set could not be fetched',
    );
  }
}

interface SupabaseClaims {
  sub: string;
  email: string;
  role: string;
}

/**
 * Verifies the Supabase access token offline against the project's JWKS
 * (docs/backend/architecture.md § Authentication) and puts the caller on
 * `request.user`.
 */
@Injectable()
export class JwtAuthGuard implements CanActivate {
  private readonly logger = new Logger(JwtAuthGuard.name);
  private readonly issuer: string;

  constructor(
    private readonly reflector: Reflector,
    @Inject(JWKS) private readonly jwks: JWTVerifyGetKey,
    @Inject(ConfigService) config: AppConfigService,
  ) {
    this.issuer = `${config.get('SUPABASE_URL', { infer: true })}/auth/v1`;
  }

  async canActivate(context: ExecutionContext): Promise<boolean> {
    const isPublic = this.reflector.getAllAndOverride<boolean | undefined>(
      IS_PUBLIC,
      [context.getHandler(), context.getClass()],
    );
    if (isPublic) return true;

    const request = context.switchToHttp().getRequest<AuthenticatedRequest>();
    const [scheme, token] = request.headers.authorization?.split(' ') ?? [];
    if (scheme !== 'Bearer' || !token) throw new Unauthenticated();

    let claims: SupabaseClaims;
    try {
      ({ payload: claims } = await jwtVerify<SupabaseClaims>(token, this.key, {
        algorithms: ['ES256'],
        issuer: this.issuer,
        audience: 'authenticated',
      }));
    } catch (error) {
      if (error instanceof KeySetUnavailable) throw error;
      throw new Unauthenticated();
    }
    if (claims.role !== 'authenticated') throw new Unauthenticated();

    request.user = { id: claims.sub, email: claims.email };
    return true;
  }

  /**
   * The token's key from the key set. `jwtVerify` checks the `alg` first,
   * so only ES256 tokens get here. `createRemoteJWKSet` fetches the set when
   * it has none yet, when its copy is older than `cacheMaxAge` or when it has
   * no key with the token's `kid` (auth.module.ts), and a failed fetch throws
   * from here: `JWKSTimeout`, a plain `JOSEError` for a non-200 or
   * unparseable response, `JWKSInvalid` for a body that isn't a key set, and
   * `fetch`'s own error for a network failure. Of the
   * errors this call throws, only no key or several keys matching the token
   * are about the token.
   */
  private readonly key: JWTVerifyGetKey = async (header, token) => {
    try {
      return await this.jwks(header, token);
    } catch (error) {
      if (
        error instanceof errors.JWKSNoMatchingKey ||
        error instanceof errors.JWKSMultipleMatchingKeys
      )
        throw error;
      const { cause } = error as Error;
      this.logger.warn(
        `Key set fetch failed: ${String(error)}${cause instanceof Error ? ` (${cause.message})` : ''}`,
      );
      throw new KeySetUnavailable();
    }
  };
}

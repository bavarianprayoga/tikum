import {
  CanActivate,
  ExecutionContext,
  Inject,
  Injectable,
} from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { Reflector } from '@nestjs/core';
import { jwtVerify, type JWTVerifyGetKey } from 'jose';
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
      ({ payload: claims } = await jwtVerify<SupabaseClaims>(token, this.jwks, {
        algorithms: ['ES256'],
        issuer: this.issuer,
        audience: 'authenticated',
      }));
    } catch {
      throw new Unauthenticated();
    }
    if (claims.role !== 'authenticated') throw new Unauthenticated();

    request.user = { id: claims.sub, email: claims.email };
    return true;
  }
}

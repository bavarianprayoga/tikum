import { CanActivate, ExecutionContext, Injectable } from '@nestjs/common';
import { Reflector } from '@nestjs/core';
import { Kysely } from 'kysely';
import { DomainError } from '../common/domain-error.js';
import type { Database } from '../database/executor.js';
import {
  ALLOW_WITHOUT_PROFILE,
  IS_PUBLIC,
  type AuthenticatedRequest,
} from './auth.decorators.js';
import { Unauthenticated } from './jwt-auth.guard.js';

export class ProfileRequired extends DomainError {
  constructor() {
    super(403, 'PROFILE_REQUIRED', 'Create the profile with POST /me first');
  }
}

/**
 * Runs after `JwtAuthGuard` (docs/backend/architecture.md § Request
 * lifecycle): `403 PROFILE_REQUIRED` without a `profiles` row, unless the
 * route is `@AllowWithoutProfile()`, and `401 UNAUTHENTICATED` for a deleted
 * profile on every route, so a deleted account's remaining tokens stop working.
 */
@Injectable()
export class ProfileGuard implements CanActivate {
  constructor(
    private readonly reflector: Reflector,
    private readonly db: Kysely<Database>,
  ) {}

  async canActivate(context: ExecutionContext): Promise<boolean> {
    const targets = [context.getHandler(), context.getClass()];
    if (
      this.reflector.getAllAndOverride<boolean | undefined>(IS_PUBLIC, targets)
    )
      return true;

    const { user } = context.switchToHttp().getRequest<AuthenticatedRequest>();
    const profile = await this.db
      .selectFrom('profiles')
      .select('deleted_at')
      .where('id', '=', user.id)
      .executeTakeFirst();

    if (profile?.deleted_at) throw new Unauthenticated();
    if (profile) return true;
    if (
      this.reflector.getAllAndOverride<boolean | undefined>(
        ALLOW_WITHOUT_PROFILE,
        targets,
      )
    )
      return true;
    throw new ProfileRequired();
  }
}

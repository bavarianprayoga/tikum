import { CanActivate, ExecutionContext, Injectable } from '@nestjs/common';
import { Reflector } from '@nestjs/core';
import { Kysely, sql } from 'kysely';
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
 * The same statement records the request as activity: a live profile's
 * `last_seen_at` becomes now when it's over a minute old (me.md § Last seen).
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
    // A data-modifying CTE runs even though the select doesn't read it, and
    // the select sees the row as it was, which is all it needs.
    const profile = await this.db
      .with('seen', (db) =>
        db
          .updateTable('profiles')
          .set({ last_seen_at: sql`now()` })
          .where('id', '=', user.id)
          .where('deleted_at', 'is', null)
          .where((eb) =>
            eb.or([
              eb('last_seen_at', 'is', null),
              eb('last_seen_at', '<', sql<Date>`now() - interval '1 minute'`),
            ]),
          )
          .returning('id'),
      )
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

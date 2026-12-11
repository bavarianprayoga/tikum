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

/** `403 ACCOUNT_SUSPENDED` with `suspended_until` (conventions.md § Error codes). */
export class AccountSuspended extends DomainError {
  constructor(until: Date) {
    super(403, 'ACCOUNT_SUSPENDED', 'This account is suspended', {
      suspended_until: until.toISOString(),
    });
  }
}

/**
 * Runs after `JwtAuthGuard` (docs/backend/architecture.md § Request
 * lifecycle): `403 PROFILE_REQUIRED` without a `profiles` row, unless the
 * route is `@AllowWithoutProfile()`, and on every route `401
 * UNAUTHENTICATED` for a deleted profile, so a deleted account's remaining
 * tokens stop working, and `403 ACCOUNT_SUSPENDED` while `suspended_until`
 * is in the future (social.md § Reviewing reports). The same statement
 * records the request as activity: the `last_seen_at` of a live profile
 * that isn't suspended becomes now when it's over a minute old (me.md §
 * Last seen).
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
              eb('suspended_until', 'is', null),
              eb('suspended_until', '<=', sql<Date>`now()`),
            ]),
          )
          .where((eb) =>
            eb.or([
              eb('last_seen_at', 'is', null),
              eb('last_seen_at', '<', sql<Date>`now() - interval '1 minute'`),
            ]),
          )
          .returning('id'),
      )
      .selectFrom('profiles')
      .select([
        'deleted_at',
        sql<Date | null>`case when suspended_until > now() then suspended_until end`.as(
          'suspended_until',
        ),
      ])
      .where('id', '=', user.id)
      .executeTakeFirst();

    if (profile?.deleted_at) throw new Unauthenticated();
    if (profile?.suspended_until)
      throw new AccountSuspended(profile.suspended_until);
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

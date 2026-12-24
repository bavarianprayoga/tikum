import { Injectable } from '@nestjs/common';
import { sql } from 'kysely';
import { DatabaseError } from 'pg';
import { ValidationFailed } from '../../common/domain-error.js';
import type { Executor } from '../../database/executor.js';
import {
  Profile,
  ProfileExists,
  UsernameTaken,
  type ProfileState,
} from '../domain/profile.js';

/**
 * Maps the constraint violations a profile write can hit to domain errors.
 * The unique index, the primary key and the foreign keys decide, so
 * concurrent requests can't slip past a pre-check.
 */
function toDomainError(error: unknown): unknown {
  if (!(error instanceof DatabaseError)) return error;
  switch (error.constraint) {
    case 'profiles_pkey':
      return new ProfileExists();
    case 'profiles_username_key':
      return new UsernameTaken();
    case 'profiles_home_district_code_fkey':
      return new ValidationFailed([
        {
          code: 'custom',
          path: ['home_district_code'],
          message: 'home_district_code is not a known district',
        },
      ]);
    case 'user_interests_category_id_fkey':
      return new ValidationFailed([
        {
          code: 'custom',
          path: ['interest_category_ids'],
          message: 'interest_category_ids contains an unknown category',
        },
      ]);
    default:
      return error;
  }
}

/** Data Mapper for `Profile`: `profiles` and `user_interests`. */
@Injectable()
export class ProfileRepository {
  /**
   * Locks the live profile, or `null` for a deleted one. A request that
   * waited for a concurrent deletion's lock gets `null` too: Postgres checks
   * the `deleted_at` filter again on the row the deletion committed. `FOR NO
   * KEY UPDATE`, as `lockProfiles` explains: with `FOR UPDATE`, a deletion
   * deadlocks with whoever holds one of the user's sessions and notifies
   * them. The
   * lock is taken in a statement of its own, as `SessionRepository.load`
   * does: a statement that waited re-reads only the locked row, and its
   * interests subquery would keep the snapshot from before the wait, so a
   * concurrent `PATCH /me` would write the interests it replaced back.
   */
  async findForUpdate(db: Executor, id: string): Promise<Profile | null> {
    const locked = await db
      .selectFrom('profiles')
      .select('id')
      .where('id', '=', id)
      .where('deleted_at', 'is', null)
      .forNoKeyUpdate()
      .executeTakeFirst();
    if (!locked) return null;
    const row = await db
      .selectFrom('profiles as p')
      .select([
        'p.id',
        'p.username',
        'p.name',
        'p.photo_path',
        'p.home_district_code',
        'p.message_permission',
        'p.friends_visibility',
        'p.last_seen_visibility',
        sql<
          number[]
        >`array(select ui.category_id from user_interests ui where ui.user_id = p.id order by ui.category_id)`.as(
          'interest_ids',
        ),
      ])
      .where('p.id', '=', id)
      .executeTakeFirstOrThrow();
    return Profile.fromPersistence({
      id: row.id,
      username: row.username,
      name: row.name,
      photoPath: row.photo_path,
      homeDistrictCode: row.home_district_code,
      messagePermission:
        row.message_permission as ProfileState['messagePermission'],
      friendsVisibility:
        row.friends_visibility as ProfileState['friendsVisibility'],
      lastSeenVisibility:
        row.last_seen_visibility as ProfileState['lastSeenVisibility'],
      interestIds: row.interest_ids,
    });
  }

  async insert(db: Executor, profile: Profile): Promise<void> {
    const state = profile.toState();
    try {
      await db.insertInto('profiles').values(toRow(state)).execute();
      await this.insertInterests(db, state);
    } catch (error) {
      throw toDomainError(error);
    }
  }

  /** Which of [usernames] (lowercase) profiles already use. */
  async takenUsernames(
    db: Executor,
    usernames: string[],
  ): Promise<Set<string>> {
    const rows = await db
      .selectFrom('profiles')
      .select(sql<string>`lower(username)`.as('username'))
      .where(sql`lower(username)`, 'in', usernames)
      .execute();
    return new Set(rows.map((row) => row.username));
  }

  /** Writes the profile row and replaces the interests. */
  async update(db: Executor, profile: Profile): Promise<void> {
    const state = profile.toState();
    try {
      await db
        .updateTable('profiles')
        .set(toRow(state))
        .where('id', '=', state.id)
        .execute();
      await db
        .deleteFrom('user_interests')
        .where('user_id', '=', state.id)
        .execute();
      await this.insertInterests(db, state);
    } catch (error) {
      throw toDomainError(error);
    }
  }

  /**
   * Locks the profile row for a report decision (social.md § Reviewing
   * reports) and returns whether the account is deleted. A ban keeps the
   * lock while it waits for Auth, so rows that reference the profile can
   * still be written meanwhile (`FOR NO KEY UPDATE`): with `FOR UPDATE`,
   * joining the offender's session deadlocks with the ban.
   */
  async lockDeleted(db: Executor, id: string): Promise<boolean> {
    const row = await db
      .selectFrom('profiles')
      .select('deleted_at')
      .where('id', '=', id)
      .forNoKeyUpdate()
      .executeTakeFirstOrThrow();
    return row.deleted_at !== null;
  }

  /** `suspended_until = now() + days`. */
  async suspend(db: Executor, id: string, days: number): Promise<void> {
    await db
      .updateTable('profiles')
      .set({ suspended_until: sql`now() + make_interval(days => ${days})` })
      .where('id', '=', id)
      .execute();
  }

  /** Ends the user's suspension; `false` when they aren't suspended. */
  async unsuspend(db: Executor, id: string): Promise<boolean> {
    const row = await db
      .updateTable('profiles')
      .set({ suspended_until: null })
      .where('id', '=', id)
      .where('suspended_until', '>', sql<Date>`now()`)
      .returning('id')
      .executeTakeFirst();
    return row !== undefined;
  }

  /**
   * `DELETE /me` step 3 and 5 (me.md): deletes the user's friendships,
   * blocks either way, device tokens, notification settings, interests and
   * notifications, and writes the anonymised row with `deleted_at`.
   */
  async delete(db: Executor, profile: Profile): Promise<void> {
    const state = profile.toState();
    await db
      .deleteFrom('friendships')
      .where((eb) =>
        eb.or([
          eb('requester_id', '=', state.id),
          eb('addressee_id', '=', state.id),
        ]),
      )
      .execute();
    await db
      .deleteFrom('blocks')
      .where((eb) =>
        eb.or([
          eb('blocker_id', '=', state.id),
          eb('blocked_id', '=', state.id),
        ]),
      )
      .execute();
    for (const table of [
      'device_tokens',
      'notification_settings',
      'user_interests',
      'notifications',
    ] as const)
      await db.deleteFrom(table).where('user_id', '=', state.id).execute();
    await db
      .updateTable('profiles')
      .set({ ...toRow(state), last_seen_at: null, deleted_at: sql`now()` })
      .where('id', '=', state.id)
      .execute();
  }

  private async insertInterests(
    db: Executor,
    state: Readonly<ProfileState>,
  ): Promise<void> {
    if (state.interestIds.length === 0) return;
    await db
      .insertInto('user_interests')
      .values(
        state.interestIds.map((category_id) => ({
          user_id: state.id,
          category_id,
        })),
      )
      .execute();
  }
}

function toRow(state: Readonly<ProfileState>) {
  return {
    id: state.id,
    username: state.username,
    name: state.name,
    photo_path: state.photoPath,
    home_district_code: state.homeDistrictCode,
    message_permission: state.messagePermission,
    friends_visibility: state.friendsVisibility,
    last_seen_visibility: state.lastSeenVisibility,
  };
}

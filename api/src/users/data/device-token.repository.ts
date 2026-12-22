import { Injectable } from '@nestjs/common';
import { sql } from 'kysely';
import type { Executor } from '../../database/executor.js';

@Injectable()
export class DeviceTokenRepository {
  /**
   * Registers `token` for `userId`. A token held by another user (a shared
   * device after a sign-out without unregistering) moves to `userId`.
   */
  async upsert(db: Executor, userId: string, token: string): Promise<void> {
    await db
      .insertInto('device_tokens')
      .values({ user_id: userId, token })
      .onConflict((oc) =>
        oc.column('token').doUpdateSet({
          user_id: (eb) => eb.ref('excluded.user_id'),
          updated_at: sql`now()`,
        }),
      )
      .execute();
  }

  /** Removes every token of the user: a suspension stops their pushes (social.md § Reviewing reports). */
  async deleteAll(db: Executor, userId: string): Promise<void> {
    await db
      .deleteFrom('device_tokens')
      .where('user_id', '=', userId)
      .execute();
  }

  /** Removes every token of the user but `keep`; `null` keeps none. */
  async deleteOthers(
    db: Executor,
    userId: string,
    keep: string | null,
  ): Promise<void> {
    await db
      .deleteFrom('device_tokens')
      .where('user_id', '=', userId)
      .where('token', 'is distinct from', keep)
      .execute();
  }

  /** Removes `token` only if `userId` holds it. */
  async delete(db: Executor, userId: string, token: string): Promise<void> {
    await db
      .deleteFrom('device_tokens')
      .where('user_id', '=', userId)
      .where('token', '=', token)
      .execute();
  }
}

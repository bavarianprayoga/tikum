import type { Kysely, Transaction } from 'kysely';
import { randomUUID } from 'node:crypto';
import type { Database } from '../../src/database/executor.js';
import type { JobScheduler } from '../../src/jobs/job-scheduler.js';
import type { JobsService } from '../../src/jobs/jobs.service.js';
import type { NotificationQuery } from '../../src/notifications/data/notification.query.js';
import { NotificationRepository } from '../../src/notifications/data/notification.repository.js';
import { NotificationFactory } from '../../src/notifications/domain/notification-factory.js';
import type { PushSender } from '../../src/notifications/domain/push.js';
import { NotificationsService } from '../../src/notifications/notifications.service.js';
import { createUser, db, rolledBack } from './database.js';

/**
 * The service on the test's transaction: its own `transaction()` runs the
 * callback on `trx`, which the test rolls back, so the broadcast to every
 * live profile never commits.
 */
function serviceOn(trx: Transaction<Database>, scheduler: JobScheduler) {
  const onTrx = {
    transaction: () => ({
      execute: <T>(fn: (t: Transaction<Database>) => Promise<T>) => fn(trx),
    }),
  } as unknown as Kysely<Database>;
  return new NotificationsService(
    onTrx,
    new NotificationRepository(scheduler),
    undefined as unknown as NotificationQuery,
    new NotificationFactory(),
    undefined as unknown as PushSender,
    undefined as unknown as JobsService,
  );
}

describe('NotificationsService', () => {
  afterAll(() => db.destroy());

  it('notifyTermsUpdated sends one terms_updated per live profile, none to a deleted one, and queues no job', () =>
    rolledBack(async (trx) => {
      const live = await createUser(trx, 'terms.live');
      const deleted = await createUser(trx, 'terms.deleted');
      await trx
        .updateTable('profiles')
        .set({ deleted_at: new Date() })
        .where('id', '=', deleted)
        .execute();
      const scheduler = { deliverNotifications: vi.fn() };
      /** Each user's terms_updated count, rows of earlier runs included. */
      const termsPerUser = async () =>
        new Map(
          (
            await trx
              .selectFrom('notifications')
              .select(['user_id', (eb) => eb.fn.countAll<string>().as('n')])
              .where('type', '=', 'terms_updated')
              .groupBy('user_id')
              .execute()
          ).map((r) => [r.user_id, Number(r.n)]),
        );
      const before = await termsPerUser();

      const count = await serviceOn(
        trx,
        scheduler as unknown as JobScheduler,
      ).notifyTermsUpdated();

      const after = await termsPerUser();
      const liveIds = (
        await trx
          .selectFrom('profiles')
          .select('id')
          .where('deleted_at', 'is', null)
          .execute()
      ).map((p) => p.id);
      expect(liveIds).toContain(live);
      expect(count).toBe(liveIds.length);
      const added = [...after].filter(
        ([userId, n]) => n !== (before.get(userId) ?? 0),
      );
      expect(new Set(added.map(([userId]) => userId))).toEqual(
        new Set(liveIds),
      );
      for (const [userId, n] of added)
        expect(n - (before.get(userId) ?? 0)).toBe(1);
      expect(after.has(deleted)).toBe(false);
      await expect(
        trx
          .selectFrom('notifications')
          .select(['session_id', 'actor_id', 'content'])
          .where('user_id', '=', live)
          .execute(),
      ).resolves.toEqual([
        {
          session_id: null,
          actor_id: null,
          content: 'Tap to read what changed.',
        },
      ]);
      expect(scheduler.deliverNotifications).not.toHaveBeenCalled();
    }));

  // A caller reads its recipients first (recommendationRecipients, a
  // session's participants), and notify reads their profiles again: a user
  // deleted in between leaves no row to insert, which isn't an error.
  it('notify inserts nothing, and queues no job, when no recipient has a profile any more', () =>
    rolledBack(async (trx) => {
      const scheduler = { deliverNotifications: vi.fn() };

      await serviceOn(trx, scheduler as unknown as JobScheduler).notify(
        trx,
        { type: 'terms_updated', actorId: null },
        [randomUUID()],
      );

      expect(scheduler.deliverNotifications).not.toHaveBeenCalled();
    }));
});

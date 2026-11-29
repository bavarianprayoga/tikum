import { Injectable } from '@nestjs/common';
import { fromKysely, PgBoss } from 'pg-boss';
import type { Executor } from '../../database/executor.js';
import { JobScheduler, type SessionQueue } from '../job-scheduler.js';

/**
 * `JobScheduler` on pg-boss. `upsert()` with a `singletonKey` moves the
 * queued job with that key or creates it; `send()` wouldn't deduplicate on a
 * `standard` queue (pg-boss: jobs). `fromKysely` runs the job's statements on
 * the caller's transaction (pg-boss: adapters).
 */
@Injectable()
export class PgBossJobScheduler extends JobScheduler {
  constructor(private readonly boss: PgBoss) {
    super();
  }

  async schedule(
    db: Executor,
    queue: Exclude<SessionQueue, 'session-reminder'>,
    sessionId: string,
    at: Date,
  ): Promise<void> {
    await this.boss.upsert(
      queue,
      { session_id: sessionId, expected_at: at.toISOString() },
      { singletonKey: sessionId, startAfter: at, db: fromKysely(db) },
    );
  }

  async scheduleReminder(
    db: Executor,
    sessionId: string,
    kind: string,
    at: Date,
  ): Promise<void> {
    await this.boss.upsert(
      'session-reminder',
      { session_id: sessionId, expected_at: at.toISOString(), kind },
      {
        singletonKey: `${sessionId}:${kind}`,
        startAfter: at,
        db: fromKysely(db),
      },
    );
  }
}

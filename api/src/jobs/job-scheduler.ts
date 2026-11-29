import type { Executor } from '../database/executor.js';

/** The session queues (docs/backend/jobs.md § Queues). */
export const SESSION_QUEUES = [
  'session-confirmation-deadline',
  'session-start',
  'session-end',
  'session-reminder',
] as const;

export type SessionQueue = (typeof SESSION_QUEUES)[number];

/** A session job's data: `expected_at` is the instant the job was scheduled for (jobs.md § Idempotency). */
export interface SessionJobData {
  session_id: string;
  expected_at: string;
}

/**
 * Port to the job queue (docs/backend/architecture.md § Layers). Every call
 * runs in `db`'s transaction, so the job commits or rolls back with the
 * change that needs it, and creates the job for its key or moves the queued
 * one to `at` (jobs.md § Scheduling inside a transaction).
 */
export abstract class JobScheduler {
  /** The deadline, start or end job, keyed by the session. */
  abstract schedule(
    db: Executor,
    queue: Exclude<SessionQueue, 'session-reminder'>,
    sessionId: string,
    at: Date,
  ): Promise<void>;

  /** A `session-reminder` job, keyed by the session and `kind`. */
  abstract scheduleReminder(
    db: Executor,
    sessionId: string,
    kind: string,
    at: Date,
  ): Promise<void>;
}

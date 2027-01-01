import type { Executor } from '../database/executor.js';

/** The session queues (docs/backend/jobs.md § Queues). */
export const SESSION_QUEUES = [
  'session-confirmation-deadline',
  'session-start',
  'session-end',
  'session-reminder',
] as const;

export type SessionQueue = (typeof SESSION_QUEUES)[number];

/** The delivery queues (jobs.md § Delivery jobs), whose jobs run immediately. */
export const DELIVERY_QUEUES = [
  'notification-delivery',
  'chat-message-push',
] as const;

export type DeliveryQueue = (typeof DELIVERY_QUEUES)[number];

/**
 * The account queues (jobs.md § Account jobs): `DELETE /me`'s Auth soft
 * delete, run immediately, and the second withdrawal of a suspended, banned
 * or deleted user.
 */
export type AccountQueue = 'auth-user-delete' | 'account-withdrawal';

/** The maintenance queues (jobs.md § Maintenance jobs), each run by a cron schedule. */
export const MAINTENANCE_QUEUES = [
  'storage-orphans',
  'session-overdue',
] as const;

export type MaintenanceQueue = (typeof MAINTENANCE_QUEUES)[number];

/** `notification-delivery`'s data. */
export interface NotificationDeliveryData {
  notification_id: string;
}

/** `chat-message-push`'s data. */
export interface ChatMessagePushData {
  message_id: string;
}

/** `auth-user-delete`'s data. */
export interface AuthUserDeleteData {
  user_id: string;
}

/** `account-withdrawal`'s data: `hosted` is the `cancel_reason` of the sessions the user hosts. */
export interface AccountWithdrawalData {
  user_id: string;
  hosted: 'account_deleted' | 'removed';
}

/** A session job's data: `expected_at` is the instant the job was scheduled for (jobs.md § Idempotency). */
export interface SessionJobData {
  session_id: string;
  expected_at: string;
}

/** When the jobs of a newly published session run. */
export interface PublishedSessionJobs {
  deadline: Date;
  start: Date;
  end: Date;
  reminders: readonly { kind: string; at: Date }[];
}

/**
 * Port to the job queue (docs/backend/architecture.md § Layers). Every call
 * runs in `db`'s transaction, so the job commits or rolls back with the
 * change that needs it (jobs.md § Scheduling inside a transaction). The
 * `schedule` calls create the job for its key or move the queued one to `at`.
 */
export abstract class JobScheduler {
  /** Every job of a session being published, which has none yet. */
  abstract schedulePublished(
    db: Executor,
    sessionId: string,
    jobs: PublishedSessionJobs,
  ): Promise<void>;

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

  /** A `notification-delivery` job per notification, due now. */
  abstract deliverNotifications(
    db: Executor,
    notificationIds: readonly string[],
  ): Promise<void>;

  /** A `chat-message-push` job for the message, due now. */
  abstract pushMessage(db: Executor, messageId: string): Promise<void>;

  /** An `auth-user-delete` job for the user, due now. */
  abstract deleteAuthUser(db: Executor, userId: string): Promise<void>;

  /** An `account-withdrawal` job for the user, due in a minute. */
  abstract withdrawAccountAgain(
    db: Executor,
    userId: string,
    hosted: AccountWithdrawalData['hosted'],
  ): Promise<void>;
}

# Jobs

Work that happens at a point in time or outside the request, run by [pg-boss](https://pgboss.io/) inside the API process. pg-boss stores queues and jobs in the same Postgres database (schema `pgboss`), so a job can be created in the same transaction as the change that needs it (thesis Tabel 3.39 and §3.3.4c).

## Why pg-boss

| Requirement | How pg-boss meets it |
| --- | --- |
| No extra infrastructure | Uses the existing database. No Redis (BullMQ) and no separate scheduler. |
| A job exists exactly when the change that needs it commits | `send()`, `insert()` and `upsert()` accept the caller's transaction through the `db` option ([pg-boss: Kysely adapter](https://pgboss.io/api/adapters#kysely)). A rolled-back session creation leaves no orphan jobs. |
| Survives restarts and downtime | Jobs are rows. Jobs that became due while the API was down run when it starts again. |
| Retries | `retryLimit`, `retryDelay`, `retryBackoff` per queue. |
| Single execution | Workers fetch with `FOR UPDATE SKIP LOCKED`, so a job is handed to one worker at a time even with several API instances. |
| Moving a scheduled job | `upsert()` with a `singletonKey` moves the queued job with that key to a new `startAfter`, or creates it. |

Version: pg-boss 12.38.2 (`^12.38.2` in `api/package.json`, the newest release at least 14 days old when it was added). pg-boss creates and migrates its own schema on `start()`; it's not part of `supabase/migrations`, so `supabase db reset` drops it and the next start recreates it.

## Setup

```ts
import { PgBoss } from 'pg-boss';

const boss = new PgBoss({ connectionString: env.DATABASE_URL, schema: 'pgboss', useListenNotify: true });
boss.on('error', (err) => logger.error(err));
await boss.start();

for (const name of SESSION_QUEUES) { // the other queues the same way, with their own options
  await boss.createQueue(name, SESSION_QUEUE_OPTIONS);
  await boss.updateQueue(name, SESSION_QUEUE_OPTIONS);
}
await boss.work('session-confirmation-deadline', { batchSize: 1 }, ([job]) => handlers.deadline(job));
await boss.work('notification-delivery', { batchSize: 1, pollingIntervalSeconds: 0.5 }, ([job]) => handlers.deliver(job)); // 5 times, one per worker
// … one work() per queue
```

Every worker takes one job per fetch, so each job retries on its own. A worker polls every 2 s by default, which would deliver one push per queue every 2 s. The two delivery queues therefore run 5 workers per process ([pg-boss: workers](https://pgboss.io/api/workers)). After a job, a worker of any queue fetches again at once instead of at its next poll, until a fetch finds nothing: `JobsService` calls `notifyWorker(id)` with the worker's own id when the handler ends. Without that, a burst drains one job per worker and poll, because a transaction that creates many jobs sends one NOTIFY: 25 pushes for a cancelled session took about 2 minutes. `localConcurrency` returns only the first worker's id, so each of the 5 is its own `work()`.

The delivery queues, `auth-user-delete` and the daily queues are `notify` queues. Their jobs are runnable when created, so the insert also runs `pg_notify` in the same transaction. The notification is delivered at commit and wakes that queue's workers at once. pg-boss's listener (`useListenNotify`) holds one dedicated connection outside the pool for this. It needs a session-pinned connection, which the session pooler on port 5432 provides; the transaction pooler doesn't. While the listener is up, these workers poll only every 30 s as a backstop (pg-boss's `notifyPollingIntervalSeconds` default), and `session-overdue`'s once an hour, since it runs once a day. While it's down, the delivery workers fall back to every 0.5 s, pg-boss's minimum. `createQueue` leaves a queue that already exists unchanged, so `JobsService` also calls `updateQueue` with every queue's options. That is how a changed policy reaches queues that already exist, but only for the jobs created after it ([§ Retry policy](#retry-policy)). `updateQueue` changes only the options it's given, so an option taken out of a policy keeps its old value. The session queues and `account-withdrawal` can't use NOTIFY: their jobs are created with a future `startAfter`, and pg-boss sends no NOTIFY for those. Their workers poll every 30 s instead of pg-boss's default 2 s. A transition or reminder can therefore run up to 30 s after its instant, and the handlers allow for that: each one compares against `expected_at`, not the time it runs ([§ Idempotency](#idempotency)).

pg-boss is the API's main database traffic when nobody uses the app, so it decides the hosted project's idle egress. With NOTIFY the workers make about 0.5 fetches/s: 10 delivery workers, `auth-user-delete`, `account-withdrawal`, `storage-orphans` and 4 session workers, each fetching every 30 s (`session-overdue` adds one an hour). Without it the delivery queues would need the 0.5 s poll, about 22 fetches/s in all and 500 MB/day of shared-pooler egress. Draining a queue adds one empty fetch per wake-up and nothing at rest.

`JobsModule` also runs three of pg-boss's housekeeping loops less often than their defaults ([pg-boss: constructor](https://pgboss.io/api/constructor)):

| Setting | Default | Tikum | Why |
| --- | --- | --- | --- |
| `flowIntervalSeconds` | 5 | 3600 | The flow resolver reads every queue's settings on each pass, only to unblock jobs created with `dependsOn`. Tikum creates none. Lower it before using flows: a dependent job could wait an hour or more after its parent completes. |
| `cronWorkerIntervalSeconds` | 5 | 45 (the maximum) | The two schedules are daily, and may start up to 40 s later. |
| `queueCacheIntervalSeconds` | 60 | 3600 | Queue options change only at startup, and `updateQueue` refreshes the queue's cache entry itself. |

Measured idle for 5 minutes against a local Postgres 17 (26 Dec 2026), the API receives about 745 MB a month in 84,000 statements a day, down from 2,830 MB and 152,000 with the defaults. TLS and the pooler add to that on hosted. Just over half of what remains is the workers' fetches. The rest is supervision, the cron check every 30 s and the heartbeats.

A handler's error is logged as a warning with the queue and job id, then rethrown: pg-boss records failures in `pgboss.job.output` but doesn't log them.

`JobsModule` owns the `PgBoss` instance. `JobsService.onModuleInit` starts it, creates the queues and registers the cron schedules of `storage-orphans` and `session-overdue`; `schedule()` keeps one schedule per queue name, so each start rewrites the same row. `beforeApplicationShutdown` calls `stop({ graceful: true })`, which waits up to 30 s for running handlers. It runs before `onApplicationShutdown`, where `DatabaseModule` ends the Kysely pool the handlers write with ([NestJS: lifecycle events](https://docs.nestjs.com/fundamentals/lifecycle-events)). `compose.yaml` gives the container a `stop_grace_period` of 40 s, so Docker doesn't kill the process during that wait. Application services schedule jobs through the `JobScheduler` port (`src/jobs/job-scheduler.ts`, adapter `PgBossJobScheduler`), so domain code doesn't import pg-boss.

The handlers live in the module that owns the data they change, not in `jobs/`. `SessionJobsService` (`src/sessions/session-jobs.service.ts`) registers the workers of the four session queues and `session-overdue` with `JobsService.work()` from `onApplicationBootstrap`, which Nest calls after every module's `onModuleInit`, so pg-boss has started by then. `SessionsModule` imports `JobsModule` both to schedule and to register workers, and `JobsModule` imports no feature module, so the graph stays acyclic ([architecture.md § Module layout](architecture.md#module-layout)). The delivery workers are registered the same way, by `NotificationsService` (`notification-delivery`) and `ChatsService` (`chat-message-push`), and so are `auth-user-delete` and `account-withdrawal`, by `UsersService`, and `storage-orphans`, by `UploadsService`.

### Scheduling inside a transaction

```ts
import { fromKysely } from 'pg-boss';

// application service
await db.transaction().execute(async (trx) => {
  const session = await sessions.insert(trx, draft);
  // …participation, chat room…
  await scheduler.schedulePublished(trx, session.id, { deadline, start, end, reminders });
});

// JobScheduler adapter, schedulePublished: one insert per queue
await boss.insert('session-confirmation-deadline', [
  { data: { session_id, expected_at: deadline }, singletonKey: session_id, startAfter: deadline },
], { db: fromKysely(trx) });

// JobScheduler adapter, schedule: a deadline edit
await boss.upsert('session-confirmation-deadline', { session_id, expected_at: deadline }, {
  singletonKey: session_id,
  startAfter: deadline,
  db: fromKysely(trx),
});
```

`fromKysely(trx)` wraps the Kysely transaction, so the job row commits or rolls back with the session ([pg-boss: adapters](https://pgboss.io/api/adapters#kysely)). It's only used per call. The `PgBoss` instance itself keeps its own pool, because its schema migration runs multi-statement queries that Kysely doesn't return rows for.

## Queues

| Queue | Created by | Runs at | Purpose |
| --- | --- | --- | --- |
| [`session-confirmation-deadline`](#session-confirmation-deadline) | Publishing a session; deadline edit | `confirmation_deadline` | Expire pending requests; confirm, auto-cancel or alert the host |
| [`session-start`](#session-start) | Publishing. Never moved: a new start time is an important edit and creates a new session | `start_time` | Cancel sessions still under the minimum; confirm one whose deadline job never ran |
| [`session-end`](#session-end) | Publishing | `end_time` | `confirmed` → `finished` |
| [`session-reminder`](#session-reminder) | Publishing; deadline edit | deadline − 3 h, start − 72 h, start − 24 h, start − 1 h, end | Reminder notifications |
| [`notification-delivery`](#notification-delivery) | Every insert of a notification whose type is pushed | Immediately | Push (FCM) for one notification |
| [`chat-message-push`](#chat-message-push) | Every text message insert (not system messages) | Immediately | Push to room members who don't have it muted or archived |
| [`auth-user-delete`](#auth-user-delete) | `DELETE /me` | Immediately | Soft-delete the Auth user |
| [`account-withdrawal`](#account-withdrawal) | `review-report … suspend` and `… ban`, `DELETE /me` | 60 s later | Withdraw the user again, from what a request running meanwhile left |
| [`storage-orphans`](#storage-orphans) | `boss.schedule` (cron) | Daily, 03:00 Asia/Jakarta | Remove unreferenced uploads |
| [`session-overdue`](#session-overdue) | `boss.schedule` (cron) | Daily, 09:00 Asia/Jakarta | Tell Sentry about sessions that no job finished |

All session jobs carry `{ session_id, expected_at }`, where `expected_at` is the instant the job was scheduled for. Their `singletonKey` is `{session_id}` (reminders: `{session_id}:{kind}`), with at most one queued job per session and purpose. Publishing creates them with `insert()`, one statement per queue: a session is published once, under its row lock or in the transaction that creates it, and has no jobs before that. A deadline edit upserts the same key with the new `startAfter`, which moves the job instead of adding a second one. On a `standard` queue `singletonKey` alone doesn't deduplicate `send()`; `upsert()` does ([pg-boss: jobs](https://pgboss.io/api/jobs)).

### Retry policy

| Queues | `retryLimit` | `retryDelay` | `retryBackoff` | `retryDelayMax` | `expireInSeconds` |
| --- | --- | --- | --- | --- | --- |
| Session jobs, `account-withdrawal` | 5 | 30 s | yes | none | 300 |
| `notification-delivery`, `chat-message-push` | 3 | 10 s | yes | none | 360 |
| `auth-user-delete` | 18 | 30 s | yes | 3600 s | 60 |
| `storage-orphans`, `session-overdue` | 1 | 600 s | no | none | 1800 |

A handler throws only for transient failures (database or network errors). A business precondition that no longer holds is a normal, successful no-op. Finished jobs, failed ones included, are kept 7 days for inspection (`deleteAfterSeconds`, the default). Queued jobs are deleted 14 days after they become due without running (`retentionSeconds`, the default), which only matters after a long outage.

**Backoff.** A job runs at most `retryLimit + 1` times. With `retryBackoff`, pg-boss 12 waits `retryDelay × 2^(n−1) × (1 + random())` before retry *n*, capped at `retryDelayMax` when it's set (`failJobsBody` in `pg-boss/dist/plans.js`), so each wait lies between `retryDelay × 2^(n−1)` and twice that. Without it, every wait is `retryDelay`. No NOTIFY announces a retry, so on a `notify` queue the worker's next poll picks it up, up to 30 s later ([§ Setup](#setup)).

**Expiry.** `expireInSeconds` is how long a job may stay `active` before pg-boss fails it ("job timed out") and retries it by the queue's policy. The handlers don't watch the job's abort signal, so the expired attempt keeps running while the retry runs again. For the delivery queues that sends the push twice, so their expiry has to outlast the longest a send can take. firebase-admin 14.5.1 sends each message over HTTP/2 with a 15 s timeout (`FIREBASE_MESSAGING_TIMEOUT`, an inactivity timeout on the stream) and retries a timeout, a connection reset or a `503` up to 4 times (`defaultRetryConfig`: `maxRetries: 4`, `backOffFactor: 0.5`). It waits 0, 1, 2 and 4 s between attempts, or a `503`'s `Retry-After` when that is at most 60 s (`maxDelayInMillis`). `sendEach` sends its messages concurrently, so a call lasts as long as its slowest message: 5 × 15 s + 7 s = 82 s when every attempt times out, and 5 × 15 s + 4 × 60 s = 315 s when FCM answers every attempt with `503` and `Retry-After: 60`. A delivery job makes one `sendEach` call (up to 500 tokens), so 360 s covers that worst case and leaves 45 s for the handler's statements (10 s `statement_timeout` each). The access-token refresh the SDK runs about once an hour goes through google-auth-library with its own limits and isn't counted. A longer expiry only delays the retry of a job whose process died while it ran: a graceful stop fails its active jobs after its 30 s wait ([§ Setup](#setup)), so a deploy doesn't wait for the expiry.

**Which jobs get a changed policy.** A job copies its queue's retry options and expiry when it's inserted (`insertJobs` reads `pgboss.queue` in the insert), and a retry keeps the job's own values. `updateQueue` therefore changes only the jobs created after it.

**`auth-user-delete`** rides out a Supabase Auth outage of hours. Its waits are at least 30, 60, 120, 240, 480, 960 and 1,920 s (each up to twice that, the seventh capped at 3,600 s), then 3,600 s for retries 8 to 18: 43,410 to 46,980 s in all, about 12 to 13 hours, plus up to 30 s of polling per retry, before the job fails for good. Its expiry of 60 s is six times the Auth admin API's 10 s timeout ([architecture.md § Side effects](architecture.md#side-effects-notifications-push-and-jobs)), and the handler makes one call.

## Idempotency

Every handler can run more than once (retry after a timeout, or a duplicate from a rescheduled deadline), and may run after the facts changed. Each session handler (`SessionJobsService`) therefore:

1. Opens a transaction and locks the session row (`SELECT … FOR UPDATE`), the same lock that joins and edits take ([conventions.md § Concurrency](api/conventions.md#concurrency)).
2. Checks that `expected_at` still equals the session's current value (`confirmation_deadline`, `start_time` or `end_time`). `upsert()` only moves jobs that haven't started. A job already running or waiting for a retry when the deadline moved sees a different value and ends as a no-op, while the upserted job runs at the new instant.
3. Checks the status the transition starts from. A cancelled, rescheduled or already-confirmed session ends the job as a no-op, except that the deadline job still expires the pending requests of a session an edit or a leave confirmed first ([§ session-confirmation-deadline](#session-confirmation-deadline)).
4. Writes the transition and its notifications, and commits.

The checks and transitions are `Session` operations (`resolveDeadline`, `resolveStart`, `finish`, `isReminderDue`), so the handlers don't write status SQL. A transition makes a second run a no-op by step 3. A reminder changes no state, so it records itself instead: a [`session_reminders`](database.md#session_reminders) row for the session, `kind` and `expected_at`, inserted in the transaction that creates its notifications. A retry after that commit finds the row and sends nothing, and two kinds due at the same instant have a row each. The deadline job records what it decided in `sessions.deadline_outcome` (`met` or `under_minimum`), also when the session stays `open`. A run that finds an outcome ends as a no-op, so it neither alerts the host again nor decides again, and `session-start` reads it as the deadline already decided.

Delivery jobs check the notification or message row, and skip it when it's gone or unsent.

`auth-user-delete` relies on Supabase Auth, as observed on the local stack (Auth v2.198.0, 17 Dec 2026): `deleteUser(id, true)` on a user it already soft-deleted answers `200` with the user, and on an id it doesn't have, never created or hard-deleted since, `404` with `error_code` `user_not_found`. `SupabaseAuthAdmin.softDeleteUser` treats both as done, so a retry after a soft delete that succeeded, or after the Auth user was hard-deleted, ends the job. Any other error throws.

## Session jobs

### `session-confirmation-deadline`

Tabel 3.39 ("Pemeriksaan tenggat konfirmasi"). Request expiry runs first, in the same transaction, so the minimum check counts the final participants: the deadline is when the count becomes final. At `confirmation_deadline`, for a session in `open`:

1. Pending join requests become `expired`. Each requester gets `request_expired`.
2. Pending invitations become `expired`. Their invitees are told only if the session is auto-cancelled below (`session_cancelled`): an invitee hears of a cancellation or a reschedule, not of the other changes.
3. Then, with `filled = joined_count + reserved_slots`:

| Condition | Result | Notifications |
| --- | --- | --- |
| `filled ≥ min_participants` | `status = confirmed` | Joined participants and host: `session_updated` |
| below minimum, `auto_cancel = true` | `status = cancelled`, `cancel_reason = 'under_minimum'`, session chat archived without a system message ([chats.md § System messages](api/chats.md#system-messages)) | Joined participants, host and the invitees of step 2: `session_cancelled` |
| below minimum, `auto_cancel = false` | stays `open` | Host: `under_minimum` (needs action: reschedule or cancel; with no action by the start, [`session-start`](#session-start) cancels) |

The outcome is the one at the deadline, although the job runs up to 30 s later, or later still after a retry. A leave in between would turn a session that had its minimum at the deadline into `under_minimum` or an auto-cancel, so the leave itself first confirms an undecided session that is at its minimum ([participation.md § POST /sessions/{id}/leave](api/participation.md#post-sessionsidleave)): the joined participants and the host get the confirmation `session_updated`, and the job then finds the session `confirmed` and runs steps 1 and 2 only. A participation that ends because its account was deleted or suspended ([me.md § DELETE /me](api/me.md#delete-me)) confirms nothing; the job counts without it.

After the deadline nobody can join ([participation.md](api/participation.md)), so the count only rises through the host's regular edits (more `reserved_slots`, a lower `min_participants`). Participants can still leave until the start, as an absence on their attendance record, which lowers `joined_count`; a `confirmed` session stays `confirmed` ([participation.md § POST /sessions/{id}/leave](api/participation.md#post-sessionsidleave)). A regular edit on an `open` session after its deadline that brings `joined_count + reserved_slots` to the minimum confirms the session in the same transaction. The joined participants get one `session_updated` for both, and the host, who made the edit, gets none. If that edit lands before the deadline job runs (the job is retrying, or the edit came within the polling interval), the job finds the session `confirmed` and runs steps 1 and 2 only, so the pending requests still expire.

### `session-start`

At `start_time`, for a session still in `open`, one of two things holds:

- The deadline job left it under the minimum (`deadline_outcome = 'under_minimum'`), and the host neither rescheduled nor cancelled. `status = cancelled`, `cancel_reason = 'under_minimum'`, session chat archived without a system message, pending requests and invitations expired, `session_cancelled` to joined participants and the host.
- The deadline job never decided it: the API was down from the deadline until the start (at least 1 h), or the job used up its retries. The start then decides as the deadline would have, on `filled` ([§ session-confirmation-deadline](#session-confirmation-deadline)). At the minimum it's confirmed with the deadline's effects: pending requests and invitations expire, requesters get `request_expired`, and the joined participants and the host get the confirmation `session_updated`. [`session-end`](#session-end) then finishes it. Below the minimum it's cancelled as above, whatever `auto_cancel` says: it has reached its start under the minimum.

A `confirmed` session is untouched. "Ongoing" is derived from the clock ([objects.md § Lifecycle](api/objects.md#lifecycle)).

### `session-end`

Tabel 3.39 ("Penyelesaian sesi"). At `end_time`, `confirmed` → `finished`. No notification. Each queue has its own worker, so after an outage that lasted past the end this job can run before [`session-start`](#session-start) and the deadline job. A session still `open` then goes through its start first, in the same transaction and with the start's effects, and is finished or stays cancelled; the other two jobs find nothing to do. The attendance window (`end_time` + 48 h, [participation.md § PUT /sessions/{id}/attendance](api/participation.md#put-sessionsidattendance)) is computed from `end_time` and needs no job. The session chat stays writable after the session ends.

### `session-reminder`

Tabel 3.39 ("Pengingat"): three hours before the confirmation deadline for the host, three days, one day and one hour before the start (H-3, H-1 and the day itself) for the host and the joined participants, and at the end for the host. The deadline reminder comes while the host can still invite or approve; the start reminders reduce no-shows and remind participants who changed their mind to leave, which they can until the start; the end reminder asks the host to mark attendance. Data: `{ session_id, expected_at, kind }`.

| `kind` | When | Recipients | Condition at run time |
| --- | --- | --- | --- |
| `deadline_3h` | `confirmation_deadline − 3 h` | Host | `open` and `filled < min_participants` |
| `start_72h` | `start_time − 72 h` | Host and joined participants | `confirmed`, or `open` and not under the minimum after its deadline |
| `start_24h` | `start_time − 24 h` | Host and joined participants | As `start_72h` |
| `start_1h` | `start_time − 1 h` | Host and joined participants | As `start_72h` |
| `attendance` | `end_time` | Host | `confirmed` or `finished`, and a joined participant other than the host has no attendance mark |

"Under the minimum after its deadline" is `open` with `deadline_outcome = 'under_minimum'`, or, while the deadline isn't decided yet, `now ≥ confirmation_deadline` and `filled < min_participants` ([§ session-confirmation-deadline](#session-confirmation-deadline)). With a deadline of `start_time − 1 h` (the default for a session published less than 48 h ahead), `start_1h` and the deadline job are due at the same instant and may run in either order, so the condition doesn't depend on the deadline job having run. `attendance` and [`session-end`](#session-end) are due at the same instant too, so it accepts either status. A host who marked everyone during the session gets no `attendance` reminder.

Type `session_reminder`, settings type `reminders`. Instants already in the past when the session is published aren't scheduled, and neither is a deadline reminder whose new instant has passed when the deadline is edited: a deadline less than 3 hours away gets no deadline reminder. Recipients are read when the job runs, not at the reminder's instant: someone who joins between the instant and the run gets it, and someone who leaves before the run doesn't. A reminder that runs more than 15 minutes late (the API was down) is dropped instead of delivered out of context.

## Delivery jobs

### `notification-delivery`

Created in the same transaction as the `notifications` row, data `{ notification_id }`, for a type with "Push: yes" ([notifications.md § Types](notifications.md#types)); a feed-only type gets none. Sends push according to the recipient's settings, and none when its actor and the recipient blocked each other either way. Details: [notifications.md § Push](notifications.md#push-fcm).

### `chat-message-push`

Created in the same transaction as the message, data `{ message_id }`, by `POST /chats/{id}/messages` for a new message (not for a retried `id`). Pushes to every member except the sender who hasn't muted or archived the room (unless the message mentions them), hasn't blocked the sender, and has `messages` push enabled. A pending message request pushes the recipient once per request, not per message, and a declined one pushes nothing, also for a message sent before the decline. Details: [notifications.md § Chat messages](notifications.md#chat-messages).

## Account jobs

### `auth-user-delete`

Created in `DELETE /me`'s transaction, data `{ user_id }` ([me.md § DELETE /me](api/me.md#delete-me)), so the soft delete is queued exactly when the profile's deletion commits. `UsersService` handles it: `AuthAdmin.softDeleteUser` calls `auth.admin.deleteUser(user_id, true)` ([Supabase: deleteUser](https://supabase.com/docs/reference/javascript/auth-admin-deleteuser)). A failure, whether an Auth error other than `user_not_found`, a network error or the 10 s timeout, throws, so pg-boss retries it for about 12 hours ([§ Retry policy](#retry-policy)). A job that uses up its retries stays `failed` in `pgboss.job` for 7 days, and each failed attempt is logged as a warning with the job id. A ban doesn't queue it: it bans the Auth user instead ([social.md § Reviewing reports](api/social.md#reviewing-reports)).

### `account-withdrawal`

Created in the transaction of a suspension, a ban ([social.md § Reviewing reports](api/social.md#reviewing-reports)) or `DELETE /me` ([me.md § DELETE /me](api/me.md#delete-me)), due 60 s later. Its data is `{ user_id, hosted }`: `hosted` is the `cancel_reason` for the sessions the user hosts, `removed` after a review and `account_deleted` after `DELETE /me`. `ProfileGuard` reads the profile before a request's own transaction, so a request it let through just before that transaction commits can still commit after it, and leave an open session hosted by someone banned or deleted, a spot in someone else's session, or a device token. The transactions can't refuse it without locking the profile in every write, which deadlocks with it or opens other gaps (pull request #215). So its cleanup runs a second time, once those requests have ended: each of their statements and calls to Storage is cut off after 10 s.

`UsersService.withdrawAgain` locks the profile, deletes the user's device tokens and runs `ParticipantsService.withdrawAccount`, with the effects and notifications of the first run. It does nothing for a user unsuspended since. A second run finds nothing left to do.

## Maintenance jobs

### `storage-orphans`

Daily. Lists objects older than 24 hours in each bucket and removes those whose path isn't referenced by `profiles.photo_path`, `sessions.cover_photo_path`, `message_attachments.file_path` or `message_attachments.thumbnail_path` ([storage.md § Retention](storage.md#retention-and-cleanup)).

Each bucket is checked against its own columns: `avatars` against `profiles.photo_path`, `session-covers` against `sessions.cover_photo_path`, `chat-media` against both `message_attachments` columns. The candidates are read in one query per bucket from `storage.objects` (`created_at`), which the API's `postgres` role can read; Storage's `list()` works one folder at a time. They're removed through Storage, never as rows, in requests of at most 1,000 paths, Storage's per-request limit. A failed removal fails the run, and the retry lists what is left.

### `session-overdue`

Daily. Sends one event to Sentry ([architecture.md § Error tracking](architecture.md#error-tracking)) while any session is still `open` or `confirmed` an hour or more after its `end_time`. The three transition jobs make up for each other ([§ session-end](#session-end)), so that happens only when they used up their retries, or never existed, as for rows inserted by SQL. The app hides such a session or shows it as ended, but its host can't mark attendance, and a pending request on it never expires.

The event has the number of sessions and the id of the one that ended last. That id is also the event's fingerprint: Sentry mails only about a new issue, so the next stuck session opens its own. The job changes nothing, because finishing a session late notifies its participants. This lists them all:

```sql
select id, status, end_time from sessions
where status in ('open', 'confirmed') and end_time < now() - interval '1 hour' order by end_time desc;
```

## Time zone

pg-boss compares `startAfter` instants in UTC, so session jobs need no time zone. Cron schedules take a `tz` option. Both schedules use `tz: 'Asia/Jakarta'` ([conventions.md § Time](api/conventions.md#time)).

## References

- [pg-boss documentation](https://pgboss.io/): [queues and policies](https://pgboss.io/api/queues), [jobs (`send`, `insert`, `upsert`, `startAfter`, `singletonKey`)](https://pgboss.io/api/jobs), [workers](https://pgboss.io/api/workers), [scheduling](https://pgboss.io/api/scheduling), [adapters (`fromKysely`)](https://pgboss.io/api/adapters#kysely)
- [PostgreSQL: `SELECT … FOR UPDATE SKIP LOCKED`](https://www.postgresql.org/docs/current/sql-select.html#SQL-FOR-UPDATE-SHARE)
- [NestJS: lifecycle events](https://docs.nestjs.com/fundamentals/lifecycle-events)

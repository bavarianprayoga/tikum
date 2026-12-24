/**
 * Developer commands against the database in `DATABASE_URL` (README.md §
 * Developer commands): `pnpm --filter api cli <command>` locally, `docker
 * compose exec api node dist/cli.js <command>` on the server. The
 * application is created but never initialised, so no lifecycle hook runs
 * and no job worker registers. Only `review-report` starts pg-boss, without
 * workers: a removed session's `session_cancelled` is pushed, so its
 * notices queue `notification-delivery` jobs for the running API. The other
 * commands' notices aren't pushed and queue no job. The Kysely pool is ended
 * directly instead of `app.close()`, whose shutdown hooks are for a started
 * application (`JobsService` stops pg-boss).
 */
import { NestFactory } from '@nestjs/core';
import { Kysely } from 'kysely';
import { PgBoss } from 'pg-boss';
import { fields } from './common/cli-fields.js';
import { uuidSchema } from './common/validation.js';
import { AppModule } from './app.module.js';
import { NotificationsService } from './notifications/notifications.service.js';
import { targetOf } from './safety/data/report.repository.js';
import type { ReviewDecision } from './safety/domain/report.js';
import { SafetyService } from './safety/safety.service.js';
import { UsersService } from './users/users.service.js';

const USAGE = `Usage: node dist/cli.js <command>

Commands:
  list-reports                          List the pending reports, oldest first
  show-report <report_id>               Show a report, its target and the offender
  review-report <report_id> <decision>  Close the report and every pending report
                                        on its target, and apply the decision:
                                        none | warn | suspend <days> | ban
                                        (days 1-365)
  unsuspend-user <user_id>              End a user's suspension
  notify-terms-updated                  Send terms_updated to every user`;

/** `none`, `warn`, `suspend <days>` with days 1–365, or `ban`; `null` otherwise. */
function parseDecision([type, days, ...rest]: string[]): ReviewDecision | null {
  if (rest.length > 0) return null;
  if (type === 'suspend') {
    if (!/^[1-9]\d{0,2}$/.test(days ?? '') || Number(days) > 365) return null;
    return { type, days: Number(days) };
  }
  if (days !== undefined) return null;
  if (type === 'none' || type === 'warn' || type === 'ban') return { type };
  return null;
}

/** "2026-12-11 08:04 UTC", or "-". */
function at(instant: Date | null): string {
  if (instant === null) return '-';
  return `${instant.toISOString().slice(0, 16).replace('T', ' ')} UTC`;
}

/** A review's decision, saying so when it didn't reach the offender; `null` while the report is pending. */
function decisionText(row: {
  decision: string | null;
  is_strike: boolean | null;
}): string | null {
  return row.decision !== null && row.decision !== 'none' && !row.is_strike
    ? `${row.decision} (the account was already deleted)`
    : row.decision;
}

type App = Awaited<ReturnType<typeof NestFactory.create>>;

async function listReports(app: App): Promise<number> {
  const rows = await app.get(SafetyService).listReports();
  if (rows.length === 0) {
    console.log('No pending reports.');
    return 0;
  }
  for (const row of rows) {
    const target = targetOf(row);
    const offender = row.offender_deleted
      ? 'deleted'
      : `@${row.offender_username}`;
    const strikes = `${row.strike_count} strike${row.strike_count === 1 ? '' : 's'}`;
    const suspended = row.suspended_until
      ? `  suspended until ${at(row.suspended_until)}`
      : '';
    console.log(
      `${row.id}  ${at(row.created_at)}  ${target.type} ${target.id}  ${row.reason}  ${row.pending_on_target} pending  ${offender}  ${strikes}${suspended}`,
    );
  }
  return 0;
}

async function showReport(app: App, id: string): Promise<number> {
  const shown = await app.get(SafetyService).showReport(id);
  if (!shown) {
    console.log('not_found');
    return 1;
  }
  const { report, target, earlier } = shown;
  console.log(`Report ${report.id}`);
  console.log(
    fields([
      ['Reporter', `@${report.reporter_username}`],
      ['Reason', report.reason],
      ['Details', report.details ?? '-'],
      ['Created', at(report.created_at)],
      ['Status', report.status],
      ['Decision', decisionText(report) ?? '-'],
      ['Reviewed at', at(report.decided_at)],
      ['Hide session', report.hide_session],
    ]),
  );
  console.log(`\nTarget: ${target.type} ${target.id}`);
  switch (target.type) {
    case 'message':
      console.log(
        fields([
          ['Text when reported', report.message_content ?? '-'],
          [
            'Text now',
            target.is_removed
              ? 'removed'
              : target.unsent_at
                ? 'unsent'
                : (target.content ?? '-'),
          ],
          ['Attachments', target.attachment_count ?? 0],
          ['Sender', `@${target.sender_username}`],
          [
            'Room',
            target.room_name
              ? `${target.room_type} "${target.room_name}"`
              : target.room_type,
          ],
          ['Sent at', at(target.sent_at)],
        ]),
      );
      break;
    case 'session':
      console.log(
        fields([
          ['Name', target.name ?? '-'],
          ['Host', `@${target.host_username}`],
          ['Start', at(target.start_time)],
          ['Status', target.status],
          ['Place', target.place_name ?? '-'],
        ]),
      );
      break;
    case 'user':
      console.log(
        fields([
          ['Name', target.name],
          ['Username', `@${target.username}`],
        ]),
      );
      break;
  }
  console.log(`\nOffender: @${report.offender_username}`);
  console.log(
    fields([
      ['Strikes', report.strike_count],
      ['Suspended until', at(report.suspended_until)],
      ['Deleted', report.offender_deleted],
    ]),
  );
  console.log('\nEarlier reports');
  if (earlier.length === 0) console.log('  none');
  for (const row of earlier) {
    const target = targetOf(row);
    const decision = decisionText(row);
    const outcome = decision
      ? `${decision}, reviewed ${at(row.decided_at)}`
      : 'pending';
    console.log(
      `  ${at(row.created_at)}  ${target.type} ${target.id}  ${row.reason}  ${outcome}`,
    );
  }
  return 0;
}

async function reviewReport(app: App, args: string[]): Promise<number> {
  const id = uuidSchema.safeParse(args[0]);
  const decision = parseDecision(args.slice(1));
  if (!id.success || !decision) {
    console.error(USAGE);
    return 1;
  }
  const boss = app.get(PgBoss);
  // Without a listener an 'error' event crashes the process.
  boss.on('error', (error) => console.error(error));
  await boss.start();
  try {
    const reviewed = await app
      .get(SafetyService)
      .reviewReport(id.data, decision);
    if (reviewed.outcome !== 'reviewed') {
      console.log(reviewed.outcome);
      return reviewed.outcome === 'not_found' ? 1 : 0;
    }
    const { closed } = reviewed;
    console.log(`reviewed (${closed} report${closed === 1 ? '' : 's'} closed)`);
    if (reviewed.offenderDeleted && decision.type !== 'none')
      console.log(
        "The offender's account is deleted: no strike, notice, suspension or ban.",
      );
    return 0;
  } finally {
    await boss.stop();
  }
}

/** Runs the command; returns the exit code. */
async function run(app: App, [command, ...args]: string[]): Promise<number> {
  switch (command) {
    case 'list-reports':
      if (args.length !== 0) break;
      return listReports(app);
    case 'show-report': {
      const id = uuidSchema.safeParse(args[0]);
      if (args.length !== 1 || !id.success) break;
      return showReport(app, id.data);
    }
    case 'review-report':
      return reviewReport(app, args);
    case 'unsuspend-user': {
      const id = uuidSchema.safeParse(args[0]);
      if (args.length !== 1 || !id.success) break;
      const done = await app.get(UsersService).unsuspend(id.data);
      console.log(done ? 'unsuspended' : 'not_suspended');
      return 0;
    }
    case 'notify-terms-updated': {
      const count = await app.get(NotificationsService).notifyTermsUpdated();
      console.log(`Notified ${count} users.`);
      return 0;
    }
  }
  console.error(USAGE);
  return 1;
}

const app = await NestFactory.create(AppModule, { logger: ['error'] });
try {
  process.exitCode = await run(app, process.argv.slice(2));
} finally {
  await app.get(Kysely).destroy();
}

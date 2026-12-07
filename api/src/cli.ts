/**
 * Developer commands against the database in `DATABASE_URL` (README.md §
 * Developer commands): `pnpm --filter api cli <command>` locally, `docker
 * compose exec api node dist/cli.js <command>` on the server. The
 * application is created but never initialised, so no lifecycle hook runs:
 * pg-boss never starts and no job worker registers. The commands' notices
 * aren't pushed, so they queue no job either. The Kysely pool is ended
 * directly instead of `app.close()`, whose shutdown hooks are for a started
 * application (`JobsService` stops pg-boss).
 */
import { NestFactory } from '@nestjs/core';
import { Kysely } from 'kysely';
import { z } from 'zod';
import { AppModule } from './app.module.js';
import { NotificationsService } from './notifications/notifications.service.js';
import { SafetyService } from './safety/safety.service.js';

const USAGE = `Usage: node dist/cli.js <command>

Commands:
  review-report <report_id>   Mark a pending report reviewed and notify its reporter
  notify-terms-updated        Send terms_updated to every user`;

/** Runs the command; returns the exit code. */
async function run(
  app: Awaited<ReturnType<typeof NestFactory.create>>,
  [command, ...args]: string[],
): Promise<number> {
  switch (command) {
    case 'review-report': {
      const id = z.uuid().safeParse(args[0]);
      if (args.length !== 1 || !id.success) {
        console.error('review-report takes one report id (a UUID).');
        return 1;
      }
      const outcome = await app.get(SafetyService).reviewReport(id.data);
      console.log(outcome);
      return outcome === 'not_found' ? 1 : 0;
    }
    case 'notify-terms-updated': {
      const count = await app.get(NotificationsService).notifyTermsUpdated();
      console.log(`Notified ${count} users.`);
      return 0;
    }
    default:
      console.error(USAGE);
      return 1;
  }
}

const app = await NestFactory.create(AppModule, { logger: ['error'] });
try {
  process.exitCode = await run(app, process.argv.slice(2));
} finally {
  await app.get(Kysely).destroy();
}

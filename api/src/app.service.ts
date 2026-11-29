import { Injectable, Logger } from '@nestjs/common';
import { Kysely, sql } from 'kysely';
import { setTimeout } from 'node:timers/promises';
import type { Database } from './database/database.types.js';

@Injectable()
export class AppService {
  private readonly logger = new Logger(AppService.name);

  constructor(private readonly db: Kysely<Database>) {}

  /** Whether `select 1` succeeds within 1 s (docs/backend/api/conventions.md § Health check). */
  async isDatabaseUp(): Promise<boolean> {
    try {
      await Promise.race([
        sql`select 1`.execute(this.db),
        setTimeout(1000, undefined, { ref: false }).then(() => {
          throw new Error('select 1 timed out after 1 s');
        }),
      ]);
      return true;
    } catch (error) {
      this.logger.warn(`Health check failed: ${String(error)}`);
      return false;
    }
  }
}

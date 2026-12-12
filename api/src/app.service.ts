import { Injectable, Logger } from '@nestjs/common';
import { Kysely, sql, type NotNull } from 'kysely';
import { setTimeout } from 'node:timers/promises';
import type { Database } from './database/executor.js';
import {
  categoryImage,
  inviteDetail,
  type InvitePreview,
} from './invite-page.js';
import { UploadsService } from './uploads/uploads.service.js';

@Injectable()
export class AppService {
  private readonly logger = new Logger(AppService.name);

  constructor(
    private readonly db: Kysely<Database>,
    private readonly uploads: UploadsService,
  ) {}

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

  /**
   * The invite page's preview of session `id`: what the share text already
   * says (name, start, venue) and the cover, or the category photo served at
   * `{origin}/s/category/{slug}.jpg`. Null for an unknown id, a draft or a
   * `friend_only` session, which the app doesn't share.
   */
  async invitePreview(
    id: string,
    origin: string,
  ): Promise<InvitePreview | null> {
    const row = await this.db
      .selectFrom('sessions as s')
      .innerJoin('categories as c', 'c.id', 's.category_id')
      .select([
        's.name',
        's.start_time',
        's.place_name',
        's.cover_photo_path',
        'c.slug',
      ])
      .where('s.id', '=', id)
      .where('s.status', '<>', 'draft')
      .where('s.privacy', '<>', 'friend_only')
      // sessions_complete_check: a session that isn't a draft has them all.
      .$narrowType<{
        name: NotNull;
        start_time: NotNull;
        place_name: NotNull;
      }>()
      .executeTakeFirst();
    if (!row) return null;
    return {
      name: row.name,
      detail: inviteDetail(row.start_time, row.place_name),
      imageUrl: row.cover_photo_path
        ? this.uploads.coverUrl(row.cover_photo_path)
        : `${origin}/s/category/${categoryImage(row.slug)}`,
    };
  }
}

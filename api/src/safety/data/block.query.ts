import { Injectable } from '@nestjs/common';
import { sql } from 'kysely';
import type { Executor } from '../../database/executor.js';
import { isFriend } from '../../sessions/data/session.query.js';

/** The `created_at` of the last item of a page and its id (keyset pagination). */
export type BlockCursor = [createdAt: string, id: string];

/**
 * Read model of a block for Settings (social.md § GET /blocks): the blocked
 * user as a ProfileSummary and when they were blocked. Deleted profiles
 * still blocked are listed.
 */
@Injectable()
export class BlockQuery {
  /** The caller's block of `userId`. */
  find(db: Executor, blockerId: string, userId: string) {
    return this.select(db, blockerId)
      .where('b.blocked_id', '=', userId)
      .executeTakeFirst();
  }

  /** `GET /blocks`: `limit + 1` blocks from after `cursor`, newest first. */
  list(
    db: Executor,
    blockerId: string,
    page: { cursor: BlockCursor | undefined; limit: number },
  ) {
    let query = this.select(db, blockerId)
      .orderBy('b.created_at', 'desc')
      .orderBy('b.id', 'desc');
    if (page.cursor)
      query = query.where(
        sql<boolean>`(b.created_at, b.id) < (${page.cursor[0]}::timestamptz, ${page.cursor[1]}::uuid)`,
      );
    return query.limit(page.limit + 1).execute();
  }

  private select(db: Executor, blockerId: string) {
    return db
      .selectFrom('blocks as b')
      .innerJoin('profiles as u', 'u.id', 'b.blocked_id')
      .select([
        'b.id',
        'b.created_at',
        // Cursor key with the column's full microsecond precision.
        sql<string>`to_char(b.created_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"')`.as(
          'created_at_key',
        ),
        'u.id as user_id',
        'u.username',
        'u.name',
        'u.photo_path',
        isFriend('u.id', blockerId).as('is_friend'),
      ])
      .where('b.blocker_id', '=', blockerId);
  }
}

export type BlockView = NonNullable<Awaited<ReturnType<BlockQuery['find']>>>;

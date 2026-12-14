import { Injectable } from '@nestjs/common';
import { sql } from 'kysely';
import type { Executor } from '../../database/executor.js';
import type { Block } from '../domain/block.js';

/**
 * `blocks` rows (unique per direction, docs/backend/database.md § blocks),
 * and the session effects of a new block on `participations` and
 * `invitations` (social.md § POST /blocks). Callers hold the pair lock
 * (`lockPair`), which serialises every write to the pair's block.
 */
@Injectable()
export class BlockRepository {
  /**
   * Whether the user has a live profile: the one rule for who can be
   * blocked. Locked `FOR KEY SHARE`, so a check that waited for a
   * concurrent `DELETE /me` reads `deleted_at` again after it, and no block
   * outlives the deletion that removed the user's blocks.
   */
  async isBlockable(db: Executor, userId: string): Promise<boolean> {
    const row = await db
      .selectFrom('profiles')
      .select('id')
      .where('id', '=', userId)
      .where('deleted_at', 'is', null)
      .forKeyShare()
      .executeTakeFirst();
    return row !== undefined;
  }

  /** Inserts the block; `false` when the blocker had already blocked the user. */
  async insert(db: Executor, block: Block): Promise<boolean> {
    const row = await db
      .insertInto('blocks')
      .values({ blocker_id: block.blockerId, blocked_id: block.blockedId })
      .onConflict((oc) => oc.columns(['blocker_id', 'blocked_id']).doNothing())
      .returning('id')
      .executeTakeFirst();
    return row !== undefined;
  }

  /** `DELETE /blocks/{user_id}`: removes only the block; nothing it removed comes back. */
  async delete(db: Executor, blockerId: string, blockedId: string) {
    await db
      .deleteFrom('blocks')
      .where('blocker_id', '=', blockerId)
      .where('blocked_id', '=', blockedId)
      .execute();
  }

  /**
   * The session effects of a new block, silently (no notifications):
   * pending invitations between the two to sessions one of them hosts
   * expire, the blocked user's pending requests for the blocker's sessions
   * are rejected, and the blocker's pending requests for the blocked user's
   * sessions are withdrawn (the row is deleted, as leave does). `joined`
   * participations and chats stay. The sessions concerned are locked first
   * (lock order session → participations, conventions.md § Concurrency), so
   * a concurrent approve or join on them waits for the block.
   */
  async releaseSessions(db: Executor, blockerId: string, blockedId: string) {
    const hostedBy = (hostId: string) =>
      db.selectFrom('sessions').select('id').where('host_id', '=', hostId);
    const pendingOf = (hostId: string, userId: string) =>
      sql<boolean>`(s.host_id = ${hostId}::uuid and (
        exists (
          select 1 from participations p
          where p.session_id = s.id and p.user_id = ${userId}::uuid
            and p.status = 'pending'
        )
        or exists (
          select 1 from invitations i
          where i.session_id = s.id and i.user_id = ${userId}::uuid
            and i.status = 'pending'
        )
      ))`;

    await db
      .selectFrom('sessions as s')
      .select('s.id')
      .where((eb) =>
        eb.or([
          pendingOf(blockerId, blockedId),
          pendingOf(blockedId, blockerId),
        ]),
      )
      .orderBy('s.id')
      .forUpdate()
      .execute();

    await db
      .updateTable('invitations')
      .set({ status: 'expired' })
      .where('status', '=', 'pending')
      .where((eb) =>
        eb.or([
          eb.and([
            eb('user_id', '=', blockedId),
            eb('session_id', 'in', hostedBy(blockerId)),
          ]),
          eb.and([
            eb('user_id', '=', blockerId),
            eb('session_id', 'in', hostedBy(blockedId)),
          ]),
        ]),
      )
      .execute();
    await db
      .updateTable('participations')
      .set({ status: 'rejected' })
      .where('status', '=', 'pending')
      .where('user_id', '=', blockedId)
      .where('session_id', 'in', hostedBy(blockerId))
      .execute();
    await db
      .deleteFrom('participations')
      .where('status', '=', 'pending')
      .where('user_id', '=', blockerId)
      .where('session_id', 'in', hostedBy(blockedId))
      .execute();
  }
}

import { Injectable } from '@nestjs/common';
import { Kysely } from 'kysely';
import { paginate } from '../common/pagination.js';
import type { Database, Executor } from '../database/executor.js';
import { lockPair } from '../database/pair-lock.js';
import { FriendshipRepository } from '../friends/data/friendship.repository.js';
import { NotificationsService } from '../notifications/notifications.service.js';
import { SessionsService } from '../sessions/sessions.service.js';
import { UserNotFound } from '../users/domain/profile.js';
import {
  BlockQuery,
  type BlockCursor,
  type BlockView,
} from './data/block.query.js';
import { BlockRepository } from './data/block.repository.js';
import { ReportRepository, type ReportView } from './data/report.repository.js';
import { Block } from './domain/block.js';
import {
  Report,
  ReportTargetNotFound,
  type ReportTarget,
} from './domain/report.js';

/** What `reviewReport` did: `already_reviewed` sends no second notice. */
export type ReviewOutcome = 'reviewed' | 'already_reviewed' | 'not_found';

export interface ReportRequest {
  target: ReportTarget;
  reason: string;
  details: string | null;
  hideSession: boolean;
  blockUser: boolean;
}

/**
 * Blocks and reports: docs/backend/api/social.md (Fungsi 8). Blocking is
 * silent: nobody is notified of a block or of
 * what it removes.
 */
@Injectable()
export class SafetyService {
  constructor(
    private readonly db: Kysely<Database>,
    private readonly blocks: BlockRepository,
    private readonly blockQuery: BlockQuery,
    private readonly reports: ReportRepository,
    private readonly friendships: FriendshipRepository,
    private readonly sessions: SessionsService,
    private readonly notifications: NotificationsService,
  ) {}

  /** `GET /blocks`: one page of the caller's blocks. */
  async listBlocks(
    blockerId: string,
    page: { cursor: BlockCursor | undefined; limit: number },
  ): Promise<{ items: BlockView[]; nextCursor: string | null }> {
    const rows = await this.blockQuery.list(this.db, blockerId, page);
    return paginate(rows, page.limit, (row): BlockCursor => [
      row.created_at_key,
      row.id,
    ]);
  }

  /** `POST /blocks`. `created` is `false` when the caller had already blocked the user (`200`). */
  block(
    callerId: string,
    userId: string,
  ): Promise<{ block: BlockView; created: boolean }> {
    const block = Block.between(callerId, userId);
    return this.db.transaction().execute(async (trx) => {
      await lockPair(trx, callerId, userId);
      if (!(await this.blocks.isBlockable(trx, userId)))
        throw new UserNotFound();
      const created = await this.apply(trx, block);
      return {
        block: (await this.blockQuery.find(trx, callerId, userId))!,
        created,
      };
    });
  }

  /** `DELETE /blocks/{user_id}`: also when there's no block. */
  async unblock(callerId: string, userId: string): Promise<void> {
    await this.blocks.delete(this.db, callerId, userId);
  }

  /**
   * `POST /reports`. A repeat of a `pending` report returns it unchanged
   * (`created: false`); `block_user` blocks the user either way, which does
   * nothing when they're blocked already.
   */
  report(
    callerId: string,
    request: ReportRequest,
  ): Promise<{ report: ReportView; created: boolean }> {
    const { target } = request;
    return this.db.transaction().execute(async (trx) => {
      if (request.blockUser) await lockPair(trx, callerId, target.id);
      await this.reports.lockTarget(trx, callerId, target);
      const report = Report.file(
        {
          reporterId: callerId,
          target,
          reason: request.reason,
          details: request.details,
          hideSession: request.hideSession,
        },
        await this.visibleAuthor(trx, callerId, target),
      );
      const existing = await this.reports.findPending(trx, callerId, target);
      const saved = existing ?? (await this.reports.insert(trx, report));
      if (request.blockUser)
        await this.apply(trx, Block.between(callerId, target.id));
      return { report: saved, created: !existing };
    });
  }

  /**
   * Marks a `pending` report `reviewed` and sends its reporter
   * `report_reviewed` (social.md § Reviewing reports), run by `cli.ts
   * review-report`. A deleted reporter gets no notice: deleting the account
   * deleted their notifications.
   */
  reviewReport(id: string): Promise<ReviewOutcome> {
    return this.db.transaction().execute(async (trx) => {
      const reviewed = await this.reports.markReviewed(trx, id);
      if (!reviewed)
        return (await this.reports.exists(trx, id))
          ? 'already_reviewed'
          : 'not_found';
      if (reviewed.reporter_live)
        await this.notifications.notify(
          trx,
          { type: 'report_reviewed', actorId: null },
          [reviewed.reporter_id],
        );
      return 'reviewed';
    });
  }

  /**
   * The block and its effects (social.md § POST /blocks), under the pair
   * lock the caller took: nothing runs when the block already existed.
   */
  private async apply(trx: Executor, block: Block): Promise<boolean> {
    const { blockerId, blockedId } = block;
    if (!(await this.blocks.insert(trx, block))) return false;
    const friendship = await this.friendships.findPairForUpdate(
      trx,
      blockerId,
      blockedId,
    );
    if (friendship) await this.friendships.delete(trx, friendship);
    await this.blocks.releaseSessions(trx, blockerId, blockedId);
    return true;
  }

  /**
   * `404 NOT_FOUND` unless the caller may see the target; else the target's
   * user: the user, the message's sender, or the session's host. Sessions
   * follow sessions.md § Visibility.
   */
  private async visibleAuthor(
    trx: Executor,
    callerId: string,
    target: ReportTarget,
  ): Promise<string> {
    switch (target.type) {
      case 'session': {
        const session = await this.sessions.find(
          trx,
          { userId: callerId, origin: null },
          target.id,
        );
        return session.host.id;
      }
      case 'user':
        if (!(await this.reports.userVisible(trx, callerId, target.id)))
          throw new ReportTargetNotFound('user');
        return target.id;
      case 'message': {
        const sender = await this.reports.messageSender(
          trx,
          callerId,
          target.id,
        );
        if (sender === undefined) throw new ReportTargetNotFound('message');
        return sender;
      }
    }
  }
}

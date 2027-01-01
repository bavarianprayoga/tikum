import { Injectable } from '@nestjs/common';
import { captureException } from '@sentry/nestjs';
import { Kysely } from 'kysely';
import { ChatsService } from '../chats/chats.service.js';
import { paginate } from '../common/pagination.js';
import type { Database, Executor } from '../database/executor.js';
import { lockPair } from '../database/pair-lock.js';
import { FriendshipRepository } from '../friends/data/friendship.repository.js';
import { NotificationsService } from '../notifications/notifications.service.js';
import { SessionRepository } from '../sessions/data/session.repository.js';
import { REMOVED } from '../sessions/domain/session.js';
import { SessionsService } from '../sessions/sessions.service.js';
import { UploadsService } from '../uploads/uploads.service.js';
import { UserNotFound } from '../users/domain/profile.js';
import { UsersService } from '../users/users.service.js';
import {
  BlockQuery,
  type BlockCursor,
  type BlockView,
} from './data/block.query.js';
import { BlockRepository } from './data/block.repository.js';
import { ReportRepository, targetOf } from './data/report.repository.js';
import { Block } from './domain/block.js';
import {
  REASON_PHRASES,
  Report,
  ReportTargetNotFound,
  type ReportReason,
  type ReportTarget,
  type ReviewDecision,
} from './domain/report.js';

/**
 * What `reviewReport` did: `closed` reports, and whether the offender's
 * account was already deleted, so nothing was done to it.
 * `already_reviewed` changes nothing and sends no second notice.
 */
export type ReviewOutcome =
  | { outcome: 'reviewed'; closed: number; offenderDeleted: boolean }
  | { outcome: 'already_reviewed' }
  | { outcome: 'not_found' };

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
  /** When a new report last went to Sentry. */
  private alertedAt = 0;

  constructor(
    private readonly db: Kysely<Database>,
    private readonly blocks: BlockRepository,
    private readonly blockQuery: BlockQuery,
    private readonly reports: ReportRepository,
    private readonly friendships: FriendshipRepository,
    private readonly sessions: SessionsService,
    private readonly sessionRepository: SessionRepository,
    private readonly chats: ChatsService,
    private readonly users: UsersService,
    private readonly uploads: UploadsService,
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
   * `POST /reports`. A repeat of a `pending` report leaves it unchanged,
   * except that it can still hide the session; `block_user` blocks the user
   * either way, which does nothing when they're blocked already. The team
   * hears of a new report through Sentry.
   */
  async report(callerId: string, request: ReportRequest): Promise<void> {
    const { target } = request;
    const newId = await this.db.transaction().execute(async (trx) => {
      if (request.blockUser) await lockPair(trx, callerId, target.id);
      await this.reports.lockTarget(trx, callerId, target);
      const report = Report.file({
        reporterId: callerId,
        target,
        offenderId: await this.visibleOffender(trx, callerId, target),
        reason: request.reason,
        details: request.details,
        hideSession: request.hideSession,
      });
      const existing = await this.reports.findPending(trx, callerId, target);
      const id = existing ? null : await this.reports.insert(trx, report);
      if (existing && request.hideSession)
        await this.reports.hideSession(trx, existing.id);
      if (request.blockUser)
        await this.apply(trx, Block.between(callerId, target.id));
      return id;
    });
    if (newId) this.alertTeam(newId);
  }

  /**
   * Reports are reviewed by hand (social.md § Reviewing reports), so the team
   * has to hear of them. At most one event a minute, so that many reports at
   * once don't use up Sentry's monthly quota: `list-reports` shows them all.
   * Sentry mails only about a new issue, so each event is its own.
   */
  private alertTeam(reportId: string): void {
    if (Date.now() - this.alertedAt < 60_000) return;
    this.alertedAt = Date.now();
    captureException(new Error(`Report ${reportId} is waiting for review`), {
      fingerprint: ['report', reportId],
    });
  }

  /**
   * `cli.ts review-report` (social.md § Reviewing reports). A ban bans the
   * Auth user inside the transaction, under its locks: a review that finds
   * the report closed by another one bans nobody, and a failure changes
   * nothing here, so a rerun repeats both. The offender's profile is locked
   * before the content, as `DELETE /me` locks it before the sessions.
   */
  async reviewReport(
    id: string,
    decision: ReviewDecision,
  ): Promise<ReviewOutcome> {
    const report = await this.reports.findForReview(this.db, id);
    if (!report) return { outcome: 'not_found' };
    if (report.status !== 'pending') return { outcome: 'already_reviewed' };
    const offenderId = report.offender_id;
    const target = targetOf(report);
    const reviewed = await this.db.transaction().execute(async (trx) => {
      const ids = await this.reports.lockPending(trx, target);
      if (!ids.includes(id)) return null;
      const offenderDeleted = await this.users.lockOffender(trx, offenderId);
      const isStrike = decision.type !== 'none' && !offenderDeleted;
      if (decision.type === 'ban' && isStrike)
        await this.users.banAuthUser(offenderId);
      const reporters = await this.reports.close(
        trx,
        ids,
        offenderId,
        decision,
        isStrike,
      );
      await this.notifications.notify(
        trx,
        { type: 'report_reviewed', actorId: null },
        reporters,
      );
      const outcome = { closed: ids.length, offenderDeleted };
      let media: string[] = [];
      let photo: string | null = null;
      if (decision.type === 'none') return { outcome, media, photo };

      const now = new Date();
      if (target.type === 'session') {
        const session = (await this.sessionRepository.findForUpdate(
          trx,
          target.id,
        ))!;
        if (session.isBeforeStart(now))
          await this.sessions.removeLocked(trx, session, now);
      }
      if (isStrike)
        switch (decision.type) {
          case 'warn':
            await this.notifications.notify(
              trx,
              {
                type: 'account_warning',
                reason: REASON_PHRASES[report.reason as ReportReason],
                actorId: null,
              },
              [offenderId],
            );
            break;
          case 'suspend':
            await this.users.suspend(trx, offenderId, decision.days, now);
            break;
          case 'ban':
            photo = await this.users.deleteProfile(
              trx,
              offenderId,
              REMOVED,
              now,
            );
            break;
        }
      // After the offender's sessions: this locks the message's room, and a
      // cancellation locks a session before its room.
      if (target.type === 'message')
        media = await this.chats.removeMessage(trx, target.id, now);
      return { outcome, media, photo };
    });
    if (!reviewed) return { outcome: 'already_reviewed' };

    if (reviewed.media.length)
      await this.uploads.removeChatMedia(reviewed.media);
    if (reviewed.photo) await this.uploads.removeAvatar(reviewed.photo);
    return { outcome: 'reviewed', ...reviewed.outcome };
  }

  /** `cli.ts list-reports` (social.md § Reviewing reports). */
  listReports() {
    return this.reports.listPending(this.db);
  }

  /**
   * `cli.ts show-report` (social.md § Reviewing reports): the report, its
   * target and the offender's earlier reports; `null` for an unknown id.
   */
  async showReport(id: string) {
    const report = await this.reports.findForShow(this.db, id);
    if (!report) return null;
    const target = targetOf(report);
    let details;
    switch (target.type) {
      case 'message':
        details = {
          type: target.type,
          ...(await this.reports.showMessage(this.db, target.id)),
        };
        break;
      case 'session':
        details = {
          type: target.type,
          ...(await this.reports.showSession(this.db, target.id)),
        };
        break;
      case 'user':
        details = {
          type: target.type,
          ...(await this.reports.showUser(this.db, target.id)),
        };
        break;
    }
    const earlier = await this.reports.earlierAgainst(
      this.db,
      report.offender_id,
      report.created_at,
    );
    return { report, target: { id: target.id, ...details }, earlier };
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
  private async visibleOffender(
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

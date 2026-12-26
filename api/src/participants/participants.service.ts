import { Injectable } from '@nestjs/common';
import { Kysely } from 'kysely';
import { ValidationFailed } from '../common/domain-error.js';
import type { Database, Executor } from '../database/executor.js';
import { FriendshipRepository } from '../friends/data/friendship.repository.js';
import { NotificationsService } from '../notifications/notifications.service.js';
import type { SessionView } from '../sessions/data/session.query.js';
import { SessionRepository } from '../sessions/data/session.repository.js';
import {
  ACCOUNT_DELETED,
  AttendanceWindowClosed,
  REMOVED,
  type Session,
} from '../sessions/domain/session.js';
import { SessionsService } from '../sessions/sessions.service.js';
import { InvitationRepository } from '../sessions/data/invitation.repository.js';
import { JoinRequestRepository } from './data/join-request.repository.js';
import {
  ParticipantQuery,
  type InvitedView,
  type ParticipantView,
} from './data/participant.query.js';
import { ParticipationRepository } from './data/participation.repository.js';
import {
  InvitationExpired,
  InvitationNotFound,
  NotFriends,
  type InvitationStatus,
} from '../sessions/domain/invitation.js';
import { JoinRequest, RequestNotPending } from './domain/join-request.js';
import {
  Participation,
  ParticipationNotFound,
} from './domain/participation.js';

const viewer = (userId: string) => ({ userId, origin: null });

/**
 * Participation and invitation use cases: docs/backend/api/participation.md
 * (UC-02, UC-03, UC-05, Fungsi 4, 11, 12). Every operation that can add a
 * `joined` participation locks the session first, then counts, checks and
 * writes, in lock order session → participations → chat room
 * (conventions.md § Concurrency). Notifications are written in the same
 * transaction (architecture.md § Side effects).
 */
@Injectable()
export class ParticipantsService {
  constructor(
    private readonly db: Kysely<Database>,
    private readonly sessionsService: SessionsService,
    private readonly sessions: SessionRepository,
    private readonly participations: ParticipationRepository,
    private readonly joinRequests: JoinRequestRepository,
    private readonly invitations: InvitationRepository,
    private readonly friendships: FriendshipRepository,
    private readonly query: ParticipantQuery,
    private readonly notifications: NotificationsService,
  ) {}

  /**
   * `POST /sessions/{id}/join`: checks 1–7 in order. A valid pending
   * invitation joins directly and is accepted, without checks 5 and 6;
   * otherwise the privacy decides between joining and a join request.
   */
  join(userId: string, id: string): Promise<SessionView> {
    return this.db.transaction().execute(async (trx) => {
      const session = await this.sessionsService.lockVisible(trx, userId, id);
      const participation = await this.participations.status(trx, id, userId);
      if (participation === 'joined' || participation === 'pending')
        return this.sessionsService.find(trx, viewer(userId), id);

      const now = new Date();
      // Joining answers a pending invitation. Its validity is checks 3, 4
      // and 7, and the host chose the person, so checks 5 and 6 don't apply
      // (participation.md § POST /sessions/{id}/join). A failed check rolls
      // the acceptance back.
      const invited = await this.invitations.acceptPending(trx, id, userId);
      const outcome = session.checkJoin(
        {
          invited,
          // Read for check 5 only, which is about `friend_only` sessions.
          isFriendOfHost:
            invited ||
            session.toState().privacy !== 'friend_only' ||
            (await this.friendships.areFriends(trx, session.hostId, userId)),
          participation,
        },
        now,
      );
      if (outcome === 'joined') await this.admit(trx, session, userId, now);
      else {
        await this.joinRequests.save(trx, JoinRequest.create(id, userId, now));
        await this.notifications.notify(
          trx,
          {
            type: 'join_request',
            session: session.toNotice(),
            actorId: userId,
          },
          [session.hostId],
        );
      }
      return this.sessionsService.find(trx, viewer(userId), id);
    });
  }

  /** `POST /sessions/{id}/leave` (Fungsi 4): a joined participant leaves, a pending request is withdrawn. */
  leave(
    userId: string,
    id: string,
    reason: string | undefined,
  ): Promise<SessionView> {
    return this.db.transaction().execute(async (trx) => {
      const session = await this.sessionsService.lockVisible(trx, userId, id);
      session.checkLeave(userId);
      const participation = await this.participations.findJoined(
        trx,
        id,
        userId,
      );
      if (participation) {
        const now = new Date();
        const confirmed = session.confirmBeforeLeave(now);
        const priceRose = participation.leave(session, now, reason);
        await this.participations.update(trx, participation);
        await this.recordLeave(trx, session, userId, priceRose, reason!);
        if (confirmed) await this.recordConfirmation(trx, session);
      } else await this.joinRequests.withdraw(trx, id, userId);
      // A block with the host hid the session from all but its joined
      // participants (sessions.md § Visibility), and the caller may have
      // just stopped being one.
      return this.sessionsService.find(trx, viewer(userId), id, true);
    });
  }

  /**
   * `DELETE /me` steps 1 and 2 (me.md), in the caller's transaction, also
   * for a user a report decision suspends or bans (social.md § Reviewing
   * reports). Each upcoming `open` or `confirmed` session the user is in is
   * locked in id order, so concurrent deletions can't deadlock. One they
   * host is cancelled with `account_deleted`, or removed when `hosted` is
   * `removed`; in the others a `joined` participation leaves with a leave's
   * effects, without a reason, and a pending request is withdrawn.
   * Then their pending invitations expire.
   */
  async withdrawAccount(
    trx: Executor,
    userId: string,
    now: Date,
    hosted: typeof ACCOUNT_DELETED | typeof REMOVED,
  ): Promise<void> {
    const ids = await this.participations.upcomingSessionIds(trx, userId, now);
    for (const id of ids) {
      const session = (await this.sessions.findForUpdate(trx, id))!;
      // It may have started, been cancelled or rescheduled before the lock.
      if (!session.isBeforeStart(now)) continue;
      if (session.hostId === userId) {
        if (hosted === REMOVED)
          await this.sessionsService.removeLocked(trx, session, now);
        else
          await this.sessionsService.cancelLocked(
            trx,
            session,
            ACCOUNT_DELETED,
            now,
          );
        continue;
      }
      const participation = await this.participations.findJoined(
        trx,
        id,
        userId,
      );
      if (participation) {
        const priceRose = participation.leaveDeletedAccount(session);
        await this.participations.update(trx, participation);
        await this.recordLeave(trx, session, userId, priceRose, null);
      } else await this.joinRequests.withdraw(trx, id, userId);
    }
    await this.invitations.expirePendingOf(trx, userId);
  }

  /**
   * A joined participant left (participation.md § POST
   * /sessions/{id}/leave): out of the session chat with a `left_session`
   * message, `participant_left` with the reason to the host (`null` for a
   * deleted account), and `price_changed` to those still joined when the
   * share rose.
   */
  private async recordLeave(
    trx: Executor,
    session: Session,
    userId: string,
    priceRose: boolean,
    reason: string | null,
  ): Promise<void> {
    await this.participations.removeFromChat(trx, session.id, userId);
    const notice = { session: session.toNotice(), actorId: userId };
    await this.notifications.notify(
      trx,
      { ...notice, type: 'participant_left', reason },
      [session.hostId],
    );
    if (priceRose)
      await this.notifications.notify(
        trx,
        {
          ...notice,
          type: 'price_changed',
          fee: session.feePerPerson!.current,
        },
        await this.sessions.participantIds(trx, session.id),
      );
  }

  /**
   * A leave confirmed the session ahead of the deadline job, which then only
   * expires the pending requests: everyone still joined hears it, as from
   * the job (jobs.md § session-confirmation-deadline).
   */
  private async recordConfirmation(
    trx: Executor,
    session: Session,
  ): Promise<void> {
    await this.sessions.update(trx, session);
    await this.notifications.notify(
      trx,
      {
        type: 'session_updated',
        change: 'confirmed',
        session: session.toNotice(),
        actorId: null,
      },
      await this.sessions.participantIds(trx, session.id),
    );
  }

  /**
   * `GET /sessions/{id}/participants`: `requests` and `invited` for the host
   * only. `joined` is read alongside the session and dropped when the
   * session is hidden.
   */
  async list(userId: string, id: string) {
    const [session, joined] = await Promise.all([
      this.sessionsService.find(this.db, viewer(userId), id),
      this.query.participants(this.db, id, userId),
    ]);
    if (!session.is_host)
      return { session, joined, requests: [], invited: [] as InvitedView[] };
    const [requests, invited] = await Promise.all([
      this.query.requests(this.db, id, userId),
      this.query.invited(this.db, id, userId),
    ]);
    return { session, joined, requests, invited };
  }

  /** `PATCH /sessions/{id}/participants/{user_id}` (UC-05): approve or reject a request. */
  decide(
    hostId: string,
    id: string,
    userId: string,
    status: 'joined' | 'rejected',
  ): Promise<ParticipantView> {
    return this.db.transaction().execute(async (trx) => {
      const session = await this.sessionsService.lockAsHost(trx, hostId, id);
      const request = await this.joinRequests.find(trx, id, userId);
      if (!request)
        throw (await this.participations.status(trx, id, userId))
          ? new RequestNotPending()
          : new ParticipationNotFound();
      const notice = { session: session.toNotice(), actorId: hostId };
      if (status === 'joined') {
        const participation = request.approve(session, new Date());
        await this.participations.join(trx, participation);
        await this.participations.addToChat(trx, id, userId);
        await this.notifications.notify(
          trx,
          { ...notice, type: 'request_approved' },
          [userId],
        );
        return (await this.query.participants(trx, id, hostId, [userId]))[0];
      }
      request.reject();
      await this.joinRequests.save(trx, request);
      // Only an invitation sent after the rejection overrides it.
      await this.invitations.expireAcceptable(trx, id, userId);
      await this.notifications.notify(
        trx,
        { ...notice, type: 'request_rejected' },
        [userId],
      );
      return this.query.rejected(trx, id, hostId, userId);
    });
  }

  /**
   * `PUT /sessions/{id}/attendance` (Fungsi 11): only the listed
   * participants change. Every entry that isn't a joined participant other
   * than the host is its own issue.
   */
  recordAttendance(
    hostId: string,
    id: string,
    marks: readonly { user_id: string; attended: boolean | null }[],
  ): Promise<ParticipantView[]> {
    return this.db.transaction().execute(async (trx) => {
      const session = await this.sessionsService.lockAsHost(trx, hostId, id);
      if (!session.attendanceWindowOpen(new Date()))
        throw new AttendanceWindowClosed();
      const userIds = marks.map((m) => m.user_id);
      const found = await this.participations.findManyJoined(trx, id, userIds);
      const joined = new Map(
        found.filter((p) => p.userId !== hostId).map((p) => [p.userId, p]),
      );
      const issues = marks.flatMap((mark, index) =>
        joined.has(mark.user_id)
          ? []
          : [
              {
                path: ['attendance', index, 'user_id'],
                code: 'custom',
                message:
                  'user_id must be a joined participant other than the host',
              },
            ],
      );
      if (issues.length > 0) throw new ValidationFailed(issues);
      for (const mark of marks) {
        const participation = joined.get(mark.user_id)!;
        participation.markAttended(mark.attended);
        await this.participations.update(trx, participation);
      }
      return this.query.participants(trx, id, hostId, userIds);
    });
  }

  /**
   * `POST /sessions/{id}/invitations` (Fungsi 12): friends already joined,
   * pending, or with a pending invitation are skipped; the others get a
   * friend invitation and an `invitation` notification. A friend whose
   * `DELETE /me` committed while the insert waited for it isn't invited,
   * and is no friend any more: `403 NOT_FRIENDS`, as after the deletion.
   */
  invite(hostId: string, id: string, userIds: readonly string[]) {
    return this.db.transaction().execute(async (trx) => {
      const session = await this.sessionsService.lockAsHost(trx, hostId, id);
      session.checkInvite(new Date());
      const friends = new Set(
        await this.friendships.friendsAmong(trx, hostId, userIds),
      );
      const strangers = userIds.filter((u) => !friends.has(u));
      if (strangers.length > 0) throw new NotFriends(strangers);
      const skipped = new Set(
        await this.invitations.alreadyInvolved(trx, id, userIds),
      );
      const invitees = userIds.filter((u) => !skipped.has(u));
      const created =
        invitees.length === 0
          ? []
          : await this.invitations.insertInvitations(
              trx,
              id,
              'friend',
              invitees,
            );
      const invited = new Set(created.map((i) => i.user_id));
      const deleted = invitees.filter((u) => !invited.has(u));
      if (deleted.length > 0) throw new NotFriends(deleted);
      await this.notifications.notify(
        trx,
        {
          type: 'invitation',
          source: 'friend',
          session: session.toNotice(),
          actorId: hostId,
        },
        invitees,
      );
      return {
        session: await this.sessionsService.find(trx, viewer(hostId), id),
        invitations: created,
      };
    });
  }

  /**
   * `PATCH /invitations/{id}` (UC-03). Only the invited user sees the
   * invitation. An invalid invitation is set to `expired` and that write
   * commits before the `409 INVITATION_EXPIRED` (UC-03 alternate flow 2a).
   */
  async respond(
    userId: string,
    invitationId: string,
    to: InvitationStatus,
  ): Promise<SessionView> {
    const result = await this.db.transaction().execute(async (trx) => {
      const unlocked = await this.invitations.find(trx, invitationId);
      if (unlocked?.userId !== userId) throw new InvitationNotFound();
      const id = unlocked.sessionId;
      const session = await this.sessionsService.lockVisible(trx, userId, id);
      // Read again under the session lock, which every invitation write holds.
      const invitation = (await this.invitations.find(trx, invitationId))!;
      const now = new Date();
      const outcome = invitation.respond(
        to,
        session,
        now,
        to === 'pending' &&
          (await this.invitations.hasOtherPending(trx, invitation)),
      );
      if (outcome === 'unchanged')
        return this.sessionsService.find(trx, viewer(userId), id);
      await this.invitations.update(trx, invitation);
      if (outcome === 'expired') return null;
      if (outcome === 'accepted') {
        // A newer pending invitation is answered by this acceptance too.
        await this.invitations.acceptPending(trx, id, userId);
        // The host chose the person, so a rejected request joins too.
        if (!(await this.participations.findJoined(trx, id, userId)))
          await this.admit(trx, session, userId, now);
      }
      return this.sessionsService.find(trx, viewer(userId), id);
    });
    if (result === null) throw new InvitationExpired();
    return result;
  }

  /**
   * The user joins without the host's approval: they take the spot, enter
   * the session chat with a `joined_session` message, and the host gets
   * `participant_joined`.
   */
  private async admit(
    trx: Executor,
    session: Session,
    userId: string,
    now: Date,
  ): Promise<void> {
    await this.participations.join(
      trx,
      Participation.join(session, userId, now),
    );
    await this.participations.addToChat(trx, session.id, userId);
    await this.notifications.notify(
      trx,
      {
        type: 'participant_joined',
        session: session.toNotice(),
        actorId: userId,
      },
      [session.hostId],
    );
  }
}

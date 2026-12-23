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
    private readonly invitations: InvitationRepository,
    private readonly friendships: FriendshipRepository,
    private readonly query: ParticipantQuery,
    private readonly notifications: NotificationsService,
  ) {}

  /**
   * `POST /sessions/{id}/join`: checks 1–7 in order. A valid pending
   * invitation joins directly and is accepted, without checks 5 and 6;
   * otherwise the privacy decides between `joined` and `pending`.
   */
  join(userId: string, id: string): Promise<SessionView> {
    return this.db.transaction().execute(async (trx) => {
      const session = await this.sessionsService.lockVisible(trx, userId, id);
      const participation = await this.participations.find(trx, id, userId);
      if (
        participation?.status === 'joined' ||
        participation?.status === 'pending'
      )
        return this.sessionsService.find(trx, viewer(userId), id);

      const now = new Date();
      // Joining answers a pending invitation. Its validity is checks 3, 4
      // and 7, and the host chose the person, so checks 5 and 6 don't apply
      // (participation.md § POST /sessions/{id}/join). A failed check rolls
      // the acceptance back.
      const invited = await this.invitations.acceptPending(trx, id, userId);
      const status = session.checkJoin(
        {
          invited,
          isFriendOfHost:
            invited ||
            (await this.friendships.areFriends(trx, session.hostId, userId)),
          participation: participation?.status ?? null,
        },
        now,
      );
      const row =
        participation ?? Participation.create(id, userId, status, now);
      if (participation) participation.rejoin(status, now);
      await this.participations.save(trx, row);

      if (status === 'joined') await this.admit(trx, session, userId);
      else
        await this.notifications.notify(
          trx,
          {
            type: 'join_request',
            session: session.toNotice(),
            actorId: userId,
          },
          [session.hostId],
        );
      return this.sessionsService.find(trx, viewer(userId), id);
    });
  }

  /** `POST /sessions/{id}/leave` (Fungsi 4). */
  leave(
    userId: string,
    id: string,
    reason: string | undefined,
  ): Promise<SessionView> {
    return this.db.transaction().execute(async (trx) => {
      const session = await this.sessionsService.lockVisible(trx, userId, id);
      session.checkLeave(userId);
      const participation = await this.participations.find(trx, id, userId);
      const outcome = participation?.leave(session, new Date(), reason);
      if (outcome?.change === 'withdrawn')
        await this.participations.delete(trx, participation!);
      if (outcome?.change === 'left') {
        await this.participations.save(trx, participation!);
        await this.recordLeave(
          trx,
          session,
          userId,
          outcome.priceRose,
          reason!,
        );
      }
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
   * effects, without a reason, and a `pending` one becomes `left` silently.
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
      const participation = await this.participations.find(trx, id, userId);
      const outcome = participation?.leaveDeletedAccount(session);
      if (!outcome || outcome.change === null) continue;
      await this.participations.save(trx, participation!);
      if (outcome.change === 'left')
        await this.recordLeave(trx, session, userId, outcome.priceRose, null);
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
        await this.sessions.participantIds(trx, session.id, 'joined'),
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
      this.query.participants(this.db, id, userId, { status: 'joined' }),
    ]);
    if (!session.is_host)
      return { session, joined, requests: [], invited: [] as InvitedView[] };
    const [requests, invited] = await Promise.all([
      this.query.participants(this.db, id, userId, { status: 'pending' }),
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
      const participation = await this.participations.find(trx, id, userId);
      if (!participation) throw new ParticipationNotFound();
      const notice = { session: session.toNotice(), actorId: hostId };
      if (status === 'joined') {
        participation.approve(session, new Date());
        await this.participations.save(trx, participation);
        await this.participations.addToChat(trx, id, userId);
        await this.notifications.notify(
          trx,
          { ...notice, type: 'request_approved' },
          [userId],
        );
      } else {
        participation.reject();
        await this.participations.save(trx, participation);
        // Only an invitation sent after the rejection overrides it.
        await this.invitations.expireAcceptable(trx, id, userId);
        await this.notifications.notify(
          trx,
          { ...notice, type: 'request_rejected' },
          [userId],
        );
      }
      const [view] = await this.query.participants(trx, id, hostId, {
        userIds: [userId],
      });
      return view;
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
      const found = await this.participations.findMany(trx, id, userIds);
      const joined = new Map(
        found
          .filter((p) => p.status === 'joined' && p.userId !== hostId)
          .map((p) => [p.userId, p]),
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
        await this.participations.save(trx, participation);
      }
      return this.query.participants(trx, id, hostId, { userIds });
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
        await this.invitations.hasOtherPending(trx, invitation),
      );
      if (outcome === 'unchanged')
        return this.sessionsService.find(trx, viewer(userId), id);
      await this.invitations.update(trx, invitation);
      if (outcome === 'expired') return null;
      if (outcome === 'accepted') {
        // A newer pending invitation is answered by this acceptance too.
        await this.invitations.acceptPending(trx, id, userId);
        const participation = await this.participations.find(trx, id, userId);
        const row =
          participation ?? Participation.create(id, userId, 'joined', now);
        const changed = participation
          ? participation.acceptInvitation(now)
          : true;
        if (changed) {
          await this.participations.save(trx, row);
          await this.admit(trx, session, userId);
        }
      }
      return this.sessionsService.find(trx, viewer(userId), id);
    });
    if (result === null) throw new InvitationExpired();
    return result;
  }

  /**
   * A participation just became `joined`: the spot is taken, the user joins
   * the session chat with a `joined_session` message, and the host gets
   * `participant_joined`.
   */
  private async admit(
    trx: Executor,
    session: Session,
    userId: string,
  ): Promise<void> {
    session.admit();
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

import { DomainError, ValidationFailed } from '../../common/domain-error.js';
import type { Session } from '../../sessions/domain/session.js';

export type ParticipationStatus =
  'pending' | 'joined' | 'left' | 'rejected' | 'expired';

export interface ParticipationState {
  sessionId: string;
  userId: string;
  status: ParticipationStatus;
  joinedAt: Date | null;
  /** When the status last became `pending`; orders the host's request list. */
  requestedAt: Date | null;
  /**
   * When they left with `POST /sessions/{id}/leave`; from the deadline on
   * that is an absence. `null` when they haven't, or when their account was
   * deleted or suspended.
   */
  leftAt: Date | null;
  /** The host's mark. */
  attended: boolean | null;
}

export class ParticipationNotFound extends DomainError {
  constructor() {
    super(404, 'NOT_FOUND', 'Participation not found');
  }
}

export class RequestNotPending extends DomainError {
  constructor() {
    super(409, 'REQUEST_NOT_PENDING', 'The join request is no longer pending');
  }
}

/** What `leave` did (participation.md § POST /sessions/{id}/leave). */
export type LeaveOutcome =
  | { change: 'left'; priceRose: boolean }
  | { change: 'withdrawn' }
  | { change: null };

/**
 * Keikutsertaan in the class diagram (docs/backend/architecture.md § Domain
 * model): one row per session and user, whose status follows the diagram in
 * participation.md § Participation status.
 */
export class Participation {
  private constructor(private state: ParticipationState) {}

  static fromPersistence(state: ParticipationState): Participation {
    return new Participation(state);
  }

  /** A first join (`joined`) or join request (`pending`). */
  static create(
    sessionId: string,
    userId: string,
    status: 'joined' | 'pending',
    now: Date,
  ): Participation {
    return new Participation({
      sessionId,
      userId,
      status,
      joinedAt: status === 'joined' ? now : null,
      requestedAt: status === 'pending' ? now : null,
      leftAt: null,
      attended: null,
    });
  }

  get userId(): string {
    return this.state.userId;
  }

  get status(): ParticipationStatus {
    return this.state.status;
  }

  toState(): Readonly<ParticipationState> {
    return this.state;
  }

  /**
   * Joining again updates the existing row: from `left`, or from
   * `rejected` through an invitation.
   */
  rejoin(status: 'joined' | 'pending', now: Date): void {
    this.state.status = status;
    this.state.joinedAt = status === 'joined' ? now : null;
    if (status === 'pending') this.state.requestedAt = now;
    this.state.leftAt = null;
  }

  /**
   * An accepted invitation joins directly from any status but `joined`,
   * also on `request` sessions and after a rejection: the host chose the
   * person (participation.md § PATCH /invitations/{id}). `false` when
   * already joined.
   */
  acceptInvitation(now: Date): boolean {
    if (this.state.status === 'joined') return false;
    this.state.status = 'joined';
    this.state.joinedAt = now;
    this.state.leftAt = null;
    return true;
  }

  /** The host approves (UC-05): `pending` → `joined` under the session lock, with a free spot. */
  approve(session: Session, now: Date): void {
    if (this.state.status !== 'pending') throw new RequestNotPending();
    session.checkApprove(now);
    session.admit();
    this.state.status = 'joined';
    this.state.joinedAt = now;
  }

  /** The host rejects (UC-05): `pending` → `rejected`. */
  reject(): void {
    if (this.state.status !== 'pending') throw new RequestNotPending();
    this.state.status = 'rejected';
  }

  /**
   * `POST /sessions/{id}/leave`, after `Session.checkLeave`: a joined
   * participant leaves before the start with a `reason` (`left`), from the
   * deadline on as an absence (`leftAt`); a pending request is withdrawn (the
   * row is deleted); any other status changes nothing.
   */
  leave(session: Session, now: Date, reason: string | undefined): LeaveOutcome {
    switch (this.state.status) {
      case 'joined': {
        if (reason === undefined)
          throw new ValidationFailed([
            {
              path: ['reason'],
              code: 'custom',
              message: 'A reason is required to leave a session',
            },
          ]);
        const priceRose = session.release(now);
        this.state.status = 'left';
        this.state.leftAt = now;
        return { change: 'left', priceRose };
      }
      case 'pending':
        return { change: 'withdrawn' };
      default:
        return { change: null };
    }
  }

  /**
   * `DELETE /me` (me.md): in an upcoming `open` or `confirmed` session, a
   * `joined` participation becomes `left` without a reason, with the
   * outcome `leave` has, and a `pending` request becomes `left` too
   * (`withdrawn`, which notifies nobody). Any other status changes nothing.
   */
  leaveDeletedAccount(session: Session): LeaveOutcome {
    switch (this.state.status) {
      case 'joined': {
        const priceRose = session.releaseSpot();
        this.state.status = 'left';
        return { change: 'left', priceRose };
      }
      case 'pending':
        this.state.status = 'left';
        return { change: 'withdrawn' };
      default:
        return { change: null };
    }
  }

  /** `PUT /sessions/{id}/attendance`: `null` clears the mark. */
  markAttended(attended: boolean | null): void {
    this.state.attended = attended;
  }
}

import { DomainError, ValidationFailed } from '../../common/domain-error.js';
import type { Session } from '../../sessions/domain/session.js';

export interface ParticipationState {
  sessionId: string;
  userId: string;
  status: 'joined' | 'left';
  joinedAt: Date;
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

/**
 * Keikutsertaan in the class diagram (docs/backend/architecture.md § Domain
 * model): a user's membership of one session, `joined` until they leave. A
 * request to join is a `JoinRequest`.
 */
export class Participation {
  private constructor(private state: ParticipationState) {}

  static fromPersistence(state: ParticipationState): Participation {
    return new Participation(state);
  }

  /** The user joins, for the first time or again, and takes a spot of the session. */
  static join(session: Session, userId: string, now: Date): Participation {
    session.admit();
    return new Participation({
      sessionId: session.id,
      userId,
      status: 'joined',
      joinedAt: now,
      leftAt: null,
      attended: null,
    });
  }

  get userId(): string {
    return this.state.userId;
  }

  toState(): Readonly<ParticipationState> {
    return this.state;
  }

  /**
   * `POST /sessions/{id}/leave`, after `Session.checkLeave`: leaves before
   * the start with a `reason`, from the deadline on as an absence
   * (`leftAt`). Returns whether the others' share of the fee rose.
   */
  leave(session: Session, now: Date, reason: string | undefined): boolean {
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
    return priceRose;
  }

  /**
   * `DELETE /me` (me.md): leaves an upcoming `open` or `confirmed` session
   * without a reason. Returns whether the others' share of the fee rose.
   */
  leaveDeletedAccount(session: Session): boolean {
    const priceRose = session.releaseSpot();
    this.state.status = 'left';
    return priceRose;
  }

  /** `PUT /sessions/{id}/attendance`: `null` clears the mark. */
  markAttended(attended: boolean | null): void {
    this.state.attended = attended;
  }
}

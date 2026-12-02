import { DomainError } from '../../common/domain-error.js';
import type { Session } from '../../sessions/domain/session.js';

export type InvitationStatus = 'pending' | 'accepted' | 'declined' | 'expired';

export interface InvitationState {
  id: string;
  sessionId: string;
  userId: string;
  source: 'reschedule' | 'friend';
  status: InvitationStatus;
  sentAt: Date;
}

export class InvitationNotFound extends DomainError {
  constructor() {
    super(404, 'NOT_FOUND', 'Invitation not found');
  }
}

export class InvitationExpired extends DomainError {
  constructor() {
    super(
      409,
      'INVITATION_EXPIRED',
      'The invitation is no longer valid: the session is full, past its deadline or not joinable',
    );
  }
}

export class InvalidTransition extends DomainError {
  constructor(from: InvitationStatus, to: InvitationStatus) {
    super(
      409,
      'INVALID_TRANSITION',
      `An invitation can't change from ${from} to ${to}`,
    );
  }
}

export class NotFriends extends DomainError {
  constructor(userIds: string[]) {
    super(403, 'NOT_FRIENDS', "These users aren't your friends", {
      user_ids: userIds,
    });
  }
}

/**
 * What `respond` did. `expired`: the invitation wasn't valid any more and
 * is now `expired`, which the caller commits before answering `409
 * INVITATION_EXPIRED`.
 */
export type InvitationResponse =
  'unchanged' | 'accepted' | 'declined' | 'restored' | 'expired';

/** Undangan in the class diagram (docs/backend/architecture.md § Domain model). */
export class Invitation {
  private constructor(private state: InvitationState) {}

  static fromPersistence(state: InvitationState): Invitation {
    return new Invitation(state);
  }

  get id(): string {
    return this.state.id;
  }

  get sessionId(): string {
    return this.state.sessionId;
  }

  get userId(): string {
    return this.state.userId;
  }

  get status(): InvitationStatus {
    return this.state.status;
  }

  /**
   * Valid while the session takes a new participant (thesis note under
   * Tabel 3.9, participation.md § PATCH /invitations/{id}): `open` or `confirmed`, before the start
   * and the deadline, with a free spot.
   */
  isValidFor(session: Session, now: Date): boolean {
    return session.acceptsParticipants(now);
  }

  /**
   * `PATCH /invitations/{id}`, the transition table of participation.md.
   * Accepting and undoing a decline need a valid invitation; an invalid one
   * expires instead. `hasOtherPending`: the host re-invited after the
   * decline, so the undo finds the open invitation it asks for already there
   * and changes nothing (the partial unique index allows one).
   */
  respond(
    to: InvitationStatus,
    session: Session,
    now: Date,
    hasOtherPending: boolean,
  ): InvitationResponse {
    const from = this.state.status;
    if (to === from) return 'unchanged';
    if (from === 'pending' && to === 'declined') {
      this.state.status = 'declined';
      return 'declined';
    }
    const accepts =
      (from === 'pending' || from === 'declined') && to === 'accepted';
    const undoes = from === 'declined' && to === 'pending';
    if (!accepts && !undoes) throw new InvalidTransition(from, to);
    if (!this.isValidFor(session, now)) {
      this.state.status = 'expired';
      return 'expired';
    }
    if (undoes) {
      if (hasOtherPending) return 'unchanged';
      this.state.status = 'pending';
      return 'restored';
    }
    this.state.status = 'accepted';
    return 'accepted';
  }
}

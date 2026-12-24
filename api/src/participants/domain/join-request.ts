import { DomainError } from '../../common/domain-error.js';
import type { Session } from '../../sessions/domain/session.js';
import { Participation } from './participation.js';

export type JoinRequestStatus = 'pending' | 'rejected' | 'expired';

export interface JoinRequestState {
  sessionId: string;
  userId: string;
  status: JoinRequestStatus;
  /** Orders the host's request list. */
  requestedAt: Date;
}

export class RequestNotPending extends DomainError {
  constructor() {
    super(409, 'REQUEST_NOT_PENDING', 'The join request is no longer pending');
  }
}

/**
 * Permintaan Bergabung in the class diagram (docs/backend/architecture.md §
 * Domain model): a user asks the host of a `request` session for a spot. It
 * ends when they join, however that happens, or withdraw it, so only a
 * request that waits, was rejected or expired exists.
 */
export class JoinRequest {
  private constructor(private state: JoinRequestState) {}

  static fromPersistence(state: JoinRequestState): JoinRequest {
    return new JoinRequest(state);
  }

  static create(sessionId: string, userId: string, now: Date): JoinRequest {
    return new JoinRequest({
      sessionId,
      userId,
      status: 'pending',
      requestedAt: now,
    });
  }

  get status(): JoinRequestStatus {
    return this.state.status;
  }

  toState(): Readonly<JoinRequestState> {
    return this.state;
  }

  /** The host approves (UC-05): the requester joins, under the session lock, with a free spot. */
  approve(session: Session, now: Date): Participation {
    this.checkPending();
    session.checkApprove(now);
    return Participation.join(session, this.state.userId, now);
  }

  /** The host rejects (UC-05): `pending` → `rejected`. */
  reject(): void {
    this.checkPending();
    this.state.status = 'rejected';
  }

  private checkPending(): void {
    if (this.state.status !== 'pending') throw new RequestNotPending();
  }
}

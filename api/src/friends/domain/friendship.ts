import { DomainError } from '../../common/domain-error.js';

export type FriendshipStatus = 'pending' | 'accepted';
export type FriendshipDirection = 'incoming' | 'outgoing';

export interface FriendshipState {
  id: string;
  requesterId: string;
  addresseeId: string;
  status: FriendshipStatus;
  createdAt: Date;
}

/** No such friendship, or the caller may not act on it; also a refused request (social.md § Blocks apply everywhere). */
export class FriendshipNotFound extends DomainError {
  constructor(what = 'Friendship not found') {
    super(404, 'NOT_FOUND', what);
  }
}

export class AlreadyFriends extends DomainError {
  constructor() {
    super(409, 'ALREADY_FRIENDS', 'You are already friends');
  }
}

export class RequestNotPending extends DomainError {
  constructor() {
    super(
      409,
      'REQUEST_NOT_PENDING',
      'The friend request is no longer pending',
    );
  }
}

/**
 * `incoming` when the viewer is the addressee (objects.md § Friendship).
 * Accepted friendships keep the original direction.
 */
export function direction(
  requesterId: string,
  viewerId: string,
): FriendshipDirection {
  return requesterId === viewerId ? 'outgoing' : 'incoming';
}

/**
 * What a friend request did to the existing row of the pair
 * (social.md § POST /friends): `unchanged` when the caller already sent it,
 * `accepted` when the other user had sent one.
 */
export type RequestOutcome = 'unchanged' | 'accepted';

/** Pertemanan in the class diagram (docs/backend/architecture.md § Domain model). */
export class Friendship {
  private constructor(private state: FriendshipState) {}

  static fromPersistence(state: FriendshipState): Friendship {
    return new Friendship(state);
  }

  get id(): string {
    return this.state.id;
  }

  get requesterId(): string {
    return this.state.requesterId;
  }

  get status(): FriendshipStatus {
    return this.state.status;
  }

  toState(): FriendshipState {
    return { ...this.state };
  }

  direction(viewerId: string): FriendshipDirection {
    return direction(this.state.requesterId, viewerId);
  }

  /** Whether `userId` is the requester or the addressee. */
  involves(userId: string): boolean {
    return (
      this.state.requesterId === userId || this.state.addresseeId === userId
    );
  }

  /** `PATCH /friends/{id}`: only the addressee, only while pending. */
  accept(by: string): void {
    if (by !== this.state.addresseeId) throw new FriendshipNotFound();
    if (this.state.status !== 'pending') throw new RequestNotPending();
    this.state.status = 'accepted';
  }

  /**
   * `POST /friends` by `by` when the pair already has this row: a repeat of
   * the caller's own request changes nothing, and a request back accepts the
   * other user's.
   */
  requestBy(by: string): RequestOutcome {
    if (this.state.status === 'accepted') throw new AlreadyFriends();
    if (by === this.state.requesterId) return 'unchanged';
    this.accept(by);
    return 'accepted';
  }
}

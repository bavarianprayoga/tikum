import { Injectable } from '@nestjs/common';
import { Kysely } from 'kysely';
import { ValidationFailed } from '../common/domain-error.js';
import { paginate } from '../common/pagination.js';
import type { Database, Executor } from '../database/executor.js';
import { lockPair } from '../database/pair-lock.js';
import { NotificationsService } from '../notifications/notifications.service.js';
import {
  FriendshipQuery,
  type FriendsCursor,
  type FriendsList,
  type FriendsListItem,
  type FriendshipView,
  type SuggestionView,
} from './data/friendship.query.js';
import { FriendshipRepository } from './data/friendship.repository.js';
import {
  FriendshipNotFound,
  RequestNotPending,
  type Friendship,
} from './domain/friendship.js';

/**
 * Friendship use cases: docs/backend/api/social.md (Fungsi 12).
 * Notifications are written in the same transaction as the
 * change that causes them, and only when the state changed
 * (conventions.md § Idempotency and retries).
 */
@Injectable()
export class FriendsService {
  constructor(
    private readonly db: Kysely<Database>,
    private readonly friendships: FriendshipRepository,
    private readonly query: FriendshipQuery,
    private readonly notifications: NotificationsService,
  ) {}

  /** `GET /friends`: one page of the list. */
  async list(
    viewerId: string,
    filter: { list: FriendsList; q: string | undefined },
    page: { cursor: FriendsCursor | undefined; limit: number },
  ): Promise<{ items: FriendsListItem[]; nextCursor: string | null }> {
    const rows = await this.query.list(this.db, viewerId, filter, page);
    return paginate(rows, page.limit, (row): FriendsCursor => [
      filter.list,
      filter.list === 'accepted' ? row.name : row.created_at_key,
      row.id,
    ]);
  }

  /** `GET /users/suggestions`. */
  suggestions(viewerId: string, limit: number): Promise<SuggestionView[]> {
    return this.query.suggestions(this.db, viewerId, limit);
  }

  /**
   * `POST /friends`, the table of social.md. Race-safe under concurrent
   * requests in both directions: the insert waits on the pair's unique
   * index for a concurrent insert to commit and then does nothing, and the
   * pair's row is then locked and decided on. The pair lock, taken first,
   * keeps a concurrent `POST /blocks` from committing between the block
   * check and the insert. `created` is `true` for a new request (`201`). A
   * request sent again after a cancel or a decline notifies at most once a
   * day.
   */
  send(
    callerId: string,
    userId: string,
  ): Promise<{ friendship: FriendshipView; created: boolean }> {
    if (userId === callerId)
      throw new ValidationFailed([
        {
          path: ['user_id'],
          code: 'custom',
          message: "You can't send yourself a friend request",
        },
      ]);
    return this.db.transaction().execute(async (trx) => {
      await lockPair(trx, callerId, userId);
      if (!(await this.friendships.isRequestable(trx, callerId, userId)))
        throw new FriendshipNotFound('User not found');
      for (;;) {
        const created = await this.friendships.insertPending(
          trx,
          callerId,
          userId,
        );
        if (created) {
          await this.notifications.notifyOncePerDay(
            trx,
            { type: 'friend_request', actorId: callerId },
            userId,
          );
          return {
            friendship: await this.find(trx, callerId, created.id),
            created: true,
          };
        }
        const existing = await this.friendships.findPairForUpdate(
          trx,
          callerId,
          userId,
        );
        // Deleted between the two statements: the pair is free again.
        if (!existing) continue;
        if (existing.requestBy(callerId) === 'accepted')
          await this.becomeFriends(trx, callerId, existing);
        return {
          friendship: await this.find(trx, callerId, existing.id),
          created: false,
        };
      }
    });
  }

  /**
   * `PATCH /friends/{id}`: the addressee accepts. The pair lock keeps a
   * concurrent `POST /chats` from starting a message request between two
   * people who are friends by then.
   */
  accept(callerId: string, id: string): Promise<FriendshipView> {
    return this.db.transaction().execute(async (trx) => {
      await this.lockPairOf(trx, callerId, id);
      const friendship = await this.friendships.findForUpdate(trx, id);
      if (!friendship) throw new FriendshipNotFound();
      friendship.accept(callerId);
      await this.becomeFriends(trx, callerId, friendship);
      return this.find(trx, callerId, id);
    });
  }

  /**
   * `DELETE /friends/{id}`: decline, cancel or unfriend, by either party.
   * With `only: 'pending'` a request accepted meanwhile stays a friendship.
   * Nobody is notified. The friendship is locked after the pair and its
   * sessions, the order `DELETE /me` takes sessions and friendships in, so
   * the two can't deadlock.
   */
  remove(callerId: string, id: string, only?: 'pending'): Promise<void> {
    return this.db.transaction().execute(async (trx) => {
      const { requesterId, addresseeId } = await this.lockPairOf(
        trx,
        callerId,
        id,
      );
      await this.friendships.expireFriendOnlyInvitations(
        trx,
        requesterId,
        addresseeId,
      );
      const friendship = await this.friendships.findForUpdate(trx, id);
      if (!friendship) throw new FriendshipNotFound();
      if (only && friendship.status !== only) throw new RequestNotPending();
      await this.friendships.delete(trx, friendship);
    });
  }

  /** Locks the pair of the friendship `id`, which `callerId` has to be part of. The friendship itself isn't locked yet. */
  private async lockPairOf(
    trx: Executor,
    callerId: string,
    id: string,
  ): Promise<{ requesterId: string; addresseeId: string }> {
    const unlocked = await this.friendships.find(trx, id);
    if (!unlocked?.involves(callerId)) throw new FriendshipNotFound();
    const { requesterId, addresseeId } = unlocked.toState();
    await lockPair(trx, requesterId, addresseeId);
    return { requesterId, addresseeId };
  }

  /** `callerId` accepted `friendship`: the requester gets `friend_accepted`, and the pair's message request becomes a chat. */
  private async becomeFriends(
    trx: Executor,
    callerId: string,
    friendship: Friendship,
  ): Promise<void> {
    const { requesterId, addresseeId } = friendship.toState();
    await this.friendships.update(trx, friendship);
    await this.notifications.notify(
      trx,
      { type: 'friend_accepted', actorId: callerId },
      [requesterId],
    );
    await this.friendships.openDirectChat(trx, requesterId, addresseeId);
  }

  private async find(
    db: Executor,
    viewerId: string,
    id: string,
  ): Promise<FriendshipView> {
    return (await this.query.find(db, viewerId, id))!;
  }
}

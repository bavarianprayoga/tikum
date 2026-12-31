import { Injectable, OnApplicationBootstrap } from '@nestjs/common';
import { Kysely } from 'kysely';
import { Unauthenticated } from '../auth/jwt-auth.guard.js';
import { paginate } from '../common/pagination.js';
import type { Database, Executor } from '../database/executor.js';
import {
  JobScheduler,
  type AccountWithdrawalData,
  type AuthUserDeleteData,
} from '../jobs/job-scheduler.js';
import { JobsService } from '../jobs/jobs.service.js';
import { NotificationsService } from '../notifications/notifications.service.js';
import { ParticipantsService } from '../participants/participants.service.js';
import { ACCOUNT_DELETED, REMOVED } from '../sessions/domain/session.js';
import { UploadsService } from '../uploads/uploads.service.js';
import { DeviceTokenRepository } from './data/device-token.repository.js';
import { AccountQuery } from './data/account.query.js';
import { MeQuery, type MeView } from './data/me.query.js';
import { NotificationSettingRepository } from './data/notification-setting.repository.js';
import { ProfileRepository } from './data/profile.repository.js';
import {
  SessionQuery,
  type SessionCursor,
  type SessionView,
  type Viewer,
} from '../sessions/data/session.query.js';
import {
  UserQuery,
  type ProfileView,
  type UserFriendsCursor,
  type UserFriendView,
  type UserSearchCursor,
  type UserSearchView,
} from './data/user.query.js';
import { AuthAdmin } from './domain/auth-admin.js';
import {
  DEFAULT_NOTIFICATION_SETTINGS,
  type NotificationSetting,
} from '../notifications/domain/notification-setting.js';
import {
  canSeeFriends,
  FriendsHidden,
  Profile,
  ProfileNotFound,
  UsernameTaken,
  UserNotFound,
  usernameCandidates,
  type AccountKind,
  type FriendsVisibility,
  type NewProfile,
  type ProfilePatch,
} from './domain/profile.js';

/**
 * Account use cases (docs/backend/api/me.md) and other users' profiles
 * (social.md). Also the handler of `auth-user-delete` and
 * `account-withdrawal` (jobs.md).
 */
@Injectable()
export class UsersService implements OnApplicationBootstrap {
  constructor(
    private readonly db: Kysely<Database>,
    private readonly profiles: ProfileRepository,
    private readonly me: MeQuery,
    private readonly users: UserQuery,
    private readonly deviceTokens: DeviceTokenRepository,
    private readonly notificationSettings: NotificationSettingRepository,
    private readonly uploads: UploadsService,
    private readonly participants: ParticipantsService,
    private readonly authAdmin: AuthAdmin,
    private readonly notifications: NotificationsService,
    private readonly accounts: AccountQuery,
    private readonly sessions: SessionQuery,
    private readonly scheduler: JobScheduler,
    private readonly jobs: JobsService,
  ) {}

  async onApplicationBootstrap(): Promise<void> {
    await this.jobs.work<AuthUserDeleteData>('auth-user-delete', (data) =>
      this.authAdmin.softDeleteUser(data.user_id),
    );
    await this.jobs.work<AccountWithdrawalData>('account-withdrawal', (data) =>
      this.withdrawAgain(data),
    );
  }

  /**
   * `POST /me`: the profile, its interests and the default notification
   * settings. A taken username answers with a free one to suggest, looked up
   * after the failed transaction.
   */
  async createProfile(userId: string, fields: NewProfile): Promise<MeView> {
    const profile = Profile.create(userId, fields);
    try {
      return await this.db.transaction().execute(async (trx) => {
        await this.profiles.insert(trx, profile);
        await this.notificationSettings.upsert(
          trx,
          userId,
          DEFAULT_NOTIFICATION_SETTINGS,
        );
        return (await this.me.find(trx, userId))!;
      });
    } catch (error) {
      if (!(error instanceof UsernameTaken)) throw error;
      const candidates = usernameCandidates(profile.toState().username);
      const taken = await this.profiles.takenUsernames(this.db, candidates);
      throw new UsernameTaken(candidates.find((c) => !taken.has(c)) ?? null);
    }
  }

  /** `POST /accounts/lookup`. */
  lookupAccount(email: string): Promise<AccountKind> {
    return this.accounts.kind(this.db, email);
  }

  async getMe(userId: string): Promise<MeView> {
    const me = await this.me.find(this.db, userId);
    if (!me) throw new ProfileNotFound();
    return me;
  }

  /**
   * `PATCH /me`. A replaced or removed avatar is deleted after the commit.
   * `401` when a `DELETE /me` committed after `ProfileGuard` let the request
   * through, so the deleted profile isn't written back.
   */
  async updateProfile(userId: string, patch: ProfilePatch): Promise<MeView> {
    // Storage is checked before the transaction, which never waits on HTTP.
    if (typeof patch.photoPath === 'string')
      await this.uploads.checkAvatar(userId, patch.photoPath);

    const { me, removedPhoto } = await this.db
      .transaction()
      .execute(async (trx) => {
        const profile = await this.profiles.findForUpdate(trx, userId);
        if (!profile) throw new Unauthenticated();
        const removedPhoto = profile.update(patch);
        await this.profiles.update(trx, profile);
        return { me: (await this.me.find(trx, userId))!, removedPhoto };
      });

    if (removedPhoto) await this.uploads.removeAvatar(removedPhoto);
    return me;
  }

  /**
   * `DELETE /me` (me.md). The same transaction queues `auth-user-delete`
   * (jobs.md). The avatar is removed after the commit; a failure is logged
   * and left to `storage-orphans`.
   */
  async deleteAccount(userId: string): Promise<void> {
    const photo = await this.db.transaction().execute(async (trx) => {
      const photo = await this.deleteProfile(
        trx,
        userId,
        ACCOUNT_DELETED,
        new Date(),
      );
      await this.scheduler.deleteAuthUser(trx, userId);
      return photo;
    });

    if (photo) await this.uploads.removeAvatar(photo);
  }

  /**
   * `DELETE /me`'s transaction (me.md), also a ban's (social.md § Reviewing
   * reports), whose hosted sessions are removed (`hosted`). Returns the
   * avatar to delete after the commit, or `null`. `401` for a profile already
   * deleted, as by a concurrent `DELETE /me`.
   */
  async deleteProfile(
    trx: Executor,
    userId: string,
    hosted: typeof ACCOUNT_DELETED | typeof REMOVED,
    now: Date,
  ): Promise<string | null> {
    const profile = await this.profiles.findForUpdate(trx, userId);
    if (!profile) throw new Unauthenticated();
    await this.participants.withdrawAccount(trx, userId, now, hosted);
    const photo = profile.delete();
    await this.notifications.renameActor(trx, userId, profile.toState().name);
    await this.profiles.delete(trx, profile);
    await this.scheduler.withdrawAccountAgain(trx, userId, hosted);
    return photo;
  }

  /**
   * Locks the offender's profile for a report decision (social.md §
   * Reviewing reports) and returns whether the account is deleted.
   */
  lockOffender(trx: Executor, userId: string): Promise<boolean> {
    return this.profiles.lockDeleted(trx, userId);
  }

  /**
   * `suspend <days>` (social.md § Reviewing reports): `suspended_until`,
   * the device tokens deleted, and the withdrawal from upcoming sessions
   * with the hosted ones removed.
   */
  async suspend(
    trx: Executor,
    userId: string,
    days: number,
    now: Date,
  ): Promise<void> {
    await this.profiles.suspend(trx, userId, days);
    // Stops their pushes (social.md § Reviewing reports).
    await this.deviceTokens.deleteOthers(trx, userId, null);
    await this.participants.withdrawAccount(trx, userId, now, REMOVED);
    await this.scheduler.withdrawAccountAgain(trx, userId, REMOVED);
  }

  /**
   * `account-withdrawal` (jobs.md): a minute after a suspension, a ban or
   * `DELETE /me`, undoes what a request that `ProfileGuard` had let through
   * just before committed just after: a session published, a spot taken, a
   * device token. Not for someone unsuspended since.
   */
  withdrawAgain({ user_id, hosted }: AccountWithdrawalData): Promise<void> {
    return this.db.transaction().execute(async (trx) => {
      if (!(await this.profiles.lockBarred(trx, user_id))) return;
      await this.deviceTokens.deleteOthers(trx, user_id, null);
      await this.participants.withdrawAccount(trx, user_id, new Date(), hosted);
    });
  }

  /** `cli.ts unsuspend-user`: `false` when the user isn't suspended. */
  unsuspend(userId: string): Promise<boolean> {
    return this.profiles.unsuspend(this.db, userId);
  }

  /** A ban's Auth half: the user can't sign in or sign up again. */
  banAuthUser(userId: string): Promise<void> {
    return this.authAdmin.banUser(userId);
  }

  registerDeviceToken(userId: string, token: string): Promise<void> {
    return this.deviceTokens.upsert(this.db, userId, token);
  }

  unregisterDeviceToken(userId: string, token: string): Promise<void> {
    return this.deviceTokens.delete(this.db, userId, token);
  }

  getNotificationSettings(userId: string): Promise<NotificationSetting[]> {
    return this.notificationSettings.list(this.db, userId);
  }

  /** Sets the listed types; the others keep their value. */
  async updateNotificationSettings(
    userId: string,
    settings: NotificationSetting[],
  ): Promise<NotificationSetting[]> {
    await this.notificationSettings.upsert(this.db, userId, settings);
    return this.notificationSettings.list(this.db, userId);
  }

  /**
   * `POST /me/password-changed`: a `password_changed` notice. Supabase Auth
   * changes the password, so the app reports it; a repeat call adds another.
   * Push stops on every device but the one holding `deviceToken` (`null`: it
   * has none); `undefined` leaves the tokens, because the app doesn't send it
   * yet. The notice comes first: its foreign key locks the profile,
   * which `DELETE /me` locks before the tokens.
   */
  async passwordChanged(
    userId: string,
    deviceToken: string | null | undefined,
  ): Promise<void> {
    await this.db.transaction().execute(async (trx) => {
      await this.notifications.notify(
        trx,
        { type: 'password_changed', actorId: null },
        [userId],
      );
      if (deviceToken !== undefined)
        await this.deviceTokens.deleteOthers(trx, userId, deviceToken);
    });
  }

  /** `GET /users`: one page of the search. */
  async search(
    viewerId: string,
    q: string,
    page: { cursor: UserSearchCursor | undefined; limit: number },
  ): Promise<{ items: UserSearchView[]; nextCursor: string | null }> {
    const rows = await this.users.search(this.db, viewerId, q, page);
    return paginate(rows, page.limit, (row): UserSearchCursor => [
      row.match_group,
      row.sort_key,
      row.id,
    ]);
  }

  /** `GET /users/{id}`: `404` for no live profile, or one whose user blocked the viewer. */
  async getProfile(viewerId: string, userId: string): Promise<ProfileView> {
    const profile = await this.users.profile(this.db, viewerId, userId);
    if (!profile) throw new UserNotFound();
    return profile;
  }

  /**
   * `GET /users/{id}/friends`: `404` as `getProfile`, `403 FRIENDS_HIDDEN`
   * when the user's `friends_visibility` shuts the viewer out. A user the
   * viewer blocked lists nothing, as `listSessions`.
   */
  async listFriends(
    viewerId: string,
    userId: string,
    q: string | undefined,
    page: { cursor: UserFriendsCursor | undefined; limit: number },
  ): Promise<{ items: UserFriendView[]; nextCursor: string | null }> {
    const user = await this.users.access(this.db, viewerId, userId);
    if (!user) throw new UserNotFound();
    if (user.relationship === 'blocked') return { items: [], nextCursor: null };
    const allowed = canSeeFriends(
      user.friends_visibility as FriendsVisibility,
      {
        isSelf: viewerId === userId,
        isFriend: user.relationship === 'friends',
        blocked: false,
      },
    );
    if (!allowed) throw new FriendsHidden();
    const rows = await this.users.friends(this.db, viewerId, userId, q, page);
    return paginate(rows, page.limit, (row): UserFriendsCursor => [
      row.rank,
      row.name,
      row.id,
    ]);
  }

  /**
   * `GET /users/{id}/sessions`: `404` as `getProfile`. A user the viewer
   * blocked lists nothing, as their profile's `hosting_soon`.
   */
  async listSessions(
    viewer: Viewer,
    userId: string,
    role: 'attended' | 'hosted',
    page: { cursor: SessionCursor | undefined; limit: number },
  ): Promise<{ items: SessionView[]; nextCursor: string | null }> {
    const user = await this.users.access(this.db, viewer.userId, userId);
    if (!user) throw new UserNotFound();
    if (user.relationship === 'blocked') return { items: [], nextCursor: null };
    const rows = await this.sessions.listOfUser(
      this.db,
      viewer,
      userId,
      role,
      page,
    );
    return paginate(rows, page.limit, (row): SessionCursor => [
      row.start_time_key,
      row.id,
    ]);
  }
}

import { Injectable, Logger } from '@nestjs/common';
import { Kysely } from 'kysely';
import { paginate } from '../common/pagination.js';
import type { Database } from '../database/executor.js';
import { NotificationsService } from '../notifications/notifications.service.js';
import { ParticipantsService } from '../participants/participants.service.js';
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
} from './domain/notification-setting.js';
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

/** Account use cases (docs/backend/api/me.md) and other users' profiles (social.md). */
@Injectable()
export class UsersService {
  private readonly logger = new Logger(UsersService.name);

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
  ) {}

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

  /** `PATCH /me`. A replaced or removed avatar is deleted after the commit. */
  async updateProfile(userId: string, patch: ProfilePatch): Promise<MeView> {
    // Storage is checked before the transaction, which never waits on HTTP.
    if (typeof patch.photoPath === 'string')
      await this.uploads.checkAvatar(userId, patch.photoPath);

    const { me, removedPhoto } = await this.db
      .transaction()
      .execute(async (trx) => {
        const profile = await this.profiles.findForUpdate(trx, userId);
        const removedPhoto = profile.update(patch);
        await this.profiles.update(trx, profile);
        return { me: (await this.me.find(trx, userId))!, removedPhoto };
      });

    if (removedPhoto) await this.uploads.removeAvatar(removedPhoto);
    return me;
  }

  /**
   * `DELETE /me`: the profile row is locked first, then the user's upcoming
   * sessions in id order (session → participations → chat room). After the
   * commit the Auth user is soft-deleted and the avatar removed; a failure
   * of either is logged, because the profile is already deleted and
   * `ProfileGuard` rejects the user's tokens.
   */
  async deleteAccount(userId: string): Promise<void> {
    const photo = await this.db.transaction().execute(async (trx) => {
      const profile = await this.profiles.findForUpdate(trx, userId);
      await this.participants.withdrawAccount(trx, userId, new Date());
      const photo = profile.delete();
      await this.profiles.delete(trx, profile);
      return photo;
    });

    try {
      await this.authAdmin.softDeleteUser(userId);
    } catch (error) {
      this.logger.error(
        `Soft-deleting Auth user ${userId} failed: ${String(error)}`,
      );
    }
    if (photo) await this.uploads.removeAvatar(photo);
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
   */
  async passwordChanged(userId: string): Promise<void> {
    await this.db
      .transaction()
      .execute((trx) =>
        this.notifications.notify(
          trx,
          { type: 'password_changed', actorId: null },
          [userId],
        ),
      );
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
    if (user.is_blocked) return { items: [], nextCursor: null };
    const allowed = canSeeFriends(
      user.friends_visibility as FriendsVisibility,
      {
        isSelf: viewerId === userId,
        isFriend: user.is_friend,
        blocked: user.is_blocked,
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
    if (user.is_blocked) return { items: [], nextCursor: null };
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

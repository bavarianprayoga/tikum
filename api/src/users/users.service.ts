import { Injectable } from '@nestjs/common';
import { Kysely } from 'kysely';
import { paginate } from '../common/pagination.js';
import type { Database } from '../database/executor.js';
import { UploadsService } from '../uploads/uploads.service.js';
import { DeviceTokenRepository } from './data/device-token.repository.js';
import { MeQuery, type MeView } from './data/me.query.js';
import { NotificationSettingRepository } from './data/notification-setting.repository.js';
import { ProfileRepository } from './data/profile.repository.js';
import {
  UserQuery,
  type ProfileView,
  type UserSearchCursor,
  type UserSearchView,
} from './data/user.query.js';
import {
  checkSupported,
  DEFAULT_NOTIFICATION_SETTINGS,
  type NotificationSetting,
} from './domain/notification-setting.js';
import {
  Profile,
  ProfileNotFound,
  UserNotFound,
  type NewProfile,
  type ProfilePatch,
} from './domain/profile.js';

/** Account use cases (docs/backend/api/me.md) and other users' profiles (social.md). */
@Injectable()
export class UsersService {
  constructor(
    private readonly db: Kysely<Database>,
    private readonly profiles: ProfileRepository,
    private readonly me: MeQuery,
    private readonly users: UserQuery,
    private readonly deviceTokens: DeviceTokenRepository,
    private readonly notificationSettings: NotificationSettingRepository,
    private readonly uploads: UploadsService,
  ) {}

  /** `POST /me`: the profile, its interests and the default notification settings. */
  createProfile(userId: string, fields: NewProfile): Promise<MeView> {
    const profile = Profile.create(userId, fields);
    return this.db.transaction().execute(async (trx) => {
      await this.profiles.insert(trx, profile);
      await this.notificationSettings.upsert(
        trx,
        userId,
        DEFAULT_NOTIFICATION_SETTINGS,
      );
      return (await this.me.find(trx, userId))!;
    });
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

  registerDeviceToken(userId: string, token: string): Promise<void> {
    return this.deviceTokens.upsert(this.db, userId, token);
  }

  unregisterDeviceToken(userId: string, token: string): Promise<void> {
    return this.deviceTokens.delete(this.db, userId, token);
  }

  getNotificationSettings(userId: string): Promise<NotificationSetting[]> {
    return this.notificationSettings.list(this.db, userId);
  }

  /** Sets the listed pairs; `400 CHANNEL_NOT_SUPPORTED` for a pair that doesn't exist. */
  async updateNotificationSettings(
    userId: string,
    settings: NotificationSetting[],
  ): Promise<NotificationSetting[]> {
    checkSupported(settings);
    await this.notificationSettings.upsert(this.db, userId, settings);
    return this.notificationSettings.list(this.db, userId);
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
}

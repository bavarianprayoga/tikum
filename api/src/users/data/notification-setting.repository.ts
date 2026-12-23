import { Injectable } from '@nestjs/common';
import type { Executor } from '../../database/executor.js';
import {
  DEFAULT_NOTIFICATION_SETTINGS,
  type NotificationSetting,
} from '../../notifications/domain/notification-setting.js';

@Injectable()
export class NotificationSettingRepository {
  /** The user's settings in the order of `DEFAULT_NOTIFICATION_SETTINGS`. */
  async list(db: Executor, userId: string): Promise<NotificationSetting[]> {
    const rows = await db
      .selectFrom('notification_settings')
      .select(['type', 'is_enabled'])
      .where('user_id', '=', userId)
      .execute();
    return DEFAULT_NOTIFICATION_SETTINGS.map(({ type }) => ({
      type,
      isEnabled: rows.find((r) => r.type === type)!.is_enabled,
    }));
  }

  /** Inserts or updates the given types; other types keep their value. */
  async upsert(
    db: Executor,
    userId: string,
    settings: readonly NotificationSetting[],
  ): Promise<void> {
    if (settings.length === 0) return;
    await db
      .insertInto('notification_settings')
      .values(
        settings.map((s) => ({
          user_id: userId,
          type: s.type,
          is_enabled: s.isEnabled,
        })),
      )
      .onConflict((oc) =>
        oc
          .columns(['user_id', 'type'])
          .doUpdateSet({ is_enabled: (eb) => eb.ref('excluded.is_enabled') }),
      )
      .execute();
  }
}

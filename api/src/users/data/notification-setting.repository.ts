import { Injectable } from '@nestjs/common';
import type { Executor } from '../../database/executor.js';
import {
  DEFAULT_NOTIFICATION_SETTINGS,
  type NotificationSetting,
} from '../domain/notification-setting.js';

@Injectable()
export class NotificationSettingRepository {
  /** The user's settings in the order of `DEFAULT_NOTIFICATION_SETTINGS`. */
  async list(db: Executor, userId: string): Promise<NotificationSetting[]> {
    const rows = await db
      .selectFrom('notification_settings')
      .select(['channel', 'type', 'is_enabled'])
      .where('user_id', '=', userId)
      .execute();
    return DEFAULT_NOTIFICATION_SETTINGS.map(({ channel, type }) => ({
      channel,
      type,
      isEnabled: rows.find((r) => r.channel === channel && r.type === type)!
        .is_enabled,
    }));
  }

  /** Inserts or updates the given pairs; other pairs keep their value. */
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
          channel: s.channel,
          type: s.type,
          is_enabled: s.isEnabled,
        })),
      )
      .onConflict((oc) =>
        oc
          .columns(['user_id', 'channel', 'type'])
          .doUpdateSet({ is_enabled: (eb) => eb.ref('excluded.is_enabled') }),
      )
      .execute();
  }
}

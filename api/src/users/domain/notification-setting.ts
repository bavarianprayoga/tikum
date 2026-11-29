import { DomainError } from '../../common/domain-error.js';

export type NotificationChannel = 'push' | 'email';
export type NotificationType =
  | 'session_updates'
  | 'reminders'
  | 'invitations'
  | 'messages'
  | 'recommendations';

export interface NotificationSetting {
  channel: NotificationChannel;
  type: NotificationType;
  isEnabled: boolean;
}

/**
 * The 8 supported channel/type pairs with their defaults, in the order the
 * API lists them (docs/backend/api/me.md § Notification settings). Email
 * only exists for session updates, reminders and invitations.
 */
export const DEFAULT_NOTIFICATION_SETTINGS: readonly NotificationSetting[] = [
  { channel: 'push', type: 'session_updates', isEnabled: true },
  { channel: 'email', type: 'session_updates', isEnabled: true },
  { channel: 'push', type: 'reminders', isEnabled: true },
  { channel: 'email', type: 'reminders', isEnabled: false },
  { channel: 'push', type: 'invitations', isEnabled: true },
  { channel: 'email', type: 'invitations', isEnabled: true },
  { channel: 'push', type: 'messages', isEnabled: true },
  { channel: 'push', type: 'recommendations', isEnabled: false },
];

export class ChannelNotSupported extends DomainError {
  constructor(channel: NotificationChannel, type: NotificationType) {
    super(
      400,
      'CHANNEL_NOT_SUPPORTED',
      `There is no ${channel} setting for ${type}`,
    );
  }
}

/** `400 CHANNEL_NOT_SUPPORTED` for a pair outside the supported 8. */
export function checkSupported(settings: readonly NotificationSetting[]): void {
  for (const { channel, type } of settings) {
    if (
      !DEFAULT_NOTIFICATION_SETTINGS.some(
        (s) => s.channel === channel && s.type === type,
      )
    )
      throw new ChannelNotSupported(channel, type);
  }
}

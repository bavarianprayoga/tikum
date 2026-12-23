export type NotificationType =
  | 'session_updates'
  | 'reminders'
  | 'invitations'
  | 'messages'
  | 'recommendations';

export interface NotificationSetting {
  type: NotificationType;
  isEnabled: boolean;
}

/**
 * The 5 push settings with their defaults, in the order the API lists them
 * (docs/backend/api/me.md § Notification settings).
 */
export const DEFAULT_NOTIFICATION_SETTINGS: readonly NotificationSetting[] = [
  { type: 'session_updates', isEnabled: true },
  { type: 'reminders', isEnabled: true },
  { type: 'invitations', isEnabled: true },
  { type: 'messages', isEnabled: true },
  { type: 'recommendations', isEnabled: false },
];

import { DomainError } from '../../common/domain-error.js';

/** The Notifications screen tabs (app-structure.md § Navigation). */
export const TABS = ['sessions', 'friends', 'system'] as const;
export type Tab = (typeof TABS)[number];

/**
 * The types of each tab (docs/backend/notifications.md § Types): the one
 * mapping behind the feed's filters, its unread counts and `tab`.
 */
export const TAB_TYPES = {
  sessions: [
    'join_request',
    'participant_joined',
    'participant_left',
    'request_approved',
    'request_rejected',
    'request_expired',
    'session_updated',
    'price_changed',
    'session_cancelled',
    'under_minimum',
    'invitation',
    'session_reminder',
    'session_recommended',
  ],
  friends: ['friend_request', 'friend_accepted'],
  system: [
    'report_reviewed',
    'account_warning',
    'password_changed',
    'message_request_removed',
    'terms_updated',
  ],
} as const satisfies Record<Tab, readonly string[]>;

export type NotificationType = (typeof TAB_TYPES)[Tab][number];

const TAB_OF = new Map<string, Tab>(
  TABS.flatMap((tab) => TAB_TYPES[tab].map((type) => [type, tab] as const)),
);

/** The tab a stored `type` is shown in (objects.md § Notification). */
export function tabOf(type: string): Tab {
  return TAB_OF.get(type)!;
}

export class NotificationNotFound extends DomainError {
  constructor() {
    super(404, 'NOT_FOUND', 'Notification not found');
  }
}

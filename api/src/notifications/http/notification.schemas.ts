import { z } from 'zod';
import { uuidSchema } from '../../common/validation.js';
import {
  cursorPageSchema,
  cursorSchema,
  cursorTimeSchema,
  limitSchema,
} from '../../common/pagination.js';
import { TABS } from '../domain/notification.js';
import { notificationSchema } from './notification.presenter.js';

// docs/backend/api/notifications.md. Request schemas are strict
// (conventions.md § Requests).

const tab = z.enum(TABS);

/** `GET /notifications`. `needs_action` is the string `true` or `false`; omitted, both. */
export const listNotificationsQuerySchema = z.strictObject({
  tab: tab.default('sessions'),
  needs_action: z
    .enum(['true', 'false'])
    .transform((value) => value === 'true')
    .optional(),
  cursor: cursorSchema(z.tuple([cursorTimeSchema, uuidSchema])).optional(),
  limit: limitSchema,
});

export const notificationIdParamSchema = uuidSchema;

/** `PATCH /notifications/{id}`. */
export const updateNotificationSchema = z.strictObject({
  is_read: z.boolean(),
});

/** `POST /notifications/read`: the body is optional, and so is `tab`. */
export const markAllReadSchema = z
  .strictObject({ tab: tab.optional() })
  .optional();

/** `GET /notifications`: the page and the unread count of each tab. */
export const listNotificationsResponseSchema = cursorPageSchema(
  notificationSchema,
).extend({
  unread_counts: z.strictObject({
    sessions: z.int(),
    friends: z.int(),
    system: z.int(),
  }),
});

export type ListNotificationsQuery = z.infer<
  typeof listNotificationsQuerySchema
>;
export type UpdateNotificationBody = z.infer<typeof updateNotificationSchema>;
export type MarkAllReadBody = z.infer<typeof markAllReadSchema>;

import { z } from 'zod';
import { nameSchema } from '../../common/validation.js';

// docs/backend/api/me.md. Strings are trimmed before validation
// (docs/backend/api/conventions.md § Requests).

/** Any case; stored lowercase. */
const username = z
  .string()
  .trim()
  .regex(
    /^[A-Za-z0-9][A-Za-z0-9._]{2,29}$/,
    'username must be 3–30 characters of a–z, 0–9, . and _, starting with a letter or digit',
  );
const name = nameSchema(50);
const districtCode = z
  .string()
  .trim()
  .regex(/^\d{2}\.\d{2}\.\d{2}$/, 'home_district_code must be NN.NN.NN');
const interestCategoryIds = z
  .array(z.int32().positive())
  .refine((ids) => new Set(ids).size === ids.length, {
    message: 'interest_category_ids must not contain duplicates',
  });

export const createMeSchema = z.strictObject({
  username,
  name,
  home_district_code: districtCode.optional(),
  interest_category_ids: interestCategoryIds.default([]),
});

export const updateMeSchema = z.strictObject({
  username: username.optional(),
  name: name.optional(),
  photo_path: z.string().trim().min(1).nullable().optional(),
  home_district_code: districtCode.nullable().optional(),
  message_permission: z.enum(['everyone', 'friends', 'nobody']).optional(),
  friends_visibility: z.enum(['everyone', 'friends', 'nobody']).optional(),
  last_seen_visibility: z.enum(['everyone', 'friends', 'nobody']).optional(),
  interest_category_ids: interestCategoryIds.optional(),
});

/** 800 always fit the unique index's 2704-byte row, even at 3 bytes a character. */
const deviceToken = z.string().trim().min(1).max(800);

export const deviceTokenSchema = z.strictObject({ token: deviceToken });

export const deviceTokenParamSchema = z.string().min(1);

/** Optional as a whole: app versions from before `device_token` send no body. */
export const passwordChangedSchema = z
  .strictObject({ device_token: deviceToken.nullable().optional() })
  .optional();

export const notificationSettingsSchema = z.strictObject({
  items: z
    .array(
      z.strictObject({
        type: z.enum([
          'session_updates',
          'reminders',
          'invitations',
          'messages',
          'recommendations',
        ]),
        is_enabled: z.boolean(),
      }),
    )
    .refine(
      (items) => new Set(items.map((i) => i.type)).size === items.length,
      { message: 'items must list each type at most once' },
    ),
});

export type CreateMeBody = z.infer<typeof createMeSchema>;
export type UpdateMeBody = z.infer<typeof updateMeSchema>;
export type NotificationSettingsBody = z.infer<
  typeof notificationSettingsSchema
>;

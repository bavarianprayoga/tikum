import { z } from 'zod';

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
const name = z.string().trim().min(1).max(50);
const districtCode = z
  .string()
  .trim()
  .regex(/^\d{2}\.\d{2}\.\d{2}$/, 'home_district_code must be NN.NN.NN');
const interestCategoryIds = z
  .array(z.int().positive())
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
  language: z.enum(['en', 'id']).optional(),
  text_size: z.enum(['small', 'default', 'large', 'extra_large']).optional(),
  theme: z.enum(['dark', 'light', 'system']).optional(),
  message_permission: z.enum(['everyone', 'friends', 'nobody']).optional(),
  interest_category_ids: interestCategoryIds.optional(),
});

export const deviceTokenSchema = z.strictObject({
  token: z.string().trim().min(1),
});

export const deviceTokenParamSchema = z.string().min(1);

export const notificationSettingsSchema = z.strictObject({
  items: z
    .array(
      z.strictObject({
        channel: z.enum(['push', 'email']),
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
      (items) =>
        new Set(items.map((i) => `${i.channel}:${i.type}`)).size ===
        items.length,
      { message: 'items must list each channel and type at most once' },
    ),
});

export type CreateMeBody = z.infer<typeof createMeSchema>;
export type UpdateMeBody = z.infer<typeof updateMeSchema>;
export type NotificationSettingsBody = z.infer<
  typeof notificationSettingsSchema
>;

import { z } from 'zod';

/** `POST /uploads` (docs/backend/api/uploads.md). Only `avatar` is implemented so far. */
export const createUploadSchema = z.strictObject({
  purpose: z.enum(['avatar']),
  content_type: z.enum(['image/jpeg', 'image/png', 'image/webp']),
});

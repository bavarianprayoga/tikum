import { z } from 'zod';

const imageContentType = z.enum(['image/jpeg', 'image/png', 'image/webp']);

/** `POST /uploads` (docs/backend/api/uploads.md). `chat_media` lands with the chats endpoints. */
export const createUploadSchema = z.discriminatedUnion('purpose', [
  z.strictObject({
    purpose: z.literal('avatar'),
    content_type: imageContentType,
  }),
  z.strictObject({
    purpose: z.literal('session_cover'),
    content_type: imageContentType,
    session_id: z.uuid(),
  }),
]);

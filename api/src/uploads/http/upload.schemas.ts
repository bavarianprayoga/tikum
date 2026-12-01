import { z } from 'zod';

const imageContentType = z.enum(['image/jpeg', 'image/png', 'image/webp']);

/** `POST /uploads` (docs/backend/api/uploads.md). */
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
  z.strictObject({
    purpose: z.literal('chat_media'),
    content_type: z.enum([...imageContentType.options, 'video/mp4']),
    chat_room_id: z.uuid(),
    // The client id of the message being composed, a UUID v4 as its `id`.
    message_id: z.uuidv4(),
  }),
]);

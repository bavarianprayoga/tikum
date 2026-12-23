import { randomUUID } from 'node:crypto';
import { DomainError } from '../../common/domain-error.js';

export class InvalidFilePath extends DomainError {
  constructor() {
    super(
      400,
      'INVALID_FILE_PATH',
      "The path isn't an uploaded file the caller may reference",
    );
  }
}

/** Image types every purpose accepts, with the extension of the object name (docs/backend/api/uploads.md). */
export const IMAGE_EXTENSIONS = {
  'image/jpeg': 'jpg',
  'image/png': 'png',
  'image/webp': 'webp',
} as const;

export type ImageContentType = keyof typeof IMAGE_EXTENSIONS;

/** Chat media also takes MP4 videos (docs/backend/api/uploads.md). */
export const CHAT_MEDIA_EXTENSIONS = {
  ...IMAGE_EXTENSIONS,
  'video/mp4': 'mp4',
} as const;

export type ChatMediaContentType = keyof typeof CHAT_MEDIA_EXTENSIONS;

/** The extensions a chat attachment's `media_type` takes (docs/backend/api/chats.md § POST /chats/{id}/messages). */
export const CHAT_MEDIA_TYPE_EXTENSIONS = {
  photo: Object.values(IMAGE_EXTENSIONS),
  video: [CHAT_MEDIA_EXTENSIONS['video/mp4']],
} as const;

/**
 * Object paths of the image buckets: `{folder}/{uuid}.{ext}`, where the
 * folder is the user id in `avatars` and the session id in `session-covers`
 * (docs/backend/storage.md § Buckets). The API picks the name, so a path the
 * caller sends back must have exactly this shape under the expected folder.
 */
export const ImagePath = {
  create(folder: string, contentType: ImageContentType): string {
    return `${folder}/${randomUUID()}.${IMAGE_EXTENSIONS[contentType]}`;
  },

  /**
   * The path of a copy of `path` in `folder`: the same object name, so a
   * session and its replacement can tell that their covers are the same
   * image (objects.md § Session, `replacement_changes`).
   */
  copyTo(path: string, folder: string): string {
    return `${folder}/${path.slice(path.indexOf('/') + 1)}`;
  },

  isIn(path: string, folder: string): boolean {
    const [first, name, ...rest] = path.split('/');
    return (
      first === folder &&
      rest.length === 0 &&
      /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(jpg|png|webp)$/.test(
        name ?? '',
      )
    );
  },
};

/**
 * Object paths in `chat-media`: `{chat_room_id}/{message_id}/{uuid}.{ext}`
 * (docs/backend/storage.md § Buckets). The message id is the client's, so
 * files are uploaded before the message exists.
 */
export const ChatMediaPath = {
  create(
    chatRoomId: string,
    messageId: string,
    contentType: ChatMediaContentType,
  ): string {
    return `${chatRoomId}/${messageId}/${randomUUID()}.${CHAT_MEDIA_EXTENSIONS[contentType]}`;
  },

  /**
   * Whether `path` is an object name the API picked in the message's
   * folder, with one of `extensions` (a video thumbnail is a JPEG).
   */
  isIn(
    path: string,
    chatRoomId: string,
    messageId: string,
    extensions: readonly string[],
  ): boolean {
    const [room, message, name, ...rest] = path.split('/');
    return (
      room === chatRoomId &&
      message === messageId &&
      rest.length === 0 &&
      new RegExp(
        `^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\\.(${extensions.join('|')})$`,
      ).test(name ?? '')
    );
  },
};

export type MediaType = 'photo' | 'video';

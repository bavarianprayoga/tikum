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

/**
 * Object paths in the `avatars` bucket: `{user_id}/{uuid}.{ext}`. The API
 * picks the name, so a path the caller sends back must have exactly this
 * shape under the caller's own folder.
 */
export const AvatarPath = {
  create(userId: string, contentType: ImageContentType): string {
    return `${userId}/${randomUUID()}.${IMAGE_EXTENSIONS[contentType]}`;
  },

  isOwnedBy(path: string, userId: string): boolean {
    const [folder, name, ...rest] = path.split('/');
    return (
      folder === userId &&
      rest.length === 0 &&
      /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(jpg|png|webp)$/.test(
        name ?? '',
      )
    );
  },
};

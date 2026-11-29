import { Injectable, Logger } from '@nestjs/common';
import { ObjectStorage } from './domain/object-storage.js';
import {
  AvatarPath,
  InvalidFilePath,
  type ImageContentType,
} from './domain/upload.js';

export interface Upload {
  bucket: 'avatars';
  path: string;
  token: string;
  signedUrl: string;
  expiresAt: Date;
}

/** Supabase keeps signed upload URLs valid for 2 hours (Supabase: createSignedUploadUrl). */
const SIGNED_UPLOAD_TTL_MS = 2 * 60 * 60 * 1000;

/**
 * Issues signed upload URLs and checks the paths clients send back
 * (docs/backend/api/uploads.md). Only `purpose: avatar` is implemented.
 */
@Injectable()
export class UploadsService {
  private readonly logger = new Logger(UploadsService.name);

  constructor(private readonly storage: ObjectStorage) {}

  async createAvatarUpload(
    userId: string,
    contentType: ImageContentType,
  ): Promise<Upload> {
    const path = AvatarPath.create(userId, contentType);
    // Taken before the call, so the reported expiry is never later than the real one.
    const expiresAt = new Date(Date.now() + SIGNED_UPLOAD_TTL_MS);
    const { signedUrl, token } = await this.storage.createSignedUploadUrl(
      'avatars',
      path,
    );
    return { bucket: 'avatars', path, token, signedUrl, expiresAt };
  }

  /** `400 INVALID_FILE_PATH` unless `path` is an uploaded avatar in the caller's folder. */
  async checkAvatar(userId: string, path: string): Promise<void> {
    if (!AvatarPath.isOwnedBy(path, userId)) throw new InvalidFilePath();
    if (!(await this.storage.exists('avatars', path)))
      throw new InvalidFilePath();
  }

  /**
   * Deletes a replaced or removed avatar after the commit. A failure leaves an
   * orphan for the `storage-orphans` job (docs/backend/storage.md § Retention).
   */
  async removeAvatar(path: string): Promise<void> {
    try {
      await this.storage.remove('avatars', [path]);
    } catch (error) {
      this.logger.warn(`Removing avatars/${path} failed: ${String(error)}`);
    }
  }

  avatarUrl(path: string): string {
    return this.storage.publicUrl('avatars', path);
  }
}

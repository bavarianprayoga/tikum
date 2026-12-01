import { Injectable, Logger } from '@nestjs/common';
import { ObjectStorage } from './domain/object-storage.js';
import {
  ImagePath,
  InvalidFilePath,
  type ImageContentType,
} from './domain/upload.js';

type ImageBucket = 'avatars' | 'session-covers';

export interface Upload {
  bucket: ImageBucket;
  path: string;
  token: string;
  signedUrl: string;
  expiresAt: Date;
}

/** Supabase keeps signed upload URLs valid for 2 hours (Supabase: createSignedUploadUrl). */
const SIGNED_UPLOAD_TTL_MS = 2 * 60 * 60 * 1000;

/**
 * Issues signed upload URLs and checks the paths clients send back
 * (docs/backend/api/uploads.md). Implemented purposes: `avatar` and
 * `session_cover`. Authorising a cover upload is the sessions module's job;
 * this service only knows buckets and paths.
 */
@Injectable()
export class UploadsService {
  private readonly logger = new Logger(UploadsService.name);

  constructor(private readonly storage: ObjectStorage) {}

  createAvatarUpload(
    userId: string,
    contentType: ImageContentType,
  ): Promise<Upload> {
    return this.createUpload('avatars', ImagePath.create(userId, contentType));
  }

  /** The caller must already be authorised for the session. */
  createCoverUpload(
    sessionId: string,
    contentType: ImageContentType,
  ): Promise<Upload> {
    return this.createUpload(
      'session-covers',
      ImagePath.create(sessionId, contentType),
    );
  }

  /** `400 INVALID_FILE_PATH` unless `path` is an uploaded avatar in the caller's folder. */
  checkAvatar(userId: string, path: string): Promise<void> {
    return this.check('avatars', userId, path);
  }

  /** `400 INVALID_FILE_PATH` unless `path` is an uploaded cover in the session's folder. */
  checkCover(sessionId: string, path: string): Promise<void> {
    return this.check('session-covers', sessionId, path);
  }

  /**
   * Deletes a replaced or removed avatar after the commit. A failure leaves an
   * orphan for the `storage-orphans` job (docs/backend/storage.md § Retention).
   */
  removeAvatar(path: string): Promise<void> {
    return this.remove('avatars', path);
  }

  /** As `removeAvatar`, for a replaced cover or the cover of a deleted draft. */
  removeCover(path: string): Promise<void> {
    return this.remove('session-covers', path);
  }

  /**
   * Copies a session's cover into another session's folder and returns the
   * copy's path: a reschedule gives the replacement its own object, which a
   * later cover change on either session can delete without touching the
   * other (docs/backend/storage.md § Retention). A copy no row ends up
   * referencing is left for the `storage-orphans` job.
   */
  async copyCover(path: string, sessionId: string): Promise<string> {
    const copy = ImagePath.copyTo(path, sessionId);
    await this.storage.copy('session-covers', path, copy);
    return copy;
  }

  avatarUrl(path: string): string {
    return this.storage.publicUrl('avatars', path);
  }

  coverUrl(path: string): string {
    return this.storage.publicUrl('session-covers', path);
  }

  private async createUpload(
    bucket: ImageBucket,
    path: string,
  ): Promise<Upload> {
    // Taken before the call, so the reported expiry is never later than the real one.
    const expiresAt = new Date(Date.now() + SIGNED_UPLOAD_TTL_MS);
    const { signedUrl, token } = await this.storage.createSignedUploadUrl(
      bucket,
      path,
    );
    return { bucket, path, token, signedUrl, expiresAt };
  }

  private async check(
    bucket: ImageBucket,
    folder: string,
    path: string,
  ): Promise<void> {
    if (!ImagePath.isIn(path, folder)) throw new InvalidFilePath();
    if (!(await this.storage.exists(bucket, path))) throw new InvalidFilePath();
  }

  private async remove(bucket: ImageBucket, path: string): Promise<void> {
    try {
      await this.storage.remove(bucket, [path]);
    } catch (error) {
      this.logger.warn(`Removing ${bucket}/${path} failed: ${String(error)}`);
    }
  }
}

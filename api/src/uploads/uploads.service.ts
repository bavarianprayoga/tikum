import { Injectable, Logger } from '@nestjs/common';
import { ObjectStorage, type Bucket } from './domain/object-storage.js';
import {
  CHAT_MEDIA_EXTENSIONS,
  ChatMediaPath,
  ImagePath,
  InvalidFilePath,
  type ChatMediaContentType,
  type ImageContentType,
} from './domain/upload.js';

type ImageBucket = 'avatars' | 'session-covers';

export interface Upload {
  bucket: Bucket;
  path: string;
  token: string;
  signedUrl: string;
  expiresAt: Date;
}

/** Signed read URLs of chat media, by path, and when they expire. */
export interface SignedUrls {
  urls: Map<string, string>;
  expiresAt: Date;
}

/** Supabase keeps signed upload URLs valid for 2 hours (Supabase: createSignedUploadUrl). */
const SIGNED_UPLOAD_TTL_MS = 2 * 60 * 60 * 1000;

/** Chat media read URLs are valid 1 hour (docs/backend/storage.md § Reading files). */
const SIGNED_URL_TTL_SECONDS = 60 * 60;

/**
 * Issues signed upload URLs and checks the paths clients send back
 * (docs/backend/api/uploads.md). Authorising a cover upload is the sessions
 * module's job, and a chat media upload the chats module's; this service
 * only knows buckets and paths.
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

  /** The caller must already be authorised for the room. */
  createChatMediaUpload(
    chatRoomId: string,
    messageId: string,
    contentType: ChatMediaContentType,
  ): Promise<Upload> {
    return this.createUpload(
      'chat-media',
      ChatMediaPath.create(chatRoomId, messageId, contentType),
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
   * `400 INVALID_FILE_PATH` unless every path is an uploaded file in the
   * message's folder (docs/backend/api/chats.md § POST
   * /chats/{id}/messages). Video thumbnails must be JPEGs.
   */
  async checkChatMedia(
    chatRoomId: string,
    messageId: string,
    files: string[],
    thumbnails: string[],
  ): Promise<void> {
    const extensions = Object.values(CHAT_MEDIA_EXTENSIONS);
    if (
      files.some(
        (path) => !ChatMediaPath.isIn(path, chatRoomId, messageId, extensions),
      ) ||
      thumbnails.some(
        (path) => !ChatMediaPath.isIn(path, chatRoomId, messageId, ['jpg']),
      )
    )
      throw new InvalidFilePath();
    const found = await Promise.all(
      [...files, ...thumbnails].map((path) =>
        this.storage.exists('chat-media', path),
      ),
    );
    if (found.includes(false)) throw new InvalidFilePath();
  }

  /**
   * Signed read URLs for chat media paths, valid 1 hour, from one
   * `createSignedUrls` call (docs/backend/storage.md § Reading files).
   */
  async signChatMedia(paths: string[]): Promise<SignedUrls> {
    // Taken before the call, so the reported expiry is never later than the real one.
    const expiresAt = new Date(Date.now() + SIGNED_URL_TTL_SECONDS * 1000);
    const urls = paths.length
      ? await this.storage.createSignedUrls(
          'chat-media',
          paths,
          SIGNED_URL_TTL_SECONDS,
        )
      : new Map<string, string>();
    return { urls, expiresAt };
  }

  /**
   * Deletes a replaced or removed avatar after the commit. A failure leaves an
   * orphan for the `storage-orphans` job (docs/backend/storage.md § Retention).
   */
  removeAvatar(path: string): Promise<void> {
    return this.remove('avatars', [path]);
  }

  /** As `removeAvatar`, for a replaced cover or the cover of a deleted draft. */
  removeCover(path: string): Promise<void> {
    return this.remove('session-covers', [path]);
  }

  /** As `removeAvatar`, for the files of an unsent message. */
  removeChatMedia(paths: string[]): Promise<void> {
    return this.remove('chat-media', paths);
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

  private async createUpload(bucket: Bucket, path: string): Promise<Upload> {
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

  private async remove(bucket: Bucket, paths: string[]): Promise<void> {
    try {
      await this.storage.remove(bucket, paths);
    } catch (error) {
      this.logger.warn(
        `Removing ${paths.map((path) => `${bucket}/${path}`).join(', ')} failed: ${String(error)}`,
      );
    }
  }
}

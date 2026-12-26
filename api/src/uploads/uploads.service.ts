import { Injectable, Logger, OnApplicationBootstrap } from '@nestjs/common';
import { Kysely } from 'kysely';
import type { Database } from '../database/executor.js';
import { JobsService } from '../jobs/jobs.service.js';
import { StorageObjectRepository } from './data/storage-object.repository.js';
import {
  BUCKETS,
  ObjectStorage,
  type Bucket,
} from './domain/object-storage.js';
import {
  CHAT_MEDIA_TYPE_EXTENSIONS,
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

/** `storage-orphans` removes unreferenced objects older than this (docs/backend/storage.md § Retention). */
const ORPHAN_AGE_MS = 24 * 60 * 60 * 1000;

/** Storage deletes at most 1,000 objects per request. */
const REMOVE_BATCH_SIZE = 1000;

/**
 * Issues signed upload URLs and checks the paths clients send back
 * (docs/backend/api/uploads.md). Authorising a cover upload is the sessions
 * module's job, and a chat media upload the chats module's; this service
 * only knows buckets and paths. It also runs `storage-orphans`, registered
 * with `JobsModule` like the other handlers (docs/backend/jobs.md § Setup).
 */
@Injectable()
export class UploadsService implements OnApplicationBootstrap {
  private readonly logger = new Logger(UploadsService.name);

  constructor(
    private readonly db: Kysely<Database>,
    private readonly storage: ObjectStorage,
    private readonly objects: StorageObjectRepository,
    private readonly jobs: JobsService,
  ) {}

  async onApplicationBootstrap(): Promise<void> {
    await this.jobs.work('storage-orphans', () => this.removeOrphans());
  }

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

  /**
   * `400 INVALID_FILE_PATH` unless `path` is an uploaded cover in the
   * session's folder. A create without an `id` has no folder to upload to.
   */
  async checkCover(sessionId: string | undefined, path: string): Promise<void> {
    if (sessionId === undefined) throw new InvalidFilePath();
    await this.check('session-covers', sessionId, path);
  }

  /**
   * `400 INVALID_FILE_PATH` unless every path is an uploaded file in the
   * message's folder (docs/backend/api/chats.md § POST
   * /chats/{id}/messages), of its `media_type`: a photo is a JPEG, PNG or
   * WebP, a video an MP4. Video thumbnails must be JPEGs.
   */
  async checkChatMedia(
    chatRoomId: string,
    messageId: string,
    attachments: readonly {
      filePath: string;
      mediaType: keyof typeof CHAT_MEDIA_TYPE_EXTENSIONS;
      thumbnailPath: string | null;
    }[],
  ): Promise<void> {
    const files = attachments.flatMap((a) => [
      { path: a.filePath, extensions: CHAT_MEDIA_TYPE_EXTENSIONS[a.mediaType] },
      ...(a.thumbnailPath === null
        ? []
        : [{ path: a.thumbnailPath, extensions: ['jpg'] as const }]),
    ]);
    if (
      !files.every(({ path, extensions }) =>
        ChatMediaPath.isIn(path, chatRoomId, messageId, extensions),
      )
    )
      throw new InvalidFilePath();
    const found = await Promise.all(
      files.map(({ path }) => this.storage.exists('chat-media', path)),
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

  /** As `removeAvatar`, for the files of an unsent or removed message. */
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

  /**
   * `storage-orphans`: in each bucket, removes the objects older than 24 hours
   * that no row references (docs/backend/jobs.md § storage-orphans). A failed
   * removal throws, and pg-boss retries the run; what was already removed is
   * no longer listed.
   */
  async removeOrphans(): Promise<void> {
    const before = new Date(Date.now() - ORPHAN_AGE_MS);
    for (const bucket of BUCKETS) {
      const paths = await this.objects.unreferenced(this.db, bucket, before);
      for (let i = 0; i < paths.length; i += REMOVE_BATCH_SIZE)
        await this.storage.remove(
          bucket,
          paths.slice(i, i + REMOVE_BATCH_SIZE),
        );
    }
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

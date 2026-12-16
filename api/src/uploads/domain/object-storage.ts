import { DomainError } from '../../common/domain-error.js';

/** The Storage buckets (docs/backend/storage.md § Buckets). */
export const BUCKETS = ['avatars', 'session-covers', 'chat-media'] as const;

export type Bucket = (typeof BUCKETS)[number];

export interface SignedUpload {
  signedUrl: string;
  token: string;
}

/**
 * `502 UPSTREAM_UNAVAILABLE` (conventions.md § Error codes): the object store
 * timed out or couldn't be reached. An error it answers is not this.
 */
export class StorageUnavailable extends DomainError {
  constructor() {
    super(
      502,
      'UPSTREAM_UNAVAILABLE',
      'Supabase Storage timed out or could not be reached',
    );
  }
}

/**
 * Port to the object store (docs/backend/architecture.md § Layers). An
 * abstract class so it doubles as the injection token. Every operation
 * throws `StorageUnavailable` when the store times out or can't be reached.
 */
export abstract class ObjectStorage {
  /** A URL that authorises one upload to `path`; `upsert` is off. Valid 2 hours. */
  abstract createSignedUploadUrl(
    bucket: Bucket,
    path: string,
  ): Promise<SignedUpload>;

  abstract exists(bucket: Bucket, path: string): Promise<boolean>;

  /**
   * Signed read URLs for objects of a private bucket, valid `expiresIn`
   * seconds, in one call, by path.
   */
  abstract createSignedUrls(
    bucket: 'chat-media',
    paths: string[],
    expiresIn: number,
  ): Promise<Map<string, string>>;

  abstract remove(bucket: Bucket, paths: string[]): Promise<void>;

  /** Copies the object at `from` to `to` in the same bucket; `to` must not exist. */
  abstract copy(bucket: Bucket, from: string, to: string): Promise<void>;

  /** `{SUPABASE_URL}/storage/v1/object/public/{bucket}/{path}` (docs/backend/storage.md § Reading files). */
  abstract publicUrl(
    bucket: 'avatars' | 'session-covers',
    path: string,
  ): string;
}

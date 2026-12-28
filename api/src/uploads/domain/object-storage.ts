/** The Storage buckets (docs/backend/storage.md § Buckets). */
export const BUCKETS = ['avatars', 'session-covers', 'chat-media'] as const;

export type Bucket = (typeof BUCKETS)[number];

/**
 * Port to the object store (docs/backend/architecture.md § Layers). An
 * abstract class so it doubles as the injection token. Every operation
 * throws `UpstreamUnavailable` when the store times out or can't be reached; an
 * error it answers is not that.
 */
export abstract class ObjectStorage {
  /** The token of a signed upload URL: it authorises one upload to `path`; `upsert` is off. Valid 2 hours. */
  abstract createUploadToken(bucket: Bucket, path: string): Promise<string>;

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

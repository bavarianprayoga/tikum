import { Inject, Injectable, Logger } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { StorageClient, StorageUnknownError } from '@supabase/storage-js';
import { UpstreamUnavailable } from '../../common/domain-error.js';
import { timeoutFetch } from '../../common/timeout-fetch.js';
import type { AppConfigService } from '../../config/env.js';
import {
  ObjectStorage,
  type Bucket,
  type SignedUpload,
} from '../domain/object-storage.js';

/** docs/backend/architecture.md § Side effects: each Storage call gets 10 s. */
const TIMEOUT_MS = 10_000;

/**
 * `ObjectStorage` on Supabase Storage with the secret key, which bypasses RLS
 * on `storage.objects` (docs/backend/storage.md § Access control). The key
 * goes in the `apikey` header (Supabase: API keys).
 */
@Injectable()
export class SupabaseObjectStorage extends ObjectStorage {
  private readonly logger = new Logger(SupabaseObjectStorage.name);
  private readonly client: StorageClient;

  constructor(@Inject(ConfigService) config: AppConfigService) {
    super();
    this.client = new StorageClient(
      `${config.get('SUPABASE_URL', { infer: true })}/storage/v1`,
      { apikey: config.get('SUPABASE_SECRET_KEY', { infer: true }) },
      timeoutFetch(TIMEOUT_MS),
    );
  }

  async createSignedUploadUrl(
    bucket: Bucket,
    path: string,
  ): Promise<SignedUpload> {
    const { data, error } = await this.client
      .from(bucket)
      .createSignedUploadUrl(path);
    if (error) throw this.failure(error);
    return { signedUrl: data.signedUrl, token: data.token };
  }

  async exists(bucket: Bucket, path: string): Promise<boolean> {
    // A missing key is `data: false`; every other failure throws.
    try {
      const { data } = await this.client.from(bucket).exists(path);
      return data;
    } catch (error) {
      throw this.failure(error);
    }
  }

  async createSignedUrls(
    bucket: 'chat-media',
    paths: string[],
    expiresIn: number,
  ): Promise<Map<string, string>> {
    const { data, error } = await this.client
      .from(bucket)
      .createSignedUrls(paths, expiresIn);
    if (error) throw this.failure(error);
    // Every path is a stored object, so each entry has its path and URL.
    return new Map(data.map((entry) => [entry.path!, entry.signedUrl!]));
  }

  async remove(bucket: Bucket, paths: string[]): Promise<void> {
    const { error } = await this.client.from(bucket).remove(paths);
    if (error) throw this.failure(error);
  }

  async copy(bucket: Bucket, from: string, to: string): Promise<void> {
    const { error } = await this.client.from(bucket).copy(from, to);
    if (error) throw this.failure(error);
  }

  publicUrl(bucket: 'avatars' | 'session-covers', path: string): string {
    return this.client.from(bucket).getPublicUrl(path).data.publicUrl;
  }

  /**
   * storage-js wraps a fetch that rejected (the timeout, a network error) in
   * `StorageUnknownError`, and an error answer in `StorageApiError`
   * (storage-js: `handleError`). The first is `UpstreamUnavailable`; any other
   * error is thrown as it is.
   */
  private failure(error: unknown): unknown {
    if (!(error instanceof StorageUnknownError)) return error;
    const { cause } = error.originalError as Error;
    this.logger.error(
      `Storage request failed: ${error.message}${cause instanceof Error ? ` (${cause.message})` : ''}`,
    );
    return new UpstreamUnavailable(
      'Supabase Storage timed out or could not be reached',
    );
  }
}

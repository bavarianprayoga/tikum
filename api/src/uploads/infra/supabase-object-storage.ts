import { Inject, Injectable } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { StorageClient } from '@supabase/storage-js';
import type { AppConfigService } from '../../config/env.js';
import {
  ObjectStorage,
  type Bucket,
  type SignedUpload,
} from '../domain/object-storage.js';

/**
 * `ObjectStorage` on Supabase Storage with the secret key, which bypasses RLS
 * on `storage.objects` (docs/backend/storage.md § Access control). The key
 * goes in the `apikey` header (Supabase: API keys).
 */
@Injectable()
export class SupabaseObjectStorage extends ObjectStorage {
  private readonly client: StorageClient;

  constructor(@Inject(ConfigService) config: AppConfigService) {
    super();
    this.client = new StorageClient(
      `${config.get('SUPABASE_URL', { infer: true })}/storage/v1`,
      { apikey: config.get('SUPABASE_SECRET_KEY', { infer: true }) },
    );
  }

  async createSignedUploadUrl(
    bucket: Bucket,
    path: string,
  ): Promise<SignedUpload> {
    const { data, error } = await this.client
      .from(bucket)
      .createSignedUploadUrl(path);
    if (error) throw error;
    return { signedUrl: data.signedUrl, token: data.token };
  }

  async exists(bucket: Bucket, path: string): Promise<boolean> {
    // A missing key is `data: false`; every other failure throws.
    const { data } = await this.client.from(bucket).exists(path);
    return data;
  }

  async createSignedUrls(
    bucket: 'chat-media',
    paths: string[],
    expiresIn: number,
  ): Promise<Map<string, string>> {
    const { data, error } = await this.client
      .from(bucket)
      .createSignedUrls(paths, expiresIn);
    if (error) throw error;
    // Every path is a stored object, so each entry has its path and URL.
    return new Map(data.map((entry) => [entry.path!, entry.signedUrl!]));
  }

  async remove(bucket: Bucket, paths: string[]): Promise<void> {
    const { error } = await this.client.from(bucket).remove(paths);
    if (error) throw error;
  }

  async copy(bucket: Bucket, from: string, to: string): Promise<void> {
    const { error } = await this.client.from(bucket).copy(from, to);
    if (error) throw error;
  }

  publicUrl(bucket: 'avatars' | 'session-covers', path: string): string {
    return this.client.from(bucket).getPublicUrl(path).data.publicUrl;
  }
}

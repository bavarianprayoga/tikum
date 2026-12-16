import { Inject, Injectable } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { GoTrueAdminApi } from '@supabase/auth-js';
import { timeoutFetch } from '../../common/timeout-fetch.js';
import type { AppConfigService } from '../../config/env.js';
import { AuthAdmin } from '../domain/auth-admin.js';

/** docs/backend/architecture.md § Side effects: each Auth admin call gets 10 s. */
const TIMEOUT_MS = 10_000;

/**
 * `AuthAdmin` on Supabase Auth with the secret key, sent in the `apikey`
 * header as for Storage (Supabase: API keys).
 */
@Injectable()
export class SupabaseAuthAdmin extends AuthAdmin {
  private readonly client: GoTrueAdminApi;

  constructor(@Inject(ConfigService) config: AppConfigService) {
    super();
    this.client = new GoTrueAdminApi({
      url: `${config.get('SUPABASE_URL', { infer: true })}/auth/v1`,
      headers: { apikey: config.get('SUPABASE_SECRET_KEY', { infer: true }) },
      fetch: timeoutFetch(TIMEOUT_MS),
    });
  }

  async softDeleteUser(id: string): Promise<void> {
    // Supabase: auth.admin.deleteUser(id, shouldSoftDelete). Auth answers
    // 200 for a user it already soft-deleted, and 404 `user_not_found` for
    // one it no longer has (hard-deleted).
    const { error } = await this.client.deleteUser(id, true);
    if (error && error.code !== 'user_not_found') throw error;
  }

  async banUser(id: string): Promise<void> {
    // Supabase: auth.admin.updateUserById(id, { ban_duration }).
    const { error } = await this.client.updateUserById(id, {
      ban_duration: '876000h',
    });
    if (error) throw error;
  }
}

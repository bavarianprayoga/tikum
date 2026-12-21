import {
  Inject,
  Logger,
  Module,
  OnApplicationBootstrap,
  OnApplicationShutdown,
} from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { APP_GUARD } from '@nestjs/core';
import { createRemoteJWKSet } from 'jose';
import type { AppConfigService } from '../config/env.js';
import { JWKS, JwtAuthGuard } from './jwt-auth.guard.js';
import { ProfileGuard } from './profile.guard.js';

type RemoteKeySet = ReturnType<typeof createRemoteJWKSet>;

/**
 * How often `AuthModule` fetches the key set in the background, which bounds
 * how long a key Supabase removed stays accepted.
 */
const JWKS_REFRESH_MS = 600_000;

/**
 * The project's key set. jose fetches it inside the request that finds it
 * missing or older than `cacheMaxAge`, and refetches it for an unknown `kid`
 * at most every 30 s (`cooldownDuration`). The background refresh keeps it
 * younger than `cacheMaxAge`, so a request fetches only before the first
 * load, for an unknown `kid`, or after two refreshes in a row failed.
 */
export function supabaseKeySet(config: AppConfigService): RemoteKeySet {
  return createRemoteJWKSet(
    new URL(
      '/auth/v1/.well-known/jwks.json',
      config.get('SUPABASE_URL', { infer: true }),
    ),
    { cacheMaxAge: 2 * JWKS_REFRESH_MS },
  );
}

@Module({
  providers: [
    { provide: JWKS, inject: [ConfigService], useFactory: supabaseKeySet },
    // Global guards run in registration order: the token first, then the profile.
    { provide: APP_GUARD, useClass: JwtAuthGuard },
    { provide: APP_GUARD, useClass: ProfileGuard },
  ],
})
export class AuthModule
  implements OnApplicationBootstrap, OnApplicationShutdown
{
  private readonly logger = new Logger(AuthModule.name);
  private refresh?: NodeJS.Timeout;

  constructor(@Inject(JWKS) private readonly jwks: RemoteKeySet) {}

  /** Loads the key set at startup, then every 10 min; the timer doesn't keep the process alive. */
  onApplicationBootstrap(): void {
    void this.reload();
    this.refresh = setInterval(
      () => void this.reload(),
      JWKS_REFRESH_MS,
    ).unref();
  }

  onApplicationShutdown(): void {
    clearInterval(this.refresh);
  }

  /** A failed fetch leaves jose's current keys in place (jose: `reload`). */
  private async reload(): Promise<void> {
    try {
      await this.jwks.reload();
    } catch (error) {
      this.logger.warn(
        `Key set refresh failed, keeping the current keys: ${String(error)}`,
      );
    }
  }
}

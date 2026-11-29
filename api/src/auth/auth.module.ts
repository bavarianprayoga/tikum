import { Module } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { APP_GUARD } from '@nestjs/core';
import { createRemoteJWKSet } from 'jose';
import type { AppConfigService } from '../config/env.js';
import { JWKS, JwtAuthGuard } from './jwt-auth.guard.js';
import { ProfileGuard } from './profile.guard.js';

@Module({
  providers: [
    {
      provide: JWKS,
      inject: [ConfigService],
      // jose caches the key set and refetches it for an unknown `kid`.
      useFactory: (config: AppConfigService) =>
        createRemoteJWKSet(
          new URL(
            '/auth/v1/.well-known/jwks.json',
            config.get('SUPABASE_URL', { infer: true }),
          ),
        ),
    },
    // Global guards run in registration order: the token first, then the profile.
    { provide: APP_GUARD, useClass: JwtAuthGuard },
    { provide: APP_GUARD, useClass: ProfileGuard },
  ],
})
export class AuthModule {}

import { ConfigService } from '@nestjs/config';
import { z } from 'zod';

export const envSchema = z.object({
  PORT: z.coerce.number().int().positive().default(3000),
  DATABASE_URL: z.url(),
  SUPABASE_URL: z.url(),
  SUPABASE_SECRET_KEY: z.string().min(1),
  GOOGLE_MAPS_API_KEY: z.string().min(1),
  /** The service account JSON's contents; parsed on the first push. */
  FIREBASE_SERVICE_ACCOUNT: z.string().min(1),
  /** SHA-256 fingerprints of the app's signing keys, comma-separated, for `/.well-known/assetlinks.json`. */
  ANDROID_CERT_FINGERPRINTS: z.string().default(''),
  NODE_ENV: z.enum(['development', 'production', 'test']).optional(),
});

export type Env = z.infer<typeof envSchema>;

/** `ConfigService` typed against the validated environment: `config.get('PORT', { infer: true })` is a `number`. */
export type AppConfigService = ConfigService<Env, true>;

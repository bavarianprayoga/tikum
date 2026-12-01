import { ConfigService } from '@nestjs/config';
import { z } from 'zod';

export const envSchema = z
  .object({
    PORT: z.coerce.number().int().positive().default(3000),
    DATABASE_URL: z.url(),
    SUPABASE_URL: z.url(),
    SUPABASE_SECRET_KEY: z.string().min(1),
    GOOGLE_MAPS_API_KEY: z.string().min(1),
    /** Temporary: OpenCage until billing is enabled on the Google project. */
    REVERSE_GEOCODER: z.enum(['google', 'opencage']).default('google'),
    OPENCAGE_API_KEY: z.string().min(1).optional(),
    /** The service account JSON's contents; parsed on the first push. */
    FIREBASE_SERVICE_ACCOUNT: z.string().min(1),
    NODE_ENV: z.enum(['development', 'production', 'test']).optional(),
  })
  .refine(
    (env) =>
      env.REVERSE_GEOCODER !== 'opencage' || env.OPENCAGE_API_KEY !== undefined,
    {
      path: ['OPENCAGE_API_KEY'],
      message: 'Required when REVERSE_GEOCODER is opencage',
    },
  );

export type Env = z.infer<typeof envSchema>;

/** `ConfigService` typed against the validated environment: `config.get('PORT', { infer: true })` is a `number`. */
export type AppConfigService = ConfigService<Env, true>;

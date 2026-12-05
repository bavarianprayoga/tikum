/**
 * Writes the OpenAPI document to the path in the first argument
 * (`pnpm --filter api openapi`). The document comes from route and schema
 * metadata only, so the application is created but never initialised: no
 * database connection, no jobs. The document doesn't depend on configuration,
 * so placeholders stand in for the environment the module validates on import.
 */
import { writeFileSync } from 'node:fs';
import { NestFactory } from '@nestjs/core';

process.env.DATABASE_URL ??= 'postgresql://openapi@localhost/openapi';
process.env.SUPABASE_URL ??= 'http://localhost:54321';
process.env.SUPABASE_SECRET_KEY ??= 'openapi';
process.env.GOOGLE_MAPS_API_KEY ??= 'openapi';
process.env.FIREBASE_SERVICE_ACCOUNT ??= 'openapi';

const { AppModule } = await import('./app.module.js');
const { createOpenApiDocument, setupApp } = await import('./app.setup.js');

const app = await NestFactory.create(AppModule, { logger: false });
setupApp(app);
writeFileSync(
  process.argv[2]!,
  `${JSON.stringify(createOpenApiDocument(app), null, 2)}\n`,
);

import type { INestApplication } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import {
  DocumentBuilder,
  type OpenAPIObject,
  SwaggerModule,
} from '@nestjs/swagger';
import compression from 'compression';
import type { Express } from 'express';
import { requestLog } from './common/request-log.js';
import type { AppConfigService } from './config/env.js';

/**
 * The OpenAPI document, generated from the zod schemas of the parameter
 * decorators and the response decorators. Served at /v1/docs outside
 * production, and committed as docs/backend/api/openapi.json by
 * `pnpm --filter api openapi`.
 */
export function createOpenApiDocument(app: INestApplication): OpenAPIObject {
  const config = new DocumentBuilder()
    .setTitle('Tikum API')
    .setDescription(
      'Contract and rules: docs/backend/api. Every route except GET /v1/health, POST /v1/accounts/lookup, the invite link page GET /s/{id}, its images GET /s/category/{file} and the profile link page GET /u/{id} needs a Supabase access token.',
    )
    .setVersion('1')
    .addBearerAuth({ type: 'http', scheme: 'bearer', bearerFormat: 'JWT' })
    .addSecurityRequirements('bearer')
    .build();
  return SwaggerModule.createDocument(app, config);
}

/** Application setup shared by `main.ts` and the end-to-end tests. */
export function setupApp(app: INestApplication): void {
  // First, so every response gets its request id and log line: 404s, guard
  // rejections, CORS preflights and the routes outside /v1 included.
  app.use(requestLog);
  // Tailscale Funnel doesn't compress. BREACH doesn't apply: a browser never
  // attaches the bearer token by itself, so another site can't make one send
  // signed-in requests and compare their sizes.
  app.use(compression());
  // The invite link page, its preview images and the profile link page live
  // at the root (app.controller.ts), so the links stay short.
  app.setGlobalPrefix('v1', {
    exclude: ['s/:id', 's/category/:file', 'u/:id'],
  });
  app.enableShutdownHooks();
  const express = app.getHttpAdapter().getInstance() as Express;
  // No `X-Powered-By: Express` on every response.
  express.disable('x-powered-by');
  // Tailscale Funnel puts the client's address in X-Forwarded-For, and
  // Docker's port mapping connects from a private address. Trusting the
  // loopback and private hops makes `req.ip` the client, which the rate
  // limit of POST /accounts/lookup counts by (UsersModule).
  express.set('trust proxy', 'loopback, uniquelocal');
  // Any origin, so the app's web build (`flutter run -d chrome`) can call the
  // API. Safe because the API reads a bearer token, never cookies: a page on
  // another origin can't act as the user without their token.
  app.enableCors();

  // OpenAPI at /v1/docs (JSON at /v1/docs-json). Guards don't cover these
  // routes, so they're off in production (NestJS: OpenAPI § Introduction).
  const config = app.get<AppConfigService>(ConfigService);
  if (config.get('NODE_ENV', { infer: true }) !== 'production') {
    SwaggerModule.setup('docs', app, () => createOpenApiDocument(app), {
      useGlobalPrefix: true,
    });
  }
}

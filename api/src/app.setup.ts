import type { INestApplication } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { DocumentBuilder, SwaggerModule } from '@nestjs/swagger';
import type { AppConfigService } from './config/env.js';

/** Application setup shared by `main.ts` and the end-to-end tests. */
export function setupApp(app: INestApplication): void {
  // Invite links and App Links verification live at the root
  // (app.controller.ts), so the links stay short.
  app.setGlobalPrefix('v1', {
    exclude: ['.well-known/assetlinks.json', 's/:id'],
  });
  app.enableShutdownHooks();
  // Any origin, so the app's web build (`flutter run -d chrome`) can call the
  // API. Safe because the API reads a bearer token, never cookies: a page on
  // another origin can't act as the user without their token.
  app.enableCors();

  // OpenAPI at /v1/docs (JSON at /v1/docs-json), generated from the zod
  // schemas of the parameter decorators. Guards don't cover these routes, so
  // they're off in production (NestJS: OpenAPI § Introduction).
  const config = app.get<AppConfigService>(ConfigService);
  if (config.get('NODE_ENV', { infer: true }) !== 'production') {
    const document = new DocumentBuilder()
      .setTitle('Tikum API')
      .setDescription(
        'Contract and rules: docs/backend/api. Every route except GET /v1/health needs a Supabase access token.',
      )
      .setVersion('1')
      .addBearerAuth({ type: 'http', scheme: 'bearer', bearerFormat: 'JWT' })
      .addSecurityRequirements('bearer')
      .build();
    SwaggerModule.setup(
      'docs',
      app,
      () => SwaggerModule.createDocument(app, document),
      { useGlobalPrefix: true },
    );
  }
}

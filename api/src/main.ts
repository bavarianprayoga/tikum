import { ConfigService } from '@nestjs/config';
import { NestFactory } from '@nestjs/core';
import { AppModule } from './app.module.js';
import { setupApp } from './app.setup.js';
import { initErrorTracking } from './common/error-tracking.js';
import type { AppConfigService } from './config/env.js';

async function bootstrap() {
  const app = await NestFactory.create(AppModule);
  const config = app.get<AppConfigService>(ConfigService);
  initErrorTracking(config);
  setupApp(app);
  await app.listen(config.get('PORT', { infer: true }));
}
await bootstrap();

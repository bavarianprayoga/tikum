import type { INestApplication } from '@nestjs/common';

/** Application setup shared by `main.ts` and the end-to-end tests. */
export function setupApp(app: INestApplication): void {
  app.setGlobalPrefix('v1');
  app.enableShutdownHooks();
}

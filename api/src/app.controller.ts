import { Controller, Get, Header, Param, Res } from '@nestjs/common';
import { ApiOkResponse, ApiProduces } from '@nestjs/swagger';
import type { Response } from 'express';
import { z } from 'zod';
import { AppService } from './app.service.js';
import { Public } from './auth/auth.decorators.js';

/** The app's Android package (app/android/app/build.gradle.kts). */
const ANDROID_PACKAGE = 'com.tikum.tikum';

/** `200` of conventions.md § Health check; `503 {"status":"unavailable"}` otherwise. */
const healthSchema = z.strictObject({ status: z.literal('ok') });

@Controller()
export class AppController {
  constructor(private readonly appService: AppService) {}

  @Public()
  @Get('health')
  @ApiOkResponse({ standardSchema: healthSchema })
  async health(
    @Res({ passthrough: true }) response: Response,
  ): Promise<{ status: 'ok' | 'unavailable' }> {
    if (await this.appService.isDatabaseUp()) return { status: 'ok' };
    response.status(503);
    return { status: 'unavailable' };
  }

  /**
   * Where an invite link (`https://<API host>/s/<id>`) lands: a button that
   * opens the session in the app (docs/frontend/architecture.md § Invite
   * links and deep links). Chrome opens the Play Store listing when the app
   * isn't installed. Shows nothing about the session: the link needs no
   * sign-in. Anyone who can see the session shares the same link, so the
   * copy doesn't say "invited". Outside `/v1` (app.setup.ts).
   */
  @Public()
  @Get('s/:id')
  @Header('Content-Type', 'text/html; charset=utf-8')
  @Header('Cache-Control', 'no-store')
  @ApiProduces('text/html')
  @ApiOkResponse({ standardSchema: z.string() })
  invitePage(@Param('id', { schema: z.uuid() }) id: string): string {
    // Encoded although the pipe already validated a UUID: CodeQL can't see
    // that validation and reports reflected XSS without it.
    const open = `intent://app/s/${encodeURIComponent(id)}#Intent;scheme=tikum;package=${ANDROID_PACKAGE};end`;
    return `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Tikum session</title>
<style>
body{font-family:system-ui,sans-serif;max-width:28rem;margin:4rem auto;padding:0 1.5rem;text-align:center;color:#1a1a1a}
a{display:inline-block;margin-top:1.5rem;padding:.9rem 1.6rem;border-radius:999px;background:#1a1a1a;color:#fff;text-decoration:none;font-weight:600}
</style>
</head>
<body>
<h1>Someone shared a Tikum session with you</h1>
<p>Open it in the Tikum app to see the details and join.</p>
<a href="${open}">Open in Tikum</a>
</body>
</html>`;
  }
}

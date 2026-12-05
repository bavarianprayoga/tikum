import { Controller, Get, Header, Param, Res } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import type { Response } from 'express';
import { z } from 'zod';
import { AppService } from './app.service.js';
import { Public } from './auth/auth.decorators.js';
import type { Env } from './config/env.js';

/** The app's Android package (app/android/app/build.gradle.kts). */
const ANDROID_PACKAGE = 'com.tikum.tikum';

@Controller()
export class AppController {
  constructor(
    private readonly appService: AppService,
    private readonly config: ConfigService<Env, true>,
  ) {}

  @Public()
  @Get('health')
  async health(
    @Res({ passthrough: true }) response: Response,
  ): Promise<{ status: 'ok' | 'unavailable' }> {
    if (await this.appService.isDatabaseUp()) return { status: 'ok' };
    response.status(503);
    return { status: 'unavailable' };
  }

  /**
   * Android App Links: lets the app open `https://<API host>/s/<id>` invite
   * links directly (docs/frontend/architecture.md § Invite links and deep
   * links). Outside `/v1` (app.setup.ts).
   */
  @Public()
  @Get('.well-known/assetlinks.json')
  assetLinks(): unknown[] {
    const fingerprints = this.config
      .get('ANDROID_CERT_FINGERPRINTS', { infer: true })
      .split(',')
      .map((f) => f.trim())
      .filter(Boolean);
    return [
      {
        relation: ['delegate_permission/common.handle_all_urls'],
        target: {
          namespace: 'android_app',
          package_name: ANDROID_PACKAGE,
          sha256_cert_fingerprints: fingerprints,
        },
      },
    ];
  }

  /**
   * Where an invite link lands when Android didn't open the app itself (the
   * link isn't verified, or it was tapped outside Android): a button that
   * opens the session in the app. Chrome opens the Play Store listing when
   * the app isn't installed. Shows nothing about the session: the link needs
   * no sign-in.
   */
  @Public()
  @Get('s/:id')
  @Header('Content-Type', 'text/html; charset=utf-8')
  @Header('Cache-Control', 'no-store')
  invitePage(@Param('id', { schema: z.uuid() }) id: string): string {
    // `id` is a validated UUID, so it is safe inside the HTML.
    const open = `intent://app/s/${id}#Intent;scheme=tikum;package=${ANDROID_PACKAGE};end`;
    return `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Tikum invite</title>
<style>
body{font-family:system-ui,sans-serif;max-width:28rem;margin:4rem auto;padding:0 1.5rem;text-align:center;color:#1a1a1a}
a{display:inline-block;margin-top:1.5rem;padding:.9rem 1.6rem;border-radius:999px;background:#1a1a1a;color:#fff;text-decoration:none;font-weight:600}
</style>
</head>
<body>
<h1>You're invited to a Tikum session</h1>
<p>Open it in the Tikum app to see the details and join.</p>
<a href="${open}">Open in Tikum</a>
</body>
</html>`;
  }
}

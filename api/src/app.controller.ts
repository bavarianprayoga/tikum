import { fileURLToPath } from 'node:url';
import { Controller, Get, Header, Param, Req, Res } from '@nestjs/common';
import { ApiOkResponse, ApiProduces } from '@nestjs/swagger';
import type { Request, Response } from 'express';
import { z } from 'zod';
import { AppService } from './app.service.js';
import { Public } from './auth/auth.decorators.js';
import { CATEGORY_IMAGES, renderInvitePage } from './invite-page.js';

/** `200` of conventions.md § Health check; `503 {"status":"unavailable"}` otherwise. */
const healthSchema = z.strictObject({ status: z.literal('ok') });

/** api/assets/categories, from src/ in tests and dist/ when built. */
const CATEGORY_DIR = new URL('../assets/categories/', import.meta.url);

/**
 * The address the request came to, as the person's browser or a chat app's
 * link preview saw it: Tailscale Funnel forwards it in `X-Forwarded-Proto`
 * and `X-Forwarded-Host`.
 */
function requestOrigin(request: Request): string {
  const header = (name: string) =>
    request.get(name)?.split(',')[0]?.trim() || undefined;
  const proto = header('x-forwarded-proto') ?? request.protocol;
  const host = header('x-forwarded-host') ?? header('host');
  return `${proto}://${host}`;
}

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
   * isn't installed. Its Open Graph tags give chat apps the session's name,
   * time, place and cover for their link preview: no more than the share
   * text says, as the link needs no sign-in, and nothing for a `friend_only`
   * session. Outside `/v1` (app.setup.ts).
   */
  @Public()
  @Get('s/:id')
  @Header('Content-Type', 'text/html; charset=utf-8')
  @Header('Cache-Control', 'no-store')
  @ApiProduces('text/html')
  @ApiOkResponse({ standardSchema: z.string() })
  async invitePage(
    @Param('id', { schema: z.uuid() }) id: string,
    @Req() request: Request,
  ): Promise<string> {
    const origin = requestOrigin(request);
    const preview = await this.appService.invitePreview(id, origin);
    return renderInvitePage(id, `${origin}/s/${id}`, preview);
  }

  /**
   * The category photo an invite page shows for a session without a cover,
   * cached for a day.
   */
  @Public()
  @Get('s/category/:file')
  @ApiProduces('image/jpeg')
  @ApiOkResponse({ description: 'The JPEG photo' })
  categoryImage(
    @Param('file', { schema: z.enum(CATEGORY_IMAGES) }) file: string,
    @Res() response: Response,
  ): void {
    // Relative to `root`: `send` refuses a path with a dot folder in it,
    // such as a checkout under `.claude/worktrees`.
    response.sendFile(file, {
      root: fileURLToPath(CATEGORY_DIR),
      maxAge: '1d',
    });
  }
}

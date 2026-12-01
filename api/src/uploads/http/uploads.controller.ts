import { Body, Controller, Post } from '@nestjs/common';
import type { z } from 'zod';
import { CurrentUser, type AuthUser } from '../../auth/auth.decorators.js';
import { SessionsService } from '../../sessions/sessions.service.js';
import { UploadsService } from '../uploads.service.js';
import { createUploadSchema } from './upload.schemas.js';

/**
 * `POST /uploads`. Each purpose is authorised by the module that owns the
 * target, which depends on `UploadsModule`, so this controller is
 * registered in `AppModule`, above both (no circular module imports).
 */
@Controller('uploads')
export class UploadsController {
  constructor(
    private readonly uploads: UploadsService,
    private readonly sessions: SessionsService,
  ) {}

  @Post()
  async create(
    @CurrentUser() user: AuthUser,
    @Body({ schema: createUploadSchema })
    body: z.infer<typeof createUploadSchema>,
  ) {
    const upload =
      body.purpose === 'avatar'
        ? await this.uploads.createAvatarUpload(user.id, body.content_type)
        : await this.sessions.createCoverUpload(
            user.id,
            body.session_id,
            body.content_type,
          );
    return {
      bucket: upload.bucket,
      path: upload.path,
      token: upload.token,
      signed_url: upload.signedUrl,
      expires_at: upload.expiresAt.toISOString(),
    };
  }
}

import { Body, Controller, Post } from '@nestjs/common';
import type { z } from 'zod';
import { CurrentUser, type AuthUser } from '../../auth/auth.decorators.js';
import { UploadsService } from '../uploads.service.js';
import { createUploadSchema } from './upload.schemas.js';

@Controller('uploads')
export class UploadsController {
  constructor(private readonly uploads: UploadsService) {}

  @Post()
  async create(
    @CurrentUser() user: AuthUser,
    @Body({ schema: createUploadSchema })
    body: z.infer<typeof createUploadSchema>,
  ) {
    const upload = await this.uploads.createAvatarUpload(
      user.id,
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

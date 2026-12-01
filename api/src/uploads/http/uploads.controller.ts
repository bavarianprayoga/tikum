import { Body, Controller, Post } from '@nestjs/common';
import type { z } from 'zod';
import { CurrentUser, type AuthUser } from '../../auth/auth.decorators.js';
import { ChatsService } from '../../chats/chats.service.js';
import { SessionsService } from '../../sessions/sessions.service.js';
import { UploadsService, type Upload } from '../uploads.service.js';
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
    private readonly chats: ChatsService,
  ) {}

  @Post()
  async create(
    @CurrentUser() user: AuthUser,
    @Body({ schema: createUploadSchema })
    body: z.infer<typeof createUploadSchema>,
  ) {
    let upload: Upload;
    switch (body.purpose) {
      case 'avatar':
        upload = await this.uploads.createAvatarUpload(
          user.id,
          body.content_type,
        );
        break;
      case 'session_cover':
        upload = await this.sessions.createCoverUpload(
          user.id,
          body.session_id,
          body.content_type,
        );
        break;
      case 'chat_media':
        upload = await this.chats.createMediaUpload(
          user.id,
          body.chat_room_id,
          body.message_id,
          body.content_type,
        );
        break;
    }
    return {
      bucket: upload.bucket,
      path: upload.path,
      token: upload.token,
      signed_url: upload.signedUrl,
      expires_at: upload.expiresAt.toISOString(),
    };
  }
}

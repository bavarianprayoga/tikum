import { Controller, Get, Query } from '@nestjs/common';
import { CurrentUser, type AuthUser } from '../../auth/auth.decorators.js';
import { UploadsService } from '../../uploads/uploads.service.js';
import { SessionsService } from '../sessions.service.js';
import { presentSession } from './session.presenter.js';
import {
  mySessionsQuerySchema,
  type MySessionsQuery,
} from './session.schemas.js';

/** `GET /me/sessions` (docs/backend/api/me.md): the Sessions tab and the drafts sheet. */
@Controller('me/sessions')
export class MySessionsController {
  constructor(
    private readonly sessions: SessionsService,
    private readonly uploads: UploadsService,
  ) {}

  @Get()
  async list(
    @CurrentUser() user: AuthUser,
    @Query({ schema: mySessionsQuerySchema }) query: MySessionsQuery,
  ) {
    const origin =
      query.lat !== undefined && query.lng !== undefined
        ? { lat: query.lat, lng: query.lng }
        : null;
    const page = await this.sessions.listMine(
      { userId: user.id, origin },
      query.scope,
      { cursor: query.cursor, limit: query.limit },
    );
    return {
      items: page.items.map((s) => presentSession(s, this.uploads)),
      next_cursor: page.nextCursor,
    };
  }
}

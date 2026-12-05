import { Controller, Get, Query } from '@nestjs/common';
import { ApiOkResponse } from '@nestjs/swagger';
import type { z } from 'zod';
import { CurrentUser, type AuthUser } from '../../auth/auth.decorators.js';
import { UploadsService } from '../../uploads/uploads.service.js';
import { SessionsService } from '../sessions.service.js';
import { presentSession } from './session.presenter.js';
import {
  mySessionsQuerySchema,
  mySessionsResponseSchema,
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
  @ApiOkResponse({ standardSchema: mySessionsResponseSchema })
  async list(
    @CurrentUser() user: AuthUser,
    @Query({ schema: mySessionsQuerySchema }) query: MySessionsQuery,
  ): Promise<z.infer<typeof mySessionsResponseSchema>> {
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

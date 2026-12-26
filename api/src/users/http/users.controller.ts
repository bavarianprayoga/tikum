import { Controller, Get, Param, Query } from '@nestjs/common';
import { ApiOkResponse } from '@nestjs/swagger';
import type { z } from 'zod';
import { CurrentUser, type AuthUser } from '../../auth/auth.decorators.js';
import { uuidSchema } from '../../common/validation.js';
import { presentSession } from '../../sessions/http/session.presenter.js';
import { UploadsService } from '../../uploads/uploads.service.js';
import { UsersService } from '../users.service.js';
import {
  presentProfile,
  presentUserFriend,
  presentUserSearchItem,
  profileSchema,
} from './user.presenter.js';
import {
  searchUsersQuerySchema,
  searchUsersResponseSchema,
  userFriendsQuerySchema,
  userFriendsResponseSchema,
  userSessionsQuerySchema,
  userSessionsResponseSchema,
  type SearchUsersQuery,
  type UserFriendsQuery,
  type UserSessionsQuery,
} from './user.schemas.js';

/** docs/backend/api/social.md: `GET /users`, `GET /users/{id}` and its friends and sessions. */
@Controller('users')
export class UsersController {
  constructor(
    private readonly users: UsersService,
    private readonly uploads: UploadsService,
  ) {}

  @Get()
  @ApiOkResponse({ standardSchema: searchUsersResponseSchema })
  async search(
    @CurrentUser() user: AuthUser,
    @Query({ schema: searchUsersQuerySchema }) query: SearchUsersQuery,
  ): Promise<z.infer<typeof searchUsersResponseSchema>> {
    const page = await this.users.search(user.id, query.q, {
      cursor: query.cursor,
      limit: query.limit,
    });
    return {
      items: page.items.map((u) => presentUserSearchItem(u, this.uploads)),
      next_cursor: page.nextCursor,
    };
  }

  @Get(':id')
  @ApiOkResponse({ standardSchema: profileSchema })
  async get(
    @CurrentUser() user: AuthUser,
    @Param('id', { schema: uuidSchema }) id: string,
  ) {
    const profile = await this.users.getProfile(user.id, id);
    return presentProfile(profile, user.id, this.uploads);
  }

  @Get(':id/friends')
  @ApiOkResponse({ standardSchema: userFriendsResponseSchema })
  async friends(
    @CurrentUser() user: AuthUser,
    @Param('id', { schema: uuidSchema }) id: string,
    @Query({ schema: userFriendsQuerySchema }) query: UserFriendsQuery,
  ): Promise<z.infer<typeof userFriendsResponseSchema>> {
    const page = await this.users.listFriends(user.id, id, query.q, {
      cursor: query.cursor,
      limit: query.limit,
    });
    return {
      items: page.items.map((u) => presentUserFriend(u, this.uploads)),
      next_cursor: page.nextCursor,
    };
  }

  /** Past sessions only, so no `lat`/`lng`: `distance_km` is from the home district. */
  @Get(':id/sessions')
  @ApiOkResponse({ standardSchema: userSessionsResponseSchema })
  async sessions(
    @CurrentUser() user: AuthUser,
    @Param('id', { schema: uuidSchema }) id: string,
    @Query({ schema: userSessionsQuerySchema }) query: UserSessionsQuery,
  ): Promise<z.infer<typeof userSessionsResponseSchema>> {
    const page = await this.users.listSessions(
      { userId: user.id, origin: null },
      id,
      query.role,
      { cursor: query.cursor, limit: query.limit },
    );
    return {
      items: page.items.map((s) => presentSession(s, this.uploads)),
      next_cursor: page.nextCursor,
    };
  }
}

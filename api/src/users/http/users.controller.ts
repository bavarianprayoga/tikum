import { Controller, Get, Param, Query } from '@nestjs/common';
import { ApiOkResponse } from '@nestjs/swagger';
import type { z } from 'zod';
import { CurrentUser, type AuthUser } from '../../auth/auth.decorators.js';
import { UploadsService } from '../../uploads/uploads.service.js';
import { UsersService } from '../users.service.js';
import {
  presentProfile,
  presentUserSearchItem,
  profileSchema,
} from './user.presenter.js';
import {
  searchUsersQuerySchema,
  searchUsersResponseSchema,
  userIdParamSchema,
  type SearchUsersQuery,
} from './user.schemas.js';

/** docs/backend/api/social.md: `GET /users` and `GET /users/{id}`. */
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
    @Param('id', { schema: userIdParamSchema }) id: string,
  ) {
    const profile = await this.users.getProfile(user.id, id);
    return presentProfile(profile, user.id, this.uploads);
  }
}

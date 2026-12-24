import {
  Body,
  Controller,
  Delete,
  Get,
  HttpCode,
  Param,
  Patch,
  Post,
  Query,
  Res,
} from '@nestjs/common';
import { ApiCreatedResponse, ApiOkResponse } from '@nestjs/swagger';
import type { Response } from 'express';
import type { z } from 'zod';
import { CurrentUser, type AuthUser } from '../../auth/auth.decorators.js';
import { UploadsService } from '../../uploads/uploads.service.js';
import { FriendsService } from '../friends.service.js';
import {
  friendshipSchema,
  presentFriendsListItem,
  presentFriendshipView,
  presentSuggestion,
} from './friendship.presenter.js';
import {
  acceptFriendRequestSchema,
  friendshipIdParamSchema,
  listFriendsQuerySchema,
  listFriendsResponseSchema,
  removeFriendQuerySchema,
  sendFriendRequestSchema,
  suggestionsQuerySchema,
  suggestionsResponseSchema,
  type ListFriendsQuery,
  type RemoveFriendQuery,
  type SendFriendRequestBody,
  type SuggestionsQuery,
} from './friend.schemas.js';

/** docs/backend/api/social.md: `/friends`. */
@Controller('friends')
export class FriendsController {
  constructor(
    private readonly friends: FriendsService,
    private readonly uploads: UploadsService,
  ) {}

  @Get()
  @ApiOkResponse({ standardSchema: listFriendsResponseSchema })
  async list(
    @CurrentUser() user: AuthUser,
    @Query({ schema: listFriendsQuerySchema }) query: ListFriendsQuery,
  ): Promise<z.infer<typeof listFriendsResponseSchema>> {
    const page = await this.friends.list(
      user.id,
      { list: query.status, q: query.q },
      { cursor: query.cursor, limit: query.limit },
    );
    return {
      items: page.items.map((item) =>
        presentFriendsListItem(
          item,
          user.id,
          query.status === 'accepted',
          this.uploads,
        ),
      ),
      next_cursor: page.nextCursor,
    };
  }

  /** `201` for a new request, `200` when the pair already had a row. */
  @Post()
  @ApiCreatedResponse({ standardSchema: friendshipSchema })
  @ApiOkResponse({ standardSchema: friendshipSchema })
  async send(
    @CurrentUser() user: AuthUser,
    @Body({ schema: sendFriendRequestSchema }) body: SendFriendRequestBody,
    @Res({ passthrough: true }) res: Response,
  ) {
    const { friendship, created } = await this.friends.send(
      user.id,
      body.user_id,
    );
    res.status(created ? 201 : 200);
    return presentFriendshipView(friendship, user.id, this.uploads);
  }

  @Patch(':id')
  @ApiOkResponse({ standardSchema: friendshipSchema })
  async accept(
    @CurrentUser() user: AuthUser,
    @Param('id', { schema: friendshipIdParamSchema }) id: string,
    @Body({ schema: acceptFriendRequestSchema }) _body: unknown,
  ) {
    const friendship = await this.friends.accept(user.id, id);
    return presentFriendshipView(friendship, user.id, this.uploads);
  }

  @Delete(':id')
  @HttpCode(204)
  async remove(
    @CurrentUser() user: AuthUser,
    @Param('id', { schema: friendshipIdParamSchema }) id: string,
    @Query({ schema: removeFriendQuerySchema }) query: RemoveFriendQuery,
  ): Promise<void> {
    await this.friends.remove(user.id, id, query.status);
  }
}

/**
 * docs/backend/api/social.md § GET /users/suggestions. FriendsModule is
 * imported before UsersModule in AppModule, so this route is registered
 * before `GET /users/:id`.
 */
@Controller('users/suggestions')
export class SuggestionsController {
  constructor(
    private readonly friends: FriendsService,
    private readonly uploads: UploadsService,
  ) {}

  @Get()
  @ApiOkResponse({ standardSchema: suggestionsResponseSchema })
  async list(
    @CurrentUser() user: AuthUser,
    @Query({ schema: suggestionsQuerySchema }) query: SuggestionsQuery,
  ): Promise<z.infer<typeof suggestionsResponseSchema>> {
    const items = await this.friends.suggestions(user.id, query.limit);
    return { items: items.map((s) => presentSuggestion(s, this.uploads)) };
  }
}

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
import type { Response } from 'express';
import { CurrentUser, type AuthUser } from '../../auth/auth.decorators.js';
import { UploadsService } from '../../uploads/uploads.service.js';
import { ChatsService } from '../chats.service.js';
import {
  presentChatRoom,
  presentChatRoomDetail,
  presentMessage,
} from './chat.presenter.js';
import {
  addMembersSchema,
  chatIdParamSchema,
  createChatSchema,
  listChatsQuerySchema,
  listMessagesQuerySchema,
  messageIdParamSchema,
  sendMessageSchema,
  updateChatSchema,
  type AddMembersBody,
  type CreateChatBody,
  type ListChatsQuery,
  type ListMessagesQuery,
  type SendMessageBody,
  type UpdateChatBody,
} from './chat.schemas.js';

/** docs/backend/api/chats.md. */
@Controller('chats')
export class ChatsController {
  constructor(
    private readonly chats: ChatsService,
    private readonly uploads: UploadsService,
  ) {}

  @Get()
  async list(
    @CurrentUser() user: AuthUser,
    @Query({ schema: listChatsQuerySchema }) query: ListChatsQuery,
  ) {
    const page = await this.chats.list(user.id, query.filter, {
      cursor: query.cursor,
      limit: query.limit,
    });
    return {
      items: page.items.map((room) =>
        presentChatRoom(room, user.id, this.uploads),
      ),
      next_cursor: page.nextCursor,
    };
  }

  /** `201` for a new room, `200` for the pair's existing direct room. */
  @Post()
  async create(
    @CurrentUser() user: AuthUser,
    @Body({ schema: createChatSchema }) body: CreateChatBody,
    @Res({ passthrough: true }) res: Response,
  ) {
    const { room, created } = await this.chats.create(
      user.id,
      body.type === 'direct'
        ? { type: 'direct', userId: body.user_id }
        : { type: 'group', name: body.name, memberIds: body.member_ids },
    );
    res.status(created ? 201 : 200);
    return presentChatRoom(room, user.id, this.uploads);
  }

  @Get(':id')
  async find(
    @CurrentUser() user: AuthUser,
    @Param('id', { schema: chatIdParamSchema }) id: string,
  ) {
    const room = await this.chats.find(user.id, id);
    return presentChatRoomDetail(room, user.id, this.uploads);
  }

  @Patch(':id')
  async update(
    @CurrentUser() user: AuthUser,
    @Param('id', { schema: chatIdParamSchema }) id: string,
    @Body({ schema: updateChatSchema }) body: UpdateChatBody,
  ) {
    const room = await this.chats.update(user.id, id, {
      requestStatus: body.request_status,
      isMuted: body.is_muted,
      name: body.name,
    });
    return presentChatRoom(room, user.id, this.uploads);
  }

  @Post(':id/members')
  @HttpCode(200)
  async addMembers(
    @CurrentUser() user: AuthUser,
    @Param('id', { schema: chatIdParamSchema }) id: string,
    @Body({ schema: addMembersSchema }) body: AddMembersBody,
  ) {
    const room = await this.chats.addMembers(user.id, id, body.user_ids);
    return presentChatRoomDetail(room, user.id, this.uploads);
  }

  @Get(':id/messages')
  async listMessages(
    @CurrentUser() user: AuthUser,
    @Param('id', { schema: chatIdParamSchema }) id: string,
    @Query({ schema: listMessagesQuerySchema }) query: ListMessagesQuery,
  ) {
    const page = await this.chats.listMessages(user.id, id, query);
    return {
      items: page.items.map((m) => presentMessage(m, this.uploads, page.media)),
      next_cursor: page.nextCursor,
    };
  }

  /** `201` for a new message, `200` for a retried `id`. */
  @Post(':id/messages')
  async send(
    @CurrentUser() user: AuthUser,
    @Param('id', { schema: chatIdParamSchema }) id: string,
    @Body({ schema: sendMessageSchema }) body: SendMessageBody,
    @Res({ passthrough: true }) res: Response,
  ) {
    const { message, created, media } = await this.chats.send(user.id, id, {
      id: body.id,
      content: body.content ?? null,
      attachments: body.attachments.map((a) => ({
        filePath: a.file_path,
        mediaType: a.media_type,
        thumbnailPath: a.thumbnail_path ?? null,
        durationSeconds: a.duration_seconds ?? null,
        width: a.width ?? null,
        height: a.height ?? null,
      })),
    });
    res.status(created ? 201 : 200);
    return presentMessage(message, this.uploads, media);
  }

  @Delete(':id/messages/:message_id')
  @HttpCode(204)
  async unsend(
    @CurrentUser() user: AuthUser,
    @Param('id', { schema: chatIdParamSchema }) id: string,
    @Param('message_id', { schema: messageIdParamSchema }) messageId: string,
  ): Promise<void> {
    await this.chats.unsend(user.id, id, messageId);
  }

  @Post(':id/read')
  @HttpCode(204)
  async markRead(
    @CurrentUser() user: AuthUser,
    @Param('id', { schema: chatIdParamSchema }) id: string,
  ): Promise<void> {
    await this.chats.markRead(user.id, id);
  }
}

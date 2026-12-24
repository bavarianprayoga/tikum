import {
  Body,
  Controller,
  Delete,
  Get,
  HttpCode,
  Param,
  Patch,
  Post,
  Put,
  Query,
  Res,
} from '@nestjs/common';
import { ApiCreatedResponse, ApiOkResponse } from '@nestjs/swagger';
import type { Response } from 'express';
import type { z } from 'zod';
import { CurrentUser, type AuthUser } from '../../auth/auth.decorators.js';
import { UploadsService } from '../../uploads/uploads.service.js';
import { ChatsService } from '../chats.service.js';
import type { MentionRange } from '../domain/message.js';
import {
  chatRoomDetailSchema,
  chatRoomSchema,
  messageSchema,
  presentChatRoom,
  presentChatRoomDetail,
  presentMediaItem,
  presentMessage,
} from './chat.presenter.js';
import {
  addMembersSchema,
  chatIdParamSchema,
  createChatSchema,
  editMessageSchema,
  listChatsQuerySchema,
  listChatsResponseSchema,
  listMediaQuerySchema,
  listMediaResponseSchema,
  listMessagesQuerySchema,
  listMessagesResponseSchema,
  messageIdParamSchema,
  pinMessageSchema,
  reactSchema,
  sendMessageSchema,
  updateChatSchema,
  type AddMembersBody,
  type CreateChatBody,
  type EditMessageBody,
  type ListChatsQuery,
  type ListMediaQuery,
  type ListMessagesQuery,
  type PinMessageBody,
  type ReactBody,
  type SendMessageBody,
  type UpdateChatBody,
} from './chat.schemas.js';

const toMentionRanges = (
  ranges: SendMessageBody['mention_ranges'],
): MentionRange[] =>
  ranges.map(({ user_id, start, length }) => ({
    userId: user_id,
    start,
    length,
  }));

/** docs/backend/api/chats.md. */
@Controller('chats')
export class ChatsController {
  constructor(
    private readonly chats: ChatsService,
    private readonly uploads: UploadsService,
  ) {}

  @Get()
  @ApiOkResponse({ standardSchema: listChatsResponseSchema })
  async list(
    @CurrentUser() user: AuthUser,
    @Query({ schema: listChatsQuerySchema }) query: ListChatsQuery,
  ): Promise<z.infer<typeof listChatsResponseSchema>> {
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
  @ApiCreatedResponse({ standardSchema: chatRoomSchema })
  @ApiOkResponse({ standardSchema: chatRoomSchema })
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
  @ApiOkResponse({ standardSchema: chatRoomDetailSchema })
  async find(
    @CurrentUser() user: AuthUser,
    @Param('id', { schema: chatIdParamSchema }) id: string,
  ) {
    const room = await this.chats.find(user.id, id);
    return presentChatRoomDetail(room, user.id, this.uploads);
  }

  @Patch(':id')
  @ApiOkResponse({ standardSchema: chatRoomSchema })
  async update(
    @CurrentUser() user: AuthUser,
    @Param('id', { schema: chatIdParamSchema }) id: string,
    @Body({ schema: updateChatSchema }) body: UpdateChatBody,
  ) {
    const room = await this.chats.update(user.id, id, {
      requestStatus: body.request_status,
      isMuted: body.is_muted,
      name: body.name,
      isPinned: body.is_pinned,
      isArchivedForMe: body.is_archived_for_me,
    });
    return presentChatRoom(room, user.id, this.uploads);
  }

  @Post(':id/members')
  @HttpCode(200)
  @ApiOkResponse({ standardSchema: chatRoomDetailSchema })
  async addMembers(
    @CurrentUser() user: AuthUser,
    @Param('id', { schema: chatIdParamSchema }) id: string,
    @Body({ schema: addMembersSchema }) body: AddMembersBody,
  ) {
    const room = await this.chats.addMembers(user.id, id, body.user_ids);
    return presentChatRoomDetail(room, user.id, this.uploads);
  }

  @Post(':id/leave')
  @HttpCode(204)
  async leave(
    @CurrentUser() user: AuthUser,
    @Param('id', { schema: chatIdParamSchema }) id: string,
  ): Promise<void> {
    await this.chats.leave(user.id, id);
  }

  @Get(':id/messages')
  @ApiOkResponse({ standardSchema: listMessagesResponseSchema })
  async listMessages(
    @CurrentUser() user: AuthUser,
    @Param('id', { schema: chatIdParamSchema }) id: string,
    @Query({ schema: listMessagesQuerySchema }) query: ListMessagesQuery,
  ): Promise<z.infer<typeof listMessagesResponseSchema>> {
    const page = await this.chats.listMessages(user.id, id, query);
    return {
      items: page.items.map((m) => presentMessage(m, this.uploads, page.media)),
      next_cursor: page.nextCursor,
    };
  }

  @Get(':id/media')
  @ApiOkResponse({ standardSchema: listMediaResponseSchema })
  async listMedia(
    @CurrentUser() user: AuthUser,
    @Param('id', { schema: chatIdParamSchema }) id: string,
    @Query({ schema: listMediaQuerySchema }) query: ListMediaQuery,
  ): Promise<z.infer<typeof listMediaResponseSchema>> {
    const page = await this.chats.listMedia(user.id, id, {
      cursor: query.cursor,
      limit: query.limit,
    });
    return {
      items: page.items.map((item) =>
        presentMediaItem(item, this.uploads, page.media),
      ),
      next_cursor: page.nextCursor,
    };
  }

  /** `201` for a new message, `200` for a retried `id`. */
  @Post(':id/messages')
  @ApiCreatedResponse({ standardSchema: messageSchema })
  @ApiOkResponse({ standardSchema: messageSchema })
  async send(
    @CurrentUser() user: AuthUser,
    @Param('id', { schema: chatIdParamSchema }) id: string,
    @Body({ schema: sendMessageSchema }) body: SendMessageBody,
    @Res({ passthrough: true }) res: Response,
  ) {
    const { message, created, media } = await this.chats.send(user.id, id, {
      id: body.id,
      content: body.content ?? null,
      replyToId: body.reply_to_id ?? null,
      isForwarded: body.is_forwarded,
      mentionIds: body.mentions,
      mentionRanges: toMentionRanges(body.mention_ranges),
      location: body.location
        ? {
            lat: body.location.lat,
            lng: body.location.lng,
            name: body.location.name ?? null,
            address: body.location.address ?? null,
          }
        : null,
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

  @Patch(':id/messages/:message_id')
  @ApiOkResponse({ standardSchema: messageSchema })
  async edit(
    @CurrentUser() user: AuthUser,
    @Param('id', { schema: chatIdParamSchema }) id: string,
    @Param('message_id', { schema: messageIdParamSchema }) messageId: string,
    @Body({ schema: editMessageSchema }) body: EditMessageBody,
  ) {
    const { message, media } = await this.chats.edit(
      user.id,
      id,
      messageId,
      body.content,
      toMentionRanges(body.mention_ranges),
    );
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

  @Put(':id/messages/:message_id/reaction')
  @HttpCode(204)
  async react(
    @CurrentUser() user: AuthUser,
    @Param('id', { schema: chatIdParamSchema }) id: string,
    @Param('message_id', { schema: messageIdParamSchema }) messageId: string,
    @Body({ schema: reactSchema }) body: ReactBody,
  ): Promise<void> {
    await this.chats.react(user.id, id, messageId, body.emoji);
  }

  @Delete(':id/messages/:message_id/reaction')
  @HttpCode(204)
  async unreact(
    @CurrentUser() user: AuthUser,
    @Param('id', { schema: chatIdParamSchema }) id: string,
    @Param('message_id', { schema: messageIdParamSchema }) messageId: string,
  ): Promise<void> {
    await this.chats.unreact(user.id, id, messageId);
  }

  @Put(':id/pinned-message')
  @HttpCode(204)
  async pin(
    @CurrentUser() user: AuthUser,
    @Param('id', { schema: chatIdParamSchema }) id: string,
    @Body({ schema: pinMessageSchema }) body: PinMessageBody,
  ): Promise<void> {
    await this.chats.pin(user.id, id, body.message_id);
  }

  @Delete(':id/pinned-message')
  @HttpCode(204)
  async unpin(
    @CurrentUser() user: AuthUser,
    @Param('id', { schema: chatIdParamSchema }) id: string,
  ): Promise<void> {
    await this.chats.unpin(user.id, id);
  }

  /** "Delete for me". */
  @Post(':id/messages/:message_id/hide')
  @HttpCode(204)
  async hide(
    @CurrentUser() user: AuthUser,
    @Param('id', { schema: chatIdParamSchema }) id: string,
    @Param('message_id', { schema: messageIdParamSchema }) messageId: string,
  ): Promise<void> {
    await this.chats.hide(user.id, id, messageId);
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

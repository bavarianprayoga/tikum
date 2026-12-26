import {
  Body,
  Controller,
  Get,
  HttpCode,
  Param,
  Patch,
  Post,
  Query,
} from '@nestjs/common';
import { ApiOkResponse } from '@nestjs/swagger';
import type { z } from 'zod';
import { CurrentUser, type AuthUser } from '../../auth/auth.decorators.js';
import { uuidSchema } from '../../common/validation.js';
import { UploadsService } from '../../uploads/uploads.service.js';
import { NotificationsService } from '../notifications.service.js';
import {
  notificationSchema,
  presentNotification,
} from './notification.presenter.js';
import {
  listNotificationsQuerySchema,
  listNotificationsResponseSchema,
  markAllReadSchema,
  updateNotificationSchema,
  type ListNotificationsQuery,
  type MarkAllReadBody,
  type UpdateNotificationBody,
} from './notification.schemas.js';

/** docs/backend/api/notifications.md (Fungsi 9): the in-app feed. */
@Controller('notifications')
export class NotificationsController {
  constructor(
    private readonly notifications: NotificationsService,
    private readonly uploads: UploadsService,
  ) {}

  @Get()
  @ApiOkResponse({ standardSchema: listNotificationsResponseSchema })
  async list(
    @CurrentUser() user: AuthUser,
    @Query({ schema: listNotificationsQuerySchema })
    query: ListNotificationsQuery,
  ): Promise<z.infer<typeof listNotificationsResponseSchema>> {
    const page = await this.notifications.list(
      user.id,
      { tab: query.tab, needsAction: query.needs_action },
      { cursor: query.cursor, limit: query.limit },
    );
    return {
      items: page.items.map((n) => presentNotification(n, this.uploads)),
      next_cursor: page.nextCursor,
      unread_counts: page.unreadCounts,
    };
  }

  @Post('read')
  @HttpCode(204)
  async markAllRead(
    @CurrentUser() user: AuthUser,
    @Body({ schema: markAllReadSchema }) body: MarkAllReadBody,
  ): Promise<void> {
    await this.notifications.markAllRead(user.id, body?.tab);
  }

  @Patch(':id')
  @ApiOkResponse({ standardSchema: notificationSchema })
  async update(
    @CurrentUser() user: AuthUser,
    @Param('id', { schema: uuidSchema }) id: string,
    @Body({ schema: updateNotificationSchema }) body: UpdateNotificationBody,
  ) {
    const notification = await this.notifications.markRead(
      user.id,
      id,
      body.is_read,
    );
    return presentNotification(notification, this.uploads);
  }
}

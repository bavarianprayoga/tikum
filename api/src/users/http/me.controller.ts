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
} from '@nestjs/common';
import { ApiBody, ApiCreatedResponse, ApiOkResponse } from '@nestjs/swagger';
import type { z } from 'zod';
import {
  AllowWithoutProfile,
  CurrentUser,
  type AuthUser,
} from '../../auth/auth.decorators.js';
import { UploadsService } from '../../uploads/uploads.service.js';
import { UsersService } from '../users.service.js';
import {
  meSchema,
  notificationSettingsResponseSchema,
  presentMe,
  presentNotificationSettings,
} from './me.presenter.js';
import {
  createMeSchema,
  deviceTokenParamSchema,
  deviceTokenSchema,
  notificationSettingsSchema,
  passwordChangedSchema,
  updateMeSchema,
  type CreateMeBody,
  type NotificationSettingsBody,
  type UpdateMeBody,
} from './me.schemas.js';

/** docs/backend/api/me.md */
@Controller('me')
export class MeController {
  constructor(
    private readonly users: UsersService,
    private readonly uploads: UploadsService,
  ) {}

  @AllowWithoutProfile()
  @Post()
  @ApiCreatedResponse({ standardSchema: meSchema })
  async create(
    @CurrentUser() user: AuthUser,
    @Body({ schema: createMeSchema }) body: CreateMeBody,
  ) {
    const me = await this.users.createProfile(user.id, {
      username: body.username,
      name: body.name,
      homeDistrictCode: body.home_district_code ?? null,
      interestIds: body.interest_category_ids,
    });
    return presentMe(me, user, this.uploads);
  }

  @AllowWithoutProfile()
  @Get()
  @ApiOkResponse({ standardSchema: meSchema })
  async get(@CurrentUser() user: AuthUser) {
    return presentMe(await this.users.getMe(user.id), user, this.uploads);
  }

  @Patch()
  @ApiOkResponse({ standardSchema: meSchema })
  async update(
    @CurrentUser() user: AuthUser,
    @Body({ schema: updateMeSchema }) body: UpdateMeBody,
  ) {
    const me = await this.users.updateProfile(user.id, {
      username: body.username,
      name: body.name,
      photoPath: body.photo_path,
      homeDistrictCode: body.home_district_code,
      messagePermission: body.message_permission,
      friendsVisibility: body.friends_visibility,
      lastSeenVisibility: body.last_seen_visibility,
      interestIds: body.interest_category_ids,
    });
    return presentMe(me, user, this.uploads);
  }

  @Delete()
  @HttpCode(204)
  async delete(@CurrentUser() user: AuthUser): Promise<void> {
    await this.users.deleteAccount(user.id);
  }

  @Post('password-changed')
  @HttpCode(204)
  @ApiBody({ required: false })
  async passwordChanged(
    @CurrentUser() user: AuthUser,
    @Body({ schema: passwordChangedSchema })
    body: z.infer<typeof passwordChangedSchema>,
  ): Promise<void> {
    await this.users.passwordChanged(user.id, body?.device_token);
  }

  @Put('device-token')
  @HttpCode(204)
  async registerDeviceToken(
    @CurrentUser() user: AuthUser,
    @Body({ schema: deviceTokenSchema })
    body: z.infer<typeof deviceTokenSchema>,
  ): Promise<void> {
    await this.users.registerDeviceToken(user.id, body.token);
  }

  @Delete('device-token/:token')
  @HttpCode(204)
  async unregisterDeviceToken(
    @CurrentUser() user: AuthUser,
    @Param('token', { schema: deviceTokenParamSchema }) token: string,
  ): Promise<void> {
    await this.users.unregisterDeviceToken(user.id, token);
  }

  @Get('notification-settings')
  @ApiOkResponse({ standardSchema: notificationSettingsResponseSchema })
  async getNotificationSettings(@CurrentUser() user: AuthUser) {
    return presentNotificationSettings(
      await this.users.getNotificationSettings(user.id),
    );
  }

  @Put('notification-settings')
  @ApiOkResponse({ standardSchema: notificationSettingsResponseSchema })
  async updateNotificationSettings(
    @CurrentUser() user: AuthUser,
    @Body({ schema: notificationSettingsSchema })
    body: NotificationSettingsBody,
  ) {
    return presentNotificationSettings(
      await this.users.updateNotificationSettings(
        user.id,
        body.items.map((item) => ({
          type: item.type,
          isEnabled: item.is_enabled,
        })),
      ),
    );
  }
}

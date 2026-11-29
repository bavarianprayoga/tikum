import { Module } from '@nestjs/common';
import { UploadsModule } from '../uploads/uploads.module.js';
import { DeviceTokenRepository } from './data/device-token.repository.js';
import { MeQuery } from './data/me.query.js';
import { NotificationSettingRepository } from './data/notification-setting.repository.js';
import { ProfileRepository } from './data/profile.repository.js';
import { MeController } from './http/me.controller.js';
import { UsersService } from './users.service.js';

@Module({
  imports: [UploadsModule],
  controllers: [MeController],
  providers: [
    UsersService,
    ProfileRepository,
    MeQuery,
    DeviceTokenRepository,
    NotificationSettingRepository,
  ],
})
export class UsersModule {}

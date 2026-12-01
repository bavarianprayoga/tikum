import { Module } from '@nestjs/common';
import { UploadsModule } from '../uploads/uploads.module.js';
import { DeviceTokenRepository } from './data/device-token.repository.js';
import { MeQuery } from './data/me.query.js';
import { NotificationSettingRepository } from './data/notification-setting.repository.js';
import { ProfileRepository } from './data/profile.repository.js';
import { UserQuery } from './data/user.query.js';
import { MeController } from './http/me.controller.js';
import { UsersController } from './http/users.controller.js';
import { UsersService } from './users.service.js';

@Module({
  imports: [UploadsModule],
  controllers: [MeController, UsersController],
  providers: [
    UsersService,
    ProfileRepository,
    MeQuery,
    UserQuery,
    DeviceTokenRepository,
    NotificationSettingRepository,
  ],
})
export class UsersModule {}

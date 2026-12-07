import { Module } from '@nestjs/common';
import { NotificationsModule } from '../notifications/notifications.module.js';
import { ParticipantsModule } from '../participants/participants.module.js';
import { UploadsModule } from '../uploads/uploads.module.js';
import { DeviceTokenRepository } from './data/device-token.repository.js';
import { MeQuery } from './data/me.query.js';
import { NotificationSettingRepository } from './data/notification-setting.repository.js';
import { ProfileRepository } from './data/profile.repository.js';
import { UserQuery } from './data/user.query.js';
import { AuthAdmin } from './domain/auth-admin.js';
import { MeController } from './http/me.controller.js';
import { UsersController } from './http/users.controller.js';
import { SupabaseAuthAdmin } from './infra/supabase-auth-admin.js';
import { UsersService } from './users.service.js';

/**
 * Imports `ParticipantsModule` for account deletion (me.md § DELETE /me) and
 * `NotificationsModule` for `POST /me/password-changed`; nothing imports this
 * one.
 */
@Module({
  imports: [UploadsModule, ParticipantsModule, NotificationsModule],
  controllers: [MeController, UsersController],
  providers: [
    UsersService,
    ProfileRepository,
    MeQuery,
    UserQuery,
    DeviceTokenRepository,
    NotificationSettingRepository,
    { provide: AuthAdmin, useClass: SupabaseAuthAdmin },
  ],
})
export class UsersModule {}

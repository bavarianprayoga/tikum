import { Module } from '@nestjs/common';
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

/** Imports `ParticipantsModule` for account deletion (me.md § DELETE /me); nothing imports this one. */
@Module({
  imports: [UploadsModule, ParticipantsModule],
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

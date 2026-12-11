import { Module } from '@nestjs/common';
import { ThrottlerModule } from '@nestjs/throttler';
import { NotificationsModule } from '../notifications/notifications.module.js';
import { ParticipantsModule } from '../participants/participants.module.js';
import { SessionsModule } from '../sessions/sessions.module.js';
import { UploadsModule } from '../uploads/uploads.module.js';
import { AccountQuery } from './data/account.query.js';
import { DeviceTokenRepository } from './data/device-token.repository.js';
import { MeQuery } from './data/me.query.js';
import { NotificationSettingRepository } from './data/notification-setting.repository.js';
import { ProfileRepository } from './data/profile.repository.js';
import { UserQuery } from './data/user.query.js';
import { AuthAdmin } from './domain/auth-admin.js';
import { AccountsController } from './http/accounts.controller.js';
import { MeController } from './http/me.controller.js';
import { UsersController } from './http/users.controller.js';
import { SupabaseAuthAdmin } from './infra/supabase-auth-admin.js';
import { UsersService } from './users.service.js';

/**
 * Imports `ParticipantsModule` for account deletion (me.md § DELETE /me),
 * `NotificationsModule` for `POST /me/password-changed` and `SessionsModule`
 * for `GET /users/{id}/sessions`; `SafetyModule` imports this one for
 * report decisions. The throttler limits `POST /accounts/lookup` to 30
 * requests a minute per client address, the only route with
 * `ThrottlerGuard`.
 */
@Module({
  imports: [
    UploadsModule,
    ParticipantsModule,
    NotificationsModule,
    SessionsModule,
    ThrottlerModule.forRoot([{ ttl: 60_000, limit: 30 }]),
  ],
  controllers: [MeController, UsersController, AccountsController],
  providers: [
    UsersService,
    ProfileRepository,
    MeQuery,
    UserQuery,
    DeviceTokenRepository,
    NotificationSettingRepository,
    AccountQuery,
    { provide: AuthAdmin, useClass: SupabaseAuthAdmin },
  ],
  // Report decisions suspend and ban accounts (social.md § Reviewing reports).
  exports: [UsersService],
})
export class UsersModule {}

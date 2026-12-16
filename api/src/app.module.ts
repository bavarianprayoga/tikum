import { Module } from '@nestjs/common';
import { ConfigModule } from '@nestjs/config';
import { APP_FILTER, APP_PIPE } from '@nestjs/core';
import { ThrottlerModule } from '@nestjs/throttler';
import { AppController } from './app.controller.js';
import { AppService } from './app.service.js';
import { AuthModule } from './auth/auth.module.js';
import { ChatsModule } from './chats/chats.module.js';
import { AllExceptionsFilter } from './common/exception.filter.js';
import { validationPipe } from './common/validation.js';
import { envSchema } from './config/env.js';
import { DatabaseModule } from './database/database.module.js';
import { FriendsModule } from './friends/friends.module.js';
import { HomeModule } from './home/home.module.js';
import { NotificationsModule } from './notifications/notifications.module.js';
import { ParticipantsModule } from './participants/participants.module.js';
import { ReferenceModule } from './reference/reference.module.js';
import { SafetyModule } from './safety/safety.module.js';
import { SessionsModule } from './sessions/sessions.module.js';
import { UploadsController } from './uploads/http/uploads.controller.js';
import { UploadsModule } from './uploads/uploads.module.js';
import { UsersModule } from './users/users.module.js';

@Module({
  imports: [
    // Node loads .env (`nest start --env-file .env`); ConfigModule only validates process.env.
    ConfigModule.forRoot({
      isGlobal: true,
      ignoreEnvFile: true,
      validationSchema: envSchema,
    }),
    DatabaseModule,
    AuthModule,
    // Only routes with `ThrottlerGuard` are limited. The default, 30 requests
    // a minute per client address, is `POST /accounts/lookup`'s; the Places
    // routes override it per user (PlacesController).
    ThrottlerModule.forRoot([{ ttl: 60_000, limit: 30 }]),
    // Before UsersModule: GET /users/suggestions registers ahead of GET /users/:id.
    FriendsModule,
    UsersModule,
    ReferenceModule,
    UploadsModule,
    SessionsModule,
    HomeModule,
    ParticipantsModule,
    NotificationsModule,
    SafetyModule,
    ChatsModule,
  ],
  // POST /uploads authorises against the modules that own the targets
  // (sessions, chats), which import UploadsModule.
  controllers: [AppController, UploadsController],
  providers: [
    AppService,
    { provide: APP_PIPE, useValue: validationPipe },
    { provide: APP_FILTER, useClass: AllExceptionsFilter },
  ],
})
export class AppModule {}

// _____________________________
// / may this slop held it's own \
// | weight atleast until thesis |
// \ defence                     /
// -----------------------------
//        \   ^__^
//         \  (oo)\_______
//            (__)\       )\/\
//                ||----w |
//                ||     ||

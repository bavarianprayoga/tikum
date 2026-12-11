import { Module } from '@nestjs/common';
import { ChatsModule } from '../chats/chats.module.js';
import { FriendsModule } from '../friends/friends.module.js';
import { NotificationsModule } from '../notifications/notifications.module.js';
import { SessionsModule } from '../sessions/sessions.module.js';
import { UploadsModule } from '../uploads/uploads.module.js';
import { UsersModule } from '../users/users.module.js';
import { BlockQuery } from './data/block.query.js';
import { BlockRepository } from './data/block.repository.js';
import { ReportRepository } from './data/report.repository.js';
import {
  BlocksController,
  ReportsController,
} from './http/safety.controller.js';
import { SafetyService } from './safety.service.js';

/**
 * `/blocks` and `/reports` (architecture.md § Module layout). Imports
 * `FriendsModule` to delete the pair's friendship on a block,
 * `SessionsModule` for session visibility and removals, `ChatsModule` to
 * remove a message, `UsersModule` to suspend and ban, and
 * `NotificationsModule` for the review's notices; none imports this one.
 */
@Module({
  imports: [
    FriendsModule,
    SessionsModule,
    ChatsModule,
    UsersModule,
    UploadsModule,
    NotificationsModule,
  ],
  controllers: [BlocksController, ReportsController],
  providers: [SafetyService, BlockRepository, BlockQuery, ReportRepository],
})
export class SafetyModule {}

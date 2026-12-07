import { Module } from '@nestjs/common';
import { FriendsModule } from '../friends/friends.module.js';
import { NotificationsModule } from '../notifications/notifications.module.js';
import { SessionsModule } from '../sessions/sessions.module.js';
import { UploadsModule } from '../uploads/uploads.module.js';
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
 * `SessionsModule` for session visibility, and `NotificationsModule` for the
 * reviewed report's notice; none imports this one.
 */
@Module({
  imports: [FriendsModule, SessionsModule, UploadsModule, NotificationsModule],
  controllers: [BlocksController, ReportsController],
  providers: [SafetyService, BlockRepository, BlockQuery, ReportRepository],
})
export class SafetyModule {}

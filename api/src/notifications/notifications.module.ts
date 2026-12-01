import { Module } from '@nestjs/common';
import { JobsModule } from '../jobs/jobs.module.js';
import { UploadsModule } from '../uploads/uploads.module.js';
import { NotificationQuery } from './data/notification.query.js';
import { NotificationRepository } from './data/notification.repository.js';
import { NotificationFactory } from './domain/notification-factory.js';
import { PushSender } from './domain/push.js';
import { NotificationsController } from './http/notifications.controller.js';
import { FirebasePushSender } from './infra/firebase-push-sender.js';
import { NotificationsService } from './notifications.service.js';

/**
 * The feed, the one insert path, and push delivery (architecture.md §
 * Module layout).
 */
@Module({
  // Never a feature module: sessions, participants, friends and chats import
  // this one. JobsModule enqueues delivery and runs its worker.
  imports: [UploadsModule, JobsModule],
  controllers: [NotificationsController],
  providers: [
    NotificationsService,
    NotificationRepository,
    NotificationQuery,
    NotificationFactory,
    { provide: PushSender, useClass: FirebasePushSender },
  ],
  // Sessions, participants and friends notify in their own transactions;
  // chats send their messages' pushes through `push`.
  exports: [NotificationsService],
})
export class NotificationsModule {}

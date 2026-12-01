import { Module } from '@nestjs/common';
import { UploadsModule } from '../uploads/uploads.module.js';
import { NotificationQuery } from './data/notification.query.js';
import { NotificationRepository } from './data/notification.repository.js';
import { NotificationFactory } from './domain/notification-factory.js';
import { NotificationsController } from './http/notifications.controller.js';
import { NotificationsService } from './notifications.service.js';

/** The feed and the one insert path (architecture.md § Module layout). */
@Module({
  // Never a feature module: sessions and participants import this one.
  imports: [UploadsModule],
  controllers: [NotificationsController],
  providers: [
    NotificationsService,
    NotificationRepository,
    NotificationQuery,
    NotificationFactory,
  ],
  // Sessions (and later participants, chats, friends) notify in their own transactions.
  exports: [NotificationsService],
})
export class NotificationsModule {}

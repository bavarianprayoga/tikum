import { Module } from '@nestjs/common';
import { NotificationRepository } from './data/notification.repository.js';
import { NotificationFactory } from './domain/notification-factory.js';
import { NotificationsService } from './notifications.service.js';

@Module({
  providers: [
    NotificationsService,
    NotificationRepository,
    NotificationFactory,
  ],
  // Sessions (and later participants, chats, friends) notify in their own transactions.
  exports: [NotificationsService],
})
export class NotificationsModule {}

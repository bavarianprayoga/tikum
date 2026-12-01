import { Module } from '@nestjs/common';
import { NotificationsModule } from '../notifications/notifications.module.js';
import { UploadsModule } from '../uploads/uploads.module.js';
import { FriendshipQuery } from './data/friendship.query.js';
import { FriendshipRepository } from './data/friendship.repository.js';
import {
  FriendsController,
  SuggestionsController,
} from './http/friends.controller.js';
import { FriendsService } from './friends.service.js';

/** `/friends` and `/users/suggestions` (architecture.md § Module layout). */
@Module({
  imports: [NotificationsModule, UploadsModule],
  controllers: [FriendsController, SuggestionsController],
  providers: [FriendsService, FriendshipRepository, FriendshipQuery],
  // Participants check accepted friendships (friend_only, invitations).
  exports: [FriendshipRepository],
})
export class FriendsModule {}

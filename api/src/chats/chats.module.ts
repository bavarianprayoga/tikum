import { Module } from '@nestjs/common';
import { FriendsModule } from '../friends/friends.module.js';
import { UploadsModule } from '../uploads/uploads.module.js';
import { ChatQuery } from './data/chat.query.js';
import { ChatRoomRepository } from './data/chat-room.repository.js';
import { MessageRepository } from './data/message.repository.js';
import { ChatsController } from './http/chats.controller.js';
import { ChatsService } from './chats.service.js';

/**
 * Rooms, members, messages and message requests (architecture.md § Module
 * layout). Imports `FriendsModule` for the accepted-friendship checks of
 * groups; nothing imports this one. `MeQuery` reuses the list predicates
 * of `chat.query.ts` as plain functions.
 */
@Module({
  imports: [FriendsModule, UploadsModule],
  controllers: [ChatsController],
  providers: [ChatsService, ChatRoomRepository, MessageRepository, ChatQuery],
})
export class ChatsModule {}

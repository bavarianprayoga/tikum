import { Module } from '@nestjs/common';
import { FriendsModule } from '../friends/friends.module.js';
import { NotificationsModule } from '../notifications/notifications.module.js';
import { SessionsModule } from '../sessions/sessions.module.js';
import { UploadsModule } from '../uploads/uploads.module.js';
import { JoinRequestRepository } from './data/join-request.repository.js';
import { ParticipantQuery } from './data/participant.query.js';
import { ParticipationRepository } from './data/participation.repository.js';
import { InvitationsController } from './http/invitations.controller.js';
import { ParticipantsController } from './http/participants.controller.js';
import { ParticipantsService } from './participants.service.js';

/**
 * Join, leave, requests, attendance, invitations (architecture.md § Module
 * layout). `InvitationRepository` comes from `SessionsModule`, which
 * reschedules write invitations through too.
 */
@Module({
  imports: [SessionsModule, FriendsModule, NotificationsModule, UploadsModule],
  controllers: [ParticipantsController, InvitationsController],
  providers: [
    ParticipantsService,
    ParticipationRepository,
    JoinRequestRepository,
    ParticipantQuery,
  ],
  // Account deletion leaves the user's sessions through the service (me.md § DELETE /me).
  exports: [ParticipantsService],
})
export class ParticipantsModule {}

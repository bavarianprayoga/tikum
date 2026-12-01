import { Module } from '@nestjs/common';
import { FriendsModule } from '../friends/friends.module.js';
import { NotificationsModule } from '../notifications/notifications.module.js';
import { SessionsModule } from '../sessions/sessions.module.js';
import { UploadsModule } from '../uploads/uploads.module.js';
import { InvitationRepository } from './data/invitation.repository.js';
import { ParticipantQuery } from './data/participant.query.js';
import { ParticipationRepository } from './data/participation.repository.js';
import { InvitationsController } from './http/invitations.controller.js';
import { ParticipantsController } from './http/participants.controller.js';
import { ParticipantsService } from './participants.service.js';

/** Join, leave, requests, attendance, invitations (architecture.md § Module layout). */
@Module({
  imports: [SessionsModule, FriendsModule, NotificationsModule, UploadsModule],
  controllers: [ParticipantsController, InvitationsController],
  providers: [
    ParticipantsService,
    ParticipationRepository,
    InvitationRepository,
    ParticipantQuery,
  ],
})
export class ParticipantsModule {}

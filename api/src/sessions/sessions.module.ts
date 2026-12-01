import { Module } from '@nestjs/common';
import { JobsModule } from '../jobs/jobs.module.js';
import { NotificationsModule } from '../notifications/notifications.module.js';
import { InvitationRepository } from '../participants/data/invitation.repository.js';
import { ReferenceModule } from '../reference/reference.module.js';
import { UploadsModule } from '../uploads/uploads.module.js';
import { SessionSearchQuery } from './data/session-search.query.js';
import { SessionQuery } from './data/session.query.js';
import { SessionRepository } from './data/session.repository.js';
import { MySessionsController } from './http/my-sessions.controller.js';
import { SessionsController } from './http/sessions.controller.js';
import { SessionJobsService } from './session-jobs.service.js';
import { SessionsService } from './sessions.service.js';

@Module({
  imports: [ReferenceModule, UploadsModule, JobsModule, NotificationsModule],
  controllers: [SessionsController, MySessionsController],
  providers: [
    SessionsService,
    SessionJobsService,
    SessionRepository,
    SessionQuery,
    SessionSearchQuery,
    InvitationRepository,
  ],
  // Participants lock and read sessions through the service and the
  // repository, and Home reads its sections through the query
  // (architecture.md § Module layout). Invitations are written by both
  // modules: friend invitations by participants, reschedule invitations
  // here.
  exports: [
    SessionsService,
    SessionRepository,
    SessionQuery,
    InvitationRepository,
  ],
})
export class SessionsModule {}

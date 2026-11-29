import { Module } from '@nestjs/common';
import { ReferenceModule } from '../reference/reference.module.js';
import { UploadsModule } from '../uploads/uploads.module.js';
import { SessionQuery } from './data/session.query.js';
import { SessionRepository } from './data/session.repository.js';
import { MySessionsController } from './http/my-sessions.controller.js';
import { SessionsController } from './http/sessions.controller.js';
import { SessionsService } from './sessions.service.js';

@Module({
  imports: [ReferenceModule, UploadsModule],
  controllers: [SessionsController, MySessionsController],
  providers: [SessionsService, SessionRepository, SessionQuery],
  exports: [SessionsService],
})
export class SessionsModule {}

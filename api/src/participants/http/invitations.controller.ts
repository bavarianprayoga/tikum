import { Body, Controller, Param, Patch } from '@nestjs/common';
import { ApiOkResponse } from '@nestjs/swagger';
import { uuidSchema } from '../../common/validation.js';
import { CurrentUser, type AuthUser } from '../../auth/auth.decorators.js';
import {
  presentSession,
  sessionSchema,
} from '../../sessions/http/session.presenter.js';
import { UploadsService } from '../../uploads/uploads.service.js';
import { ParticipantsService } from '../participants.service.js';
import {
  respondToInvitationSchema,
  type RespondToInvitationBody,
} from './participant.schemas.js';

/** `PATCH /invitations/{id}` (docs/backend/api/participation.md, UC-03). */
@Controller('invitations')
export class InvitationsController {
  constructor(
    private readonly participants: ParticipantsService,
    private readonly uploads: UploadsService,
  ) {}

  @Patch(':id')
  @ApiOkResponse({ standardSchema: sessionSchema })
  async respond(
    @CurrentUser() user: AuthUser,
    @Param('id', { schema: uuidSchema }) id: string,
    @Body({ schema: respondToInvitationSchema }) body: RespondToInvitationBody,
  ) {
    const session = await this.participants.respond(user.id, id, body.status);
    return presentSession(session, this.uploads);
  }
}

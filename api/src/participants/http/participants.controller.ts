import {
  Body,
  Controller,
  Get,
  HttpCode,
  Param,
  Patch,
  Post,
  Put,
} from '@nestjs/common';
import { CurrentUser, type AuthUser } from '../../auth/auth.decorators.js';
import {
  presentInvitation,
  presentSession,
} from '../../sessions/http/session.presenter.js';
import { sessionIdParamSchema } from '../../sessions/http/session.schemas.js';
import { UploadsService } from '../../uploads/uploads.service.js';
import { presentProfileSummary } from '../../users/http/profile-summary.presenter.js';
import { ParticipantsService } from '../participants.service.js';
import { presentParticipant } from './participant.presenter.js';
import {
  decideRequestSchema,
  inviteSchema,
  recordAttendanceSchema,
  userIdParamSchema,
  type DecideRequestBody,
  type InviteBody,
  type RecordAttendanceBody,
} from './participant.schemas.js';

/** docs/backend/api/participation.md: the routes under `/sessions/{id}`. */
@Controller('sessions/:id')
export class ParticipantsController {
  constructor(
    private readonly participants: ParticipantsService,
    private readonly uploads: UploadsService,
  ) {}

  @Post('join')
  @HttpCode(200)
  async join(
    @CurrentUser() user: AuthUser,
    @Param('id', { schema: sessionIdParamSchema }) id: string,
  ) {
    const session = await this.participants.join(user.id, id);
    return presentSession(session, this.uploads);
  }

  @Post('leave')
  @HttpCode(200)
  async leave(
    @CurrentUser() user: AuthUser,
    @Param('id', { schema: sessionIdParamSchema }) id: string,
  ) {
    const session = await this.participants.leave(user.id, id);
    return presentSession(session, this.uploads);
  }

  @Get('participants')
  async list(
    @CurrentUser() user: AuthUser,
    @Param('id', { schema: sessionIdParamSchema }) id: string,
  ) {
    const { session, joined, requests, invited } = await this.participants.list(
      user.id,
      id,
    );
    const host = presentProfileSummary(session.host!, this.uploads);
    return {
      joined: joined.map((p) => presentParticipant(p, this.uploads)),
      requests: requests.map((p) => presentParticipant(p, this.uploads)),
      invited: invited.map((i) => ({
        invitation: presentInvitation(i, session.confirmation_deadline, host),
        user: presentProfileSummary(
          {
            id: i.user_id,
            username: i.username,
            name: i.name,
            photo_path: i.photo_path,
            is_friend: i.is_friend,
          },
          this.uploads,
        ),
      })),
      reserved_slots: session.reserved_slots,
      max_participants: session.max_participants,
      joined_count: session.joined_count,
    };
  }

  @Patch('participants/:user_id')
  async decide(
    @CurrentUser() user: AuthUser,
    @Param('id', { schema: sessionIdParamSchema }) id: string,
    @Param('user_id', { schema: userIdParamSchema }) userId: string,
    @Body({ schema: decideRequestSchema }) body: DecideRequestBody,
  ) {
    const participant = await this.participants.decide(
      user.id,
      id,
      userId,
      body.status,
    );
    return presentParticipant(participant, this.uploads);
  }

  @Put('attendance')
  async recordAttendance(
    @CurrentUser() user: AuthUser,
    @Param('id', { schema: sessionIdParamSchema }) id: string,
    @Body({ schema: recordAttendanceSchema }) body: RecordAttendanceBody,
  ) {
    const items = await this.participants.recordAttendance(
      user.id,
      id,
      body.attendance,
    );
    return { items: items.map((p) => presentParticipant(p, this.uploads)) };
  }

  @Post('invitations')
  async invite(
    @CurrentUser() user: AuthUser,
    @Param('id', { schema: sessionIdParamSchema }) id: string,
    @Body({ schema: inviteSchema }) body: InviteBody,
  ) {
    const { session, invitations } = await this.participants.invite(
      user.id,
      id,
      body.user_ids,
    );
    const host = presentProfileSummary(session.host!, this.uploads);
    return {
      items: invitations.map((i) =>
        presentInvitation(i, session.confirmation_deadline, host),
      ),
    };
  }
}

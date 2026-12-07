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
import { ApiBody, ApiCreatedResponse, ApiOkResponse } from '@nestjs/swagger';
import type { z } from 'zod';
import { CurrentUser, type AuthUser } from '../../auth/auth.decorators.js';
import {
  presentInvitation,
  presentSession,
  sessionSchema,
} from '../../sessions/http/session.presenter.js';
import { sessionIdParamSchema } from '../../sessions/http/session.schemas.js';
import { UploadsService } from '../../uploads/uploads.service.js';
import { presentProfileSummary } from '../../users/http/profile-summary.presenter.js';
import { ParticipantsService } from '../participants.service.js';
import {
  participantSchema,
  presentParticipant,
} from './participant.presenter.js';
import {
  attendanceResponseSchema,
  decideRequestSchema,
  invitationsResponseSchema,
  inviteSchema,
  leaveSessionSchema,
  participantsResponseSchema,
  recordAttendanceSchema,
  userIdParamSchema,
  type DecideRequestBody,
  type InviteBody,
  type LeaveSessionBody,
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
  @ApiOkResponse({ standardSchema: sessionSchema })
  async join(
    @CurrentUser() user: AuthUser,
    @Param('id', { schema: sessionIdParamSchema }) id: string,
  ) {
    const session = await this.participants.join(user.id, id);
    return presentSession(session, this.uploads);
  }

  @Post('leave')
  @HttpCode(200)
  @ApiBody({ required: false })
  @ApiOkResponse({ standardSchema: sessionSchema })
  async leave(
    @CurrentUser() user: AuthUser,
    @Param('id', { schema: sessionIdParamSchema }) id: string,
    @Body({ schema: leaveSessionSchema }) body: LeaveSessionBody,
  ) {
    const session = await this.participants.leave(user.id, id, body?.reason);
    return presentSession(session, this.uploads);
  }

  @Get('participants')
  @ApiOkResponse({ standardSchema: participantsResponseSchema })
  async list(
    @CurrentUser() user: AuthUser,
    @Param('id', { schema: sessionIdParamSchema }) id: string,
  ): Promise<z.infer<typeof participantsResponseSchema>> {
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
      joined_count: session.joined_count!,
    };
  }

  @Patch('participants/:user_id')
  @ApiOkResponse({ standardSchema: participantSchema })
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
  @ApiOkResponse({ standardSchema: attendanceResponseSchema })
  async recordAttendance(
    @CurrentUser() user: AuthUser,
    @Param('id', { schema: sessionIdParamSchema }) id: string,
    @Body({ schema: recordAttendanceSchema }) body: RecordAttendanceBody,
  ): Promise<z.infer<typeof attendanceResponseSchema>> {
    const items = await this.participants.recordAttendance(
      user.id,
      id,
      body.attendance,
    );
    return { items: items.map((p) => presentParticipant(p, this.uploads)) };
  }

  @Post('invitations')
  @ApiCreatedResponse({ standardSchema: invitationsResponseSchema })
  async invite(
    @CurrentUser() user: AuthUser,
    @Param('id', { schema: sessionIdParamSchema }) id: string,
    @Body({ schema: inviteSchema }) body: InviteBody,
  ): Promise<z.infer<typeof invitationsResponseSchema>> {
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

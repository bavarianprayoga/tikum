import {
  Body,
  Controller,
  Delete,
  Get,
  HttpCode,
  Param,
  Patch,
  Post,
  Query,
} from '@nestjs/common';
import { CurrentUser, type AuthUser } from '../../auth/auth.decorators.js';
import { UploadsService } from '../../uploads/uploads.service.js';
import type { SessionPatch } from '../domain/session.js';
import { SessionsService } from '../sessions.service.js';
import { presentSession } from './session.presenter.js';
import {
  cancelSessionSchema,
  createSessionSchema,
  getSessionQuerySchema,
  sessionIdParamSchema,
  updateSessionSchema,
  type CancelSessionBody,
  type CreateSessionBody,
  type GetSessionQuery,
  type UpdateSessionBody,
} from './session.schemas.js';

/** Request fields → domain fields; omitted fields stay `undefined`. */
function toPatch(body: Omit<UpdateSessionBody, 'status'>): SessionPatch {
  return {
    name: body.name,
    description: body.description,
    categoryId: body.category_id,
    customCategory: body.custom_category,
    coverPhotoPath: body.cover_photo_path,
    startTime: body.start_time,
    endTime: body.end_time,
    confirmationDeadline: body.confirmation_deadline,
    placeId: body.place_id,
    placeName: body.place_name,
    address: body.address,
    location: body.location,
    locationNote: body.location_note,
    areaId: body.area_id,
    feeType: body.fee_type,
    feeAmount: body.fee_amount,
    minParticipants: body.min_participants,
    maxParticipants: body.max_participants,
    reservedSlots: body.reserved_slots,
    privacy: body.privacy,
    autoCancel: body.auto_cancel,
  };
}

/** docs/backend/api/sessions.md */
@Controller('sessions')
export class SessionsController {
  constructor(
    private readonly sessions: SessionsService,
    private readonly uploads: UploadsService,
  ) {}

  @Post()
  async create(
    @CurrentUser() user: AuthUser,
    @Body({ schema: createSessionSchema }) body: CreateSessionBody,
  ) {
    const { status, ...fields } = body;
    const session = await this.sessions.create(
      user.id,
      status,
      toPatch(fields),
    );
    return presentSession(session, this.uploads);
  }

  @Get(':id')
  async get(
    @CurrentUser() user: AuthUser,
    @Param('id', { schema: sessionIdParamSchema }) id: string,
    @Query({ schema: getSessionQuerySchema }) query: GetSessionQuery,
  ) {
    const origin =
      query.lat !== undefined && query.lng !== undefined
        ? { lat: query.lat, lng: query.lng }
        : null;
    const session = await this.sessions.get({ userId: user.id, origin }, id);
    return presentSession(session, this.uploads);
  }

  @Patch(':id')
  async update(
    @CurrentUser() user: AuthUser,
    @Param('id', { schema: sessionIdParamSchema }) id: string,
    @Body({ schema: updateSessionSchema }) body: UpdateSessionBody,
  ) {
    const { status, ...fields } = body;
    const session = await this.sessions.update(user.id, id, {
      ...toPatch(fields),
      status,
    });
    return presentSession(session, this.uploads);
  }

  @Delete(':id')
  @HttpCode(204)
  async delete(
    @CurrentUser() user: AuthUser,
    @Param('id', { schema: sessionIdParamSchema }) id: string,
  ): Promise<void> {
    await this.sessions.delete(user.id, id);
  }

  @Post(':id/cancel')
  @HttpCode(200)
  async cancel(
    @CurrentUser() user: AuthUser,
    @Param('id', { schema: sessionIdParamSchema }) id: string,
    @Body({ schema: cancelSessionSchema }) body: CancelSessionBody,
  ) {
    const session = await this.sessions.cancel(user.id, id, body.reason);
    return presentSession(session, this.uploads);
  }
}

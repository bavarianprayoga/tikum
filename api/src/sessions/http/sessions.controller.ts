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
  Res,
} from '@nestjs/common';
import { ApiCreatedResponse, ApiOkResponse } from '@nestjs/swagger';
import type { Response } from 'express';
import type { z } from 'zod';
import { CurrentUser, type AuthUser } from '../../auth/auth.decorators.js';
import { UploadsService } from '../../uploads/uploads.service.js';
import type { SessionPatch } from '../domain/session.js';
import { SessionsService } from '../sessions.service.js';
import { presentSession, sessionSchema } from './session.presenter.js';
import {
  cancelSessionSchema,
  createSessionSchema,
  getSessionQuerySchema,
  rescheduleSessionSchema,
  searchSessionsQuerySchema,
  searchSessionsResponseSchema,
  sessionIdParamSchema,
  updateSessionSchema,
  type CancelSessionBody,
  type CreateSessionBody,
  type GetSessionQuery,
  type RescheduleSessionBody,
  type SearchSessionsQuery,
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
  @ApiCreatedResponse({ standardSchema: sessionSchema })
  @ApiOkResponse({ standardSchema: sessionSchema })
  async create(
    @CurrentUser() user: AuthUser,
    @Body({ schema: createSessionSchema }) body: CreateSessionBody,
    @Res({ passthrough: true }) res: Response,
  ) {
    const { id, status, ...fields } = body;
    const { session, created } = await this.sessions.create(
      user.id,
      id,
      status,
      toPatch(fields),
    );
    res.status(created ? 201 : 200);
    return presentSession(session, this.uploads);
  }

  @Get()
  @ApiOkResponse({ standardSchema: searchSessionsResponseSchema })
  async search(
    @CurrentUser() user: AuthUser,
    @Query({ schema: searchSessionsQuerySchema }) query: SearchSessionsQuery,
  ): Promise<z.infer<typeof searchSessionsResponseSchema>> {
    const origin =
      query.lat !== undefined && query.lng !== undefined
        ? { lat: query.lat, lng: query.lng }
        : null;
    const { items, total } = await this.sessions.search(
      { userId: user.id, origin },
      {
        q: query.q,
        categoryIds: query.category_id,
        districtCodes: query.district_code,
        date: query.date,
        timeFrom: query.time_from,
        timeTo: query.time_to,
        maxDistanceKm: query.max_distance_km,
        feeMin: query.fee_min,
        feeMax: query.fee_max,
        hasSlots: query.has_slots === true,
        sort: query.sort,
      },
      { offset: query.offset, limit: query.limit },
    );
    return {
      items: items.map((s) => presentSession(s, this.uploads)),
      total,
    };
  }

  @Get(':id')
  @ApiOkResponse({ standardSchema: sessionSchema })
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
  @ApiOkResponse({ standardSchema: sessionSchema })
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
  @ApiOkResponse({ standardSchema: sessionSchema })
  async cancel(
    @CurrentUser() user: AuthUser,
    @Param('id', { schema: sessionIdParamSchema }) id: string,
    @Body({ schema: cancelSessionSchema }) body: CancelSessionBody,
  ) {
    const session = await this.sessions.cancel(user.id, id, body.reason);
    return presentSession(session, this.uploads);
  }

  @Post(':id/reschedule')
  @ApiCreatedResponse({ standardSchema: sessionSchema })
  async reschedule(
    @CurrentUser() user: AuthUser,
    @Param('id', { schema: sessionIdParamSchema }) id: string,
    @Body({ schema: rescheduleSessionSchema }) body: RescheduleSessionBody,
  ) {
    const session = await this.sessions.reschedule(user.id, id, toPatch(body));
    return presentSession(session, this.uploads);
  }
}

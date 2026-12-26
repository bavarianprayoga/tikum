import {
  Body,
  Controller,
  Delete,
  Get,
  HttpCode,
  Param,
  Post,
  Query,
  Res,
} from '@nestjs/common';
import { ApiCreatedResponse, ApiOkResponse } from '@nestjs/swagger';
import type { Response } from 'express';
import type { z } from 'zod';
import { CurrentUser, type AuthUser } from '../../auth/auth.decorators.js';
import { uuidSchema } from '../../common/validation.js';
import { UploadsService } from '../../uploads/uploads.service.js';
import type { ReportTarget } from '../domain/report.js';
import { SafetyService } from '../safety.service.js';
import {
  blockSchema,
  presentBlock,
  presentReport,
  reportSchema,
} from './safety.presenter.js';
import {
  blockUserSchema,
  createReportSchema,
  listBlocksQuerySchema,
  listBlocksResponseSchema,
  type BlockUserBody,
  type CreateReportBody,
  type ListBlocksQuery,
} from './safety.schemas.js';

/** docs/backend/api/social.md: `/blocks`. */
@Controller('blocks')
export class BlocksController {
  constructor(
    private readonly safety: SafetyService,
    private readonly uploads: UploadsService,
  ) {}

  @Get()
  @ApiOkResponse({ standardSchema: listBlocksResponseSchema })
  async list(
    @CurrentUser() user: AuthUser,
    @Query({ schema: listBlocksQuerySchema }) query: ListBlocksQuery,
  ): Promise<z.infer<typeof listBlocksResponseSchema>> {
    const page = await this.safety.listBlocks(user.id, {
      cursor: query.cursor,
      limit: query.limit,
    });
    return {
      items: page.items.map((b) => presentBlock(b, this.uploads)),
      next_cursor: page.nextCursor,
    };
  }

  /** `201` for a new block, `200` when the caller had already blocked the user. */
  @Post()
  @ApiCreatedResponse({ standardSchema: blockSchema })
  @ApiOkResponse({ standardSchema: blockSchema })
  async block(
    @CurrentUser() user: AuthUser,
    @Body({ schema: blockUserSchema }) body: BlockUserBody,
    @Res({ passthrough: true }) res: Response,
  ) {
    const { block, created } = await this.safety.block(user.id, body.user_id);
    res.status(created ? 201 : 200);
    return presentBlock(block, this.uploads);
  }

  @Delete(':user_id')
  @HttpCode(204)
  async unblock(
    @CurrentUser() user: AuthUser,
    @Param('user_id', { schema: uuidSchema }) userId: string,
  ): Promise<void> {
    await this.safety.unblock(user.id, userId);
  }
}

/** docs/backend/api/social.md § POST /reports. */
@Controller('reports')
export class ReportsController {
  constructor(private readonly safety: SafetyService) {}

  /** `201` for a new report, `200` for the reporter's pending one of the same target. */
  @Post()
  @ApiCreatedResponse({ standardSchema: reportSchema })
  @ApiOkResponse({ standardSchema: reportSchema })
  async create(
    @CurrentUser() user: AuthUser,
    @Body({ schema: createReportSchema }) body: CreateReportBody,
    @Res({ passthrough: true }) res: Response,
  ) {
    const target: ReportTarget = body.message_id
      ? { type: 'message', id: body.message_id }
      : body.session_id
        ? { type: 'session', id: body.session_id }
        : { type: 'user', id: body.user_id! };
    const { report, created } = await this.safety.report(user.id, {
      target,
      reason: body.reason,
      details: body.details ?? null,
      hideSession: body.hide_session,
      blockUser: body.block_user,
    });
    res.status(created ? 201 : 200);
    return presentReport(report);
  }
}

import { Controller, Get, Query } from '@nestjs/common';
import { ApiOkResponse } from '@nestjs/swagger';
import type { z } from 'zod';
import { CurrentUser, type AuthUser } from '../../auth/auth.decorators.js';
import { presentDistrict } from '../../reference/http/area.presenter.js';
import { presentSession } from '../../sessions/http/session.presenter.js';
import { UploadsService } from '../../uploads/uploads.service.js';
import { HomeService } from '../home.service.js';
import {
  homeQuerySchema,
  homeResponseSchema,
  type GetHomeQuery,
} from './home.schemas.js';

/** `GET /home` (docs/backend/api/sessions.md § GET /home): the Home tab. */
@Controller('home')
export class HomeController {
  constructor(
    private readonly home: HomeService,
    private readonly uploads: UploadsService,
  ) {}

  @Get()
  @ApiOkResponse({ standardSchema: homeResponseSchema })
  async get(
    @CurrentUser() user: AuthUser,
    @Query({ schema: homeQuerySchema }) query: GetHomeQuery,
  ): Promise<z.infer<typeof homeResponseSchema>> {
    const origin =
      query.lat !== undefined && query.lng !== undefined
        ? { lat: query.lat, lng: query.lng }
        : null;
    const home = await this.home.get({ userId: user.id, origin });
    return {
      happening_now:
        home.happeningNow && presentSession(home.happeningNow, this.uploads),
      near_district: home.nearDistrict && presentDistrict(home.nearDistrict),
      sections: home.sections.map((section) => ({
        key: section.key,
        items: section.items.map((s) => presentSession(s, this.uploads)),
      })),
    };
  }
}

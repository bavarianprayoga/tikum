import { Controller, Get, Query } from '@nestjs/common';
import { CurrentUser, type AuthUser } from '../../auth/auth.decorators.js';
import { presentSession } from '../../sessions/http/session.presenter.js';
import { UploadsService } from '../../uploads/uploads.service.js';
import { HomeService } from '../home.service.js';
import { homeQuerySchema, type GetHomeQuery } from './home.schemas.js';

/** `GET /home` (docs/backend/api/sessions.md § GET /home): the Home tab. */
@Controller('home')
export class HomeController {
  constructor(
    private readonly home: HomeService,
    private readonly uploads: UploadsService,
  ) {}

  @Get()
  async get(
    @CurrentUser() user: AuthUser,
    @Query({ schema: homeQuerySchema }) query: GetHomeQuery,
  ) {
    const origin =
      query.lat !== undefined && query.lng !== undefined
        ? { lat: query.lat, lng: query.lng }
        : null;
    const home = await this.home.get({ userId: user.id, origin });
    return {
      happening_now:
        home.happeningNow && presentSession(home.happeningNow, this.uploads),
      sections: home.sections.map((section) => ({
        key: section.key,
        items: section.items.map((s) => presentSession(s, this.uploads)),
      })),
    };
  }
}

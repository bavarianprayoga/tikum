import { Controller, Get, Query } from '@nestjs/common';
import { ApiOkResponse } from '@nestjs/swagger';
import type { z } from 'zod';
import { AllowWithoutProfile } from '../../auth/auth.decorators.js';
import { ReferenceService } from '../reference.service.js';
import { presentDistrict, presentNearbyArea } from './area.presenter.js';
import {
  listDistrictsQuerySchema,
  listDistrictsResponseSchema,
  nearbyAreasQuerySchema,
  nearbyAreasResponseSchema,
  type ListDistrictsQuery,
  type NearbyAreasQuery,
} from './reference.schemas.js';

/** docs/backend/api/reference-data.md */
@Controller('areas')
export class AreasController {
  constructor(private readonly reference: ReferenceService) {}

  /** `POST /me` takes `home_district_code`, so onboarding lists districts before the profile exists. */
  @AllowWithoutProfile()
  @Get('districts')
  @ApiOkResponse({ standardSchema: listDistrictsResponseSchema })
  async listDistricts(
    @Query({ schema: listDistrictsQuerySchema }) query: ListDistrictsQuery,
  ): Promise<z.infer<typeof listDistrictsResponseSchema>> {
    const districts = await this.reference.listDistricts(query.q);
    return { items: districts.map(presentDistrict) };
  }

  @Get('nearby')
  @ApiOkResponse({ standardSchema: nearbyAreasResponseSchema })
  async nearby(
    @Query({ schema: nearbyAreasQuerySchema }) query: NearbyAreasQuery,
  ): Promise<z.infer<typeof nearbyAreasResponseSchema>> {
    const areas = await this.reference.nearbyAreas(
      { lat: query.lat, lng: query.lng },
      query.limit,
    );
    return { items: areas.map(presentNearbyArea) };
  }
}

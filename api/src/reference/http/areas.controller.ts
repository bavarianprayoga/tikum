import { Controller, Get, Query } from '@nestjs/common';
import { AllowWithoutProfile } from '../../auth/auth.decorators.js';
import { ReferenceService } from '../reference.service.js';
import { presentDistrict, presentNearbyArea } from './area.presenter.js';
import {
  listDistrictsQuerySchema,
  nearbyAreasQuerySchema,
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
  async listDistricts(
    @Query({ schema: listDistrictsQuerySchema }) query: ListDistrictsQuery,
  ) {
    const districts = await this.reference.listDistricts(query.q);
    return { items: districts.map(presentDistrict) };
  }

  @Get('nearby')
  async nearby(
    @Query({ schema: nearbyAreasQuerySchema }) query: NearbyAreasQuery,
  ) {
    const areas = await this.reference.nearbyAreas(
      { lat: query.lat, lng: query.lng },
      query.limit,
    );
    return { items: areas.map(presentNearbyArea) };
  }
}

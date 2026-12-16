import { Controller, Get, Param, Query, UseGuards } from '@nestjs/common';
import { ApiOkResponse } from '@nestjs/swagger';
import { Throttle, ThrottlerGuard } from '@nestjs/throttler';
import type { z } from 'zod';
import { CurrentUser, type AuthUser } from '../../auth/auth.decorators.js';
import { ReferenceService } from '../reference.service.js';
import { presentArea, presentNearbyArea } from './area.presenter.js';
import {
  autocompleteQuerySchema,
  autocompleteResponseSchema,
  placeIdParamSchema,
  placeQuerySchema,
  placeResponseSchema,
  reverseGeocodeQuerySchema,
  reverseGeocodeResponseSchema,
  type AutocompleteQuery,
  type PlaceQuery,
  type ReverseGeocodeQuery,
} from './reference.schemas.js';

/**
 * docs/backend/api/reference-data.md. The fixed routes are declared before
 * `:place_id`, which would otherwise capture `reverse-geocode`.
 * `ThrottlerGuard` limits each user per route and minute (§ Google usage and
 * cost); the global `JwtAuthGuard` runs first and sets `request.user`.
 */
@UseGuards(ThrottlerGuard)
@Throttle({ default: { ttl: 60_000, getTracker: (req) => req.user.id } })
@Controller('places')
export class PlacesController {
  constructor(private readonly reference: ReferenceService) {}

  @Get('autocomplete')
  @Throttle({ default: { limit: 60 } })
  @ApiOkResponse({ standardSchema: autocompleteResponseSchema })
  async autocomplete(
    @CurrentUser() user: AuthUser,
    @Query({ schema: autocompleteQuerySchema }) query: AutocompleteQuery,
  ): Promise<z.infer<typeof autocompleteResponseSchema>> {
    const suggestions = await this.reference.autocompletePlaces(
      user.id,
      query.q,
      query.session_token,
      query.lat !== undefined && query.lng !== undefined
        ? { lat: query.lat, lng: query.lng }
        : null,
    );
    return {
      items: suggestions.map((s) => ({
        place_id: s.placeId,
        primary_text: s.primaryText,
        secondary_text: s.secondaryText,
      })),
      // The app shows "powered by Google" under the results (Places API policies).
      attribution: 'powered_by_google',
    };
  }

  @Get('reverse-geocode')
  @Throttle({ default: { limit: 30 } })
  @ApiOkResponse({ standardSchema: reverseGeocodeResponseSchema })
  async reverseGeocode(
    @Query({ schema: reverseGeocodeQuerySchema }) query: ReverseGeocodeQuery,
  ): Promise<z.infer<typeof reverseGeocodeResponseSchema>> {
    const result = await this.reference.reverseGeocode({
      lat: query.lat,
      lng: query.lng,
    });
    return {
      address: result.address,
      area: result.area && presentArea(result.area),
      nearby_areas: result.nearbyAreas.map(presentNearbyArea),
    };
  }

  @Get(':place_id')
  @Throttle({ default: { limit: 20 } })
  @ApiOkResponse({ standardSchema: placeResponseSchema })
  async get(
    @Param('place_id', { schema: placeIdParamSchema }) placeId: string,
    @Query({ schema: placeQuerySchema }) query: PlaceQuery,
  ): Promise<z.infer<typeof placeResponseSchema>> {
    const { place, area, nearbyAreas } = await this.reference.getPlace(
      placeId,
      query.session_token ?? null,
    );
    return {
      place_id: place.placeId,
      name: place.name,
      address: place.address,
      location: place.location,
      google_maps_uri: place.googleMapsUri,
      area: area && presentArea(area),
      nearby_areas: nearbyAreas.map(presentNearbyArea),
    };
  }
}

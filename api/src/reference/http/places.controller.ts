import { Controller, Get, Param, Query } from '@nestjs/common';
import { CurrentUser, type AuthUser } from '../../auth/auth.decorators.js';
import { ReferenceService } from '../reference.service.js';
import { presentArea, presentNearbyArea } from './area.presenter.js';
import {
  autocompleteQuerySchema,
  placeIdParamSchema,
  placeQuerySchema,
  reverseGeocodeQuerySchema,
  type AutocompleteQuery,
  type PlaceQuery,
  type ReverseGeocodeQuery,
} from './reference.schemas.js';

/**
 * docs/backend/api/reference-data.md. The fixed routes are declared before
 * `:place_id`, which would otherwise capture `reverse-geocode`.
 */
@Controller('places')
export class PlacesController {
  constructor(private readonly reference: ReferenceService) {}

  @Get('autocomplete')
  async autocomplete(
    @CurrentUser() user: AuthUser,
    @Query({ schema: autocompleteQuerySchema }) query: AutocompleteQuery,
  ) {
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
      // The app shows "powered by Google" under the results (location resolver §9).
      attribution: 'powered_by_google',
    };
  }

  @Get('reverse-geocode')
  async reverseGeocode(
    @Query({ schema: reverseGeocodeQuerySchema }) query: ReverseGeocodeQuery,
  ) {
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
  async get(
    @Param('place_id', { schema: placeIdParamSchema }) placeId: string,
    @Query({ schema: placeQuerySchema }) query: PlaceQuery,
  ) {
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

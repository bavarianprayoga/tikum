import { DomainError } from '../../common/domain-error.js';
import type { AdministrativeAreas } from './area-matcher.js';

export interface LatLng {
  lat: number;
  lng: number;
}

export interface PlaceSuggestion {
  placeId: string;
  primaryText: string;
  secondaryText: string;
}

/** Where the provider puts a place, and its administrative areas. */
export interface PlaceLocation {
  location: LatLng;
  areas: AdministrativeAreas;
}

export interface PlaceDetails extends PlaceLocation {
  placeId: string;
  name: string;
  address: string;
  googleMapsUri: string;
}

export class PlaceNotFound extends DomainError {
  constructor() {
    super(404, 'NOT_FOUND', 'No place has this place_id');
  }
}

export class UpstreamUnavailable extends DomainError {
  constructor() {
    super(
      502,
      'UPSTREAM_UNAVAILABLE',
      'Google Places or Geocoding failed or timed out',
    );
  }
}

/**
 * Port to the place search behind the location picker (docs/backend/architecture.md
 * § Layers). Every operation throws `UpstreamUnavailable` when the provider
 * fails or times out. Its results other than place ids must not be stored.
 */
export abstract class PlacesProvider {
  /** Suggestions for `input`, in Indonesia, biased towards `bias` when given. */
  abstract autocomplete(
    input: string,
    sessionToken: string,
    bias: LatLng | null,
  ): Promise<PlaceSuggestion[]>;

  /**
   * Throws `PlaceNotFound` for an unknown or obsolete place id, or a place
   * without a location.
   */
  abstract details(
    placeId: string,
    sessionToken: string | null,
  ): Promise<PlaceDetails>;

  /**
   * `details` reduced to the location and areas, on the cheapest tier that
   * has them, to check a saved session's area. Throws `PlaceNotFound` like
   * `details`: for an unknown or obsolete place id, or a place without a
   * location.
   */
  abstract locate(placeId: string): Promise<PlaceLocation>;
}

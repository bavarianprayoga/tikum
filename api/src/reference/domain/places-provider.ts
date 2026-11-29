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

export interface PlaceDetails {
  placeId: string;
  name: string;
  address: string;
  location: LatLng;
  googleMapsUri: string;
  areas: AdministrativeAreas;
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
      'Google Places, Geocoding or OpenCage failed or timed out',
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

  /** Throws `PlaceNotFound` for an unknown or obsolete place id. */
  abstract details(
    placeId: string,
    sessionToken: string | null,
  ): Promise<PlaceDetails>;
}

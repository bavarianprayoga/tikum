import type { AdministrativeAreas } from './area-matcher.js';
import type { LatLng } from './places-provider.js';

export interface ReverseGeocodedAddress {
  address: string;
  areas: AdministrativeAreas;
}

/**
 * Port to reverse geocoding for a dropped pin (docs/backend/api/reference-data.md
 * § GET /places/reverse-geocode). The adapter is chosen by `REVERSE_GEOCODER`.
 * Throws `UpstreamUnavailable` when the provider fails or times out.
 */
export abstract class ReverseGeocoder {
  /** The address at `location`, or `null` where there is none (e.g. at sea). */
  abstract reverseGeocode(
    location: LatLng,
  ): Promise<ReverseGeocodedAddress | null>;
}

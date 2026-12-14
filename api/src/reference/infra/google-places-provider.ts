import { Inject, Injectable, Logger } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import type { AppConfigService } from '../../config/env.js';
import type { AdministrativeAreas } from '../domain/area-matcher.js';
import {
  PlaceNotFound,
  PlacesProvider,
  UpstreamUnavailable,
  type LatLng,
  type PlaceDetails,
  type PlaceLocation,
  type PlaceSuggestion,
} from '../domain/places-provider.js';
import type {
  ReverseGeocodedAddress,
  ReverseGeocoder,
} from '../domain/reverse-geocoder.js';

/** docs/backend/architecture.md § Side effects: each upstream call gets 3 s. */
const TIMEOUT_MS = 3000;
/** Radius of the autocomplete bias circle (docs/backend/api/reference-data.md). */
const BIAS_RADIUS_M = 30_000;
/**
 * Place Details fields. The mask decides the billing tier; never `*`
 * (Place Details (New) § Field masks).
 */
export const DETAILS_FIELD_MASK =
  'id,displayName,formattedAddress,shortFormattedAddress,addressComponents,location,googleMapsUri';
/**
 * `locate` fields: both bill as Place Details Essentials, where `displayName`
 * and `googleMapsUri` make `DETAILS_FIELD_MASK` Place Details Pro
 * (Place Details (New) § Field masks), or Place Details Enterprise +
 * Atmosphere when it ends an autocomplete session (Autocomplete (New) and
 * session pricing).
 */
export const LOCATION_FIELD_MASK = 'addressComponents,location';

// Response shapes of the documented REST APIs. JSON omits empty fields
// (proto3 JSON mapping), hence the optional arrays. Google also leaves out a
// suggestion's `secondaryText` ("Indonesia") and an address component's
// `types` (GOR Pinguin Bintaro's first component, "18, Blok"), observed
// 9 Dec 2026.

/** https://developers.google.com/maps/documentation/places/web-service/reference/rest/v1/places/autocomplete */
interface AutocompleteResponse {
  suggestions?: {
    placePrediction: {
      placeId: string;
      structuredFormat: {
        mainText: { text: string };
        secondaryText?: { text: string };
      };
    };
  }[];
}

/** https://developers.google.com/maps/documentation/places/web-service/reference/rest/v1/places */
interface PlaceResponse {
  id: string;
  displayName: { text: string };
  formattedAddress: string;
  addressComponents?: { longText: string; types?: string[] }[];
  location: { latitude: number; longitude: number };
  googleMapsUri: string;
}

type LocationResponse = Pick<PlaceResponse, 'addressComponents' | 'location'>;

/** https://developers.google.com/maps/documentation/geocoding/requests-reverse-geocoding */
interface GeocodeResponse {
  status: string;
  error_message?: string;
  results: {
    formatted_address: string;
    address_components: { long_name: string; types: string[] }[];
  }[];
}

/**
 * google.rpc.Status, the error body of Places API (New)
 * (https://google.aip.dev/193).
 */
interface ErrorResponse {
  error: { code: number; message: string; status: string };
}

interface UpstreamResponse {
  ok: boolean;
  status: number;
  body: string;
}

/** Levels 2–4 of an Indonesian address; RT, RW and street numbers are ignored. */
function administrativeAreas(
  components: readonly { name: string; types?: string[] }[],
): AdministrativeAreas {
  const level = (n: number) =>
    components.find((c) => c.types?.includes(`administrative_area_level_${n}`))
      ?.name ?? null;
  return { city: level(2), district: level(3), kelurahan: level(4) };
}

function placeLocation(place: LocationResponse): PlaceLocation {
  return {
    location: { lat: place.location.latitude, lng: place.location.longitude },
    areas: administrativeAreas(
      (place.addressComponents ?? []).map((c) => ({
        name: c.longText,
        types: c.types,
      })),
    ),
  };
}

/**
 * `PlacesProvider` on Places API (New) and `ReverseGeocoder` on the
 * Geocoding API, in Indonesian
 * (`id`), because area matching compares Indonesian names. The key travels
 * in `X-Goog-Api-Key` for Places and in the `key` query parameter for
 * Geocoding, so request URLs are never logged.
 */
@Injectable()
export class GooglePlacesProvider
  extends PlacesProvider
  implements ReverseGeocoder
{
  private readonly logger = new Logger(GooglePlacesProvider.name);
  private readonly apiKey: string;

  constructor(@Inject(ConfigService) config: AppConfigService) {
    super();
    this.apiKey = config.get('GOOGLE_MAPS_API_KEY', { infer: true });
  }

  async autocomplete(
    input: string,
    sessionToken: string,
    bias: LatLng | null,
  ): Promise<PlaceSuggestion[]> {
    const response = await this.send(
      'Places Autocomplete',
      'https://places.googleapis.com/v1/places:autocomplete',
      {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          'X-Goog-Api-Key': this.apiKey,
        },
        body: JSON.stringify({
          input,
          sessionToken,
          includedRegionCodes: ['id'],
          languageCode: 'id',
          ...(bias && {
            locationBias: {
              circle: {
                center: { latitude: bias.lat, longitude: bias.lng },
                radius: BIAS_RADIUS_M,
              },
            },
          }),
        }),
      },
    );
    if (!response.ok) this.failure('Places Autocomplete', response);
    const body = JSON.parse(response.body) as AutocompleteResponse;
    return (body.suggestions ?? []).map(({ placePrediction: p }) => ({
      placeId: p.placeId,
      primaryText: p.structuredFormat.mainText.text,
      secondaryText: p.structuredFormat.secondaryText?.text ?? '',
    }));
  }

  async details(
    placeId: string,
    sessionToken: string | null,
  ): Promise<PlaceDetails> {
    const place = JSON.parse(
      await this.placeDetails(placeId, sessionToken, DETAILS_FIELD_MASK),
    ) as PlaceResponse;
    return {
      placeId: place.id,
      name: place.displayName.text,
      address: place.formattedAddress,
      googleMapsUri: place.googleMapsUri,
      ...placeLocation(place),
    };
  }

  async locate(placeId: string): Promise<PlaceLocation> {
    const place = JSON.parse(
      await this.placeDetails(placeId, null, LOCATION_FIELD_MASK),
    ) as LocationResponse;
    return placeLocation(place);
  }

  /** The body of a Place Details answer with the fields of `mask`. */
  private async placeDetails(
    placeId: string,
    sessionToken: string | null,
    mask: string,
  ): Promise<string> {
    const params = new URLSearchParams({ languageCode: 'id' });
    if (sessionToken !== null) params.set('sessionToken', sessionToken);
    const response = await this.send(
      'Place Details',
      `https://places.googleapis.com/v1/places/${encodeURIComponent(placeId)}?${params}`,
      {
        headers: {
          'X-Goog-Api-Key': this.apiKey,
          'X-Goog-FieldMask': mask,
        },
      },
    );
    // 404 NOT_FOUND: the place id is obsolete (Places API: Place IDs).
    if (response.status === 404) throw new PlaceNotFound();
    // 400 INVALID_ARGUMENT "The provided Place ID: … is not valid": an id
    // Google never issued (observed 29 Nov 2026). That body carries no
    // ErrorInfo, so its message is matched. Every other 400, such as an
    // invalid key (ErrorInfo reason API_KEY_INVALID, observed 14 Dec 2026),
    // is a provider failure.
    if (
      response.status === 400 &&
      (JSON.parse(response.body) as ErrorResponse).error.message.startsWith(
        'The provided Place ID: ',
      )
    ) {
      throw new PlaceNotFound();
    }
    if (!response.ok) this.failure('Place Details', response);
    return response.body;
  }

  async reverseGeocode(
    location: LatLng,
  ): Promise<ReverseGeocodedAddress | null> {
    const params = new URLSearchParams({
      latlng: `${location.lat},${location.lng}`,
      language: 'id',
      key: this.apiKey,
    });
    const response = await this.send(
      'Geocoding',
      `https://maps.googleapis.com/maps/api/geocode/json?${params}`,
      {},
    );
    if (!response.ok) this.failure('Geocoding', response);
    const body = JSON.parse(response.body) as GeocodeResponse;
    if (body.status === 'ZERO_RESULTS') return null;
    if (body.status !== 'OK') {
      this.logger.error(
        `Geocoding answered ${body.status}: ${body.error_message ?? ''}`,
      );
      throw new UpstreamUnavailable();
    }
    const [result] = body.results;
    return {
      address: result.formatted_address,
      areas: administrativeAreas(
        result.address_components.map((c) => ({
          name: c.long_name,
          types: c.types,
        })),
      ),
    };
  }

  /**
   * `fetch` and the body read under one timeout; a network error or timeout
   * in either is `UpstreamUnavailable`.
   */
  private async send(
    api: string,
    url: string,
    init: RequestInit,
  ): Promise<UpstreamResponse> {
    try {
      const response = await fetch(url, {
        ...init,
        signal: AbortSignal.timeout(TIMEOUT_MS),
      });
      return {
        ok: response.ok,
        status: response.status,
        body: await response.text(),
      };
    } catch (error) {
      // Error names and messages only: the URL can carry the key.
      const { name, message, cause } = error as Error;
      this.logger.error(
        `${api} request failed: ${name}: ${message}${cause instanceof Error ? ` (${cause.message})` : ''}`,
      );
      throw new UpstreamUnavailable();
    }
  }

  /**
   * A non-2xx answer. Places (New) sends a google.rpc.Status body (AIP-193),
   * Google's front end an HTML page on some 5xx, so the body is logged as
   * text; neither carries the key.
   */
  private failure(api: string, response: UpstreamResponse): never {
    this.logger.error(
      `${api} answered HTTP ${response.status}: ${response.body.replace(/\s+/g, ' ').slice(0, 500)}`,
    );
    throw new UpstreamUnavailable();
  }
}

import { Injectable, Logger } from '@nestjs/common';
import type { AppConfigService } from '../../config/env.js';
import { UpstreamUnavailable, type LatLng } from '../domain/places-provider.js';
import {
  ReverseGeocoder,
  type ReverseGeocodedAddress,
} from '../domain/reverse-geocoder.js';

/** docs/backend/architecture.md § Side effects: each upstream call gets 3 s. */
const TIMEOUT_MS = 3000;

/**
 * https://opencagedata.com/api#response. Only the components the area
 * matching reads; OpenCage omits a component the address doesn't have.
 */
interface OpenCageResponse {
  status: { code: number; message: string };
  /** At most one result for a reverse geocoding request. */
  results: {
    formatted: string;
    components: {
      village?: string;
      city_district?: string;
      municipality?: string;
      county?: string;
      city?: string;
    };
  }[];
}

/**
 * `ReverseGeocoder` on the OpenCage Geocoding API (OpenStreetMap data), in
 * Indonesian. Temporary, until billing is enabled on the Google project
 * (docs/backend/api/reference-data.md § GET /places/reverse-geocode). The key
 * travels in the `key` query parameter, so request URLs are never logged.
 */
@Injectable()
export class OpenCageReverseGeocoder extends ReverseGeocoder {
  private readonly logger = new Logger(OpenCageReverseGeocoder.name);
  private readonly apiKey: string;

  constructor(config: AppConfigService) {
    super();
    this.apiKey = config.get('OPENCAGE_API_KEY', { infer: true })!;
  }

  async reverseGeocode(
    location: LatLng,
  ): Promise<ReverseGeocodedAddress | null> {
    const params = new URLSearchParams({
      // Latitude first: a `lat,lng` query is a reverse geocoding request.
      q: `${location.lat},${location.lng}`,
      key: this.apiKey,
      language: 'id',
      no_annotations: '1',
    });
    let status: number;
    let body: string;
    try {
      // `fetch` and the body read under one timeout.
      const response = await fetch(
        `https://api.opencagedata.com/geocode/v1/json?${params}`,
        { signal: AbortSignal.timeout(TIMEOUT_MS) },
      );
      status = response.status;
      body = await response.text();
    } catch (error) {
      // Error names and messages only: the URL carries the key.
      const { name, message, cause } = error as Error;
      this.logger.error(
        `OpenCage request failed: ${name}: ${message}${cause instanceof Error ? ` (${cause.message})` : ''}`,
      );
      throw new UpstreamUnavailable();
    }
    if (status !== 200) {
      // Errors carry `status.message` (https://opencagedata.com/api#codes);
      // a proxy in front can answer a 5xx with an HTML page instead.
      let message: string;
      try {
        message = (JSON.parse(body) as OpenCageResponse).status.message;
      } catch {
        message = body.replace(/\s+/g, ' ').slice(0, 200);
      }
      this.logger.error(`OpenCage answered HTTP ${status}: ${message}`);
      throw new UpstreamUnavailable();
    }
    const { results } = JSON.parse(body) as OpenCageResponse;
    if (results.length === 0) return null;
    const [{ formatted, components }] = results;
    return {
      address: formatted,
      areas: {
        city: components.county ?? components.city ?? null,
        district: components.city_district ?? components.municipality ?? null,
        kelurahan: components.village ?? null,
      },
    };
  }
}

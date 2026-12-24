import { Injectable } from '@nestjs/common';
import { Kysely } from 'kysely';
import type { Database } from '../database/executor.js';
import {
  AreaRepository,
  type AreaRow,
  type DistrictRow,
  type NearbyAreaRow,
} from './data/area.repository.js';
import {
  CategoryRepository,
  type CategoryRow,
} from './data/category.repository.js';
import {
  PlacesProvider,
  type LatLng,
  type PlaceDetails,
  type PlaceSuggestion,
} from './domain/places-provider.js';
import { ReverseGeocoder } from './domain/reverse-geocoder.js';

/** The host may only pick one of the 6 areas nearest the pin (sessions.md § The area rule). */
export const NEARBY_AREA_COUNT = 6;

/** The areas around a point: the one that holds it (`null` outside them all) and the 6 nearest. */
export interface AreasAt {
  area: AreaRow | null;
  nearbyAreas: NearbyAreaRow[];
}

/** Reference data and the place search: docs/backend/api/reference-data.md. */
@Injectable()
export class ReferenceService {
  private categoryList: Promise<CategoryRow[]> | undefined;

  constructor(
    private readonly db: Kysely<Database>,
    private readonly categories: CategoryRepository,
    private readonly areas: AreaRepository,
    private readonly places: PlacesProvider,
    private readonly geocoder: ReverseGeocoder,
  ) {}

  /**
   * Categories change only by migration, and a deploy applies its migrations
   * before it starts the API, so one read serves the process. A failed read
   * isn't kept.
   */
  listCategories(): Promise<CategoryRow[]> {
    this.categoryList ??= this.categories.list(this.db).catch((error) => {
      this.categoryList = undefined;
      throw error;
    });
    return this.categoryList;
  }

  listDistricts(prefix?: string): Promise<DistrictRow[]> {
    return this.areas.listDistricts(this.db, prefix);
  }

  nearbyAreas(location: LatLng, limit: number): Promise<NearbyAreaRow[]> {
    return this.areas.nearby(this.db, location, limit);
  }

  /** Biased towards `location`, else the caller's home district, else not at all. */
  async autocompletePlaces(
    userId: string,
    input: string,
    sessionToken: string,
    location: LatLng | null,
  ): Promise<PlaceSuggestion[]> {
    const bias =
      location ?? (await this.areas.findHomeDistrictCenter(this.db, userId));
    return this.places.autocomplete(input, sessionToken, bias);
  }

  async getPlace(
    placeId: string,
    sessionToken: string | null,
  ): Promise<{ place: PlaceDetails } & AreasAt> {
    const place = await this.places.details(placeId, sessionToken);
    return { place, ...(await this.areasAt(place.location)) };
  }

  /** `address: null` where the geocoder has no address (e.g. a pin at sea). */
  async reverseGeocode(
    location: LatLng,
  ): Promise<{ address: string | null } & AreasAt> {
    const [address, areas] = await Promise.all([
      this.geocoder.reverseGeocode(location),
      this.areasAt(location),
    ]);
    return { address, ...areas };
  }

  /** § The area of a point (docs/backend/api/reference-data.md). */
  private async areasAt(location: LatLng): Promise<AreasAt> {
    const nearbyAreas = await this.nearbyAreas(location, NEARBY_AREA_COUNT);
    return { area: nearbyAreas.find((a) => a.contains) ?? null, nearbyAreas };
  }
}

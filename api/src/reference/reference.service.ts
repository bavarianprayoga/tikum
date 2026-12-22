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
  AreaMatcher,
  type AdministrativeAreas,
} from './domain/area-matcher.js';
import {
  PlaceNotFound,
  PlacesProvider,
  type LatLng,
  type PlaceDetails,
  type PlaceSuggestion,
} from './domain/places-provider.js';
import { ReverseGeocoder } from './domain/reverse-geocoder.js';

/** The host may only pick one of the 6 areas nearest the pin (sessions.md § The area rule). */
export const NEARBY_AREA_COUNT = 6;

export interface MatchedLocation {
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
  ): Promise<{ place: PlaceDetails } & MatchedLocation> {
    const place = await this.places.details(placeId, sessionToken);
    return {
      place,
      ...(await this.matchLocation(place.location, place.areas)),
    };
  }

  /**
   * `address: null` where the geocoder has no address (e.g. a pin at sea).
   * The area is matched among the 6 nearest areas, the only ones the host can
   * save (`AREA_NOT_NEAR_PIN`, reference-data.md § Area matching).
   */
  async reverseGeocode(
    location: LatLng,
  ): Promise<{ address: string | null } & MatchedLocation> {
    const [result, nearbyAreas] = await Promise.all([
      this.geocoder.reverseGeocode(location),
      this.nearbyAreas(location, NEARBY_AREA_COUNT),
    ]);
    return {
      address: result && result.address,
      area: result && AreaMatcher.findArea(result.areas, nearbyAreas),
      nearbyAreas,
    };
  }

  /**
   * Where Google puts the place and the area `getPlace` matches for it, from
   * a fresh Place Details call reduced to the Essentials fields, to check a
   * saved session's area (sessions.md § Validation). `null` for an unknown
   * place id or no match.
   */
  async matchPlaceArea(
    placeId: string,
  ): Promise<{ location: LatLng; area: AreaRow } | null> {
    const place = await this.places.locate(placeId).catch((error: unknown) => {
      if (error instanceof PlaceNotFound) return null;
      throw error;
    });
    if (place === null) return null;
    const area = await this.matchArea(place.areas);
    return area && { location: place.location, area };
  }

  /** The area matching a Google place's address (§ Area matching) and the 6 nearest the point. */
  private async matchLocation(
    location: LatLng,
    address: AdministrativeAreas,
  ): Promise<MatchedLocation> {
    const nearbyAreas = await this.nearbyAreas(location, NEARBY_AREA_COUNT);
    return { area: await this.matchArea(address), nearbyAreas };
  }

  /** Steps 1–5 of § Area matching: the city by name and type, then the kelurahan in it. */
  private async matchArea(
    address: AdministrativeAreas,
  ): Promise<AreaRow | null> {
    const city = AreaMatcher.findCity(
      address.city,
      await this.areas.listCities(this.db),
    );
    return (
      city &&
      AreaMatcher.findArea(
        address,
        await this.areas.listCityAreas(this.db, city),
      )
    );
  }
}

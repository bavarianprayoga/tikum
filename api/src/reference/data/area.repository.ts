import { Injectable } from '@nestjs/common';
import { sql } from 'kysely';
import type { Executor } from '../../database/executor.js';
import type { City, CityType } from '../domain/area-matcher.js';
import type { LatLng } from '../domain/places-provider.js';

export interface DistrictRow {
  code: string;
  name: string;
  city: string;
  city_label: string;
}

export interface AreaRow {
  id: number;
  name: string;
  district: string;
  district_code: string;
  city: string;
  city_label: string;
}

export interface NearbyAreaRow extends AreaRow {
  distance_km: number;
}

function point({ lat, lng }: LatLng) {
  return sql`extensions.st_point(${lng}, ${lat}, 4326)::extensions.geography`;
}

/** Reads `districts` and `areas` (docs/backend/database.md § districts, § areas). */
@Injectable()
export class AreaRepository {
  /**
   * Kecamatan ordered by name, then city. `prefix` filters on the start of
   * the name, case-insensitively; `%`, `_` and `\` in it match themselves.
   */
  listDistricts(db: Executor, prefix?: string): Promise<DistrictRow[]> {
    let query = db
      .selectFrom('districts')
      .select(['code', 'name', 'city', 'city_label'])
      .orderBy('name')
      .orderBy('city');
    if (prefix !== undefined)
      query = query.where(
        'name',
        'ilike',
        `${prefix.replace(/[\\%_]/g, '\\$&')}%`,
      );
    return query.execute();
  }

  /**
   * The `limit` areas whose centres are nearest `location`, nearest first,
   * through the GiST index on `areas.center` (PostGIS KNN `<->`).
   */
  nearby(
    db: Executor,
    location: LatLng,
    limit: number,
  ): Promise<NearbyAreaRow[]> {
    return db
      .selectFrom('areas as a')
      .innerJoin('districts as d', 'd.code', 'a.district_code')
      .select([
        'a.id',
        'a.name',
        'a.district',
        'a.district_code',
        'a.city',
        'd.city_label',
        sql<number>`round((extensions.st_distance(a.center, ${point(location)}) / 1000)::numeric, 1)::float8`.as(
          'distance_km',
        ),
      ])
      .orderBy(sql`a.center operator(extensions.<->) ${point(location)}`)
      .limit(limit)
      .execute();
  }

  /** Every city and regency that has districts. */
  async listCities(db: Executor): Promise<City[]> {
    const rows = await db
      .selectFrom('districts')
      .select(['city', 'city_type'])
      .distinct()
      .execute();
    return rows.map((r) => ({ name: r.city, type: r.city_type as CityType }));
  }

  /** The kelurahan of one city, matched on name and type (Kota and Kabupaten Tangerang differ). */
  listCityAreas(db: Executor, city: City): Promise<AreaRow[]> {
    return db
      .selectFrom('areas as a')
      .innerJoin('districts as d', 'd.code', 'a.district_code')
      .select([
        'a.id',
        'a.name',
        'a.district',
        'a.district_code',
        'a.city',
        'd.city_label',
      ])
      .where('a.city', '=', city.name)
      .where('d.city_type', '=', city.type)
      .execute();
  }

  /** The centre of the user's home district, or `null` without one. */
  async findHomeDistrictCenter(
    db: Executor,
    userId: string,
  ): Promise<LatLng | null> {
    const row = await db
      .selectFrom('profiles as p')
      .innerJoin('districts as d', 'd.code', 'p.home_district_code')
      .select([
        sql<number>`extensions.st_y(d.center::extensions.geometry)`.as('lat'),
        sql<number>`extensions.st_x(d.center::extensions.geometry)`.as('lng'),
      ])
      .where('p.id', '=', userId)
      .executeTakeFirst();
    return row ?? null;
  }
}

import { Injectable } from '@nestjs/common';
import { sql } from 'kysely';
import type { Executor } from '../../database/executor.js';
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
  /** The point lies in the area. */
  contains: boolean;
  /** To the area's boundary; 0 when the point lies in it. */
  distance_km: number;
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
   * The `limit` areas nearest `location`, measured to their boundary, through
   * the GiST index on `areas.boundary` (PostGIS KNN `<->`). The area that
   * holds the point comes first; of two whose boundaries overlap there, the
   * one with the lower id.
   */
  nearby(
    db: Executor,
    location: LatLng,
    limit: number,
  ): Promise<NearbyAreaRow[]> {
    const point = sql`extensions.st_point(${location.lng}, ${location.lat}, 4326)`;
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
        sql<boolean>`extensions.st_covers(a.boundary, ${point})`.as('contains'),
        sql<number>`round((extensions.st_distance(a.boundary::extensions.geography, ${point}::extensions.geography) / 1000)::numeric, 1)::float8`.as(
          'distance_km',
        ),
      ])
      .orderBy(sql`a.boundary operator(extensions.<->) ${point}`)
      .orderBy('a.id')
      .limit(limit)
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

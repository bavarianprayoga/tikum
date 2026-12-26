import { Injectable } from '@nestjs/common';
import { sql } from 'kysely';
import type { Executor } from '../../database/executor.js';
import type { LatLng } from '../domain/places-provider.js';

export interface DistrictRow {
  code: string;
  name: string;
  city_label: string;
}

export interface AreaRow {
  id: number;
  name: string;
  district: string;
  district_code: string;
  city_label: string;
}

export interface NearbyAreaRow extends AreaRow {
  /** The point lies in the area. */
  contains: boolean;
}

/** Reads `districts` and `areas` (docs/backend/database.md § districts, § areas). */
@Injectable()
export class AreaRepository {
  /** Kecamatan ordered by name, then city. */
  listDistricts(db: Executor): Promise<DistrictRow[]> {
    return db
      .selectFrom('districts')
      .select(['code', 'name', 'city_label'])
      .orderBy('name')
      .orderBy('city')
      .execute();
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
        'd.city_label',
        sql<boolean>`extensions.st_covers(a.boundary, ${point})`.as('contains'),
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

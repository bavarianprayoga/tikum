import { sql, type Transaction } from 'kysely';
import type { Database } from '../../src/database/executor.js';
import { AreaRepository } from '../../src/reference/data/area.repository.js';
import { db, rolledBack } from './database.js';

// Fixtures in province 99, which doesn't exist, placed around (0, 90) in the
// Indian Ocean, far from every seeded area, so the seed can't interfere.
const point = (lng: number) =>
  sql<string>`extensions.st_point(${lng}, 0, 4326)::extensions.geography`;

async function district(
  trx: Transaction<Database>,
  code: string,
  name: string,
  city: string,
  city_type: 'kota' | 'kabupaten',
): Promise<void> {
  await trx
    .insertInto('districts')
    .values({
      code,
      name,
      city,
      city_type,
      city_label: `${city} ${city_type}`,
      center: point(90),
    })
    .execute();
}

/** An area of `2 * half` degrees each way around its centre. */
async function area(
  trx: Transaction<Database>,
  code: string,
  name: string,
  lng: number,
  half = 0.002,
): Promise<void> {
  const d = await trx
    .selectFrom('districts')
    .select(['name', 'city'])
    .where('code', '=', code.slice(0, 8))
    .executeTakeFirstOrThrow();
  await trx
    .insertInto('areas')
    .values({
      code,
      district_code: code.slice(0, 8),
      name,
      district: d.name,
      city: d.city,
      boundary: sql<string>`extensions.st_multi(extensions.st_expand(extensions.st_point(${lng}, 0, 4326), ${half}))`,
    })
    .execute();
}

describe('AreaRepository', () => {
  const repository = new AreaRepository();
  afterAll(() => db.destroy());

  it('puts the area that holds the point first, before one whose centre is nearer', () =>
    rolledBack(async (trx) => {
      await district(trx, '99.91.01', 'Uji', 'Uji', 'kota');
      await area(trx, '99.91.01.1001', 'Next door', 90.01);
      await area(trx, '99.91.01.1002', 'Large', 89.9, 0.105);

      const nearby = await repository.nearby(trx, { lat: 0, lng: 90 }, 2);

      expect(nearby.map((a) => [a.name, a.contains, a.distance_km])).toEqual([
        ['Large', true, 0],
        ['Next door', false, 0.9],
      ]);
    }));

  it('filters districts by a case-insensitive name prefix, with % and _ taken literally', () =>
    rolledBack(async (trx) => {
      await district(trx, '99.91.01', 'Ujiwangi', 'Uji', 'kota');
      await district(trx, '99.92.01', 'Ujiwangi', 'Alpha', 'kabupaten');
      await district(trx, '99.91.02', 'Kampung Ujiwangi', 'Uji', 'kota');
      await district(trx, '99.91.03', '100% Ujiwangi', 'Uji', 'kota');
      await district(trx, '99.91.04', '1000 Ujiwangi', 'Uji', 'kota');

      const codes = async (prefix: string) =>
        (await repository.listDistricts(trx, prefix)).map((d) => d.code);

      // Same name: ordered by city. Not a substring match.
      await expect(codes('uJIWAN')).resolves.toEqual(['99.92.01', '99.91.01']);
      await expect(codes('100%')).resolves.toEqual(['99.91.03']);
      await expect(codes('10_0')).resolves.toEqual([]);
    }));
});

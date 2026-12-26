import { sql } from 'kysely';
import { randomUUID } from 'node:crypto';
import { UpstreamUnavailable } from '../src/common/domain-error.js';
import {
  PlaceNotFound,
  PlacesProvider,
  type PlaceDetails,
} from '../src/reference/domain/places-provider.js';
import { ReverseGeocoder } from '../src/reference/domain/reverse-geocoder.js';
import {
  as,
  code,
  db,
  onboarded,
  signUp,
  startApp,
  stopApp,
} from './harness.js';

// Province 99 doesn't exist, so these can't collide with seeded rows; the
// account e2e uses 99.99.01. Placed at (0, 90), far from the seeded areas.
const DISTRICT = {
  code: '99.95.01',
  name: 'Ujisari',
  city: 'Ujimulya',
  city_label: 'Ujimulya City',
};
// Squares of 0.01° side by side: (0, 90) lies in Pakujaya.
const AREAS = [
  { code: '99.95.01.1001', name: 'Pakujaya', lng: 90.001 },
  { code: '99.95.01.1002', name: 'Sukamaju', lng: 90.011 },
];
const SESSION = randomUUID();

/** Google's details for a place at `lng` on the equator. */
function details(lng: number): PlaceDetails {
  return {
    placeId: 'ChIJfixture',
    name: 'GOR Uji',
    address: 'Jl. Uji 1, Kec. Ujisari, Kota Ujimulya',
    location: { lat: 0, lng },
    googleMapsUri: 'https://maps.google.com/?cid=1',
  };
}

describe('Reference (e2e)', () => {
  const places = {
    autocomplete: vi.fn<PlacesProvider['autocomplete']>(),
    details: vi.fn<PlacesProvider['details']>(),
  };
  const geocoder = {
    reverseGeocode: vi.fn<ReverseGeocoder['reverseGeocode']>(),
  };

  beforeAll(async () => {
    await startApp([PlacesProvider, places], [ReverseGeocoder, geocoder]);
    await db
      .insertInto('districts')
      .values({
        ...DISTRICT,
        city_type: 'kota',
        center: sql<string>`extensions.st_point(90, 0, 4326)::extensions.geography`,
      })
      .execute();
    await db
      .insertInto('areas')
      .values(
        AREAS.map((a) => ({
          code: a.code,
          district_code: DISTRICT.code,
          name: a.name,
          district: DISTRICT.name,
          city: DISTRICT.city,
          boundary: sql<string>`extensions.st_multi(extensions.st_expand(extensions.st_point(${a.lng}, 0, 4326), 0.005))`,
        })),
      )
      .execute();
  });

  beforeEach(() => {
    places.autocomplete.mockReset();
    places.details.mockReset();
    geocoder.reverseGeocode.mockReset();
  });

  afterAll(async () => {
    await db
      .deleteFrom('areas')
      .where('district_code', '=', DISTRICT.code)
      .execute();
    await db
      .deleteFrom('districts')
      .where('code', '=', DISTRICT.code)
      .execute();
    await stopApp();
  });

  describe('GET /areas/districts', () => {
    it('serves the list without a profile and filters by prefix', async () => {
      const caller = await signUp();
      const { body } = await as(caller).get('/v1/areas/districts').expect(200);
      expect(body.items).toContainEqual(DISTRICT);

      await as(caller)
        .get('/v1/areas/districts?q=ujis')
        .expect(200, { items: [DISTRICT] });
    });

    it('sends the list gzipped, and 304 without a body for its ETag', async () => {
      const caller = await signUp();
      const { headers } = await as(caller)
        .get('/v1/areas/districts')
        .set('Accept-Encoding', 'gzip')
        .expect(200)
        .expect('Content-Encoding', 'gzip')
        .expect('Vary', /Accept-Encoding/);

      await as(caller)
        .get('/v1/areas/districts')
        .set('Accept-Encoding', 'gzip')
        .set('If-None-Match', headers.etag)
        .expect(304, '');
    });
  });

  describe('GET /areas/nearby', () => {
    it.each([
      ['a missing lat', 'lng=90', ['lat']],
      ['an empty lat', 'lat=&lng=90', ['lat']],
      ['a non-numeric lng', 'lat=0&lng=east', ['lng']],
      ['lat out of range', 'lat=91&lng=90', ['lat']],
      ['limit 7', 'lat=0&lng=90&limit=7', ['limit']],
    ])('answers 400 VALIDATION_FAILED for %s', async (_case, query, path) => {
      await as(await onboarded())
        .get(`/v1/areas/nearby?${query}`)
        .expect(400)
        .expect(({ body }) => {
          expect(body.code).toBe('VALIDATION_FAILED');
          expect(body.issues).toContainEqual(expect.objectContaining({ path }));
        });
    });

    it('lists the nearest areas with distance_km', async () => {
      const { body } = await as(await onboarded())
        .get('/v1/areas/nearby?lat=0&lng=90&limit=2')
        .expect(200);
      expect(body.items).toEqual([
        expect.objectContaining({ name: 'Pakujaya', distance_km: 0 }),
        expect.objectContaining({ name: 'Sukamaju', distance_km: 0.7 }),
      ]);
    });
  });

  describe('GET /places/autocomplete', () => {
    it('biases towards lat/lng, else the home district, and adds the attribution', async () => {
      const caller = await onboarded({ home_district_code: DISTRICT.code });
      places.autocomplete.mockResolvedValue([
        { placeId: 'ChIJ1', primaryText: 'GOR Uji', secondaryText: 'Ujisari' },
      ]);

      await as(caller)
        .get(`/v1/places/autocomplete?q=GOR&session_token=${SESSION}`)
        .expect(200, {
          items: [
            {
              place_id: 'ChIJ1',
              primary_text: 'GOR Uji',
              secondary_text: 'Ujisari',
            },
          ],
          attribution: 'powered_by_google',
        });
      expect(places.autocomplete).toHaveBeenLastCalledWith('GOR', SESSION, {
        lat: expect.closeTo(0, 6),
        lng: expect.closeTo(90, 6),
      });

      await as(caller)
        .get(
          `/v1/places/autocomplete?q=GOR&session_token=${SESSION}&lat=-6.27&lng=106.72`,
        )
        .expect(200);
      expect(places.autocomplete).toHaveBeenLastCalledWith('GOR', SESSION, {
        lat: -6.27,
        lng: 106.72,
      });

      await as(await onboarded())
        .get(`/v1/places/autocomplete?q=GOR&session_token=${SESSION}`)
        .expect(200);
      expect(places.autocomplete).toHaveBeenLastCalledWith(
        'GOR',
        SESSION,
        null,
      );
    });

    it('answers 400 VALIDATION_FAILED for lat without lng or a short query', async () => {
      const caller = await onboarded();
      await as(caller)
        .get(`/v1/places/autocomplete?q=GOR&session_token=${SESSION}&lat=0`)
        .expect(400);
      await as(caller)
        .get(`/v1/places/autocomplete?q=GO&session_token=${SESSION}`)
        .expect(400);
      expect(places.autocomplete).not.toHaveBeenCalled();
    });
  });

  describe('GET /places/{place_id}', () => {
    it('returns the area the place lies in and the nearby areas', async () => {
      const [pakujaya] = await db
        .selectFrom('areas')
        .select('id')
        .where('code', '=', AREAS[0].code)
        .execute();
      places.details.mockResolvedValue(details(90));

      const { body } = await as(await onboarded())
        .get(`/v1/places/ChIJfixture?session_token=${SESSION}`)
        .expect(200);
      expect(places.details).toHaveBeenCalledWith('ChIJfixture', SESSION);
      expect(body).toEqual({
        place_id: 'ChIJfixture',
        name: 'GOR Uji',
        address: 'Jl. Uji 1, Kec. Ujisari, Kota Ujimulya',
        location: { lat: 0, lng: 90 },
        google_maps_uri: 'https://maps.google.com/?cid=1',
        area: {
          id: pakujaya.id,
          name: 'Pakujaya',
          district: DISTRICT.name,
          district_code: DISTRICT.code,
          city: DISTRICT.city,
          city_label: DISTRICT.city_label,
        },
        nearby_areas: expect.any(Array),
      });
      expect(body.nearby_areas).toHaveLength(6);
      expect(body.nearby_areas[0]).toEqual({
        ...body.area,
        distance_km: 0,
      });
    });

    it('answers area null with the nearby areas for a place outside every area', async () => {
      places.details.mockResolvedValue(details(89.99));
      const { body } = await as(await onboarded())
        .get('/v1/places/ChIJfixture')
        .expect(200);
      expect(places.details).toHaveBeenCalledWith('ChIJfixture', null);
      expect(body.area).toBeNull();
      expect(
        body.nearby_areas.slice(0, 2).map((a: { name: string }) => a.name),
      ).toEqual(['Pakujaya', 'Sukamaju']);
    });

    it('answers 404 NOT_FOUND and 502 UPSTREAM_UNAVAILABLE from the provider', async () => {
      const caller = await onboarded();
      places.details.mockRejectedValueOnce(new PlaceNotFound());
      await as(caller)
        .get('/v1/places/ChIJgone')
        .expect(404)
        .expect(code('NOT_FOUND'));

      places.details.mockRejectedValueOnce(
        new UpstreamUnavailable('Google failed'),
      );
      await as(caller)
        .get('/v1/places/ChIJdown')
        .expect(502)
        .expect(code('UPSTREAM_UNAVAILABLE'));
    });
  });

  describe('GET /places/reverse-geocode', () => {
    it('is not captured by /places/{place_id} and returns the address and the area the pin lies in', async () => {
      geocoder.reverseGeocode.mockResolvedValueOnce('Jalan Uji 1, Ujimulya');
      const { body } = await as(await onboarded())
        .get('/v1/places/reverse-geocode?lat=0&lng=90.01')
        .expect(200);
      expect(places.details).not.toHaveBeenCalled();
      expect(geocoder.reverseGeocode).toHaveBeenCalledWith({
        lat: 0,
        lng: 90.01,
      });
      expect(body.address).toBe('Jalan Uji 1, Ujimulya');
      expect(body.area).toMatchObject({ name: 'Sukamaju' });
      expect(body.nearby_areas).toHaveLength(6);
      expect(body.nearby_areas[0]).toEqual({ ...body.area, distance_km: 0 });
    });

    it('answers address null where there is no address', async () => {
      geocoder.reverseGeocode.mockResolvedValue(null);
      const { body } = await as(await onboarded())
        .get('/v1/places/reverse-geocode?lat=0&lng=90')
        .expect(200);
      expect(body).toMatchObject({ address: null, area: { name: 'Pakujaya' } });
    });
  });

  describe('Places rate limits', () => {
    it('gives each route its own limit and count', async () => {
      const caller = await onboarded();
      places.autocomplete.mockResolvedValue([]);
      places.details.mockResolvedValue(details(90));
      geocoder.reverseGeocode.mockResolvedValue(null);

      await as(caller)
        .get(`/v1/places/autocomplete?q=GOR&session_token=${SESSION}`)
        .expect(200)
        .expect('X-RateLimit-Limit', '60');
      await as(caller)
        .get('/v1/places/ChIJfixture')
        .expect(200)
        .expect('X-RateLimit-Limit', '20')
        .expect('X-RateLimit-Remaining', '19');
      await as(caller)
        .get('/v1/places/reverse-geocode?lat=0&lng=90')
        .expect(200)
        .expect('X-RateLimit-Limit', '30')
        .expect('X-RateLimit-Remaining', '29');
    });

    it('answers 429 TOO_MANY_REQUESTS after 20 place lookups a minute by one user', async () => {
      const caller = await onboarded();
      const other = await onboarded();
      places.details.mockResolvedValue(details(90));

      for (let i = 0; i < 20; i++)
        await as(caller).get('/v1/places/ChIJfixture').expect(200);
      await as(caller)
        .get('/v1/places/ChIJfixture')
        .expect(429)
        .expect(code('TOO_MANY_REQUESTS'));
      expect(places.details).toHaveBeenCalledTimes(20);

      await as(other).get('/v1/places/ChIJfixture').expect(200);
    });
  });
});

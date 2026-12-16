import { INestApplication } from '@nestjs/common';
import { Test } from '@nestjs/testing';
import { Kysely, sql } from 'kysely';
import { randomUUID } from 'node:crypto';
import request from 'supertest';
import { App } from 'supertest/types.js';
import { AppModule } from '../src/app.module.js';
import { setupApp } from '../src/app.setup.js';
import { ResponseSchemaInterceptor } from './response-schema.interceptor.js';
import type { Database } from '../src/database/executor.js';
import {
  PlaceNotFound,
  PlacesProvider,
  UpstreamUnavailable,
  type PlaceDetails,
} from '../src/reference/domain/places-provider.js';
import { ReverseGeocoder } from '../src/reference/domain/reverse-geocoder.js';

const SUPABASE_URL = process.env.SUPABASE_URL!;
const SECRET_KEY = process.env.SUPABASE_SECRET_KEY!;
// Province 99 doesn't exist, so these can't collide with seeded rows; the
// account e2e uses 99.99.01. Placed at (0, 90), far from the seeded areas;
// Jauhsari is at (0, -90), never among the 6 areas nearest (0, 90).
const DISTRICT = {
  code: '99.95.01',
  name: 'Ujisari',
  city: 'Ujimulya',
  city_label: 'Ujimulya City',
};
const AREAS = [
  { code: '99.95.01.1001', name: 'Pakujaya', lng: 90.001 },
  { code: '99.95.01.1002', name: 'Sukamaju', lng: 90.01 },
  { code: '99.95.01.1003', name: 'Jauhsari', lng: -90 },
];
const SESSION = randomUUID();

interface TestUser {
  id: string;
  token: string;
}

/** Creates a confirmed user through the Auth admin API and signs it in. */
async function signUp(): Promise<TestUser> {
  const email = `e2e-${randomUUID()}@example.com`;
  const password = `pw-${randomUUID()}`;
  const headers = { apikey: SECRET_KEY, 'content-type': 'application/json' };
  const created = await fetch(`${SUPABASE_URL}/auth/v1/admin/users`, {
    method: 'POST',
    headers,
    body: JSON.stringify({ email, password, email_confirm: true }),
  }).then((r) => r.json() as Promise<{ id: string }>);
  const session = await fetch(
    `${SUPABASE_URL}/auth/v1/token?grant_type=password`,
    { method: 'POST', headers, body: JSON.stringify({ email, password }) },
  ).then((r) => r.json() as Promise<{ access_token: string }>);
  return { id: created.id, token: session.access_token };
}

/** Google-shaped details for a place in the fixture district. */
function details(kelurahan: string): PlaceDetails {
  return {
    placeId: 'ChIJfixture',
    name: 'GOR Uji',
    address: `Jl. Uji 1, ${kelurahan}, Kec. Ujisari, Kota Ujimulya`,
    location: { lat: 0, lng: 90 },
    googleMapsUri: 'https://maps.google.com/?cid=1',
    areas: {
      city: 'Kota Ujimulya',
      district: 'Kecamatan Ujisari',
      kelurahan,
    },
  };
}

describe('Reference (e2e)', () => {
  let app: INestApplication<App>;
  let db: Kysely<Database>;
  const users: TestUser[] = [];
  const places = {
    autocomplete: vi.fn<PlacesProvider['autocomplete']>(),
    details: vi.fn<PlacesProvider['details']>(),
  };
  const geocoder = {
    reverseGeocode: vi.fn<ReverseGeocoder['reverseGeocode']>(),
  };

  async function user(): Promise<TestUser> {
    const created = await signUp();
    users.push(created);
    return created;
  }

  function as(caller: TestUser) {
    const agent = request(app.getHttpServer());
    const auth = { Authorization: `Bearer ${caller.token}` };
    return {
      get: (url: string) => agent.get(url).set(auth),
      post: (url: string, body?: object) =>
        agent.post(url).set(auth).send(body),
    };
  }

  async function onboarded(home_district_code?: string): Promise<TestUser> {
    const caller = await user();
    await as(caller)
      .post('/v1/me', {
        username: `r${caller.id.slice(0, 8)}`,
        name: 'Test',
        home_district_code,
      })
      .expect(201);
    return caller;
  }

  beforeAll(async () => {
    const moduleFixture = await Test.createTestingModule({
      imports: [AppModule],
    })
      .overrideProvider(PlacesProvider)
      .useValue(places)
      .overrideProvider(ReverseGeocoder)
      .useValue(geocoder)
      .compile();
    app = moduleFixture.createNestApplication();
    setupApp(app);
    app.useGlobalInterceptors(new ResponseSchemaInterceptor());
    await app.init();
    db = app.get(Kysely);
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
          center: sql<string>`extensions.st_point(${a.lng}, 0, 4326)::extensions.geography`,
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
    const ids = users.map((u) => u.id);
    // notification_settings restricts the cascade from auth.users → profiles.
    if (ids.length)
      await db
        .deleteFrom('notification_settings')
        .where('user_id', 'in', ids)
        .execute();
    for (const id of ids)
      await fetch(`${SUPABASE_URL}/auth/v1/admin/users/${id}`, {
        method: 'DELETE',
        headers: { apikey: SECRET_KEY },
      });
    await db
      .deleteFrom('areas')
      .where('district_code', '=', DISTRICT.code)
      .execute();
    await db
      .deleteFrom('districts')
      .where('code', '=', DISTRICT.code)
      .execute();
    await app.close();
  });

  describe('GET /areas/districts', () => {
    it('serves the list without a profile and filters by prefix', async () => {
      const caller = await user();
      const { body } = await as(caller).get('/v1/areas/districts').expect(200);
      expect(body.items).toContainEqual(DISTRICT);

      await as(caller)
        .get('/v1/areas/districts?q=ujis')
        .expect(200, { items: [DISTRICT] });
    });
  });

  describe('GET /areas/nearby', () => {
    it('answers 403 PROFILE_REQUIRED before onboarding', async () => {
      await as(await user())
        .get('/v1/areas/nearby?lat=0&lng=90')
        .expect(403)
        .expect(({ body }) => expect(body.code).toBe('PROFILE_REQUIRED'));
    });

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
        expect.objectContaining({ name: 'Pakujaya', distance_km: 0.1 }),
        expect.objectContaining({ name: 'Sukamaju', distance_km: 1.1 }),
      ]);
    });
  });

  describe('GET /places/autocomplete', () => {
    it('biases towards lat/lng, else the home district, and adds the attribution', async () => {
      const caller = await onboarded(DISTRICT.code);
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
    it('returns the matched area and the nearby areas', async () => {
      const [pakujaya] = await db
        .selectFrom('areas')
        .select('id')
        .where('code', '=', AREAS[0].code)
        .execute();
      places.details.mockResolvedValue(details('Paku Jaya'));

      const { body } = await as(await onboarded())
        .get(`/v1/places/ChIJfixture?session_token=${SESSION}`)
        .expect(200);
      expect(places.details).toHaveBeenCalledWith('ChIJfixture', SESSION);
      expect(body).toEqual({
        place_id: 'ChIJfixture',
        name: 'GOR Uji',
        address: 'Jl. Uji 1, Paku Jaya, Kec. Ujisari, Kota Ujimulya',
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
        distance_km: 0.1,
      });
    });

    it('answers area null with the nearby areas when nothing matches', async () => {
      places.details.mockResolvedValue(details('Tidak Ada'));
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
        .expect(({ body }) => expect(body.code).toBe('NOT_FOUND'));

      places.details.mockRejectedValueOnce(new UpstreamUnavailable());
      await as(caller)
        .get('/v1/places/ChIJdown')
        .expect(502)
        .expect(({ body }) => expect(body.code).toBe('UPSTREAM_UNAVAILABLE'));
    });
  });

  describe('GET /places/reverse-geocode', () => {
    /** No `Kota` prefix, no kecamatan prefix: the city can't be typed. */
    function untyped(kelurahan: string | null) {
      return {
        address: `Jalan Uji 1, ${kelurahan}, Ujisari, Ujimulya`,
        areas: { city: 'Ujimulya', district: 'Ujisari', kelurahan },
      };
    }

    it('is not captured by /places/{place_id} and matches a kelurahan among the 6 nearest without a typed city', async () => {
      geocoder.reverseGeocode.mockResolvedValueOnce(untyped('Suka Maju'));
      const { body } = await as(await onboarded())
        .get('/v1/places/reverse-geocode?lat=0&lng=90.01')
        .expect(200);
      expect(places.details).not.toHaveBeenCalled();
      expect(geocoder.reverseGeocode).toHaveBeenCalledWith({
        lat: 0,
        lng: 90.01,
      });
      expect(body.address).toBe('Jalan Uji 1, Suka Maju, Ujisari, Ujimulya');
      expect(body.area).toMatchObject({ name: 'Sukamaju' });
      expect(body.nearby_areas[0]).toMatchObject({
        name: 'Sukamaju',
        distance_km: 0,
      });
    });

    it('answers area null for a kelurahan outside the 6 nearest, which GET /places/{place_id} matches by city', async () => {
      const caller = await onboarded();
      // Google-shaped, typed city: the same address GET /places/{place_id} matches.
      const { address, areas } = details('Jauhsari');
      geocoder.reverseGeocode.mockResolvedValueOnce({ address, areas });
      const { body } = await as(caller)
        .get('/v1/places/reverse-geocode?lat=0&lng=90')
        .expect(200);
      expect(body.area).toBeNull();
      expect(body.nearby_areas).toHaveLength(6);

      places.details.mockResolvedValueOnce(details('Jauhsari'));
      const { body: place } = await as(caller)
        .get('/v1/places/ChIJfixture')
        .expect(200);
      expect(place.area).toMatchObject({ name: 'Jauhsari' });
    });

    it('answers address and area null where there is no address', async () => {
      geocoder.reverseGeocode.mockResolvedValueOnce(null);
      const { body } = await as(await onboarded())
        .get('/v1/places/reverse-geocode?lat=0&lng=90')
        .expect(200);
      expect(body).toMatchObject({ address: null, area: null });
      expect(body.nearby_areas).toHaveLength(6);
    });

    it('answers 502 UPSTREAM_UNAVAILABLE when the geocoder fails', async () => {
      geocoder.reverseGeocode.mockRejectedValueOnce(new UpstreamUnavailable());
      await as(await onboarded())
        .get('/v1/places/reverse-geocode?lat=0&lng=90')
        .expect(502)
        .expect(({ body }) => expect(body.code).toBe('UPSTREAM_UNAVAILABLE'));
    });
  });

  describe('Places rate limits', () => {
    it('gives each route its own limit and count', async () => {
      const caller = await onboarded();
      places.autocomplete.mockResolvedValue([]);
      places.details.mockResolvedValue(details('Paku Jaya'));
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
      places.details.mockResolvedValue(details('Paku Jaya'));

      for (let i = 0; i < 20; i++)
        await as(caller).get('/v1/places/ChIJfixture').expect(200);
      await as(caller)
        .get('/v1/places/ChIJfixture')
        .expect(429)
        .expect(({ body }) => expect(body.code).toBe('TOO_MANY_REQUESTS'));
      expect(places.details).toHaveBeenCalledTimes(20);

      await as(other).get('/v1/places/ChIJfixture').expect(200);
    });
  });
});

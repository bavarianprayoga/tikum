import { Logger } from '@nestjs/common';
import type { AppConfigService } from '../../config/env.js';
import {
  PlaceNotFound,
  UpstreamUnavailable,
} from '../domain/places-provider.js';
import { GooglePlacesProvider } from './google-places-provider.js';

const KEY = 'test-key';
const SESSION = '5b0a1f7e-2c3d-4e5f-8a9b-0c1d2e3f4a5b';
const config = { get: () => KEY } as unknown as AppConfigService;

function json(status: number, body: unknown): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { 'Content-Type': 'application/json' },
  });
}

describe('GooglePlacesProvider', () => {
  const provider = new GooglePlacesProvider(config);
  const fetchMock = vi.fn<typeof fetch>();

  beforeEach(() => {
    fetchMock.mockReset();
    vi.stubGlobal('fetch', fetchMock);
    vi.spyOn(Logger.prototype, 'error').mockImplementation(() => undefined);
    vi.spyOn(Logger.prototype, 'warn').mockImplementation(() => undefined);
  });

  afterEach(() => {
    vi.unstubAllGlobals();
    vi.restoreAllMocks();
  });

  it('autocompletes in Indonesia, in Indonesian, with a 30 km bias circle only when given one', async () => {
    fetchMock.mockResolvedValueOnce(
      json(200, {
        suggestions: [
          {
            placePrediction: {
              placeId: 'ChIJ1',
              structuredFormat: {
                mainText: { text: 'GOR Bintaro' },
                secondaryText: { text: 'Pondok Aren, Tangerang Selatan' },
              },
            },
          },
        ],
      }),
    );
    fetchMock.mockResolvedValueOnce(json(200, {}));

    await expect(
      provider.autocomplete('GOR Bin', SESSION, { lat: -6.27, lng: 106.72 }),
    ).resolves.toEqual([
      {
        placeId: 'ChIJ1',
        primaryText: 'GOR Bintaro',
        secondaryText: 'Pondok Aren, Tangerang Selatan',
      },
    ]);
    // Google omits `suggestions` when there are none.
    await expect(
      provider.autocomplete('GOR Bin', SESSION, null),
    ).resolves.toEqual([]);

    const [[url, biased], [, unbiased]] = fetchMock.mock.calls;
    expect(url).toBe('https://places.googleapis.com/v1/places:autocomplete');
    expect(biased!.headers).toMatchObject({ 'X-Goog-Api-Key': KEY });
    expect(JSON.parse(biased!.body as string)).toEqual({
      input: 'GOR Bin',
      sessionToken: SESSION,
      includedRegionCodes: ['id'],
      languageCode: 'id',
      locationBias: {
        circle: {
          center: { latitude: -6.27, longitude: 106.72 },
          radius: 30000,
        },
      },
    });
    expect(JSON.parse(unbiased!.body as string)).not.toHaveProperty(
      'locationBias',
    );
  });

  it('requests exactly the billed details fields, in Indonesian, and reads levels 2–4', async () => {
    fetchMock.mockResolvedValueOnce(
      json(200, {
        id: 'ChIJ1',
        displayName: { text: 'GOR Bintaro' },
        formattedAddress: 'Jl. Bintaro Utama 3A, Pondok Karya, …',
        addressComponents: [
          { longText: '7', types: ['administrative_area_level_7'] },
          {
            longText: 'Pondok Karya',
            types: ['administrative_area_level_4', 'political'],
          },
          {
            longText: 'Kecamatan Pondok Aren',
            types: ['administrative_area_level_3', 'political'],
          },
          {
            longText: 'Kota Tangerang Selatan',
            types: ['administrative_area_level_2', 'political'],
          },
        ],
        location: { latitude: -6.2722, longitude: 106.7183 },
        googleMapsUri: 'https://maps.google.com/?cid=1',
      }),
    );

    await expect(provider.details('ChIJ1', SESSION)).resolves.toMatchObject({
      placeId: 'ChIJ1',
      location: { lat: -6.2722, lng: 106.7183 },
      areas: {
        city: 'Kota Tangerang Selatan',
        district: 'Kecamatan Pondok Aren',
        kelurahan: 'Pondok Karya',
      },
    });
    const [url, init] = fetchMock.mock.calls[0];
    expect(url).toBe(
      `https://places.googleapis.com/v1/places/ChIJ1?languageCode=id&sessionToken=${SESSION}`,
    );
    expect(init!.headers).toEqual({
      'X-Goog-Api-Key': KEY,
      'X-Goog-FieldMask':
        'id,displayName,formattedAddress,shortFormattedAddress,addressComponents,location,googleMapsUri',
    });
  });

  // GOR Pinguin Bintaro's answer on 9 Dec 2026 (BB-04-15): its first
  // address component, "18, Blok", has no `types`.
  it('skips an address component without types', async () => {
    fetchMock.mockResolvedValueOnce(
      json(200, {
        id: 'ChIJt-bWFF3waS4RD7HZ6MnbzJI',
        displayName: { text: 'GOR Pinguin Bintaro' },
        formattedAddress:
          '18, Blok, Jl. Pinguin 4 Blok CJ No.16, RW.8, Pd. Betung, Kec. Pd. Aren, Kota Tangerang Selatan, Banten 15221',
        addressComponents: [
          { longText: '18, Blok' },
          { longText: '16', types: ['street_number'] },
          {
            longText: 'Pondok Betung',
            types: ['administrative_area_level_4', 'political'],
          },
          {
            longText: 'Kecamatan Pondok Aren',
            types: ['administrative_area_level_3', 'political'],
          },
          {
            longText: 'Kota Tangerang Selatan',
            types: ['administrative_area_level_2', 'political'],
          },
        ],
        location: { latitude: -6.2689222, longitude: 106.7488862 },
        googleMapsUri: 'https://maps.google.com/?cid=10578071285027942671',
      }),
    );

    await expect(
      provider.details('ChIJt-bWFF3waS4RD7HZ6MnbzJI', null),
    ).resolves.toMatchObject({
      name: 'GOR Pinguin Bintaro',
      areas: {
        city: 'Kota Tangerang Selatan',
        district: 'Kecamatan Pondok Aren',
        kelurahan: 'Pondok Betung',
      },
    });
  });

  // "Indonesia" comes back without `secondaryText` (9 Dec 2026).
  it('reads a suggestion without secondary text', async () => {
    fetchMock.mockResolvedValueOnce(
      json(200, {
        suggestions: [
          {
            placePrediction: {
              placeId: 'ChIJ1',
              structuredFormat: { mainText: { text: 'Indonesia' } },
            },
          },
        ],
      }),
    );
    await expect(
      provider.autocomplete('Indonesia', SESSION, null),
    ).resolves.toEqual([
      { placeId: 'ChIJ1', primaryText: 'Indonesia', secondaryText: '' },
    ]);
  });

  it('locates a place on the Essentials fields only, without a session token', async () => {
    fetchMock.mockResolvedValueOnce(
      json(200, {
        addressComponents: [
          {
            longText: 'Pondok Karya',
            types: ['administrative_area_level_4', 'political'],
          },
        ],
        location: { latitude: -6.2722, longitude: 106.7183 },
      }),
    );

    await expect(provider.locate('ChIJ1')).resolves.toEqual({
      location: { lat: -6.2722, lng: 106.7183 },
      areas: { city: null, district: null, kelurahan: 'Pondok Karya' },
    });
    const [url, init] = fetchMock.mock.calls[0];
    expect(url).toBe(
      'https://places.googleapis.com/v1/places/ChIJ1?languageCode=id',
    );
    expect(init!.headers).toEqual({
      'X-Goog-Api-Key': KEY,
      'X-Goog-FieldMask': 'addressComponents,location',
    });

    fetchMock.mockResolvedValueOnce(
      json(404, {
        error: { code: 404, status: 'NOT_FOUND', message: 'Not found' },
      }),
    );
    await expect(provider.locate('ChIJgone')).rejects.toBeInstanceOf(
      PlaceNotFound,
    );
  });

  it('maps a details 404 or invalid place id 400 to PlaceNotFound and other failures to UpstreamUnavailable', async () => {
    fetchMock.mockResolvedValueOnce(
      json(404, {
        error: { code: 404, status: 'NOT_FOUND', message: 'Not found' },
      }),
    );
    await expect(provider.details('ChIJgone', null)).rejects.toBeInstanceOf(
      PlaceNotFound,
    );

    // Google's answer for an id it never issued (observed 29 Nov 2026).
    fetchMock.mockResolvedValueOnce(
      json(400, {
        error: {
          code: 400,
          status: 'INVALID_ARGUMENT',
          message: 'The provided Place ID: ChIJAAAA is not valid.\n',
        },
      }),
    );
    await expect(provider.details('ChIJAAAA', null)).rejects.toBeInstanceOf(
      PlaceNotFound,
    );

    // Google's answer for an invalid key (observed 14 Dec 2026).
    fetchMock.mockResolvedValueOnce(
      json(400, {
        error: {
          code: 400,
          message: 'API key not valid. Please pass a valid API key.',
          status: 'INVALID_ARGUMENT',
          details: [
            {
              '@type': 'type.googleapis.com/google.rpc.ErrorInfo',
              reason: 'API_KEY_INVALID',
              domain: 'googleapis.com',
              metadata: { service: 'places.googleapis.com' },
            },
          ],
        },
      }),
    );
    await expect(provider.locate('ChIJ1')).rejects.toBeInstanceOf(
      UpstreamUnavailable,
    );

    fetchMock.mockResolvedValueOnce(
      json(503, {
        error: { code: 503, status: 'UNAVAILABLE', message: 'Try again' },
      }),
    );
    await expect(provider.details('ChIJ1', null)).rejects.toBeInstanceOf(
      UpstreamUnavailable,
    );

    // Google's front end answers some 5xx with an HTML page, not JSON.
    fetchMock.mockResolvedValueOnce(
      new Response('<html><title>Error 502 (Server Error)!!1</title></html>', {
        status: 502,
        headers: { 'Content-Type': 'text/html' },
      }),
    );
    await expect(provider.details('ChIJ1', null)).rejects.toBeInstanceOf(
      UpstreamUnavailable,
    );

    fetchMock.mockRejectedValueOnce(
      new DOMException(
        'The operation was aborted due to timeout',
        'TimeoutError',
      ),
    );
    await expect(
      provider.autocomplete('GOR Bin', SESSION, null),
    ).rejects.toBeInstanceOf(UpstreamUnavailable);
    expect(fetchMock.mock.calls[5][1]!.signal).toBeInstanceOf(AbortSignal);
  });

  it('answers null for ZERO_RESULTS and UpstreamUnavailable for an error status', async () => {
    fetchMock.mockResolvedValueOnce(
      json(200, { status: 'ZERO_RESULTS', results: [] }),
    );
    await expect(
      provider.reverseGeocode({ lat: -6.0, lng: 106.5 }),
    ).resolves.toBeNull();
    expect(
      new URL(fetchMock.mock.calls[0][0] as string).searchParams.get(
        'language',
      ),
    ).toBe('id');

    fetchMock.mockResolvedValueOnce(
      json(200, {
        status: 'OVER_QUERY_LIMIT',
        error_message: 'Quota',
        results: [],
      }),
    );
    await expect(
      provider.reverseGeocode({ lat: -6.27, lng: 106.72 }),
    ).rejects.toBeInstanceOf(UpstreamUnavailable);
  });
});

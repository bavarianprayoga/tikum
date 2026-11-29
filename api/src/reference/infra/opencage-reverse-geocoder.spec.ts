import { Logger } from '@nestjs/common';
import type { AppConfigService } from '../../config/env.js';
import { UpstreamUnavailable } from '../domain/places-provider.js';
import { OpenCageReverseGeocoder } from './opencage-reverse-geocoder.js';

const KEY = 'test-key';
const config = { get: () => KEY } as unknown as AppConfigService;

function json(status: number, body: unknown): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { 'Content-Type': 'application/json' },
  });
}

function ok(results: unknown[]): Response {
  return json(200, { status: { code: 200, message: 'OK' }, results });
}

describe('OpenCageReverseGeocoder', () => {
  const geocoder = new OpenCageReverseGeocoder(config);
  const fetchMock = vi.fn<typeof fetch>();
  let logError: ReturnType<typeof vi.spyOn>;

  beforeEach(() => {
    fetchMock.mockReset();
    vi.stubGlobal('fetch', fetchMock);
    logError = vi
      .spyOn(Logger.prototype, 'error')
      .mockImplementation(() => undefined);
  });

  afterEach(() => {
    vi.unstubAllGlobals();
    vi.restoreAllMocks();
  });

  it('reverse geocodes latitude first, in Indonesian, and maps village, city_district and county', async () => {
    fetchMock.mockResolvedValueOnce(
      ok([
        {
          formatted: 'Jalan Bintaro Utama 3A, Pondok Karya, Tangerang Selatan',
          components: {
            village: 'Pondok Karya',
            city_district: 'Pondok Aren',
            municipality: 'Ignored',
            county: 'Kabupaten Tangerang',
            city: 'Ignored',
          },
        },
      ]),
    );

    await expect(
      geocoder.reverseGeocode({ lat: -6.2722, lng: 106.7183 }),
    ).resolves.toEqual({
      address: 'Jalan Bintaro Utama 3A, Pondok Karya, Tangerang Selatan',
      areas: {
        city: 'Kabupaten Tangerang',
        district: 'Pondok Aren',
        kelurahan: 'Pondok Karya',
      },
    });
    const [url, init] = fetchMock.mock.calls[0];
    const parsed = new URL(url as string);
    expect(parsed.origin + parsed.pathname).toBe(
      'https://api.opencagedata.com/geocode/v1/json',
    );
    expect(Object.fromEntries(parsed.searchParams)).toEqual({
      q: '-6.2722,106.7183',
      key: KEY,
      language: 'id',
      no_annotations: '1',
    });
    expect(init!.signal).toBeInstanceOf(AbortSignal);
  });

  it('falls back to municipality and city, and to null for missing levels', async () => {
    fetchMock.mockResolvedValueOnce(
      ok([
        {
          formatted: 'Jalan Kemang Raya, Jakarta Selatan',
          components: {
            municipality: 'Mampang Prapatan',
            city: 'Jakarta Selatan',
          },
        },
      ]),
    );

    await expect(
      geocoder.reverseGeocode({ lat: -6.2405, lng: 106.7995 }),
    ).resolves.toEqual({
      address: 'Jalan Kemang Raya, Jakarta Selatan',
      areas: {
        city: 'Jakarta Selatan',
        district: 'Mampang Prapatan',
        kelurahan: null,
      },
    });
  });

  it('answers null when there is no address at the point', async () => {
    fetchMock.mockResolvedValueOnce(ok([]));
    await expect(
      geocoder.reverseGeocode({ lat: -5.5, lng: 106.5 }),
    ).resolves.toBeNull();
  });

  it('maps a quota error, an HTML 5xx and a timeout to UpstreamUnavailable without logging the key', async () => {
    fetchMock.mockResolvedValueOnce(
      json(402, {
        status: { code: 402, message: 'quota exceeded' },
        results: [],
      }),
    );
    await expect(
      geocoder.reverseGeocode({ lat: -6.27, lng: 106.72 }),
    ).rejects.toBeInstanceOf(UpstreamUnavailable);
    expect(logError).toHaveBeenLastCalledWith(
      'OpenCage answered HTTP 402: quota exceeded',
    );

    fetchMock.mockResolvedValueOnce(
      new Response('<html><body>502 Bad Gateway</body></html>', {
        status: 502,
        headers: { 'Content-Type': 'text/html' },
      }),
    );
    await expect(
      geocoder.reverseGeocode({ lat: -6.27, lng: 106.72 }),
    ).rejects.toBeInstanceOf(UpstreamUnavailable);

    fetchMock.mockRejectedValueOnce(
      new DOMException(
        'The operation was aborted due to timeout',
        'TimeoutError',
      ),
    );
    await expect(
      geocoder.reverseGeocode({ lat: -6.27, lng: 106.72 }),
    ).rejects.toBeInstanceOf(UpstreamUnavailable);

    for (const [line] of logError.mock.calls) expect(line).not.toContain(KEY);
  });
});

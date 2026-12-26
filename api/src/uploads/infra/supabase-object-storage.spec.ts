import { Logger } from '@nestjs/common';
import { StorageApiError } from '@supabase/storage-js';
import type { AppConfigService } from '../../config/env.js';
import { UpstreamUnavailable } from '../../common/domain-error.js';
import { SupabaseObjectStorage } from './supabase-object-storage.js';

const config = {
  get: (key: string) =>
    key === 'SUPABASE_URL' ? 'http://storage.test' : 'secret',
} as unknown as AppConfigService;

describe('SupabaseObjectStorage', () => {
  const storage = new SupabaseObjectStorage(config);
  const fetchMock = vi.fn<typeof fetch>();

  beforeEach(() => {
    fetchMock.mockReset();
    vi.stubGlobal('fetch', fetchMock);
    vi.spyOn(Logger.prototype, 'error').mockImplementation(() => undefined);
  });

  afterEach(() => {
    vi.unstubAllGlobals();
    vi.restoreAllMocks();
  });

  it('answers 502 UPSTREAM_UNAVAILABLE when the fetch times out', async () => {
    fetchMock.mockRejectedValue(
      new DOMException(
        'The operation was aborted due to timeout',
        'TimeoutError',
      ),
    );
    await expect(
      storage.createSignedUploadUrl('avatars', 'u/a.jpg'),
    ).rejects.toBeInstanceOf(UpstreamUnavailable);
    await expect(storage.exists('avatars', 'u/a.jpg')).rejects.toMatchObject({
      status: 502,
      code: 'UPSTREAM_UNAVAILABLE',
    });
  });

  it('keeps an error answer as it is, and a missing object as false', async () => {
    fetchMock.mockImplementation(() =>
      Promise.resolve(
        Response.json(
          {
            statusCode: '404',
            error: 'not_found',
            message: 'Object not found',
          },
          { status: 400 },
        ),
      ),
    );
    await expect(
      storage.createSignedUploadUrl('avatars', 'u/a.jpg'),
    ).rejects.toBeInstanceOf(StorageApiError);
    fetchMock.mockResolvedValueOnce(new Response(null, { status: 404 }));
    await expect(storage.exists('avatars', 'u/a.jpg')).resolves.toBe(false);
  });
});

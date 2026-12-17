import type { AppConfigService } from '../../config/env.js';
import { SupabaseAuthAdmin } from './supabase-auth-admin.js';

const config = {
  get: (key: string) =>
    key === 'SUPABASE_URL' ? 'http://auth.test' : 'secret',
} as unknown as AppConfigService;

const ID = '0b9a4c1e-5f3d-4a8e-9c7b-2d6f1e3a5b7c';

describe('SupabaseAuthAdmin.softDeleteUser', () => {
  const authAdmin = new SupabaseAuthAdmin(config);
  const fetchMock = vi.fn<typeof fetch>();

  beforeEach(() => {
    fetchMock.mockReset();
    vi.stubGlobal('fetch', fetchMock);
  });

  afterEach(() => vi.unstubAllGlobals());

  // `auth-user-delete` retries the job on a throw, so a user Auth no longer
  // has would be retried for hours.
  it('is done when Auth no longer has the user', async () => {
    // What local Auth answers for an unknown or hard-deleted id.
    fetchMock.mockResolvedValue(
      Response.json(
        { code: 404, error_code: 'user_not_found', msg: 'User not found' },
        { status: 404 },
      ),
    );
    await expect(authAdmin.softDeleteUser(ID)).resolves.toBeUndefined();
  });

  it.each([
    [
      'an outage',
      async () =>
        Response.json(
          { code: 503, msg: 'Service Unavailable' },
          { status: 503 },
        ),
      503,
    ],
    ['a network error', () => Promise.reject(new TypeError('fetch failed')), 0],
  ])('throws on %s, so the job is retried', async (_, answer, status) => {
    fetchMock.mockImplementation(answer);
    await expect(authAdmin.softDeleteUser(ID)).rejects.toMatchObject({
      name: 'AuthRetryableFetchError',
      status,
    });
  });
});

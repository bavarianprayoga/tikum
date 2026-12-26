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

  it('throws on an outage, so the job is retried', async () => {
    fetchMock.mockResolvedValue(
      Response.json({ code: 503, msg: 'Service Unavailable' }, { status: 503 }),
    );
    await expect(authAdmin.softDeleteUser(ID)).rejects.toMatchObject({
      name: 'AuthRetryableFetchError',
      status: 503,
    });
  });
});

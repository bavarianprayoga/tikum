import { timeoutFetch } from './timeout-fetch.js';

/** A fetch that never answers and rejects with the signal's reason once it aborts. */
function hangingFetch(_input: unknown, init: RequestInit): Promise<Response> {
  return new Promise((_resolve, reject) =>
    init.signal!.addEventListener('abort', () => reject(init.signal!.reason)),
  );
}

describe('timeoutFetch', () => {
  beforeEach(() => vi.stubGlobal('fetch', vi.fn(hangingFetch)));
  afterEach(() => vi.unstubAllGlobals());

  it('aborts a request that outlasts the timeout', async () => {
    await expect(timeoutFetch(5)('http://storage.test/')).rejects.toMatchObject(
      { name: 'TimeoutError' },
    );
  });
});

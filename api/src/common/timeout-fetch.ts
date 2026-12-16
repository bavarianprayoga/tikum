/**
 * A `fetch` that aborts after `ms`, as well as on the signal the caller
 * passes, for the Supabase clients that take a custom `fetch`. Node's waits
 * up to undici's 300 s headers and body timeouts
 * (docs/backend/architecture.md § Side effects; MDN: `AbortSignal.timeout`,
 * `AbortSignal.any`).
 */
export function timeoutFetch(ms: number): typeof fetch {
  return (input, init) => {
    const timeout = AbortSignal.timeout(ms);
    return fetch(input, {
      ...init,
      signal: init?.signal ? AbortSignal.any([init.signal, timeout]) : timeout,
    });
  };
}

/**
 * A `fetch` that aborts after `ms`, for the Supabase clients that take a
 * custom `fetch`. It replaces a signal the caller passes; none does. Node's
 * waits up to undici's 300 s headers and body timeouts
 * (docs/backend/architecture.md § Side effects; MDN: `AbortSignal.timeout`).
 */
export function timeoutFetch(ms: number): typeof fetch {
  return (input, init) =>
    fetch(input, { ...init, signal: AbortSignal.timeout(ms) });
}

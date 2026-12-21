// Shared helpers of the Node scripts (fixtures, contract): the perf database,
// tokens, a deterministic PRNG and a small HTTP pool.
import { execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';

export const PERF_HOME = process.env.TIKUM_PERF_HOME ?? join(homedir(), '.cache/tikum-perf');
export const API_URL = process.env.TIKUM_PERF_API_URL ?? `http://127.0.0.1:${process.env.TIKUM_PERF_API_PORT ?? 18080}`;
const DB_CONTAINER = 'supabase_db_tikum-perf';

for (const forbidden of [':8080', ':3000', ':5432']) {
  if (API_URL.includes(forbidden)) throw new Error(`refusing API_URL ${API_URL}`);
}

/** Rows of `query` from the perf database, as parsed JSON. */
export function sql(query) {
  const out = execFileSync(
    'docker',
    ['exec', '-i', DB_CONTAINER, 'psql', '-X', '-q', '-At', '-U', 'postgres', '-d', 'postgres', '-v', 'ON_ERROR_STOP=1'],
    { input: `select coalesce(json_agg(t), '[]') from (${query}) t`, maxBuffer: 1 << 30 },
  );
  return JSON.parse(out.toString());
}

/** T0 of the loaded seed (perf_seed.meta). */
export function seedT0() {
  return new Date(sql('select t0 from perf_seed.meta')[0].t0);
}

export function loadTokens() {
  return JSON.parse(readFileSync(join(PERF_HOME, 'tokens.json'), 'utf8')).tokens;
}

/** mulberry32, seeded from a string: the same choices every run. */
export function rng(seed) {
  let a = 2166136261;
  for (const c of seed) a = Math.imul(a ^ c.charCodeAt(0), 16777619);
  return () => {
    a |= 0;
    a = (a + 0x6d2b79f5) | 0;
    let t = Math.imul(a ^ (a >>> 15), 1 | a);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}
export const pick = (r, list) => list[Math.floor(r() * list.length)];
export function weighted(r, pairs) {
  const total = pairs.reduce((s, [, w]) => s + w, 0);
  let x = r() * total;
  for (const [v, w] of pairs) if ((x -= w) < 0) return v;
  return pairs[pairs.length - 1][0];
}

/** GET with a bearer token (or none); the parsed body when it's JSON. */
export async function get(path, token, extraHeaders = {}) {
  const headers = { ...extraHeaders };
  if (token) headers.authorization = `Bearer ${token}`;
  const res = await fetch(API_URL + path, { headers });
  const text = await res.text();
  let body;
  try {
    body = JSON.parse(text);
  } catch {
    body = text;
  }
  return { status: res.status, headers: res.headers, body };
}

/** Runs `fn` over `items` with at most `n` at a time, in order of the results. */
export async function pool(items, n, fn) {
  const out = new Array(items.length);
  let next = 0;
  await Promise.all(
    Array.from({ length: Math.min(n, items.length) }, async () => {
      while (next < items.length) {
        const i = next++;
        out[i] = await fn(items[i], i);
      }
    }),
  );
  return out;
}

/** `YYYY-MM-DD` of an instant in Asia/Jakarta (UTC+7, no DST). */
export function jakartaDate(instant) {
  return new Date(instant.getTime() + 7 * 3600_000).toISOString().slice(0, 10);
}

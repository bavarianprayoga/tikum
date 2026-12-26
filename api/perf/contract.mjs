// The contract lock: a fixed set of requests whose responses (status, key
// headers, parsed JSON body) must not change while the API is tuned.
//
//   node contract.mjs check [--no-seed] [--out file]
//                                         re-seed (unless --no-seed), request every path of
//                                         contract/paths.json, diff against contract/snapshots.json;
//                                         exits 1 on any difference
//   node contract.mjs record --replace <case name>...
//                                         an intended contract change: re-seed, then re-record only the
//                                         named cases (a name no longer in paths.json is dropped); every
//                                         other snapshot stays byte for byte
//
// Use contract.sh, which holds the perf lock; run.sh --contract runs `check
// --no-seed` inside a mixed load run.
//
// Normalised, because they vary between runs without the contract changing:
// ISO timestamps become offsets from the seed's T0 (and the T0-relative parts
// of cursors, both in paths and in next_cursor); signed Storage URLs lose their
// token and `url_expires_at` its value; request ids are dropped; and
// `*last_seen_at` keeps only null / not null, because ProfileGuard writes
// `last_seen_at = now()` on the requests themselves. Everything else is
// compared exactly: key order ignored, array order kept.
import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { API_URL, get, jakartaDate, pool, seedT0, sql } from './lib.mjs';

const HERE = dirname(fileURLToPath(import.meta.url));
const PATHS = join(HERE, 'contract/paths.json');
const SNAPSHOTS = join(HERE, 'contract/snapshots.json');

// --- Time -------------------------------------------------------------------
const ISO = /^(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2})(?:\.(\d+))?(Z|[+-]\d{2}:\d{2})$/;
const micros = (s) => {
  const m = s.match(ISO);
  return BigInt(Date.parse(m[1] + m[3])) * 1000n + BigInt(((m[2] ?? '') + '000000').slice(0, 6));
};
/** `T0+1d02:03:04.500`: the instant as an offset from T0, with the source's fraction digits. */
function offsetToken(s, t0) {
  const digits = (s.match(ISO)[2] ?? '').length;
  let d = micros(s) - BigInt(t0.getTime()) * 1000n;
  const sign = d < 0n ? '-' : '+';
  if (d < 0n) d = -d;
  const us = d % 1000000n;
  let sec = d / 1000000n;
  const days = sec / 86400n;
  sec %= 86400n;
  const two = (n) => String(n).padStart(2, '0');
  const frac = digits ? `.${String(us).padStart(6, '0').slice(0, digits)}` : '';
  return `T0${sign}${days}d${two(sec / 3600n)}:${two((sec % 3600n) / 60n)}:${two(sec % 60n)}${frac}`;
}
/** The instant `offsetToken` stands for, printed as the API prints it (UTC, `Z`). */
function fromOffsetToken(token, t0) {
  const m = token.match(/^T0([+-])(\d+)d(\d{2}):(\d{2}):(\d{2})(?:\.(\d+))?$/);
  const digits = (m[6] ?? '').length;
  let d = (BigInt(m[2]) * 86400n + BigInt(m[3]) * 3600n + BigInt(m[4]) * 60n + BigInt(m[5])) * 1000000n
    + BigInt(((m[6] ?? '') + '000000').slice(0, 6));
  if (m[1] === '-') d = -d;
  const total = BigInt(t0.getTime()) * 1000n + d;
  const base = new Date(Number(total / 1000000n) * 1000).toISOString().slice(0, 19);
  return `${base}${digits ? `.${String(total % 1000000n).padStart(6, '0').slice(0, digits)}` : ''}Z`;
}

const decodeCursor = (c) => {
  try {
    const v = JSON.parse(Buffer.from(c, 'base64url').toString('utf8'));
    return v !== null && typeof v === 'object' ? v : undefined;
  } catch {
    return undefined;
  }
};
const mapStrings = (v, f) =>
  Array.isArray(v) ? v.map((x) => mapStrings(x, f))
  : v && typeof v === 'object' ? Object.fromEntries(Object.entries(v).map(([k, x]) => [k, mapStrings(x, f)]))
  : typeof v === 'string' ? f(v) : v;
const cursorFromTemplate = (tpl, t0) =>
  Buffer.from(JSON.stringify(mapStrings(tpl, (s) => (s.startsWith('T0') ? fromOffsetToken(s, t0) : s)))).toString('base64url');

/** A path of paths.json with its `{cursor}` and `{date:N}` filled in for this seed. */
function resolve(c, t0) {
  return c.path
    .replace('{cursor}', () => encodeURIComponent(cursorFromTemplate(c.cursor, t0)))
    .replace(/\{date:(-?\d+)\}/g, (_, n) => jakartaDate(new Date(t0.getTime() + Number(n) * 86400_000)));
}

// --- Normalising ------------------------------------------------------------
function normalise(v, t0, key) {
  if (Array.isArray(v)) return v.map((x) => normalise(x, t0, key));
  if (v && typeof v === 'object') {
    const o = {};
    for (const [k, x] of Object.entries(v)) if (k !== 'request_id') o[k] = normalise(x, t0, k);
    return o;
  }
  if (typeof v !== 'string') return v;
  if (key === 'url_expires_at') return '<expiry>';
  if (key?.endsWith('last_seen_at')) return '<last-seen>';
  if (key === 'next_cursor') {
    const d = decodeCursor(v);
    if (d !== undefined) return { $cursor: normalise(d, t0) };
  }
  if (ISO.test(v)) return offsetToken(v, t0);
  if (/[?&]token=/.test(v)) return v.replace(/([?&]token=)[^&]+/, '$1<stripped>');
  return v;
}

async function request(c, t0, tokens) {
  const res = await get(resolve(c, t0), c.user ? tokens[c.user] : null);
  const etag = res.headers.get('etag');
  return {
    status: res.status,
    headers: {
      'content-type': res.headers.get('content-type'),
      'cache-control': res.headers.get('cache-control'),
      etag: etag === null ? null : etag.startsWith('W/') ? 'weak' : 'strong',
      'x-request-id': res.headers.has('x-request-id'),
    },
    body: normalise(res.body, t0),
  };
}

function mintTokens() {
  const users = sql('select p.id, u.email from profiles p join auth.users u on u.id = p.id');
  const input = users.map((u) => `${u.id}\t${u.email}`).join('\n');
  const out = execFileSync('node', [join(HERE, 'tokens.mjs'), '6'], { input, maxBuffer: 1 << 28 });
  return JSON.parse(out.toString()).tokens;
}

/**
 * An intended change to some responses (README § Contract lock): only the
 * named cases are recorded again, from a fresh seed, each printed with its
 * differences from the old snapshot. The file notes which revision replaced
 * which case.
 */
async function replace(names) {
  const { cases } = JSON.parse(readFileSync(PATHS, 'utf8'));
  const file = JSON.parse(readFileSync(SNAPSHOTS, 'utf8'));
  if (!names.length) throw new Error('record --replace needs the names of the cases to record again');
  for (const n of names) {
    if (!cases.some((c) => c.name === n) && !(n in file.snapshots)) throw new Error(`no case named ${JSON.stringify(n)} in paths.json or the snapshots`);
  }
  execFileSync(join(HERE, 'seed.sh'), ['--quiet'], { stdio: ['ignore', 'inherit', 'inherit'] });
  const t0 = seedT0();
  const tokens = mintTokens();
  const revision = execFileSync('docker', ['inspect', '-f', '{{index .Config.Labels "tikum-perf.revision"}}', 'tikum-perf-api']).toString().trim();
  const replaced = (file.replaced ??= {});
  for (const n of names) {
    const c = cases.find((x) => x.name === n);
    if (!c) {
      delete file.snapshots[n];
      replaced[n] = { revision, at: new Date().toISOString(), removed: true };
      console.log(`removed ${n}`);
      continue;
    }
    const now = await request(c, t0, tokens);
    const d = n in file.snapshots ? diff(file.snapshots[n], now) : ['(new case)'];
    file.snapshots[n] = now;
    replaced[n] = { revision, at: new Date().toISOString() };
    console.log([`recorded ${n}: ${now.status}`, ...d.map((l) => `    ${l}`)].join('\n'));
  }
  writeFileSync(SNAPSHOTS, JSON.stringify(file, null, 1) + '\n');
}

/** Readable differences between two normalised responses, as `path: expected -> actual` lines. */
function diff(a, b, path = '', out = []) {
  if (out.length > 40) return out;
  const type = (v) => (Array.isArray(v) ? 'array' : v === null ? 'null' : typeof v);
  if (type(a) !== type(b)) out.push(`${path || '.'}: ${JSON.stringify(a)?.slice(0, 200)} -> ${JSON.stringify(b)?.slice(0, 200)}`);
  else if (type(a) === 'array') {
    if (a.length !== b.length) out.push(`${path}: ${a.length} items -> ${b.length} items`);
    for (let i = 0; i < Math.min(a.length, b.length); i++) diff(a[i], b[i], `${path}[${i}]`, out);
  } else if (type(a) === 'object') {
    for (const k of new Set([...Object.keys(a), ...Object.keys(b)])) {
      if (!(k in a)) out.push(`${path}.${k}: (absent) -> ${JSON.stringify(b[k])?.slice(0, 200)}`);
      else if (!(k in b)) out.push(`${path}.${k}: ${JSON.stringify(a[k])?.slice(0, 200)} -> (absent)`);
      else diff(a[k], b[k], `${path}.${k}`, out);
    }
  } else if (a !== b) out.push(`${path || '.'}: ${JSON.stringify(a)?.slice(0, 200)} -> ${JSON.stringify(b)?.slice(0, 200)}`);
  return out;
}

async function check(args) {
  const out = args.includes('--out') ? args[args.indexOf('--out') + 1] : null;
  if (!args.includes('--no-seed')) execFileSync(join(HERE, 'seed.sh'), ['--quiet'], { stdio: ['ignore', 'inherit', 'inherit'] });
  const { cases } = JSON.parse(readFileSync(PATHS, 'utf8'));
  const { snapshots } = JSON.parse(readFileSync(SNAPSHOTS, 'utf8'));
  const t0 = seedT0();
  const tokens = mintTokens();
  const started = Date.now();
  const results = await pool(cases, 4, (c) => request(c, t0, tokens));
  const lines = [];
  let failed = 0;
  cases.forEach((c, i) => {
    const want = snapshots[c.name];
    const d = want ? diff(want, results[i]) : ['(no snapshot for this case)'];
    if (d.length) {
      failed++;
      lines.push(`✗ ${c.name}  GET ${resolve(c, t0)}${c.user ? `  as ${c.user}` : '  without a token'}`, ...d.map((l) => `    ${l}`));
    }
  });
  const missing = Object.keys(snapshots).filter((n) => !cases.some((c) => c.name === n));
  for (const n of missing) { failed++; lines.push(`✗ ${n}: in the snapshots, not in paths.json`); }
  lines.push(`${failed ? 'FAIL' : 'PASS'}: ${cases.length - failed}/${cases.length} cases match the snapshots (API ${API_URL}, T0 ${t0.toISOString()}, ${((Date.now() - started) / 1000).toFixed(1)} s)`);
  const text = lines.join('\n');
  console.log(text);
  if (out) writeFileSync(out, text + '\n');
  process.exit(failed ? 1 : 0);
}

const [cmd, ...args] = process.argv.slice(2);
if (cmd === 'check') await check(args);
else if (cmd === 'record' && args[0] === '--replace') await replace(args.slice(1));
else {
  console.error('usage: contract.mjs check [--no-seed] [--out file] | record --replace <case name>...');
  process.exit(2);
}

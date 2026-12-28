// k6 load test of the read-only endpoints (api/perf/README.md § Load test).
// Every iteration draws one (user, path) entry of an endpoint's pool in
// fixtures.json, so the user, the ids and the query rotate on every request.
// The draw is a hash of the scenario, the iteration's index in it and a fixed
// seed, not Math.random(): two runs over the same fixtures send the same
// request sequence, so they differ only in the API under test.
//
// Environment:
//   FIXTURES, TOKENS   paths of fixtures.json and tokens.json
//   BASE_URL           the perf API, e.g. http://127.0.0.1:18080
//   MODE               isolated | mixed | steps
//   RATE               requests/s (isolated: per endpoint; mixed: in all)
//   WARMUP, DURATION   seconds per warm-up / measured window
//   ENDPOINTS          isolated only: comma list (default: every endpoint)
//   RATES              isolated only: per-endpoint rates over RATE, e.g. home:6,me_sessions:10
//   REQUESTS           isolated only: measure each endpoint for ceil(REQUESTS / its rate) s
//                      instead of DURATION
//   STEPS              steps only: comma list of rates, DURATION each, mixed weights
//   OUT                the summary JSON to write
//
// Warm-ups are their own scenarios; the stats come from submetrics on the
// measured scenarios only (`scenario:m_*`), one per endpoint, created by
// thresholds (the per-endpoint ones always pass; the per-scenario ones are
// the saturation guards below).
//
// Memory (README § Safety): the init context runs once per VU, so nothing
// large may be parsed or kept at module scope. The fixtures and tokens are
// parsed once, inside the one SharedArray callback, into a single read-only
// array: [meta, ...Authorization headers, ...pool entries]. Each VU keeps only
// `meta` (names, weights, offsets: a few hundred bytes).
import http from 'k6/http';
import { SharedArray } from 'k6/data';
import exec from 'k6/execution';

const BASE_URL = __ENV.BASE_URL;
if (/:(8080|3000|5432\d)\b/.test(BASE_URL)) throw new Error(`refusing BASE_URL ${BASE_URL}`);
const MODE = __ENV.MODE;
const RATE = Number(__ENV.RATE);
const WARMUP = Number(__ENV.WARMUP ?? 45);
const DURATION = Number(__ENV.DURATION ?? 180);
// Never above this many requests/s in all, whatever the arguments say.
const RATE_CEILING = 120;
// The VUs every scenario running at one moment may hold together.
const MAX_TOTAL_VUS = 150;
// Little's law: VUs = rate × latency, sized for 1 s (beyond that p95 > 1 s
// aborts the run anyway). Every VU is pre-allocated: k6 drops the iterations
// that arrive while it initialises an unplanned VU, and on 21 Dec 2026 that
// alone tripped the dropped-iterations guard at 20 req/s with p50 at 24 ms.
const LATENCY_BOUND_S = 1;
// A scenario holds its VUs until gracefulStop after its end, so scenarios are
// GAP apart and never overlap: VUs are reused, not added up.
const GRACEFUL_STOP = 2;
const GAP = 3;

const data = new SharedArray('perf', () => {
  const fixtures = JSON.parse(open(__ENV.FIXTURES));
  const tokens = JSON.parse(open(__ENV.TOKENS)).tokens;
  const names = Object.keys(fixtures.endpoints);
  const offsets = {};
  let at = 1 + fixtures.users.length;
  for (const name of names) {
    offsets[name] = [at, fixtures.endpoints[name].length];
    at += fixtures.endpoints[name].length;
  }
  return [
    { names, weights: fixtures.weights, offsets, headerOffset: 1 },
    ...fixtures.users.map((id) => `Bearer ${tokens[id]}`),
    ...names.flatMap((name) => fixtures.endpoints[name]),
  ];
});
const meta = data[0];
const names = meta.names;

// A number in [0, 1) fixed by the scenario, this iteration's index in it
// (unique across VUs) and `salt`: FNV-1a over the three, then murmur3's
// finaliser.
const DRAW_SEED = 'tikum-perf/draw/1';
function draw(salt) {
  const key = `${DRAW_SEED}/${exec.scenario.name}/${exec.scenario.iterationInTest}/${salt}`;
  let h = 2166136261;
  for (let i = 0; i < key.length; i++) h = Math.imul(h ^ key.charCodeAt(i), 16777619);
  h = Math.imul(h ^ (h >>> 16), 0x85ebca6b);
  h = Math.imul(h ^ (h >>> 13), 0xc2b2ae35);
  return ((h ^ (h >>> 16)) >>> 0) / 4294967296;
}

// Mixed: endpoints drawn by their production volume.
const cumulative = [];
let total = 0;
for (const name of names) {
  total += meta.weights[name];
  cumulative.push([total, name]);
}
function weightedEndpoint() {
  const x = draw('endpoint') * total;
  for (const [c, name] of cumulative) if (x < c) return name;
  return cumulative[cumulative.length - 1][1];
}

function hit(name) {
  const [start, length] = meta.offsets[name];
  const e = data[start + Math.floor(draw('entry') * length)];
  http.get(BASE_URL + e.p, {
    // k6 asks for no compression by default; the app's HttpClient asks for gzip.
    headers: { Authorization: data[meta.headerOffset + e.u], 'Accept-Encoding': 'gzip' },
    tags: { endpoint: name, name },
    timeout: '10s',
  });
}

const scenario = (rate, start, duration, exec_, env = {}) => {
  if (!(rate > 0 && rate <= RATE_CEILING)) throw new Error(`rate ${rate} outside (0, ${RATE_CEILING}] req/s`);
  return {
    executor: 'constant-arrival-rate',
    rate,
    timeUnit: '1s',
    duration: `${duration}s`,
    startTime: `${start}s`,
    preAllocatedVUs: Math.max(5, Math.ceil(rate * LATENCY_BOUND_S)),
    maxVUs: Math.max(5, Math.ceil(rate * LATENCY_BOUND_S)),
    exec: exec_,
    env,
    gracefulStop: `${GRACEFUL_STOP}s`,
  };
};

const scenarios = {};
const thresholds = {};
// Saturation (README § Safety): in a measured window, the first dropped
// iteration, p95 over 1 s or more than 1% errors aborts the whole run, so a
// step never climbs past it. A warm-up aborts on errors only: it absorbs the
// cold start (a fresh pool, cold plan caches), where the first requests take
// 1–2 s without the system being saturated; a saturated system still aborts
// within a second of the measured window that follows.
const abort = (threshold) => ({ threshold, abortOnFail: true, delayAbortEval: '10s' });
const warmup = (scenarioName) => {
  thresholds[`http_req_failed{scenario:${scenarioName}}`] = [abort('rate<0.01')];
};
const measured = (scenarioName, endpoints) => {
  thresholds[`dropped_iterations{scenario:${scenarioName}}`] = [{ threshold: 'count<1', abortOnFail: true }];
  thresholds[`http_req_duration{scenario:${scenarioName}}`] = [abort('p(95)<1000')];
  thresholds[`http_req_failed{scenario:${scenarioName}}`] = [abort('rate<0.01')];
  thresholds[`http_reqs{scenario:${scenarioName}}`] = ['count>=0'];
  for (const name of endpoints) {
    thresholds[`http_req_duration{scenario:${scenarioName},endpoint:${name}}`] = ['max>=0'];
    thresholds[`http_req_failed{scenario:${scenarioName},endpoint:${name}}`] = ['rate>=0'];
    thresholds[`http_reqs{scenario:${scenarioName},endpoint:${name}}`] = ['count>=0'];
  }
};

// Measured windows, for run.sh's pg_stat_statements snapshots: [name, start, end] in s.
const windows = [];
if (MODE === 'isolated') {
  const list = __ENV.ENDPOINTS ? __ENV.ENDPOINTS.split(',') : names;
  const rates = Object.fromEntries((__ENV.RATES || '').split(',').filter(Boolean).map((x) => [x.split(':')[0], Number(x.split(':')[1])]));
  for (const name of Object.keys(rates)) if (!meta.offsets[name]) throw new Error(`unknown endpoint ${name} in RATES`);
  const requests = Number(__ENV.REQUESTS || 0);
  let t = 0;
  for (const name of list) {
    if (!meta.offsets[name]) throw new Error(`unknown endpoint ${name}`);
    const rate = rates[name] ?? RATE;
    const duration = requests ? Math.ceil(requests / rate) : DURATION;
    scenarios[`w_${name}`] = scenario(rate, t, WARMUP, 'one', { EP: name });
    warmup(`w_${name}`);
    t += WARMUP + GAP;
    scenarios[`m_${name}`] = scenario(rate, t, duration, 'one', { EP: name });
    measured(`m_${name}`, [name]);
    windows.push([`m_${name}`, t, t + duration]);
    t += duration + GAP;
  }
} else if (MODE === 'mixed') {
  scenarios.w_mixed = scenario(RATE, 0, WARMUP, 'mixed');
  warmup('w_mixed');
  scenarios.m_mixed = scenario(RATE, WARMUP + GAP, DURATION, 'mixed');
  measured('m_mixed', names);
  windows.push(['m_mixed', WARMUP + GAP, WARMUP + GAP + DURATION]);
} else if (MODE === 'steps') {
  const steps = __ENV.STEPS.split(',').map(Number);
  for (let i = 1; i < steps.length; i++) {
    if (!(steps[i] > steps[i - 1])) throw new Error(`steps must rise: ${__ENV.STEPS}`);
  }
  scenarios.w_steps = scenario(steps[0], 0, WARMUP, 'mixed');
  warmup('w_steps');
  let t = WARMUP + GAP;
  for (const rate of steps) {
    scenarios[`m_${rate}`] = scenario(rate, t, DURATION, 'mixed');
    measured(`m_${rate}`, names);
    windows.push([`m_${rate}`, t, t + DURATION]);
    t += DURATION + GAP;
  }
} else {
  throw new Error(`MODE must be isolated, mixed or steps, not ${MODE}`);
}

// The VU cap, checked the way k6 plans: a scenario holds maxVUs from its
// start until gracefulStop after its end.
const edges = Object.values(scenarios).map((s) => [parseInt(s.startTime), parseInt(s.startTime) + parseInt(s.duration) + GRACEFUL_STOP, s.maxVUs]);
for (const [start] of edges) {
  const vus = edges.filter(([a, b]) => a <= start && start < b).reduce((sum, [, , v]) => sum + v, 0);
  if (vus > MAX_TOTAL_VUS) throw new Error(`${vus} VUs at ${start} s, over the cap of ${MAX_TOTAL_VUS}`);
}

export const options = {
  scenarios,
  thresholds,
  discardResponseBodies: true,
  summaryTrendStats: ['p(50)', 'p(95)', 'p(99)', 'max'],
};

// Scenario time 0 is right after setup(), so this line dates every window.
export function setup() {
  console.log(`PERF_SCHEDULE ${JSON.stringify({ t0: Date.now(), windows })}`);
}

export function one() {
  hit(__ENV.EP);
}

export function mixed() {
  hit(weightedEndpoint());
}

export function handleSummary(data) {
  return { [__ENV.OUT]: JSON.stringify(data) };
}

// k6 load test of the read-only endpoints (api/perf/README.md § Load test).
// Every iteration draws one (user, path) entry of an endpoint's pool in
// fixtures.json, so the user, the ids and the query rotate on every request.
//
// Environment:
//   FIXTURES, TOKENS   paths of fixtures.json and tokens.json
//   BASE_URL           the perf API, e.g. http://127.0.0.1:18080
//   MODE               isolated | mixed | steps
//   RATE               requests/s (isolated: per endpoint; mixed: in all)
//   WARMUP, DURATION   seconds per warm-up / measured window
//   ENDPOINTS          isolated only: comma list (default: every endpoint)
//   STEPS              steps only: comma list of rates, DURATION each, mixed weights
//   OUT                the summary JSON to write
//
// Warm-ups are their own scenarios; the stats come from submetrics on the
// measured scenarios only (`scenario:m_*`), one per endpoint, created by
// thresholds that always pass.
import http from 'k6/http';
import { SharedArray } from 'k6/data';

const fixtures = JSON.parse(open(__ENV.FIXTURES));
const tokenFile = JSON.parse(open(__ENV.TOKENS)).tokens;
const BASE_URL = __ENV.BASE_URL;
if (/:(8080|3000|5432\d)\b/.test(BASE_URL)) throw new Error(`refusing BASE_URL ${BASE_URL}`);
const MODE = __ENV.MODE;
const RATE = Number(__ENV.RATE);
const WARMUP = Number(__ENV.WARMUP ?? 45);
const DURATION = Number(__ENV.DURATION ?? 180);
const GAP = 5;

const headers = new SharedArray('headers', () => fixtures.users.map((id) => `Bearer ${tokenFile[id]}`));
const names = Object.keys(fixtures.endpoints);
const pools = {};
for (const name of names) pools[name] = new SharedArray(name, () => fixtures.endpoints[name]);

// Mixed: endpoints drawn by their production volume.
const weights = fixtures.weights;
const cumulative = [];
let total = 0;
for (const name of names) {
  total += weights[name];
  cumulative.push([total, name]);
}
function weightedEndpoint() {
  const x = Math.random() * total;
  for (const [c, name] of cumulative) if (x < c) return name;
  return cumulative[cumulative.length - 1][1];
}

function hit(name) {
  const list = pools[name];
  const e = list[Math.floor(Math.random() * list.length)];
  http.get(BASE_URL + e.p, {
    headers: { Authorization: headers[e.u] },
    tags: { endpoint: name, name },
    timeout: '30s',
  });
}

const scenario = (rate, start, duration, exec_, env = {}) => ({
  executor: 'constant-arrival-rate',
  rate,
  timeUnit: '1s',
  duration: `${duration}s`,
  startTime: `${start}s`,
  preAllocatedVUs: Math.max(10, Math.ceil(rate / 2)),
  // Up to ~1 s of latency per in-flight request before iterations drop.
  maxVUs: Math.max(60, rate),
  exec: exec_,
  env,
  gracefulStop: '10s',
});

const scenarios = {};
const thresholds = {};
const measured = (scenarioName, endpoints) => {
  thresholds[`http_req_duration{scenario:${scenarioName}}`] = ['max>=0'];
  thresholds[`http_req_failed{scenario:${scenarioName}}`] = ['rate>=0'];
  thresholds[`http_reqs{scenario:${scenarioName}}`] = ['count>=0'];
  thresholds[`dropped_iterations{scenario:${scenarioName}}`] = ['count>=0'];
  for (const name of endpoints) {
    thresholds[`http_req_duration{scenario:${scenarioName},endpoint:${name}}`] = ['max>=0'];
    thresholds[`http_req_failed{scenario:${scenarioName},endpoint:${name}}`] = ['rate>=0'];
    thresholds[`http_reqs{scenario:${scenarioName},endpoint:${name}}`] = ['count>=0'];
  }
};

if (MODE === 'isolated') {
  const list = __ENV.ENDPOINTS ? __ENV.ENDPOINTS.split(',') : names;
  let t = 0;
  for (const name of list) {
    scenarios[`w_${name}`] = scenario(RATE, t, WARMUP, 'one', { EP: name });
    scenarios[`m_${name}`] = scenario(RATE, t + WARMUP, DURATION, 'one', { EP: name });
    measured(`m_${name}`, [name]);
    t += WARMUP + DURATION + GAP;
  }
} else if (MODE === 'mixed') {
  scenarios.w_mixed = scenario(RATE, 0, WARMUP, 'mixed');
  scenarios.m_mixed = scenario(RATE, WARMUP, DURATION, 'mixed');
  measured('m_mixed', names);
} else if (MODE === 'steps') {
  const steps = __ENV.STEPS.split(',').map(Number);
  scenarios.w_steps = scenario(steps[0], 0, WARMUP, 'mixed');
  let t = WARMUP;
  for (const rate of steps) {
    scenarios[`m_${rate}`] = scenario(rate, t, DURATION, 'mixed');
    measured(`m_${rate}`, names);
    t += DURATION;
  }
} else {
  throw new Error(`MODE must be isolated, mixed or steps, not ${MODE}`);
}

export const options = {
  scenarios,
  thresholds,
  discardResponseBodies: true,
  summaryTrendStats: ['avg', 'min', 'med', 'p(50)', 'p(95)', 'p(99)', 'max'],
};

export function one() {
  hit(__ENV.EP);
}

export function mixed() {
  hit(weightedEndpoint());
}

export function handleSummary(data) {
  return { [__ENV.OUT]: JSON.stringify(data) };
}

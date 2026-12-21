// Markdown tables from run directories (run.sh).
//
//   node report.mjs run <run-dir>                      one run: per endpoint and all together
//   node report.mjs compare <run-a> <run-b> [...]      the same endpoints side by side, with |Δp95| and |Δp99|
//   node report.mjs gate <ci-noise.json> --base <run-dir>... --head <run-dir>...
//                                                      the CI decision (README § CI): exit 1 on a p99 regression
//                                                      beyond the noise floor or a run that didn't complete
import { existsSync, readFileSync } from 'node:fs';
import { basename, join } from 'node:path';

const ms = (v) => (v === undefined ? '–' : v < 10 ? v.toFixed(1) : Math.round(v).toString());
const pct = (v) => (v === undefined ? '–' : `${(v * 100).toFixed(2)}%`);

/** { scenario: { all: stats, endpoints: { name: stats } }, dropped: {scenario: n} } from a k6 summary. */
export function load(dir) {
  const summary = JSON.parse(readFileSync(join(dir, 'summary.json'), 'utf8'));
  const meta = JSON.parse(readFileSync(join(dir, 'meta.json'), 'utf8'));
  const scenarios = {};
  const at = (s) => (scenarios[s] ??= { all: {}, endpoints: {}, dropped: 0 });
  for (const [key, m] of Object.entries(summary.metrics)) {
    const match = key.match(/^(\w+)\{scenario:([^,}]+)(?:,endpoint:([^}]+))?\}$/);
    if (!match) continue;
    const [, metric, scenario, endpoint] = match;
    const s = at(scenario);
    if (metric === 'dropped_iterations') { s.dropped = m.values.count; continue; }
    const target = endpoint ? (s.endpoints[endpoint] ??= {}) : s.all;
    if (metric === 'http_req_duration') Object.assign(target, { p50: m.values['p(50)'], p95: m.values['p(95)'], p99: m.values['p(99)'], max: m.values.max, avg: m.values.avg });
    if (metric === 'http_req_failed') target.err = m.values.rate;
    if (metric === 'http_reqs') target.n = m.values.count;
  }
  return { meta, scenarios };
}

/** One row per endpoint (isolated: each from its own scenario), then all together (mixed). */
export function rows(run) {
  const out = {};
  const { meta, scenarios } = run;
  if (meta.mode === 'isolated') {
    for (const [name, s] of Object.entries(scenarios)) {
      if (!name.startsWith('m_')) continue;
      const ep = name.replace(/^m_/, '');
      out[ep] = { ...s.endpoints[ep], dropped: s.dropped };
    }
  } else if (meta.mode === 'mixed') {
    const s = scenarios.m_mixed;
    for (const [ep, v] of Object.entries(s.endpoints)) out[ep] = v;
    out['(all)'] = { ...s.all, dropped: s.dropped };
  }
  return out;
}

const order = (names) =>
  [...names].sort((a, b) => (a === '(all)') - (b === '(all)') || a.localeCompare(b));

function runReport(dir) {
  const run = load(dir);
  const { meta } = run;
  const lines = [];
  lines.push(`## ${meta.mode} run ${dir.split('/').pop()}`, '');
  lines.push(`API ${meta.api_revision.slice(0, 12)} · ${meta.mode === 'steps' ? `steps ${meta.steps} req/s` : `${meta.rate} req/s${meta.mode === 'isolated' ? ' per endpoint' : ''}`} · warm-up ${meta.warmup_s} s (excluded) · measured ${meta.duration_s} s${meta.mode === 'isolated' ? ' per endpoint' : ''} · proxy +${meta.latency_ms_each_way} ms each way · load before ${meta.loadavg_before} · seed T0 ${meta.seed_t0}`, '');
  if (meta.mode === 'steps') {
    lines.push('| Target req/s | Requests | p50 ms | p95 ms | p99 ms | max ms | Errors | Dropped iterations |', '| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |');
    const steps = Object.entries(run.scenarios).filter(([k]) => /^m_\d+$/.test(k)).sort((a, b) => Number(a[0].slice(2)) - Number(b[0].slice(2)));
    for (const [k, s] of steps) lines.push(`| ${k.slice(2)} | ${s.all.n} | ${ms(s.all.p50)} | ${ms(s.all.p95)} | ${ms(s.all.p99)} | ${ms(s.all.max)} | ${pct(s.all.err)} | ${s.dropped} |`);
    lines.push('');
    // Per step, the slowest endpoints by p50, to see where queueing starts.
    for (const [k, s] of steps) {
      const top = Object.entries(s.endpoints).sort((a, b) => b[1].p50 - a[1].p50).slice(0, 5);
      lines.push(`- ${k.slice(2)} req/s: slowest p50 ${top.map(([n, v]) => `${n} ${ms(v.p50)}`).join(', ')}`);
    }
  } else {
    const r = rows(run);
    lines.push('| Endpoint | Requests | p50 ms | p95 ms | p99 ms | max ms | Errors |' + (meta.mode === 'isolated' ? ' Dropped |' : ''),
      '| --- | ---: | ---: | ---: | ---: | ---: | ---: |' + (meta.mode === 'isolated' ? ' ---: |' : ''));
    for (const ep of order(Object.keys(r))) {
      const v = r[ep];
      lines.push(`| ${ep} | ${v.n ?? 0} | ${ms(v.p50)} | ${ms(v.p95)} | ${ms(v.p99)} | ${ms(v.max)} | ${pct(v.err)} |` + (meta.mode === 'isolated' ? ` ${v.dropped} |` : ''));
    }
    if (meta.mode === 'mixed') lines.push('', `Dropped iterations: ${r['(all)'].dropped}`);
  }
  // Side effects and the machine, for judging the numbers.
  const tsv = (f) => existsSync(join(dir, f)) ? Object.fromEntries(readFileSync(join(dir, f), 'utf8').trim().split('\n').map((l) => { const [t, ...v] = l.split('\t'); return [t, v.map(Number)]; })) : {};
  const before = tsv('tables-before.tsv');
  const after = tsv('tables-after.tsv');
  const writes = [];
  const vacuums = [];
  for (const [t, a] of Object.entries(after)) {
    const b = before[t] ?? [0, 0, 0, 0, 0];
    const d = a.map((x, i) => x - b[i]);
    if (d[0] || d[1] || d[2]) writes.push(`${t} +${d[0]} ins, +${d[1]} upd, +${d[2]} del`);
    if (d[3] || d[4]) vacuums.push(`${t} ${d[3]} autovacuum, ${d[4]} autoanalyze`);
  }
  lines.push('', `Table writes during the run: ${writes.length ? writes.join('; ') : 'none'}.`);
  lines.push(`Autovacuum during the run: ${vacuums.length ? vacuums.join('; ') : 'none'}.`);
  if (existsSync(join(dir, 'api-5xx.log'))) {
    const n = readFileSync(join(dir, 'api-5xx.log'), 'utf8').trim().split('\n').filter(Boolean).length;
    lines.push(`API 5xx/ERROR log lines: ${n}.`);
  }
  if (existsSync(join(dir, 'vmstat.log'))) {
    const v = readFileSync(join(dir, 'vmstat.log'), 'utf8').trim().split('\n').slice(3).map((l) => l.trim().split(/\s+/).map(Number));
    if (v.length) {
      const idle = v.map((x) => x[14]);
      const steal = v.map((x) => x[16] ?? 0);
      const runq = v.map((x) => x[0]);
      lines.push(`vmstat (5 s samples, the first since-boot line left out): CPU idle min ${Math.min(...idle)}% / mean ${Math.round(idle.reduce((a, b) => a + b) / idle.length)}%, run queue max ${Math.max(...runq)}, steal max ${Math.max(...steal)}%.`);
    }
  }
  return lines.join('\n');
}

function compare(dirs) {
  const runs = dirs.map((d) => ({ dir: d, r: rows(load(d)), meta: load(d).meta }));
  const names = order(new Set(runs.flatMap((x) => Object.keys(x.r))));
  const lines = [];
  const label = (i) => `run ${i + 1}`;
  lines.push(`Runs: ${runs.map((x, i) => `${label(i)} = ${x.dir.split('/').pop()}`).join(', ')}`, '');
  const head = ['Endpoint', ...runs.flatMap((_, i) => [`${label(i)} p95`, `${label(i)} p99`])];
  if (runs.length >= 2) head.push('|Δp95| ms', '|Δp95| %', '|Δp99| ms', '|Δp99| %');
  lines.push(`| ${head.join(' | ')} |`, `| --- | ${head.slice(1).map(() => '---:').join(' | ')} |`);
  for (const ep of names) {
    const cells = [ep];
    for (const x of runs) cells.push(ms(x.r[ep]?.p95), ms(x.r[ep]?.p99));
    if (runs.length >= 2) {
      const [a, b] = [runs[runs.length - 2].r[ep], runs[runs.length - 1].r[ep]];
      if (a && b) {
        const d95 = Math.abs(a.p95 - b.p95);
        const d99 = Math.abs(a.p99 - b.p99);
        cells.push(ms(d95), `${((d95 / Math.min(a.p95, b.p95)) * 100).toFixed(1)}%`, ms(d99), `${((d99 / Math.min(a.p99, b.p99)) * 100).toFixed(1)}%`);
      } else cells.push('–', '–', '–', '–');
    }
    lines.push(`| ${cells.join(' | ')} |`);
  }
  if (runs.length >= 2) lines.push('', 'Δ compares the last two runs listed; % is relative to the smaller of the two.');
  return lines.join('\n');
}

/**
 * Base against head, each side the best (lowest) p99 of its runs: runner
 * noise only ever adds latency, usually to one run's tail, while a real
 * regression slows every run. Rows: the isolated runs per endpoint and the
 * mixed runs' (all) row only (a mixed run gives most
 * endpoints too few requests for their own p99, README § Noise floor). A row
 * regresses when head's p99 exceeds base's by more than its CI noise floor and
 * by more than 5%. Every run must have completed (outcome ok): a saturated or
 * invalid run measured nothing comparable. Returns [markdown, failed].
 */
function gate(noiseFile, args) {
  const floors = JSON.parse(readFileSync(noiseFile, 'utf8')).p99_floor_ms;
  const sides = { base: [], head: [] };
  let side;
  for (const a of args) {
    if (a === '--base' || a === '--head') side = a.slice(2);
    else sides[side].push(a);
  }
  const problems = [];
  const collect = (dirs, which) => {
    const out = {};
    for (const dir of dirs) {
      const run = load(dir);
      if (run.meta.outcome !== 'ok') problems.push(`${which} run ${basename(dir)} ended \`${run.meta.outcome}\``);
      for (const [ep, v] of Object.entries(rows(run))) {
        if (run.meta.mode === 'mixed' && ep !== '(all)') continue;
        (out[run.meta.mode === 'mixed' ? 'mixed (all)' : ep] ??= []).push(v);
      }
    }
    return out;
  };
  const base = collect(sides.base, 'base');
  const head = collect(sides.head, 'head');
  const mean = (list, k) => list.reduce((s, v) => s + v[k], 0) / list.length;
  const best = (list, k) => Math.min(...list.map((v) => v[k]));
  const runs = (list) => list.map((v) => ms(v.p99)).join(', ');
  const lines = [
    '| Endpoint | Requests per run | Base p95 ms | Head p95 ms | Base p99 ms, best (runs) | Head p99 ms, best (runs) | Δp99 ms | Δp99 | CI floor ms | |',
    '| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- |',
  ];
  const names = [...new Set([...Object.keys(base), ...Object.keys(head)])].sort((a, b) => a.startsWith('mixed') - b.startsWith('mixed') || a.localeCompare(b));
  for (const ep of names) {
    const [b, h, floor] = [base[ep], head[ep], floors[ep]];
    if (!b || !h || b.length !== h.length) {
      problems.push(`${ep}: ${b?.length ?? 0} base and ${h?.length ?? 0} head runs`);
      continue;
    }
    if (floor === undefined) problems.push(`${ep}: no CI noise floor in ${basename(noiseFile)}`);
    const [b99, h99] = [best(b, 'p99'), best(h, 'p99')];
    const d = h99 - b99;
    const regressed = floor !== undefined && d > floor && d > 0.05 * b99;
    lines.push(`| ${ep} | ${Math.round(mean(b, 'n'))} | ${ms(best(b, 'p95'))} | ${ms(best(h, 'p95'))} | ${ms(b99)} (${runs(b)}) | ${ms(h99)} (${runs(h)}) | ${d >= 0 ? '+' : '−'}${ms(Math.abs(d))} | ${d >= 0 ? '+' : '−'}${Math.abs((d / b99) * 100).toFixed(1)}% | ${floor ?? '–'} | ${regressed ? '**regression**' : 'ok'} |`);
    if (regressed) problems.push(`${ep}: p99 ${ms(b99)} → ${ms(h99)} ms, +${ms(d)} ms over a floor of ${floor} ms`);
  }
  lines.push('', `Base: ${sides.base.map((d) => basename(d)).join(', ')}.`, `Head: ${sides.head.map((d) => basename(d)).join(', ')}.`, '');
  lines.push(problems.length ? `**FAIL**\n\n${problems.map((p) => `- ${p}`).join('\n')}` : '**PASS**: no p99 regression beyond the CI noise floor and 5%.');
  return [lines.join('\n'), problems.length > 0];
}

const [cmd, ...args] = process.argv.slice(2);
if (cmd === 'run') console.log(runReport(args[0]));
else if (cmd === 'compare') console.log(compare(args));
else if (cmd === 'gate') {
  const [text, failed] = gate(args[0], args.slice(1));
  console.log(text);
  process.exit(failed ? 1 : 0);
} else {
  console.error('usage: report.mjs run <dir> | compare <dir> <dir> [...] | gate <ci-noise.json> --base <dir>... --head <dir>...');
  process.exit(2);
}

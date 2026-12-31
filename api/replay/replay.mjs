// Puts fixed bugs back, one at a time, and checks that CI still goes red
// (README.md). It runs the scripts ci.yml runs, in the checkout it lies in.
//
//   node replay.mjs [--shard=0/8] [--bugs=dir] [--out=file] [--only=check,check] [id…]
//
// Fails when a patch no longer applies, or when a check that bugs.jsonl names
// under `by` no longer goes red on its bug.
//
// --bugs   the directory with bugs.jsonl and patches/ (default: this one)
// --only   run only these package.json scripts
import { execFileSync, spawn } from 'node:child_process';
import { appendFileSync, existsSync, readFileSync, rmSync } from 'node:fs';
import { basename, join } from 'node:path';
import { parseArgs } from 'node:util';
import pg from 'pg';

const API = join(import.meta.dirname, '..');
const ROOT = join(API, '..');
const { values: options, positionals: ids } = parseArgs({
  allowPositionals: true,
  options: {
    shard: { type: 'string', default: '0/1' },
    bugs: { type: 'string', default: import.meta.dirname },
    out: { type: 'string' },
    only: { type: 'string' },
  },
});

const env = Object.fromEntries(
  readFileSync(join(API, '.env'), 'utf8')
    .split('\n')
    .filter((line) => line.includes('='))
    .map((line) => [line.slice(0, line.indexOf('=')), line.slice(line.indexOf('=') + 1)]),
);
const local = ['127.0.0.1', 'localhost'];
if (!local.includes(new URL(env.DATABASE_URL).hostname))
  throw new Error('replay.mjs empties the database: point api/.env at a local one');

// The scripts of ci.yml, so a check added there is replayed too. Not
// format:check (the patches are formatted) and duplicates (it can't fail a merge).
const ci = readFileSync(join(ROOT, '.github/workflows/ci.yml'), 'utf8');
const scripts = [...new Set([...ci.matchAll(/pnpm --filter api ([\w:]+)/g)].map((m) => m[1]))]
  .filter((s) => !['exec', 'format:check', 'duplicates', 'db:types'].includes(s))
  .filter((s) => !options.only || options.only.split(',').includes(s));
const usesDatabase = (script) => /integration|e2e/.test(script);

const git = (...args) => execFileSync('git', args, { cwd: ROOT, encoding: 'utf8', stdio: 'pipe' });

function run(command, args) {
  return new Promise((resolve) => {
    const child = spawn(command, args, { cwd: API, env: { ...process.env, CI: '1', NO_COLOR: '1' } });
    let output = '';
    child.stdout.on('data', (d) => (output += d));
    child.stderr.on('data', (d) => (output += d));
    child.on('close', (code) => resolve({ failed: code !== 0, output }));
  });
}

/** What failed: the full names of the failed tests, else the lines that name an error. */
function reasons(script, output, report) {
  if (report && existsSync(report)) {
    const files = JSON.parse(readFileSync(report, 'utf8')).testResults;
    const failed = files.flatMap((file) => file.assertionResults.filter((t) => t.status === 'failed').map((t) => `${basename(file.name)} > ${t.fullName}`));
    // A file that didn't compile or boot has no test results.
    const broken = files.filter((file) => file.status === 'failed' && !file.assertionResults.some((t) => t.status === 'failed'));
    const names = [...failed, ...broken.map((file) => `${basename(file.name)}: ${file.message.split('\n')[0]}`)];
    if (names.length) return names;
  }
  const lines = output.split('\n').filter((line) => /error|×|✖|warning/i.test(line));
  return [...new Set(lines)].slice(0, 8).map((line) => `${script}: ${line.trim().slice(0, 220)}`);
}

/** Runs the checks at the same time and returns those that failed with what failed. */
async function check(names) {
  const results = await Promise.all(
    names.map(async (name) => {
      const report = name.startsWith('test') ? join(API, 'dist', `${name.replace(':', '-')}.json`) : undefined;
      if (report) rmSync(report, { force: true });
      const result = await run('pnpm', ['run', name, ...(report ? ['--reporter=json', `--outputFile=${report}`] : [])]);
      return result.failed ? reasons(name, result.output, report).map((reason) => ({ check: name, reason })) : [];
    }),
  );
  return results.flat();
}

/** Leaves the reference data. A failed test may have skipped its clean-up. */
async function emptyDatabase() {
  const client = new pg.Client({ connectionString: env.DATABASE_URL });
  await client.connect();
  await client.query('truncate public.profiles cascade; delete from auth.users');
  await client.query("do $$ begin if to_regclass('pgboss.job') is not null then delete from pgboss.job; end if; end $$");
  await client.end();
}

async function migrate(file) {
  const client = new pg.Client({ connectionString: env.DATABASE_URL });
  await client.connect();
  await client.query(readFileSync(join(ROOT, file), 'utf8'));
  await client.end();
}

const resetDatabase = () =>
  execFileSync('pnpm', ['exec', 'supabase', 'db', 'reset', '--local', ...(process.env.REPLAY_SUPABASE_WORKDIR ? ['--workdir', process.env.REPLAY_SUPABASE_WORKDIR] : [])], { cwd: ROOT, stdio: 'pipe' });

/** Runs every check CI runs, also after one failed, and returns what failed. */
async function runChecks() {
  const failures = [];
  const built = await run('pnpm', ['run', 'build']);
  // A stale generated document would go red whatever the bug is.
  if (!built.failed) await run('node', ['dist/openapi.js', '../docs/backend/api/openapi.json']);
  else if (scripts.includes('build')) failures.push(...reasons('build', built.output).map((reason) => ({ check: 'build', reason })));
  failures.push(...(await check(scripts.filter((s) => s !== 'build' && !usesDatabase(s)))));
  for (const script of scripts.filter(usesDatabase)) {
    let failed = await check([script]);
    if (failed.length) {
      // Only what fails twice counts: a test that fails now and then is no catch.
      await emptyDatabase();
      const again = new Set((await check([script])).map((f) => f.reason));
      failed = failed.filter((f) => again.has(f.reason));
    }
    failures.push(...failed);
  }
  return failures;
}

async function replay(id) {
  const patch = join(options.bugs, 'patches', `${id}.patch`);
  try {
    git('apply', '--index', '--3way', patch);
  } catch (error) {
    git('reset', '--hard', '--quiet');
    return { id, result: 'stale', failures: [String(error.stderr).trim().split('\n').slice(0, 3).join(' | ')].map((reason) => ({ check: 'git apply', reason })) };
  }
  const migrations = git('diff', '--cached', '--name-only', '--diff-filter=A').split('\n').filter((f) => f.startsWith('supabase/migrations/'));
  try {
    if (scripts.some(usesDatabase)) await emptyDatabase();
    for (const file of migrations) await migrate(file);
    if (migrations.length) await run('pnpm', ['run', 'db:types']);

    const failures = await runChecks();
    return { id, result: failures.length ? 'red' : 'green', failures };
  } finally {
    git('reset', '--hard', '--quiet');
    if (migrations.length) resetDatabase();
  }
}

if (git('status', '--porcelain', '--untracked-files=no').trim()) throw new Error('replay.mjs resets the checkout: commit or stash first');
const bugs = readFileSync(join(options.bugs, 'bugs.jsonl'), 'utf8').trim().split('\n').map((line) => JSON.parse(line));
const [shard, shards] = options.shard.split('/').map(Number);
const chosen = bugs
  .filter((bug) => existsSync(join(options.bugs, 'patches', `${bug.id}.patch`)))
  .filter((bug) => !ids.length || ids.includes(bug.id))
  .filter((_, i) => i % shards === shard);
// Without this a broken environment would count every bug as caught.
const clean = await runChecks();
git('reset', '--hard', '--quiet');
if (clean.length) throw new Error(`The checkout is red without a bug: ${JSON.stringify(clean)}`);

/** What went red: the names of the spec files, or the script for the others. */
const catchersOf = (failures) => [...new Set(failures.map(({ check, reason }) => (check.startsWith('test') ? reason.split(/[\s:]/)[0].replace(/\.ts$/, '') : check)))];

for (const bug of chosen) {
  const started = Date.now();
  const { result, failures } = await replay(bug.id);
  const by = catchersOf(failures);
  const lost = options.only ? [] : result === 'stale' ? ['the patch no longer applies'] : (bug.by ?? []).filter((name) => !by.includes(name)).map((name) => `${name} no longer catches it`);
  const seconds = Math.round((Date.now() - started) / 1000);
  console.log(`${bug.id} ${result} ${by} ${seconds}s`);
  for (const what of lost) console.log(`::error::${bug.id} (${bug.what}): ${what}`);
  if (lost.length) process.exitCode = 1;
  if (options.out) appendFileSync(options.out, `${JSON.stringify({ id: bug.id, result, by, failures, seconds })}\n`);
}

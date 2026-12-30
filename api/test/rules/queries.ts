import { sql } from 'kysely';
import pg from 'pg';
import { db } from '../harness.js';

/** The mode of a row lock (PostgreSQL: Row-Level Locks), or an advisory one. */
type Mode = 'key share' | 'share' | 'no key update' | 'update' | 'advisory';
interface Lock {
  on: string;
  mode: Mode;
  by: string;
}
/** A transaction that locks `first` and then `next`, with `held` locked before both. */
interface Order {
  first: Lock;
  next: Lock;
  held: string[];
}

const CONFLICTS: Record<Mode, Mode[]> = {
  'key share': ['update'],
  share: ['update', 'no key update'],
  'no key update': ['update', 'no key update', 'share'],
  update: ['update', 'no key update', 'share', 'key share'],
  advisory: ['advisory'],
};

/** Records what every connection of the process sends to Postgres from now on. */
export function recordQueries() {
  const sent: { client: pg.Client; text: string; values: unknown[] }[] = [];
  const { query } = pg.Client.prototype as unknown as {
    query: (...args: unknown[]) => unknown;
  };
  const spy = vi
    .spyOn(pg.Client.prototype, 'query')
    .mockImplementation(function (this: pg.Client, ...args: unknown[]) {
      const [q, values] = args as [
        string | { text: string; values?: unknown[] },
        unknown[]?,
      ];
      const text = typeof q === 'string' ? q : q.text;
      sent.push({
        client: this,
        text: text.replace(/\s+/g, ' ').trim(),
        values: (typeof q === 'string' ? values : q.values) ?? [],
      });
      return query.apply(this, args);
    } as never);
  return { sent, stop: () => spy.mockRestore() };
}

type Sent = ReturnType<typeof recordQueries>['sent'];

/**
 * The tables that transactions lock in opposite orders, so that two of them
 * can wait for each other. Not when both hold another lock first: then one
 * waits there.
 */
export async function lockCycles(sent: Sent): Promise<string[]> {
  const { rows } = await sql<{ child: string; parent: string }>`
    select conrelid::regclass::text as child, confrelid::regclass::text as parent
    from pg_constraint
    where contype = 'f' and connamespace = 'public'::regnamespace
  `.execute(db);
  const orders = new Map<string, Order>();
  const open = new Map<pg.Client, Lock[]>();
  for (const { client, text } of sent)
    if (/^(begin|start transaction)/i.test(text)) open.set(client, []);
    else if (/^(commit|rollback)/i.test(text)) {
      for (const order of ordersOf(open.get(client) ?? []))
        orders.set(keyOf(order), order);
      open.delete(client);
    } else open.get(client)?.push(...locksOf(text, rows));
  const found = [...orders.values()];
  return found.flatMap((a) =>
    found
      .filter(
        (b) =>
          a.first.on < a.next.on &&
          a.first.on === b.next.on &&
          a.next.on === b.first.on &&
          CONFLICTS[a.first.mode].includes(b.next.mode) &&
          CONFLICTS[a.next.mode].includes(b.first.mode) &&
          !a.held.some((lock) => b.held.includes(lock)),
      )
      .map((b) => `${show(a)}\nand ${show(b)}`),
  );
}

const show = ({ first, next }: Order) =>
  `${first.on} (${first.mode}) before ${next.on} (${next.mode}): ${first.by.slice(0, 120)} … ${next.by.slice(0, 120)}`;
const keyOf = ({ first, next, held }: Order) =>
  [first.on, first.mode, next.on, next.mode, ...held].join();

function ordersOf(locks: Lock[]): Order[] {
  return locks.flatMap((first, i) =>
    locks.slice(i + 1).flatMap((next, j) => {
      const before = locks.slice(0, i + 1 + j);
      const holds = before.some(
        ({ on, mode }) =>
          on === next.on && (mode === next.mode || mode === 'update'),
      );
      if (holds || first.on === next.on) return [];
      const held = locks
        .slice(0, i)
        .filter(({ mode }) => CONFLICTS[mode].includes(mode))
        .map(({ on }) => on)
        .filter((on) => on !== first.on && on !== next.on);
      return [{ first, next, held: [...new Set(held)].sort() }];
    }),
  );
}

/** What a statement locks, and through its foreign keys what an insert does. */
function locksOf(
  text: string,
  keys: { child: string; parent: string }[],
): Lock[] {
  const locks: Lock[] = [];
  const add = (on: string, mode: Mode) => locks.push({ on, mode, by: text });
  const advisory = /pg_advisory_xact_lock\((.*)/i.exec(text);
  if (advisory) add(`advisory ${advisory[1]}`, 'advisory');
  const select =
    /\bfor (update|no key update|share|key share)\b(?: of ([\w", ]+))?/i.exec(
      text,
    );
  if (select) {
    const from = /\bfrom "?(\w+)"?/i.exec(text)![1];
    for (const alias of select[2]?.match(/\w+/g) ?? [from])
      add(
        new RegExp(`"?(\\w+)"? as "?${alias}\\b`, 'i').exec(text)?.[1] ?? alias,
        select[1].toLowerCase() as Mode,
      );
  }
  for (const [, table] of text.matchAll(
    /(?<!for |key )\bupdate "?(\w+)"?(?: as \S+)? set/gi,
  ))
    add(table, 'no key update');
  for (const [, table] of text.matchAll(/\bdelete from "?(\w+)/gi))
    add(table, 'update');
  for (const [, table] of text.matchAll(/\binsert into "?(\w+)/gi))
    for (const { child, parent } of keys)
      if (child === table) add(parent, 'key share');
  return locks;
}

interface Plan {
  'Node Type': string;
  'Relation Name'?: string;
  'Index Name'?: string;
  'Index Cond'?: string;
  'Order By'?: string;
  Plans?: Plan[];
}

/**
 * The statements that read a table or an index as a whole because no index
 * leads to their rows, by table. Asked of empty copies of the tables, which
 * Postgres takes for larger ones: on a table of a few rows it reads them all
 * whether it has an index or not.
 */
export async function readsInFull(sent: Sent): Promise<Map<string, string[]>> {
  const found = new Map<string, string[]>();
  const statements = new Map(
    sent
      .filter(({ text }) => /^(select|with|update|delete)/i.test(text))
      .filter(({ text }) => !/pgboss|pg_/.test(text))
      .map(({ text, values }) => [text, values]),
  );
  const client = new pg.Client(process.env.DATABASE_URL);
  await client.connect();
  // Also when a statement throws: open, it would keep its locks.
  onTestFinished(() => client.end());
  await client.query('begin');
  const { rows: tables } = await client.query<{ name: string }>(
    `select relname as name from pg_class where relnamespace = 'public'::regnamespace and relkind = 'r'`,
  );
  for (const { name } of tables)
    await client.query(
      `create temp table ${name} (like public.${name} including indexes)`,
    );
  const { rows: indexes } = await client.query<{
    name: string;
    table: string;
    leads: string | null;
  }>(
    `select c.relname as name, t.relname as table, a.attname as leads from pg_index i
     join pg_class c on c.oid = i.indexrelid join pg_class t on t.oid = i.indrelid
     left join pg_attribute a on a.attrelid = i.indrelid and a.attnum = i.indkey[0]
     where c.relnamespace = pg_my_temp_schema()`,
  );
  for (const kind of ['seqscan', 'hashjoin', 'mergejoin', 'material'])
    await client.query(`set local enable_${kind} = off`);
  for (const [text, values] of statements) {
    const { rows } = await client.query<{ 'QUERY PLAN': [{ Plan: Plan }] }>(
      `explain (format json) ${text}`,
      values,
    );
    const visit = (plan: Plan): void => {
      const index = indexes.find(({ name }) => name === plan['Index Name']);
      const cond = plan['Index Cond'] ?? plan['Order By'];
      const led = cond?.match(/\w+/g)?.includes(index?.leads ?? '');
      if (
        /^(Seq|Index|Index Only|Bitmap Index) Scan$/.test(plan['Node Type']) &&
        !(cond && (led || index?.leads === null))
      ) {
        // Neither: an index of another schema's table, such as Storage's.
        const table = plan['Relation Name'] ?? index?.table;
        if (table && tables.some(({ name }) => name === table))
          found.set(table, [...(found.get(table) ?? []), text]);
      }
      plan.Plans?.forEach(visit);
    };
    visit(rows[0]['QUERY PLAN'][0].Plan);
  }
  return found;
}

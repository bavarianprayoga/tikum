// The contract lock: a fixed set of requests whose responses (status, key
// headers, parsed JSON body) must not change while the API is tuned.
//
//   node contract.mjs gen                 pick the request set from the seeded data -> contract/paths.json
//   node contract.mjs dry                 request it and show each status, to review a new path set
//   node contract.mjs record              request it once -> contract/snapshots.json (refuses to overwrite)
//   node contract.mjs record --replace <case name>...
//                                         an intended contract change: re-seed, then re-record only the
//                                         named cases (a name no longer in paths.json is dropped); every
//                                         other snapshot stays byte for byte
//   node contract.mjs check [--no-seed] [--out file]
//                                         re-seed (unless --no-seed), request every path, diff against
//                                         the snapshots; exits 1 on any difference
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
import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { API_URL, PERF_HOME, get, jakartaDate, pool, seedT0, sql } from './lib.mjs';

const HERE = dirname(fileURLToPath(import.meta.url));
const PATHS = join(HERE, 'contract/paths.json');
// TIKUM_PERF_SNAPSHOTS: a scratch recording, to test the harness itself; the lock is contract/snapshots.json.
const SNAPSHOTS = process.env.TIKUM_PERF_SNAPSHOTS ?? join(HERE, 'contract/snapshots.json');
const TOKENS = join(PERF_HOME, 'contract-tokens.json');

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
/** A cursor from the API as a template: its timestamps as T0 offsets. */
const cursorTemplate = (c, t0) => mapStrings(decodeCursor(c), (s) => (ISO.test(s) ? offsetToken(s, t0) : s));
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
  const users = execFileSync('docker', ['exec', '-i', 'supabase_db_tikum-perf', 'psql', '-X', '-q', '-At', '-F', '\t', '-U', 'postgres', '-d', 'postgres',
    '-c', 'select p.id, u.email from profiles p join auth.users u on u.id = p.id'], { maxBuffer: 1 << 26 });
  const out = execFileSync('node', [join(HERE, 'tokens.mjs'), '6'], { input: users, maxBuffer: 1 << 28 });
  writeFileSync(TOKENS, out);
  return JSON.parse(out.toString()).tokens;
}

// --- The request set ----------------------------------------------------------
async function gen() {
  if (existsSync(SNAPSHOTS)) throw new Error('snapshots.json exists: the path set is frozen with it');
  const t0 = seedT0();
  const tokens = mintTokens();
  const one = (q) => {
    const rows = sql(q);
    if (!rows.length) throw new Error(`no row for: ${q}`);
    return rows[0];
  };
  const live = `p.deleted_at is null and (p.suspended_until is null or p.suspended_until <= now())`;
  const friendCount = (col) => `(select count(*) from friendships f where (f.requester_id = ${col} or f.addressee_id = ${col}) and f.status = 'accepted')`;
  const isFriend = (a, b) => `exists (select 1 from friendships f where f.status = 'accepted' and least(f.requester_id, f.addressee_id) = least(${a}, ${b}) and greatest(f.requester_id, f.addressee_id) = greatest(${a}, ${b}))`;
  const blocked = (a, b) => `exists (select 1 from blocks b where (b.blocker_id = ${a} and b.blocked_id = ${b}) or (b.blocker_id = ${b} and b.blocked_id = ${a}))`;

  // Users of different shapes.
  const hub = one(`select p.id from profiles p where ${live} order by ${friendCount('p.id')} desc, p.id limit 1`).id;
  const normal = one(`select p.id from profiles p where ${live} and p.home_district_code is not null
    and exists (select 1 from user_interests i where i.user_id = p.id)
    and (select count(*) from chat_members m where m.user_id = p.id) between 8 and 25
    and exists (select 1 from friendships f where f.addressee_id = p.id and f.status = 'pending')
    and exists (select 1 from blocks b where b.blocker_id = p.id)
    order by p.id limit 1`).id;
  const bare = one(`select p.id from profiles p where ${live} and p.home_district_code is null
    and not exists (select 1 from user_interests i where i.user_id = p.id) order by p.id limit 1`).id;
  const suspended = one(`select id from profiles where suspended_until > now() order by id limit 1`).id;
  const deleted = one(`select id from profiles where deleted_at is not null order by id limit 1`).id;
  const host = one(`select s.host_id as id from sessions s join profiles p on p.id = s.host_id where ${live} and s.status = 'finished'
    group by s.host_id order by count(*) desc, s.host_id limit 1`).id;
  const liveHost = one(`select s.host_id as id from sessions s where s.status = 'confirmed' and s.start_time < now() and s.end_time > now() order by s.id limit 1`).id;
  const unknown = '7f9c2ba4-e88f-4d1b-9a3c-000000000000';

  const cases = [];
  const add = (endpoint, name, user, path, extra = {}) => cases.push({ endpoint, name: `${endpoint}: ${name}`, user, path, ...extra });
  const noAuth = (endpoint, path) => add(endpoint, 'no token', null, path);
  /** The page after `path`'s first page, as a cursor template. */
  const nextPage = async (endpoint, name, user, path, depth = 1) => {
    let url = path;
    let cursor;
    for (let i = 0; i < depth; i++) {
      const res = await get(url, tokens[user]);
      if (res.status !== 200 || !res.body.next_cursor) throw new Error(`${path} as ${user} has no page ${i + 2}`);
      cursor = res.body.next_cursor;
      url = `${path}${path.includes('?') ? '&' : '?'}cursor=${encodeURIComponent(cursor)}`;
    }
    add(endpoint, name, user, `${path}${path.includes('?') ? '&' : '?'}cursor={cursor}`, { cursor: cursorTemplate(cursor, t0) });
  };

  // GET /v1/me
  for (const [n, u] of [['hub', hub], ['normal user', normal], ['no home district, no interests', bare], ['host', host], ['suspended (403)', suspended], ['deleted account (401)', deleted]])
    add('me', n, u, '/v1/me');
  noAuth('me', '/v1/me');
  add('me', 'unknown query parameter', normal, '/v1/me?x=1');

  add('notification_settings', 'hub', hub, '/v1/me/notification-settings');
  add('notification_settings', 'normal user', normal, '/v1/me/notification-settings');
  add('notification_settings', 'toggled settings', one(`select n.user_id as id from notification_settings n join profiles p on p.id = n.user_id
    where ${live} and n.type = 'recommendations' and n.is_enabled order by n.user_id limit 1`).id, '/v1/me/notification-settings');
  noAuth('notification_settings', '/v1/me/notification-settings');

  add('categories', 'list', normal, '/v1/categories');
  add('categories', 'suspended (403)', suspended, '/v1/categories');
  noAuth('categories', '/v1/categories');

  // Chats
  const memberOf = (room, notUser = null) => one(`select m.user_id as id from chat_members m join profiles p on p.id = m.user_id
    where m.chat_room_id = '${room}' and ${live} ${notUser ? `and m.user_id <> '${notUser}'` : ''} order by m.joined_at, m.user_id limit 1`).id;
  const nonMember = (room) => one(`select p.id from profiles p where ${live} and not exists (select 1 from chat_members m where m.chat_room_id = '${room}' and m.user_id = p.id) order by p.id limit 1`).id;
  const direct = one(`select r.id from chat_rooms r where r.type = 'direct' and r.request_status is null
    and (select count(*) from messages m where m.chat_room_id = r.id) between 40 and 200
    and exists (select 1 from messages m join message_attachments a on a.message_id = m.id where m.chat_room_id = r.id)
    and exists (select 1 from messages m join message_reactions x on x.message_id = m.id where m.chat_room_id = r.id)
    order by r.id limit 1`).id;
  const deepGroup = one(`select r.id from chat_rooms r where r.type = 'group' and (select count(*) from messages m where m.chat_room_id = r.id) > 5000 order by r.id limit 1`).id;
  const pinnedRoom = one(`select r.id from chat_rooms r where r.pinned_message_id is not null and r.type = 'group' order by r.id limit 1`).id;
  const archivedSession = one(`select r.id from chat_rooms r join sessions s on s.id = r.session_id where s.status = 'cancelled'
    and (select count(*) from chat_members m where m.chat_room_id = r.id) >= 3 order by r.id limit 1`).id;
  const sessionRoom = one(`select r.id from chat_rooms r join sessions s on s.id = r.session_id where s.status = 'confirmed' order by r.id limit 1`).id;
  const pendingRequest = one(`select r.id, r.created_by from chat_rooms r where r.request_status = 'pending' order by r.id limit 1`);
  const hidden = one(`select h.user_id, m.chat_room_id as room from message_hides h join messages m on m.id = h.message_id
    join profiles p on p.id = h.user_id where ${live} order by h.message_id limit 1`);
  const directA = memberOf(direct);
  const directB = memberOf(direct, directA);
  const deepMember = memberOf(deepGroup);
  const recipient = memberOf(pendingRequest.id, pendingRequest.created_by);

  add('chats_list', 'hub, active', hub, '/v1/chats');
  await nextPage('chats_list', 'hub, active page 2', hub, '/v1/chats');
  await nextPage('chats_list', 'hub, active page 4', hub, '/v1/chats', 3);
  add('chats_list', 'hub, archived', hub, '/v1/chats?filter=archived');
  add('chats_list', 'normal user, active', normal, '/v1/chats');
  add('chats_list', 'request recipient, requests', recipient, '/v1/chats?filter=requests');
  add('chats_list', 'request sender, active', pendingRequest.created_by, '/v1/chats');
  add('chats_list', 'limit 5', normal, '/v1/chats?limit=5');
  add('chats_list', 'limit 0 (400)', normal, '/v1/chats?limit=0');
  add('chats_list', 'unknown filter (400)', normal, '/v1/chats?filter=bogus');
  add('chats_list', 'malformed cursor (400)', normal, '/v1/chats?cursor=not-a-cursor');
  noAuth('chats_list', '/v1/chats');

  add('chat_get', 'direct, member', directA, `/v1/chats/${direct}`);
  add('chat_get', 'direct, other member', directB, `/v1/chats/${direct}`);
  add('chat_get', 'direct, non-member (404)', nonMember(direct), `/v1/chats/${direct}`);
  add('chat_get', 'group with a pinned message', memberOf(pinnedRoom), `/v1/chats/${pinnedRoom}`);
  add('chat_get', 'session chat', memberOf(sessionRoom), `/v1/chats/${sessionRoom}`);
  add('chat_get', 'archived session chat', memberOf(archivedSession), `/v1/chats/${archivedSession}`);
  add('chat_get', 'pending request, recipient', recipient, `/v1/chats/${pendingRequest.id}`);
  add('chat_get', 'pending request, sender', pendingRequest.created_by, `/v1/chats/${pendingRequest.id}`);
  add('chat_get', 'unknown id (404)', normal, `/v1/chats/${unknown}`);
  add('chat_get', 'malformed id (400)', normal, '/v1/chats/not-a-uuid');
  noAuth('chat_get', `/v1/chats/${direct}`);

  const depth = (room, n) => one(`select id from messages where chat_room_id = '${room}' order by sent_at desc, id desc offset ${n} limit 1`).id;
  const otherRoomMessage = depth(sessionRoom, 1);
  add('chat_messages', 'direct, latest', directA, `/v1/chats/${direct}/messages`);
  add('chat_messages', 'direct, latest, other member', directB, `/v1/chats/${direct}/messages`);
  add('chat_messages', 'direct, before depth 30', directA, `/v1/chats/${direct}/messages?before=${depth(direct, 30)}`);
  add('chat_messages', 'direct, after', directA, `/v1/chats/${direct}/messages?after=${depth(direct, 35)}`);
  add('chat_messages', 'direct, around', directA, `/v1/chats/${direct}/messages?around=${depth(direct, 20)}&limit=10`);
  add('chat_messages', 'direct, search', directA, `/v1/chats/${direct}/messages?q=ya`);
  add('chat_messages', 'deep group, latest 100', deepMember, `/v1/chats/${deepGroup}/messages?limit=100`);
  add('chat_messages', 'deep group, before depth 1500', deepMember, `/v1/chats/${deepGroup}/messages?before=${depth(deepGroup, 1500)}`);
  add('chat_messages', 'deep group, before depth 5000', deepMember, `/v1/chats/${deepGroup}/messages?before=${depth(deepGroup, 5000)}&limit=50`);
  add('chat_messages', 'deep group, search', deepMember, `/v1/chats/${deepGroup}/messages?q=lapangan&limit=50`);
  add('chat_messages', 'pinned room, latest', memberOf(pinnedRoom), `/v1/chats/${pinnedRoom}/messages`);
  add('chat_messages', 'with a message hidden for the caller', hidden.user_id, `/v1/chats/${hidden.room}/messages?limit=100`);
  add('chat_messages', 'pending request, recipient', recipient, `/v1/chats/${pendingRequest.id}/messages`);
  add('chat_messages', 'non-member (404)', nonMember(direct), `/v1/chats/${direct}/messages`);
  add('chat_messages', 'cursor from another room (400)', directA, `/v1/chats/${direct}/messages?before=${otherRoomMessage}`);
  add('chat_messages', 'before and after (400)', directA, `/v1/chats/${direct}/messages?before=${depth(direct, 5)}&after=${depth(direct, 6)}`);
  add('chat_messages', 'limit 101 (400)', directA, `/v1/chats/${direct}/messages?limit=101`);
  add('chat_messages', 'malformed before (400)', directA, `/v1/chats/${direct}/messages?before=nope`);
  noAuth('chat_messages', `/v1/chats/${direct}/messages`);

  const mediaRoom = one(`select m.chat_room_id as id from message_attachments a join messages m on m.id = a.message_id
    group by m.chat_room_id having count(*) > 40 order by m.chat_room_id limit 1`).id;
  const mediaMember = memberOf(mediaRoom);
  add('chat_media', 'room with media', mediaMember, `/v1/chats/${mediaRoom}/media`);
  await nextPage('chat_media', 'room with media, page 2', mediaMember, `/v1/chats/${mediaRoom}/media`);
  add('chat_media', 'direct room', directA, `/v1/chats/${direct}/media`);
  add('chat_media', 'non-member (404)', nonMember(mediaRoom), `/v1/chats/${mediaRoom}/media`);
  add('chat_media', 'limit 61 (400)', mediaMember, `/v1/chats/${mediaRoom}/media?limit=61`);
  noAuth('chat_media', `/v1/chats/${mediaRoom}/media`);

  // Sessions
  const busiest = one(`select x.user_id as id from (select user_id from participations union all select user_id from join_requests) x join profiles p on p.id = x.user_id where ${live}
    group by x.user_id order by count(*) desc, x.user_id limit 1`).id;
  add('me_sessions', 'host, upcoming', host, '/v1/me/sessions');
  add('me_sessions', 'busiest participant, upcoming', busiest, '/v1/me/sessions');
  add('me_sessions', 'busiest participant, past', busiest, '/v1/me/sessions?scope=past');
  await nextPage('me_sessions', 'busiest participant, past page 2 at limit 4', busiest, '/v1/me/sessions?scope=past&limit=4');
  await nextPage('me_sessions', 'busiest participant, past page 3 at limit 4', busiest, '/v1/me/sessions?scope=past&limit=4', 2);
  add('me_sessions', 'host, drafts', one(`select host_id as id from sessions where status = 'draft' group by host_id order by count(*) desc, host_id limit 1`).id, '/v1/me/sessions?scope=drafts');
  add('me_sessions', 'normal user, upcoming with location', normal, '/v1/me/sessions?lat=-6.2615&lng=106.8106');
  add('me_sessions', 'live session host', liveHost, '/v1/me/sessions?limit=5');
  add('me_sessions', 'unknown scope (400)', normal, '/v1/me/sessions?scope=bogus');
  noAuth('me_sessions', '/v1/me/sessions');

  const openSession = one(`select s.id, s.host_id from sessions s where s.status = 'open' and s.privacy = 'open' and s.start_time > now()
    and (select count(*) from participations p where p.session_id = s.id and p.status = 'joined') >= 3
    and exists (select 1 from blocks b where b.blocker_id = s.host_id or b.blocked_id = s.host_id) order by s.id limit 1`);
  const joinedIn = (s) => one(`select p.user_id as id from participations p join profiles pr on pr.id = p.user_id
    where p.session_id = '${s.id}' and p.status = 'joined' and p.user_id <> '${s.host_id}' order by p.user_id limit 1`).id;
  const stranger = (s) => one(`select p.id from profiles p where ${live} and p.id <> '${s.host_id}' and not ${blocked('p.id', `'${s.host_id}'`)}
    and not ${isFriend('p.id', `'${s.host_id}'`)} and not exists (select 1 from participations x where x.session_id = '${s.id}' and x.user_id = p.id)
    and not exists (select 1 from join_requests x where x.session_id = '${s.id}' and x.user_id = p.id) order by p.id limit 1`).id;
  const blockedFrom = (s) => one(`select case when b.blocker_id = '${s.host_id}' then b.blocked_id else b.blocker_id end as id from blocks b
    where (b.blocker_id = '${s.host_id}' or b.blocked_id = '${s.host_id}') and not exists (select 1 from participations x
      where x.session_id = '${s.id}' and x.status = 'joined' and x.user_id in (b.blocker_id, b.blocked_id) and x.user_id <> '${s.host_id}') order by 1 limit 1`).id;
  const friendOnly = one(`select s.id, s.host_id from sessions s where s.privacy = 'friend_only' and s.status = 'open' and s.start_time > now() order by s.id limit 1`);
  const hostFriend = one(`select case when f.requester_id = '${friendOnly.host_id}' then f.addressee_id else f.requester_id end as id from friendships f
    where f.status = 'accepted' and '${friendOnly.host_id}' in (f.requester_id, f.addressee_id) order by 1 limit 1`).id;
  const draft = one(`select id, host_id from sessions where status = 'draft' and start_time > now() order by id limit 1`);
  const pastDraft = one(`select id, host_id from sessions where status = 'draft' and start_time < now() order by id limit 1`);
  const cancelled = one(`select id, host_id from sessions where status = 'cancelled' and cancel_reason = 'under_minimum' order by id limit 1`);
  const resched = one(`select o.id as old, n.id as new, o.host_id from sessions o join sessions n on n.rescheduled_from_id = o.id order by o.id limit 1`);
  const liveSession = one(`select id from sessions where status = 'confirmed' and start_time < now() and end_time > now() order by id limit 1`).id;
  const requestSession = one(`select s.id, s.host_id from sessions s where s.privacy = 'request' and s.status = 'open'
    and exists (select 1 from join_requests r where r.session_id = s.id and r.status = 'pending')
    and exists (select 1 from invitations i where i.session_id = s.id and i.status = 'pending') order by s.id limit 1`);
  const finished = one(`select id, host_id from sessions where status = 'finished' order by id limit 1`);
  const invitee = one(`select user_id as id from invitations where status = 'pending' and session_id = '${requestSession.id}' order by user_id limit 1`).id;
  const sessionCases = [
    ['open, as host', openSession.host_id, openSession.id],
    ['open, as joined participant', joinedIn(openSession), openSession.id],
    ['open, as stranger', stranger(openSession), openSession.id],
    ['open, blocked either way (404)', blockedFrom(openSession), openSession.id],
    ['friend_only, as host friend', hostFriend, friendOnly.id],
    ['friend_only, as stranger', stranger(friendOnly), friendOnly.id],
    ['draft, as host', draft.host_id, draft.id],
    ['draft with past start, as host', pastDraft.host_id, pastDraft.id],
    ['draft, as someone else (404)', normal, draft.id],
    ['cancelled under minimum', cancelled.host_id, cancelled.id],
    ['rescheduled original', resched.host_id, resched.old],
    ['replacement', resched.host_id, resched.new],
    ['happening now', liveHost, liveSession],
    ['request privacy, as invitee', invitee, requestSession.id],
    ['finished, as stranger', stranger(finished), finished.id],
  ];
  for (const [n, u, id] of sessionCases) add('session_get', n, u, `/v1/sessions/${id}`);
  add('session_get', 'with location', normal, `/v1/sessions/${openSession.id}?lat=-6.2&lng=106.8`);
  add('session_get', 'lat without lng (400)', normal, `/v1/sessions/${openSession.id}?lat=-6.2`);
  add('session_get', 'unknown id (404)', normal, `/v1/sessions/${unknown}`);
  add('session_get', 'malformed id (400)', normal, '/v1/sessions/123');
  noAuth('session_get', `/v1/sessions/${openSession.id}`);

  add('participants', 'request session, as host', requestSession.host_id, `/v1/sessions/${requestSession.id}/participants`);
  add('participants', 'request session, as invitee', invitee, `/v1/sessions/${requestSession.id}/participants`);
  add('participants', 'open, as joined participant', joinedIn(openSession), `/v1/sessions/${openSession.id}/participants`);
  add('participants', 'open, as stranger', stranger(openSession), `/v1/sessions/${openSession.id}/participants`);
  add('participants', 'open, blocked (404)', blockedFrom(openSession), `/v1/sessions/${openSession.id}/participants`);
  add('participants', 'draft, as host', draft.host_id, `/v1/sessions/${draft.id}/participants`);
  add('participants', 'finished', finished.host_id, `/v1/sessions/${finished.id}/participants`);
  add('participants', 'unknown id (404)', normal, `/v1/sessions/${unknown}/participants`);
  noAuth('participants', `/v1/sessions/${openSession.id}/participants`);

  add('home', 'hub', hub, '/v1/home');
  add('home', 'normal user', normal, '/v1/home');
  add('home', 'normal user at a location', normal, '/v1/home?lat=-6.2615&lng=106.8106');
  add('home', 'no home district, no interests', bare, '/v1/home');
  add('home', 'no home district, at a location', bare, '/v1/home?lat=-6.3&lng=106.65');
  add('home', 'live session host', liveHost, '/v1/home');
  add('home', 'lat without lng (400)', normal, '/v1/home?lat=-6.2');
  noAuth('home', '/v1/home');

  add('sessions_search', 'no filters', normal, '/v1/sessions');
  add('sessions_search', 'keyword', normal, '/v1/sessions?q=badminton');
  add('sessions_search', 'keyword on area', normal, '/v1/sessions?q=kebayoran');
  add('sessions_search', 'categories', normal, '/v1/sessions?category_id=1&category_id=4');
  add('sessions_search', 'date', normal, '/v1/sessions?date={date:3}');
  add('sessions_search', 'date and time window', normal, '/v1/sessions?date={date:5}&time_from=08:00&time_to=14:00');
  add('sessions_search', 'distance from home', normal, '/v1/sessions?max_distance_km=5');
  add('sessions_search', 'distance sort at a location', bare, '/v1/sessions?sort=distance&lat=-6.2&lng=106.8&limit=50');
  add('sessions_search', 'district', normal, '/v1/sessions?district_code=31.74.01&district_code=31.74.08');
  add('sessions_search', 'fee range, has slots', normal, '/v1/sessions?fee_min=10000&fee_max=60000&has_slots=true');
  add('sessions_search', 'everything', hub, '/v1/sessions?q=a&category_id=1&max_distance_km=25&has_slots=true&sort=distance&time_from=06:00&time_to=23:00');
  add('sessions_search', 'offset 200', normal, '/v1/sessions?offset=200');
  add('sessions_search', 'offset past the end', normal, '/v1/sessions?offset=5000');
  add('sessions_search', 'distance without an origin (400)', bare, '/v1/sessions?max_distance_km=5');
  add('sessions_search', 'fee_min over fee_max (400)', normal, '/v1/sessions?fee_min=5&fee_max=1');
  add('sessions_search', 'time_from after time_to (400)', normal, '/v1/sessions?time_from=18:00&time_to=09:00');
  add('sessions_search', 'unknown parameter (400)', normal, '/v1/sessions?colour=red');
  noAuth('sessions_search', '/v1/sessions');

  // Social
  add('friends_list', 'hub, accepted', hub, '/v1/friends');
  await nextPage('friends_list', 'hub, accepted page 2', hub, '/v1/friends');
  await nextPage('friends_list', 'hub, accepted page 10', hub, '/v1/friends', 9);
  add('friends_list', 'normal user, incoming', normal, '/v1/friends?status=incoming');
  add('friends_list', 'normal user, outgoing', normal, '/v1/friends?status=outgoing');
  add('friends_list', 'hub, filtered', hub, '/v1/friends?q=bi');
  add('friends_list', 'unknown status (400)', normal, '/v1/friends?status=bogus');
  noAuth('friends_list', '/v1/friends');

  const noti = one(`select n.user_id as id from notifications n join profiles p on p.id = n.user_id where ${live} group by n.user_id order by count(*) desc, n.user_id limit 1`).id;
  for (const [n, path] of [['sessions tab', '/v1/notifications'], ['sessions, needs action', '/v1/notifications?needs_action=true'],
    ['sessions, the rest', '/v1/notifications?needs_action=false'], ['friends tab', '/v1/notifications?tab=friends'],
    ['friends, needs action', '/v1/notifications?tab=friends&needs_action=true'], ['system tab', '/v1/notifications?tab=system']])
    add('notifications', `heaviest user, ${n}`, noti, path);
  await nextPage('notifications', 'heaviest user, page 3', noti, '/v1/notifications', 2);
  add('notifications', 'normal user', normal, '/v1/notifications');
  add('notifications', 'host, sessions needs action', requestSession.host_id, '/v1/notifications?needs_action=true');
  add('notifications', 'needs_action=maybe (400)', normal, '/v1/notifications?needs_action=maybe');
  noAuth('notifications', '/v1/notifications');

  const blocker = one(`select blocker_id as a, blocked_id as b from blocks order by blocker_id, blocked_id limit 1`);
  const friendOfNormal = one(`select case when f.requester_id = '${normal}' then f.addressee_id else f.requester_id end as id from friendships f
    where f.status = 'accepted' and '${normal}' in (f.requester_id, f.addressee_id) order by 1 limit 1`).id;
  add('user_get', 'friend', normal, `/v1/users/${friendOfNormal}`);
  add('user_get', 'stranger', normal, `/v1/users/${hub}`);
  add('user_get', 'self', normal, `/v1/users/${normal}`);
  add('user_get', 'host with a record', normal, `/v1/users/${host}`);
  add('user_get', 'blocked by them (404)', blocker.b, `/v1/users/${blocker.a}`);
  add('user_get', 'blocked by the caller', blocker.a, `/v1/users/${blocker.b}`);
  add('user_get', 'deleted account (404)', normal, `/v1/users/${deleted}`);
  add('user_get', 'unknown id (404)', normal, `/v1/users/${unknown}`);
  add('user_get', 'malformed id (400)', normal, '/v1/users/abc');
  noAuth('user_get', `/v1/users/${hub}`);

  const fv = (v) => one(`select p.id from profiles p where ${live} and p.friends_visibility = '${v}' and ${friendCount('p.id')} > 25 order by p.id limit 1`).id;
  const [fvFriends, fvEveryone, fvNobody] = [fv('friends'), fv('everyone'), fv('nobody')];
  const friendOf = (u) => one(`select case when f.requester_id = '${u}' then f.addressee_id else f.requester_id end as id from friendships f
    join profiles p on p.id = case when f.requester_id = '${u}' then f.addressee_id else f.requester_id end
    where f.status = 'accepted' and '${u}' in (f.requester_id, f.addressee_id) and ${live} order by 1 limit 1`).id;
  const strangerOf = (u) => one(`select p.id from profiles p where ${live} and p.id <> '${u}' and not ${isFriend('p.id', `'${u}'`)} and not ${blocked('p.id', `'${u}'`)} order by p.id limit 1`).id;
  add('user_friends', 'owner', hub, `/v1/users/${hub}/friends`);
  await nextPage('user_friends', 'owner, page 2', hub, `/v1/users/${hub}/friends`);
  add('user_friends', 'friends-only list, as a friend', friendOf(fvFriends), `/v1/users/${fvFriends}/friends`);
  add('user_friends', 'friends-only list, as a stranger (403)', strangerOf(fvFriends), `/v1/users/${fvFriends}/friends`);
  add('user_friends', 'public list, as a stranger', strangerOf(fvEveryone), `/v1/users/${fvEveryone}/friends`);
  add('user_friends', 'hidden list, as a friend (403)', friendOf(fvNobody), `/v1/users/${fvNobody}/friends`);
  add('user_friends', 'filtered', hub, `/v1/users/${hub}/friends?q=sa`);
  add('user_friends', 'blocked by them (404)', blocker.b, `/v1/users/${blocker.a}/friends`);
  noAuth('user_friends', `/v1/users/${hub}/friends`);

  add('user_sessions', 'host, hosted', normal, `/v1/users/${host}/sessions?role=hosted`);
  await nextPage('user_sessions', 'host, hosted page 2 at limit 4', normal, `/v1/users/${host}/sessions?role=hosted&limit=4`);
  add('user_sessions', 'host, attended', normal, `/v1/users/${host}/sessions?role=attended`);
  add('user_sessions', 'self, attended', hub, `/v1/users/${hub}/sessions?role=attended`);
  add('user_sessions', 'blocked by the caller', blocker.a, `/v1/users/${blocker.b}/sessions?role=hosted`);
  add('user_sessions', 'without role (400)', normal, `/v1/users/${host}/sessions`);
  noAuth('user_sessions', `/v1/users/${host}/sessions?role=hosted`);

  add('blocks', 'user with blocks', normal, '/v1/blocks');
  const manyBlocks = one(`select blocker_id as id from blocks group by blocker_id having count(*) >= 2 order by blocker_id limit 1`).id;
  add('blocks', 'limit 1', manyBlocks, '/v1/blocks?limit=1');
  await nextPage('blocks', 'limit 1, page 2', manyBlocks, '/v1/blocks?limit=1');
  add('blocks', 'user without blocks', bare, '/v1/blocks');
  noAuth('blocks', '/v1/blocks');

  add('districts', 'all', normal, '/v1/areas/districts');
  add('districts', 'prefix', normal, '/v1/areas/districts?q=keb');
  add('districts', 'one letter', normal, '/v1/areas/districts?q=c');
  add('districts', 'wildcard matches itself', normal, '/v1/areas/districts?q=%25');
  add('districts', 'empty q (400)', normal, '/v1/areas/districts?q=');
  noAuth('districts', '/v1/areas/districts');

  add('areas_nearby', 'Blok M', normal, '/v1/areas/nearby?lat=-6.2443&lng=106.8001');
  add('areas_nearby', 'BSD, limit 3', normal, '/v1/areas/nearby?lat=-6.3018&lng=106.6527&limit=3');
  add('areas_nearby', 'missing lng (400)', normal, '/v1/areas/nearby?lat=-6.2');
  add('areas_nearby', 'limit 7 (400)', normal, '/v1/areas/nearby?lat=-6.2&lng=106.8&limit=7');
  noAuth('areas_nearby', '/v1/areas/nearby?lat=-6.2&lng=106.8');

  add('users_search', 'name', normal, '/v1/users?q=bima');
  add('users_search', 'username with @', normal, '/v1/users?q=@sa');
  await nextPage('users_search', 'page 2', normal, '/v1/users?q=sa');
  add('users_search', 'one character (400)', normal, '/v1/users?q=b');
  add('users_search', 'missing q (400)', normal, '/v1/users');
  noAuth('users_search', '/v1/users?q=bima');

  add('suggestions', 'hub', hub, '/v1/users/suggestions');
  add('suggestions', 'normal user, limit 5', normal, '/v1/users/suggestions?limit=5');
  add('suggestions', 'host', host, '/v1/users/suggestions?limit=50');
  add('suggestions', 'limit 51 (400)', normal, '/v1/users/suggestions?limit=51');
  noAuth('suggestions', '/v1/users/suggestions');

  mkdirSync(dirname(PATHS), { recursive: true });
  writeFileSync(PATHS, JSON.stringify({ generated_from_t0: t0.toISOString(), cases }, null, 1) + '\n');
  const by = {};
  for (const c of cases) by[c.endpoint] = (by[c.endpoint] ?? 0) + 1;
  console.log(`${cases.length} cases: ${JSON.stringify(by)}`);
}

async function runAll(cases, t0, tokens) {
  return pool(cases, 4, (c) => request(c, t0, tokens));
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

async function record(args) {
  if (args[0] === '--replace') return replace(args.slice(1));
  if (existsSync(SNAPSHOTS)) {
    console.error(`${SNAPSHOTS} already exists. The lock is recorded once; it is never re-recorded. An intended change: record --replace <case name>...`);
    process.exit(1);
  }
  const { cases } = JSON.parse(readFileSync(PATHS, 'utf8'));
  const t0 = seedT0();
  const tokens = mintTokens();
  const results = await runAll(cases, t0, tokens);
  const revision = execFileSync('docker', ['inspect', '-f', '{{index .Config.Labels "tikum-perf.revision"}}', 'tikum-perf-api']).toString().trim();
  const snapshots = {};
  cases.forEach((c, i) => (snapshots[c.name] = results[i]));
  writeFileSync(SNAPSHOTS, JSON.stringify({ recorded_on_revision: revision, recorded_at: new Date().toISOString(), snapshots }, null, 1) + '\n');
  const statuses = {};
  for (const r of results) statuses[r.status] = (statuses[r.status] ?? 0) + 1;
  console.log(`recorded ${cases.length} responses from ${revision.slice(0, 12)}: ${JSON.stringify(statuses)}`);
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
  const { snapshots, recorded_on_revision } = JSON.parse(readFileSync(SNAPSHOTS, 'utf8'));
  const t0 = seedT0();
  const tokens = mintTokens();
  const started = Date.now();
  const results = await runAll(cases, t0, tokens);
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
  lines.push(`${failed ? 'FAIL' : 'PASS'}: ${cases.length - failed}/${cases.length} cases match the snapshots recorded on ${recorded_on_revision.slice(0, 12)} (API ${API_URL}, T0 ${t0.toISOString()}, ${((Date.now() - started) / 1000).toFixed(1)} s)`);
  const text = lines.join('\n');
  console.log(text);
  if (out) writeFileSync(out, text + '\n');
  process.exit(failed ? 1 : 0);
}

/** Every case with its status, for checking a new path set before it is recorded. */
async function dry() {
  const { cases } = JSON.parse(readFileSync(PATHS, 'utf8'));
  const t0 = seedT0();
  const results = await runAll(cases, t0, mintTokens());
  let odd = 0;
  cases.forEach((c, i) => {
    const want = Number(c.name.match(/\((\d{3})\)$/)?.[1] ?? (c.user ? 200 : 401));
    const r = results[i];
    const items = Array.isArray(r.body?.items) ? ` items=${r.body.items.length}` : '';
    const next = r.body?.next_cursor ? ' next' : '';
    if (r.status !== want) odd++;
    console.log(`${r.status === want ? ' ' : '!'} ${r.status} ${c.name}${items}${next}${r.status >= 400 ? ` ${JSON.stringify(r.body).slice(0, 140)}` : ''}`);
  });
  console.log(`${odd} cases answer other than their name says`);
}

const [cmd, ...args] = process.argv.slice(2);
if (cmd === 'gen') await gen();
else if (cmd === 'dry') await dry();
else if (cmd === 'record') await record(args);
else if (cmd === 'check') await check(args);
else {
  console.error('usage: contract.mjs gen | dry | record [--replace <case name>...] | check [--no-seed] [--out file]');
  process.exit(2);
}

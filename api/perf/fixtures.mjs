// The k6 request pool: for every endpoint, a few thousand (user, path) pairs
// where the user can see what the path names, so every request is a 200 and
// no cache wins by repetition. Built from the seeded rows, with deep pages
// from cursors harvested by following next_cursor through the API itself.
// The PRNG is seeded per endpoint, so the same data gives the same pool.
//
//   node fixtures.mjs <out.json>            build
//   node fixtures.mjs --verify <file.json>  request every entry once; exits 1 unless all are 200
import { readFileSync, writeFileSync } from 'node:fs';
import { get, jakartaDate, loadTokens, pick, pool, rng, seedT0, sql, weighted } from './lib.mjs';

const PER_ENDPOINT = 3000;

/** Production volumes, 16–20 Dec 2026 (non-OPTIONS); 3 for the endpoints the logs don't list. */
export const WEIGHTS = {
  chats_list: 135, me: 109, chat_get: 78, chat_messages: 76, me_sessions: 74, session_get: 56,
  home: 47, friends_list: 42, sessions_search: 19, notifications: 16, categories: 11, user_get: 10,
  participants: 8, blocks: 7, districts: 7, notification_settings: 6, users_search: 3,
  suggestions: 3, user_friends: 3, user_sessions: 3, chat_media: 3, areas_nearby: 3,
};

async function build(outFile) {
  const t0 = seedT0();
  const tokens = loadTokens();
  const users = sql(`select id, home_district_code as home, friends_visibility as fv
    from profiles where deleted_at is null and (suspended_until is null or suspended_until <= now()) order by id`);
  const ux = new Map(users.map((u, i) => [u.id, i]));
  const live = (id) => ux.has(id);

  const friendRows = sql(`select requester_id as a, addressee_id as b, status from friendships`);
  const friends = new Map();
  const pairKey = (a, b) => (a < b ? `${a}|${b}` : `${b}|${a}`);
  const friendSet = new Set();
  for (const f of friendRows) {
    if (f.status !== 'accepted') continue;
    friendSet.add(pairKey(f.a, f.b));
    for (const [x, y] of [[f.a, f.b], [f.b, f.a]]) {
      if (!friends.has(x)) friends.set(x, []);
      friends.get(x).push(y);
    }
  }
  const blockSet = new Set(sql(`select blocker_id as a, blocked_id as b from blocks`).map((b) => pairKey(b.a, b.b)));
  const blockedBy = new Set(sql(`select blocker_id as a, blocked_id as b from blocks`).map((b) => `${b.a}>${b.b}`));

  const members = sql(`select m.user_id as u, m.chat_room_id as r from chat_members m order by m.chat_room_id, m.user_id`);
  const roomsOf = new Map();
  for (const m of members) {
    if (!live(m.u)) continue;
    if (!roomsOf.has(m.u)) roomsOf.set(m.u, []);
    roomsOf.get(m.u).push(m.r);
  }
  const memberUsers = [...roomsOf.keys()];
  // Message ids at fixed depths from the newest, per room (cursor targets).
  const depthRows = sql(`select chat_room_id as r, array_agg(id order by rn) as ids, max(n) as n from (
      select chat_room_id, id, row_number() over w as rn, count(*) over (partition by chat_room_id) as n
      from messages window w as (partition by chat_room_id order by sent_at desc, id desc)) x
    where rn in (5, 15, 30, 60, 120, 300, 700, 1500, 3000, 4500, 6000, 8000) group by chat_room_id`);
  const depths = new Map(depthRows.map((d) => [d.r, d.ids]));
  const deepRooms = new Set(depthRows.filter((d) => d.n >= 5000).map((d) => d.r));
  const mediaRooms = new Set(sql(`select distinct m.chat_room_id as r from message_attachments a join messages m on m.id = a.message_id`).map((x) => x.r));

  const sessions = sql(`select id, host_id as h, status from sessions order by id`);
  const nonDraft = sessions.filter((s) => s.status !== 'draft');
  const hostOf = new Map(sessions.map((s) => [s.id, s.h]));
  const ownSessions = new Map();
  for (const p of sql(`select user_id as u, session_id as s, status from participations where status = 'joined'
    union all select user_id, session_id, status from join_requests where status = 'pending'`)) {
    if (!ownSessions.has(p.u)) ownSessions.set(p.u, { joined: new Set(), list: [] });
    const o = ownSessions.get(p.u);
    o.list.push(p.s);
    if (p.status === 'joined') o.joined.add(p.s);
  }
  const areas = sql(`select lat, lng
    from areas join perf_seed.area_centers using (code) where left(code, 5) in ('31.71','31.72','31.73','31.74','31.75','36.71','36.74','36.03','32.75','32.16','32.76','32.71','32.01') order by id`);
  const districts = sql(`select code, name from districts where left(code, 5) in ('31.71','31.72','31.73','31.74','31.75','36.71','36.74','36.03','32.75','32.16','32.76','32.71','32.01') order by code`);
  const names = sql(`select name, username from profiles where deleted_at is null order by id`);
  const sessionWords = ['badminton', 'futsal', 'padel', 'kopi', 'mabar', 'board', 'sunmori', 'nobar', 'sketch', 'karaoke',
    'kebayoran', 'tebet', 'bsd', 'depok', 'bekasi', 'pondok', 'sports', 'food', 'games', 'gor', 'warung', 'studio'];
  const chatTerms = ['jam', 'besok', 'lapangan', 'otw', 'bayar', 'parkir', 'thanks', 'hujan', 'macet', 'raket'];

  const coord = (r) => {
    const a = pick(r, areas);
    return `lat=${(a.lat + (r() - 0.5) * 0.01).toFixed(5)}&lng=${(a.lng + (r() - 0.5) * 0.01).toFixed(5)}`;
  };
  const q = (params) => {
    const s = params.filter(Boolean).join('&');
    return s ? `?${s}` : '';
  };
  const visibleSession = (r, u) => {
    for (;;) {
      const own = ownSessions.get(u);
      if (own && r() < 0.5) {
        // A block hides a session the caller hasn't joined, pending or not.
        const id = pick(r, own.list);
        if (own.joined.has(id) || !blockSet.has(pairKey(u, hostOf.get(id)))) return id;
        continue;
      }
      const s = pick(r, nonDraft);
      if (!blockSet.has(pairKey(u, s.h)) || own?.joined.has(s.id)) return s.id;
    }
  };
  const anyUser = (r) => pick(r, users).id;

  const entries = {};
  const gen = (name, n, fn) => {
    const r = rng(`fixtures/${name}`);
    entries[name] = Array.from({ length: n }, () => fn(r)).map(([u, p]) => ({ u: ux.get(u), p }));
  };

  // Per-user endpoints: every live user once, plus parameter variants.
  entries.me = users.map((u, i) => ({ u: i, p: '/v1/me' }));
  entries.notification_settings = users.map((u, i) => ({ u: i, p: '/v1/me/notification-settings' }));
  entries.categories = users.map((u, i) => ({ u: i, p: '/v1/categories' }));
  entries.blocks = users.map((u, i) => ({ u: i, p: i % 4 === 0 ? '/v1/blocks?limit=10' : '/v1/blocks' }));
  gen('suggestions', PER_ENDPOINT, (r) => [anyUser(r), `/v1/users/suggestions${pick(r, ['', '', '?limit=10', '?limit=50'])}`]);
  gen('home', PER_ENDPOINT, (r) => [anyUser(r), `/v1/home${r() < 0.6 ? `?${coord(r)}` : ''}`]);
  gen('chats_list', PER_ENDPOINT, (r) => {
    const u = pick(r, memberUsers);
    const filter = weighted(r, [[null, 60], ['active', 15], ['archived', 12], ['requests', 13]]);
    return [u, `/v1/chats${q([filter && `filter=${filter}`, weighted(r, [[null, 70], ['limit=50', 10], ['limit=10', 10], ['limit=30', 10]])])}`];
  });
  gen('chat_get', PER_ENDPOINT, (r) => {
    const u = pick(r, memberUsers);
    return [u, `/v1/chats/${pick(r, roomsOf.get(u))}`];
  });
  const deepMembers = memberUsers.filter((u) => roomsOf.get(u).some((x) => deepRooms.has(x)));
  gen('chat_messages', PER_ENDPOINT, (r) => {
    const deep = r() < 0.06;
    const u = deep ? pick(r, deepMembers) : pick(r, memberUsers);
    const rooms = deep ? roomsOf.get(u).filter((x) => deepRooms.has(x)) : roomsOf.get(u);
    const room = pick(r, rooms);
    const ids = depths.get(room) ?? [];
    const lim = weighted(r, [[null, 70], ['limit=50', 15], ['limit=100', 15]]);
    const kind = deep ? 'before' : weighted(r, [['latest', 55], ['before', 25], ['after', 5], ['around', 7], ['q', 8]]);
    if (kind === 'before' && ids.length) return [u, `/v1/chats/${room}/messages${q([`before=${deep ? ids[ids.length - 1 - Math.floor(r() * Math.min(4, ids.length))] : pick(r, ids)}`, lim])}`];
    if (kind === 'after' && ids.length) return [u, `/v1/chats/${room}/messages${q([`after=${pick(r, ids)}`, lim])}`];
    if (kind === 'around' && ids.length) return [u, `/v1/chats/${room}/messages?around=${pick(r, ids)}`];
    if (kind === 'q') return [u, `/v1/chats/${room}/messages?q=${pick(r, chatTerms)}`];
    return [u, `/v1/chats/${room}/messages${q([lim])}`];
  });
  const mediaMembers = memberUsers.filter((u) => roomsOf.get(u).some((x) => mediaRooms.has(x)));
  gen('chat_media', PER_ENDPOINT, (r) => {
    const u = pick(r, mediaMembers);
    return [u, `/v1/chats/${pick(r, roomsOf.get(u).filter((x) => mediaRooms.has(x)))}/media${r() < 0.3 ? '?limit=60' : ''}`];
  });
  gen('me_sessions', PER_ENDPOINT, (r) => {
    const scope = weighted(r, [[null, 45], ['upcoming', 10], ['past', 35], ['drafts', 10]]);
    return [anyUser(r), `/v1/me/sessions${q([scope && `scope=${scope}`, r() < 0.3 && coord(r)])}`];
  });
  gen('session_get', PER_ENDPOINT, (r) => {
    const u = anyUser(r);
    return [u, `/v1/sessions/${visibleSession(r, u)}${r() < 0.4 ? `?${coord(r)}` : ''}`];
  });
  gen('participants', PER_ENDPOINT, (r) => {
    const u = anyUser(r);
    return [u, `/v1/sessions/${visibleSession(r, u)}/participants`];
  });
  gen('friends_list', PER_ENDPOINT, (r) => {
    const u = anyUser(r);
    const status = weighted(r, [[null, 60], ['accepted', 10], ['incoming', 15], ['outgoing', 15]]);
    const mine = friends.get(u) ?? [];
    const filter = (status === null || status === 'accepted') && mine.length && r() < 0.15
      ? `q=${encodeURIComponent(names[Math.floor(r() * names.length)].name.slice(0, 2 + Math.floor(r() * 2)).toLowerCase())}` : null;
    return [u, `/v1/friends${q([status && `status=${status}`, filter, r() < 0.2 && 'limit=50'])}`];
  });
  gen('notifications', PER_ENDPOINT, (r) => {
    const tab = weighted(r, [[null, 45], ['sessions', 15], ['friends', 25], ['system', 15]]);
    const na = weighted(r, [[null, 20], ['needs_action=true', 40], ['needs_action=false', 40]]);
    return [anyUser(r), `/v1/notifications${q([tab && `tab=${tab}`, na])}`];
  });
  gen('districts', PER_ENDPOINT, (r) => {
    const d = pick(r, districts);
    return [anyUser(r), r() < 0.4 ? '/v1/areas/districts' : `/v1/areas/districts?q=${encodeURIComponent(d.name.slice(0, 1 + Math.floor(r() * 3)))}`];
  });
  gen('areas_nearby', PER_ENDPOINT, (r) => [anyUser(r), `/v1/areas/nearby?${coord(r)}${pick(r, ['', '', '&limit=3', '&limit=6'])}`]);
  gen('users_search', PER_ENDPOINT, (r) => {
    const n = pick(r, names);
    const base = r() < 0.5 ? n.name.split(' ')[r() < 0.7 ? 0 : 1] : n.username;
    const term = base.slice(0, 2 + Math.floor(r() * 3)).toLowerCase();
    return [anyUser(r), `/v1/users?q=${encodeURIComponent(r() < 0.15 ? `@${term}` : term)}`];
  });
  gen('user_get', PER_ENDPOINT, (r) => {
    for (;;) {
      const u = anyUser(r);
      const mine = friends.get(u) ?? [];
      const t = weighted(r, [['friend', 45], ['any', 45], ['self', 10]]);
      const target = t === 'self' ? u : t === 'friend' && mine.length ? pick(r, mine) : anyUser(r);
      // The target blocking the caller answers 404.
      if (!blockedBy.has(`${target}>${u}`)) return [u, `/v1/users/${target}`];
    }
  });
  const canSeeFriends = (u, target) => {
    if (u === target) return true;
    if (blockSet.has(pairKey(u, target))) return false;
    const fv = users[ux.get(target)]?.fv;
    return fv === 'everyone' || (fv === 'friends' && friendSet.has(pairKey(u, target)));
  };
  gen('user_friends', PER_ENDPOINT, (r) => {
    for (;;) {
      const u = anyUser(r);
      const mine = friends.get(u) ?? [];
      const target = r() < 0.15 ? u : r() < 0.7 && mine.length ? pick(r, mine) : anyUser(r);
      if (canSeeFriends(u, target)) return [u, `/v1/users/${target}/friends`];
    }
  });
  gen('user_sessions', PER_ENDPOINT, (r) => {
    for (;;) {
      const u = anyUser(r);
      const mine = friends.get(u) ?? [];
      const target = r() < 0.2 ? u : r() < 0.6 && mine.length ? pick(r, mine) : anyUser(r);
      if (!blockedBy.has(`${target}>${u}`)) return [u, `/v1/users/${target}/sessions?role=${r() < 0.5 ? 'attended' : 'hosted'}`];
    }
  });
  gen('sessions_search', PER_ENDPOINT, (r) => {
    const u = anyUser(r);
    const hasHome = users[ux.get(u)].home !== null;
    const p = [];
    if (r() < 0.25) p.push(`q=${pick(r, sessionWords)}`);
    if (r() < 0.35) {
      const cats = [1, 2, 3, 4, 5, 6, 7].filter(() => r() < 0.3);
      for (const c of cats.length ? cats : [1 + Math.floor(r() * 7)]) p.push(`category_id=${c}`);
    }
    if (r() < 0.3) p.push(`date=${jakartaDate(new Date(t0.getTime() + (1 + Math.floor(r() * 30)) * 86400_000))}`);
    if (r() < 0.2) {
      const from = 6 + Math.floor(r() * 10);
      p.push(`time_from=${String(from).padStart(2, '0')}:00`, `time_to=${String(Math.min(23, from + 3 + Math.floor(r() * 6))).padStart(2, '0')}:00`);
    }
    let needOrigin = false;
    if (r() < 0.3) { p.push(`max_distance_km=${pick(r, [3, 5, 10, 25])}`); needOrigin = true; }
    if (r() < 0.15) for (const d of [pick(r, districts), ...(r() < 0.4 ? [pick(r, districts)] : [])]) p.push(`district_code=${d.code}`);
    if (r() < 0.15) { const lo = pick(r, [0, 10000, 25000]); p.push(`fee_min=${lo}`, `fee_max=${lo + pick(r, [0, 20000, 50000, 200000])}`); }
    if (r() < 0.2) p.push('has_slots=true');
    if (r() < 0.2) { p.push('sort=distance'); needOrigin = true; }
    if (r() < 0.5 || (needOrigin && !hasHome)) p.push(coord(r));
    const off = weighted(r, [[0, 70], [20, 12], [40, 8], [100, 6], [200, 4]]);
    if (off) p.push(`offset=${off}`);
    if (r() < 0.2) p.push('limit=50');
    return [u, `/v1/sessions${q(p)}`];
  });

  // Deep pages: follow next_cursor from first pages of the heaviest users.
  const heavy = (rows) => rows.map((x) => x.u).filter(live);
  const topBy = (query) => heavy(sql(query));
  const harvestPlans = [
    ['chats_list', topBy(`select user_id as u from chat_members group by user_id order by count(*) desc, user_id limit 150`), ['/v1/chats', '/v1/chats?filter=archived']],
    ['friends_list', topBy(`select u from (select requester_id as u from friendships where status = 'accepted' union all select addressee_id from friendships where status = 'accepted') x group by u order by count(*) desc, u limit 150`), ['/v1/friends']],
    ['notifications', topBy(`select user_id as u from notifications group by user_id order by count(*) desc, user_id limit 150`), ['/v1/notifications', '/v1/notifications?tab=friends', '/v1/notifications?tab=system', '/v1/notifications?needs_action=false']],
    ['me_sessions', topBy(`select user_id as u from (select user_id from participations union all select user_id from join_requests) p group by user_id order by count(*) desc, user_id limit 150`), ['/v1/me/sessions?scope=past', '/v1/me/sessions']],
    ['user_sessions', topBy(`select host_id as u from sessions where status = 'finished' group by host_id order by count(*) desc, host_id limit 100`).map((t) => ['self', t]), null],
    ['user_friends', topBy(`select u from (select requester_id as u from friendships where status = 'accepted' union all select addressee_id from friendships where status = 'accepted') x group by u order by count(*) desc, u limit 100`).map((t) => ['self', t]), null],
    ['chat_media', [...deepRooms].map((room) => members.find((m) => m.r === room && live(m.u))).filter(Boolean).map((m) => ['room', m]), null],
  ];
  const starts = [];
  for (const [name, list, paths] of harvestPlans) {
    for (const item of list) {
      if (Array.isArray(item) && item[0] === 'self') {
        const t = item[1];
        starts.push([name, t, name === 'user_sessions' ? `/v1/users/${t}/sessions?role=hosted` : `/v1/users/${t}/friends`]);
      } else if (Array.isArray(item) && item[0] === 'room') {
        starts.push([name, item[1].u, `/v1/chats/${item[1].r}/media`]);
      } else {
        for (const path of paths) starts.push([name, item, path]);
      }
    }
  }
  const harvested = await pool(starts, 8, async ([name, u, path]) => {
    const pages = [];
    let next = path;
    for (let depth = 0; depth < 12 && next; depth++) {
      const res = await get(next, tokens[u]);
      if (res.status !== 200) throw new Error(`harvest ${next} as ${u}: ${res.status} ${JSON.stringify(res.body)}`);
      if (depth > 0) pages.push({ u: ux.get(u), p: next });
      const cursor = res.body.next_cursor;
      next = cursor ? `${path}${path.includes('?') ? '&' : '?'}cursor=${encodeURIComponent(cursor)}` : null;
    }
    return [name, pages];
  });
  let deepCount = 0;
  for (const [name, pages] of harvested) {
    // Deep pages replace part of the pool, so they're drawn about a fifth of the time.
    const pool_ = entries[name];
    for (const page of pages) {
      deepCount++;
      pool_[Math.floor(rng(`deep/${name}/${page.p}/${page.u}`)() * pool_.length)] = page;
    }
  }

  const out = {
    t0: t0.toISOString(),
    users: users.map((u) => u.id),
    weights: WEIGHTS,
    endpoints: entries,
  };
  writeFileSync(outFile, JSON.stringify(out));
  const counts = Object.fromEntries(Object.entries(entries).map(([k, v]) => [k, v.length]));
  console.error(`fixtures: ${users.length} users, ${deepCount} harvested deep pages, entries ${JSON.stringify(counts)}`);
}

async function verify(file) {
  const f = JSON.parse(readFileSync(file, 'utf8'));
  const tokens = loadTokens();
  const all = Object.entries(f.endpoints).flatMap(([name, list]) => list.map((e) => [name, e]));
  const bad = {};
  let done = 0;
  await pool(all, 12, async ([name, e]) => {
    const res = await get(e.p, tokens[f.users[e.u]]);
    if (res.status !== 200) {
      (bad[name] ??= []).push(`${res.status} ${e.p} ${JSON.stringify(res.body).slice(0, 160)}`);
    }
    if (++done % 10000 === 0) console.error(`verified ${done}/${all.length}`);
  });
  for (const [name, list] of Object.entries(bad)) console.error(`${name}: ${list.length} not 200, e.g.\n  ${list.slice(0, 3).join('\n  ')}`);
  console.error(`verified ${all.length} entries, ${Object.values(bad).flat().length} not 200`);
  process.exit(Object.keys(bad).length ? 1 : 0);
}

if (process.argv[2] === '--verify') await verify(process.argv[3]);
else await build(process.argv[2]);

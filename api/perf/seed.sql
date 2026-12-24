-- The perf harness's dataset: a city-scale beta across Jabodetabek
-- (api/perf/README.md § Seed). Run with api/perf/seed.sh, never against the
-- shared local stack or the hosted project.
--
-- Deterministic: every id is a hash of a fixed key (pg_temp.uid), every
-- choice a hash of a fixed key (pg_temp.h / pg_temp.r), never random().
-- Every timestamp is an offset from one anchor T0, the start (00:00) of the
-- seed day in Asia/Jakarta. The API's own day boundaries are Jakarta days
-- (GET /me/sessions, the `date` and time filters of GET /sessions), so an
-- anchor on that calendar keeps the same rows on the same side of them
-- whatever time of day the seed runs. No session start, end or deadline lies
-- in (T0 − 2 h, T0 + 26 h): the API's "now" is in [T0, T0 + 24 h) on the
-- seed day, so a request minutes or hours after seeding classifies every row
-- as one made right after it does. The live sessions (`happening_now`) span
-- that window from T0 − 3 h to T0 + 27 h.
--
-- It writes public data tables, auth.users (the profiles' foreign key),
-- storage.objects (chat media the API signs URLs for) and perf_seed.meta, and
-- reads perf_seed.area_centers, which seed.sh fills.
-- It creates no pg-boss jobs.
\set ON_ERROR_STOP 1

-- T0: pass -v t0=... to pin it, else the current Jakarta day.
\if :{?t0}
\else
select (date_trunc('day', now() at time zone 'Asia/Jakarta') at time zone 'Asia/Jakarta')::text as t0 \gset
\endif

begin;
set local synchronous_commit = off;
-- Bulk load as pg_restore does: no foreign key or other triggers per row.
-- The rows are consistent by construction; `seed.sh --check` loads with
-- every constraint enforced, to run after changing this file.
\if :{?fk_check}
\else
set local session_replication_role = replica;
\endif
set local storage.allow_delete_query = 'true';
set local search_path = public, extensions;

-- Deterministic helpers ------------------------------------------------------
create function pg_temp.h(k text) returns bigint language sql immutable parallel safe
  as $$ select ('x' || substr(md5(k), 1, 15))::bit(60)::bigint $$;
create function pg_temp.r(k text) returns double precision language sql immutable parallel safe
  as $$ select ('x' || substr(md5(k), 1, 15))::bit(60)::bigint / 1152921504606846976.0 $$;
-- A version 4 / RFC 9562 variant UUID from the key (zod's z.uuid() checks both).
-- One expression, so the planner inlines it.
create function pg_temp.uid(k text) returns uuid language sql immutable parallel safe as $$
  select overlay(overlay(md5('tikum-perf/' || k) placing '4' from 13)
    placing substr('89ab', (('x' || substr(md5('tikum-perf/' || k), 17, 1))::bit(4)::int % 4) + 1, 1) from 17)::uuid
$$;
create function pg_temp.pick(a text[], k text) returns text language sql immutable parallel safe
  as $$ select a[1 + pg_temp.h(k) % cardinality(a)] $$;

-- Start from nothing. Truncating auth.users cascades to profiles and every
-- public table that references them; reference data (categories, districts,
-- areas) stays.
truncate auth.users, storage.objects cascade;
create schema if not exists perf_seed;
create table if not exists perf_seed.meta (
  id int primary key default 1 check (id = 1),
  t0 timestamptz not null,
  seeded_at timestamptz not null
);
truncate perf_seed.meta;
insert into perf_seed.meta values (1, :'t0'::timestamptz, now());

-- Geography: 20 communities of 250 users, each tied to a city of Jabodetabek.
create temp table city (community int primary key, prefix text not null);
insert into city values
  (0, '31.71'), (1, '31.71'), (2, '31.72'), (3, '31.72'), (4, '31.73'), (5, '31.73'),
  (6, '31.74'), (7, '31.74'), (8, '31.74'), (9, '31.75'), (10, '31.75'),
  (11, '36.71'), (12, '36.74'), (13, '36.74'), (14, '36.03'),
  (15, '32.75'), (16, '32.16'), (17, '32.76'), (18, '32.71'), (19, '32.01');

create temp table pd as
select left(code, 5) as prefix, code,
       row_number() over (partition by left(code, 5) order by code) as rn,
       count(*) over (partition by left(code, 5)) as cnt
from districts where left(code, 5) in (select prefix from city);
create index on pd (prefix, rn);

create temp table pa as
select left(a.code, 5) as prefix, a.id, a.name, a.district, a.city,
       c.lat, c.lng,
       row_number() over (partition by left(a.code, 5) order by a.id) as rn,
       count(*) over (partition by left(a.code, 5)) as cnt,
       row_number() over (order by a.id) as grn
from areas a join perf_seed.area_centers c using (code) where left(a.code, 5) in (select prefix from city);
create index on pa (prefix, rn);
create index on pa (grn);
select count(*) as area_count from pa \gset

-- Users ----------------------------------------------------------------------
-- 1..4955 live, 4956..4960 suspended, 4961..5000 deleted accounts.
create temp table u as
with base as (
  select i, pg_temp.uid('user/' || i) as id, (i - 1) / 250 as community,
    pg_temp.pick(array['Adi','Agus','Aisyah','Alya','Andi','Anisa','Ardi','Arif','Ayu','Bagas',
      'Bima','Budi','Cahya','Citra','Dewi','Dian','Dimas','Dina','Eka','Eko','Fajar','Farah',
      'Fikri','Gilang','Hana','Hendra','Indah','Intan','Joko','Kevin','Laras','Lestari','Maya',
      'Nadia','Naufal','Nina','Oki','Putri','Raka','Rani','Reza','Rizky','Sari','Sinta','Taufik',
      'Tika','Umar','Vina','Wahyu','Wulan','Yoga','Yudi','Zahra','Zaki','Bayu','Galih','Kartika',
      'Melati','Rangga','Salsa'], 'fn/' || i) as fn,
    pg_temp.pick(array['Saputra','Wijaya','Pratama','Santoso','Hidayat','Nugroho','Kusuma',
      'Siregar','Lubis','Simanjuntak','Halim','Gunawan','Setiawan','Permana','Ramadhan','Wibowo',
      'Hakim','Utomo','Susanto','Purnomo','Harahap','Nasution','Tanjung','Sitompul','Rahman',
      'Firmansyah','Maulana','Syahputra','Anggraini','Lestari','Putri','Hartono','Salim','Tan',
      'Lim','Wongso','Darmawan','Kurniawan','Sutanto','Effendi'], 'ln/' || i) as ln
  from generate_series(1, 5000) i
)
select b.i, b.id, b.community, c.prefix,
  b.i > 4960 as deleted,
  b.i between 4956 and 4960 as suspended,
  case when b.i > 4960 then 'deleted-' || substr(replace(b.id::text, '-', ''), 1, 12)
       when pg_temp.r('un/' || b.i) < 0.3 then lower(b.fn) || b.i
       else lower(b.fn) || '.' || lower(b.ln) || b.i end as username,
  case when b.i > 4960 then 'Deleted user' else b.fn || ' ' || b.ln end as name,
  case when b.i <= 4960 and pg_temp.r('ph/' || b.i) < 0.6
       then b.id || '/' || pg_temp.uid('avatar/' || b.i) || '.jpg' end as photo_path,
  case when b.i > 4960 or pg_temp.r('hd/' || b.i) < 0.08 then null
       else (select pd.code from pd where pd.prefix = c.prefix
             and pd.rn = 1 + pg_temp.h('hdc/' || b.i) % pd.cnt) end as home_code,
  case when pg_temp.r('mp/' || b.i) < 0.85 then 'everyone'
       when pg_temp.r('mp/' || b.i) < 0.97 then 'friends' else 'nobody' end as message_permission,
  case when pg_temp.r('fv/' || b.i) < 0.6 then 'friends'
       when pg_temp.r('fv/' || b.i) < 0.9 then 'everyone' else 'nobody' end as friends_visibility,
  case when pg_temp.r('lv/' || b.i) < 0.8 then 'everyone'
       when pg_temp.r('lv/' || b.i) < 0.95 then 'friends' else 'nobody' end as last_seen_visibility,
  :'t0'::timestamptz - interval '1 day' * (20 + pg_temp.h('uc/' || b.i) % 160)
    - interval '1 minute' * (pg_temp.h('ucm/' || b.i) % 1440) as created_at,
  case when b.i > 4960 then null
       else :'t0'::timestamptz - interval '3 hours'
            - interval '1 minute' * floor(43200 * pg_temp.r('ls/' || b.i) ^ 2) end as last_seen_at
from base b join city c using (community);
create unique index on u (i);
create unique index on u (id);

insert into auth.users (instance_id, id, aud, role, email, encrypted_password,
  email_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
  last_sign_in_at)
select '00000000-0000-0000-0000-000000000000', id, 'authenticated', 'authenticated',
  'perf' || i || '@tikum.test', '', created_at,
  '{"provider": "email", "providers": ["email"]}', '{}', created_at, created_at, last_seen_at
from u;

insert into profiles (id, username, name, photo_path, home_district_code, message_permission,
  friends_visibility, last_seen_at, last_seen_visibility, created_at, deleted_at,
  suspended_until, strike_count)
select id, username, name, photo_path, home_code, message_permission, friends_visibility,
  last_seen_at, last_seen_visibility, created_at,
  case when deleted then :'t0'::timestamptz - interval '1 day' * (3 + i % 10) end,
  case when suspended then :'t0'::timestamptz + interval '30 days' end,
  case when suspended then 2 when pg_temp.r('sk/' || i) < 0.02 then 1 else 0 end
from u;

insert into user_interests (user_id, category_id)
select u.id, c
from u cross join generate_series(1, 7) c
where not u.deleted and pg_temp.r('ia/' || u.i) >= 0.1 and pg_temp.r('in/' || u.i || '/' || c) < 0.35;

insert into notification_settings (user_id, type, is_enabled)
select u.id, t.type,
  case when pg_temp.r('ns/' || u.i || '/' || t.type) < 0.1 then not t.def else t.def end
from u cross join (values ('session_updates', true), ('reminders', true), ('invitations', true),
  ('messages', true), ('recommendations', false)) t(type, def);

-- Friendships: most users 10–50 friends, 13% 50–150, 100 hubs 500–900.
-- Mostly within the community, so mutual friends are common.
create temp table fe as
with deg as (
  select i, i % 50 = 7 as hub,
    case when i % 50 = 7 then 500 + pg_temp.h('dg/' || i) % 400
         when pg_temp.r('dgr/' || i) < 0.13 then 50 + pg_temp.h('dg/' || i) % 100
         else 10 + pg_temp.h('dg/' || i) % 41 end as d
  from generate_series(1, 4960) i
),
cand as (
  select d.i, k,
    case when pg_temp.r('fl/' || d.i || '/' || k) < (case when d.hub then 0.3 else 0.7 end)
         then ((d.i - 1) / 250) * 250 + 1 + pg_temp.h('fp/' || d.i || '/' || k) % 250
         else 1 + pg_temp.h('fp/' || d.i || '/' || k) % 4960 end as j
  from deg d, generate_series(1, case when d.hub then d.d else (d.d + 1) / 2 end) k
)
select distinct on (least(i, j), greatest(i, j)) least(i, j) as a, greatest(i, j) as b
from cand where i <> j and j <= 4960
order by least(i, j), greatest(i, j);
create unique index on fe (a, b);

create temp table f as
select pg_temp.uid('friendship/' || fe.a || '/' || fe.b) as id, fe.a, fe.b,
  case when pg_temp.r('fd/' || fe.a || '/' || fe.b) < 0.5 then ua.id else ub.id end as requester_id,
  case when pg_temp.r('fd/' || fe.a || '/' || fe.b) < 0.5 then ub.id else ua.id end as addressee_id,
  case when pg_temp.r('fs/' || fe.a || '/' || fe.b) < 0.06 then 'pending' else 'accepted' end as status,
  greatest(ua.created_at, ub.created_at) + (:'t0'::timestamptz - interval '3 hours'
    - greatest(ua.created_at, ub.created_at)) * pg_temp.r('fc/' || fe.a || '/' || fe.b) as created_at
from fe join u ua on ua.i = fe.a join u ub on ub.i = fe.b;
insert into friendships (id, requester_id, addressee_id, status, created_at)
select id, requester_id, addressee_id, status, created_at from f;

-- Accepted friends of each user, both directions (for invitations and groups).
create temp table fr as
select requester_id as user_id, addressee_id as friend_id from f where status = 'accepted'
union all
select addressee_id, requester_id from f where status = 'accepted';
create index on fr (user_id);

-- Blocks: never between friends (a block deletes the friendship); 40 mutual.
create temp table bl as
select distinct on (least(x, y), greatest(x, y)) x, y from (
  select 1 + pg_temp.h('bx/' || k) % 4960 as x,
    case when pg_temp.r('bc/' || k) < 0.6
         then ((pg_temp.h('bx/' || k) % 4960) / 250) * 250 + 1 + pg_temp.h('by/' || k) % 250
         else 1 + pg_temp.h('by/' || k) % 4960 end as y
  from generate_series(1, 1400) k
) c
where x <> y and y <= 4960
  and not exists (select 1 from fe where fe.a = least(x, y) and fe.b = greatest(x, y))
order by least(x, y), greatest(x, y);
insert into blocks (id, blocker_id, blocked_id, created_at)
select pg_temp.uid('block/' || x || '/' || y), ux.id, uy.id,
  :'t0'::timestamptz - interval '3 hours' - interval '1 hour' * (pg_temp.h('bt/' || x || '/' || y) % 2000)
from bl join u ux on ux.i = x join u uy on uy.i = y
union all
select pg_temp.uid('block/' || y || '/' || x), uy.id, ux.id,
  :'t0'::timestamptz - interval '3 hours' - interval '1 hour' * (pg_temp.h('bt/' || y || '/' || x) % 2000)
from bl join u ux on ux.i = x join u uy on uy.i = y
where pg_temp.h('bm/' || x || '/' || y) % 30 = 0;

-- Sessions -------------------------------------------------------------------
-- n 1..3000; n 1..40 are hosted by the deleted accounts (cancelled,
-- `account_deleted`). Kinds: 5% drafts, 45% past, 49.6% upcoming, 12 live.
create temp table s as
with k as (
  select n,
    case when n <= 40 then 4960 + n
         when pg_temp.r('hp/' || n) < 0.3 then 1 + (pg_temp.h('hh/' || n) % 150) * 33
         else 1 + pg_temp.h('hh/' || n) % 4955 end as host_i,
    case when n <= 40 then (case when n % 2 = 0 then 'past' else 'upcoming' end)
         when n between 41 and 52 then 'live'
         when pg_temp.r('kind/' || n) < 0.05 then 'draft'
         when pg_temp.r('kind/' || n) < 0.50 then 'past'
         else 'upcoming' end as kind,
    pg_temp.r('cat/' || n) as rc
  from generate_series(1, 3000) n
),
t as (
  select k.*,
    case kind
      when 'past' then -1 - floor(120 * pg_temp.r('day/' || n) ^ 1.5)::int
      when 'upcoming' then 1 + floor(30 * pg_temp.r('day/' || n) ^ 1.3)::int
      when 'draft' then (case when pg_temp.r('dd/' || n) < 0.4 then -2 - pg_temp.h('day/' || n) % 9
                              else 2 + pg_temp.h('day/' || n) % 19 end)::int
      else 0 end as d,
    case when pg_temp.r('night/' || n) < 0.04 then 21 + pg_temp.h('hr/' || n) % 2
         else 6 + pg_temp.h('hr/' || n) % 16 end as hr,
    15 * (pg_temp.h('mi/' || n) % 4) as mi,
    case when pg_temp.r('night/' || n) < 0.04 then 180 else 60 + 15 * (pg_temp.h('du/' || n) % 13) end as dur
  from k
),
times as (
  select t.*,
    -- The day before T0 ends by T0 − 2 h 15 min.
    case when kind = 'live' then :'t0'::timestamptz - interval '3 hours'
         else :'t0'::timestamptz + interval '1 day' * d
              + interval '1 hour' * (case when d = -1 then 6 + pg_temp.h('hr/' || n) % 12 else hr end)
              + interval '1 minute' * mi end as start_time,
    case when kind = 'live' then 1800
         when d = -1 then least(dur, 240) else dur end as dur_eff,
    (array[60, 180, 720, 1440, 1440, 2880])[1 + pg_temp.h('dl/' || n) % 6] as lead
  from t
)
select n, pg_temp.uid('session/' || n) as id, null::uuid as rescheduled_from_id, host_i, kind,
  start_time, start_time + interval '1 minute' * dur_eff as end_time,
  case when kind = 'live' then :'t0'::timestamptz - interval '6 hours'
       when start_time - interval '1 minute' * lead > :'t0'::timestamptz - interval '2 hours'
        and start_time - interval '1 minute' * lead < :'t0'::timestamptz + interval '26 hours'
       then :'t0'::timestamptz - interval '3 hours'
       else start_time - interval '1 minute' * lead end as confirmation_deadline,
  case when rc < 0.30 then 1 when rc < 0.45 then 2 when rc < 0.53 then 3 when rc < 0.73 then 4
       when rc < 0.85 then 5 when rc < 0.95 then 6 else 7 end as category_id
from times;

-- Rescheduled sessions get a replacement (n 3001..): the original keeps its
-- times, the replacement starts 2–7 days later, outside the boundary window.
insert into s
select 3000 + row_number() over (order by o.n), pg_temp.uid('session/r/' || o.n), o.id, o.host_i,
  null, x.start_time, x.start_time + (o.end_time - o.start_time),
  x.start_time - (o.start_time - o.confirmation_deadline), o.category_id
from s o
cross join lateral (
  select o.start_time + interval '1 day' * (2 + pg_temp.h('rs/' || o.n) % 6)
    + case when o.start_time + interval '1 day' * (2 + pg_temp.h('rs/' || o.n) % 6)
               between :'t0'::timestamptz - interval '6 hours' and :'t0'::timestamptz + interval '27 hours'
           then interval '2 days' else interval '0' end as start_time
) x
where o.n > 52 and o.kind in ('past', 'upcoming') and pg_temp.r('resched/' || o.n) < 0.03;
update s set confirmation_deadline = :'t0'::timestamptz - interval '3 hours'
where rescheduled_from_id is not null
  and confirmation_deadline > :'t0'::timestamptz - interval '2 hours'
  and confirmation_deadline < :'t0'::timestamptz + interval '26 hours';
update s set kind = case when start_time > :'t0'::timestamptz then 'upcoming' else 'past' end
where kind is null;

alter table s add column phase text, add column area_id int, add column lat float8,
  add column lng float8, add column area_name text, add column district text, add column city text,
  add column created_at timestamptz, add column fee_type text, add column fee_amount int,
  add column min_p int, add column max_p int, add column reserved int, add column privacy text,
  add column auto_cancel boolean, add column status text, add column cancel_reason text,
  add column host_id uuid, add column jt int;
update s set phase = case
    when kind = 'draft' then 'draft' when kind = 'live' then 'live' when kind = 'past' then 'past'
    when confirmation_deadline > :'t0'::timestamptz then 'before_deadline' else 'after_deadline' end,
  host_id = (select id from u where u.i = s.host_i);
alter table s add column ar_local boolean, add column arn bigint, add column host_prefix text;
update s set ar_local = pg_temp.r('ar/' || n) < 0.8, arn = pg_temp.h('arn/' || n),
  host_prefix = (select prefix from u where u.i = s.host_i);
update s set (area_id, lat, lng, area_name, district, city) = (
  select pa.id, pa.lat, pa.lng, pa.name, pa.district, pa.city
  from pa where pa.prefix = s.host_prefix and pa.rn = 1 + s.arn % pa.cnt)
where ar_local;
update s set (area_id, lat, lng, area_name, district, city) = (
  select pa.id, pa.lat, pa.lng, pa.name, pa.district, pa.city from pa where pa.grn = 1 + s.arn % :area_count)
where not ar_local;
-- Within about a kilometre of the kelurahan's centre.
update s set lat = lat + (pg_temp.r('jy/' || n) - 0.5) * 0.02, lng = lng + (pg_temp.r('jx/' || n) - 0.5) * 0.02;
update s set
  created_at = least(coalesce(start_time, :'t0'::timestamptz) - interval '1 hour' * (24 + pg_temp.h('cr/' || n) % 300),
                     :'t0'::timestamptz - interval '3 hours' - interval '1 minute' * (pg_temp.h('crm/' || n) % 7200)),
  fee_type = case when pg_temp.r('fee/' || n) < 0.5 then 'free'
                  when pg_temp.r('fee/' || n) < 0.85 then 'per_person' else 'split_total' end,
  min_p = 2 + pg_temp.h('min/' || n) % 5,
  privacy = case when pg_temp.r('pv/' || n) < 0.6 then 'open'
                 when pg_temp.r('pv/' || n) < 0.85 then 'request' else 'friend_only' end,
  auto_cancel = pg_temp.r('ac/' || n) < 0.3;
update s set
  fee_amount = case fee_type when 'free' then 0 when 'per_person' then 5000 * (2 + pg_temp.h('fa/' || n) % 30)
                             else 50000 * (2 + pg_temp.h('fa/' || n) % 30) end,
  max_p = case when pg_temp.r('big/' || n) < 0.05 then 30 + pg_temp.h('mx/' || n) % 31
               else min_p + pg_temp.h('mx/' || n) % 15 end;
update s set reserved = case when pg_temp.r('rv/' || n) < 0.15 then least(max_p - 2, 1 + pg_temp.h('rvn/' || n) % 3) else 0 end;
update s set reserved = 0 where reserved < 0;
-- Joined target, host included.
update s set jt = case
  when phase = 'before_deadline' then 1 + floor((max_p - reserved - 1) * 0.9 * pg_temp.r('jt/' || n) ^ 1.2)::int
  when phase = 'draft' then 0
  when pg_temp.r('jok/' || n) < (case when phase = 'live' then 1.0 else 0.78 end)
    then min_p + floor((max_p - reserved - min_p) * pg_temp.r('jt/' || n))::int
  else 1 + pg_temp.h('jt/' || n) % (min_p - 1) end;
update s set jt = least(jt, max_p - reserved) where jt > max_p - reserved;
-- Provisional status; settled from the real joined counts after participations.
update s set status = case
    when phase = 'draft' then 'draft'
    when n <= 40 then 'cancelled'
    when rescheduled_from_id is null and exists (select 1 from s r where r.rescheduled_from_id = s.id) then 'rescheduled'
    when phase <> 'live' and pg_temp.r('hc/' || n) < 0.04 then 'cancelled'
    end;
update s set cancel_reason = case when n <= 40 then 'account_deleted'
  else pg_temp.pick(array['Lapangan penuh, maaf ya', 'Host sakit, kita jadwalkan ulang nanti',
    'Hujan deras, tempatnya tutup', 'Venue cancelled our booking'], 'cxr/' || n) end
where status = 'cancelled';

-- Participations and join requests -------------------------------------------
-- The host's own participation is `joined`. Others come mostly from the
-- host's community; past the joined target they left, or their request is
-- pending, rejected or expired (its time is `joined_at` here).
create temp table pc as
with cand as (
  select s.n, s.id as session_id, s.host_i, s.phase, s.privacy, s.jt, k,
    case when pg_temp.r('pl/' || s.n || '/' || k) < 0.75
         then ((s.host_i - 1) / 250) * 250 + 1 + pg_temp.h('pu/' || s.n || '/' || k) % 250
         else 1 + pg_temp.h('pu/' || s.n || '/' || k) % 4960 end as ui
  from s, generate_series(1, s.jt - 1 + (pg_temp.h('ex/' || s.n) % 5)::int) k
  where s.phase <> 'draft' and s.rescheduled_from_id is null
),
dedup as (
  select distinct on (n, ui) * from cand where ui <> host_i and ui <= 4960 order by n, ui, k
)
select d.*, row_number() over (partition by n order by k) as rk from dedup d;

-- Replacements: the host, and the original's joined people who accepted the
-- reschedule invitation.
create temp table p as
select s.n, s.id as session_id, s.host_id as user_id, 'joined' as status, s.created_at as joined_at,
  true as is_host
from s where s.phase <> 'draft';
insert into p
select pc.n, pc.session_id, u.id,
  case when pc.rk <= pc.jt - 1 then 'joined'
       when pc.phase = 'before_deadline' and pc.privacy = 'request' and pg_temp.r('pp/' || pc.n || '/' || pc.k) < 0.6 then 'pending'
       when pc.phase in ('after_deadline', 'past') and pc.privacy = 'request' then
         (case when pg_temp.r('pp/' || pc.n || '/' || pc.k) < 0.5 then 'expired' else 'rejected' end)
       else 'left' end,
  s.created_at + (least(s.start_time, :'t0'::timestamptz - interval '3 hours') - s.created_at)
    * pg_temp.r('pj/' || pc.n || '/' || pc.k),
  false
from pc join u on u.i = pc.ui join s on s.n = pc.n;
insert into p
select r.n, r.id, op.user_id, 'joined',
  r.created_at + (least(r.start_time, :'t0'::timestamptz - interval '3 hours') - r.created_at) * pg_temp.r('rj/' || r.n || '/' || op.user_id),
  false
from s r join s o on o.id = r.rescheduled_from_id
join p op on op.session_id = o.id and op.status = 'joined' and not op.is_host
where pg_temp.r('ra/' || r.n || '/' || op.user_id) < 0.5;
create index on p (session_id);

-- Settle the statuses from the joined counts.
update s set status = case
    when s.phase = 'live' then 'confirmed'
    when s.phase = 'before_deadline' then 'open'
    when s.phase = 'after_deadline' and c.joined >= s.min_p then 'confirmed'
    when s.phase = 'after_deadline' and s.auto_cancel then 'cancelled'
    when s.phase = 'after_deadline' then 'open'
    when c.joined >= s.min_p then 'finished'
    else 'cancelled' end,
  cancel_reason = case when s.phase in ('after_deadline', 'past') and c.joined < s.min_p
                        and (s.phase = 'past' or s.auto_cancel) then 'under_minimum' end
from (select session_id, count(*) filter (where status = 'joined') as joined from p group by session_id) c
where c.session_id = s.id and s.status is null;

insert into sessions (id, host_id, category_id, custom_category, area_id, name, description,
  cover_photo_path, start_time, end_time, place_name, address, place_id, location, location_note,
  fee_type, fee_amount, min_participants, max_participants, reserved_slots, privacy, auto_cancel,
  confirmation_deadline, status, cancel_reason, rescheduled_from_id, created_at, updated_at)
select s.id, s.host_id,
  case when s.phase = 'draft' and pg_temp.r('dn/' || n) < 0.2 then null else s.category_id end,
  case when s.category_id = 7 then pg_temp.pick(array['Volunteering', 'Photo walk', 'Book swap',
    'Language exchange', 'Thrifting'], 'cc/' || n) end,
  case when s.phase = 'draft' and pg_temp.r('dn/' || n) < 0.3 then null else s.area_id end,
  case when s.phase = 'draft' and pg_temp.r('dn/' || n) < 0.15 then null else
    (case s.category_id
      when 1 then pg_temp.pick(array['Badminton Doubles', 'Futsal Malam', 'Padel Fun Match', 'Lari Pagi 5K',
        'Basket 3x3', 'Renang Santai', 'Sepeda Gowes', 'Tenis Meja'], 'nm/' || n)
      when 2 then pg_temp.pick(array['Mabar Mobile Legends', 'Board Game Night', 'Catan Session',
        'Valorant Five Stack', 'Uno Party', 'Chess Meetup'], 'nm/' || n)
      when 3 then pg_temp.pick(array['Sunmori Sentul', 'Car Meet BSD', 'Touring Puncak',
        'Kopdar Vespa', 'Night Ride'], 'nm/' || n)
      when 4 then pg_temp.pick(array['Kulineran Sate', 'Ngopi Sore', 'Brunch Bareng', 'Bakso Hunt',
        'Dimsum Pagi', 'Nasi Padang Tour'], 'nm/' || n)
      when 5 then pg_temp.pick(array['Nobar Bola', 'Karaoke Night', 'Stand-up Comedy', 'Konser Indie',
        'Movie Marathon'], 'nm/' || n)
      when 6 then pg_temp.pick(array['Sketch Walk', 'Pottery Class', 'Belajar Fotografi',
        'Workshop Kopi', 'Coding Meetup', 'Bahasa Jepang Dasar'], 'nm/' || n)
      else pg_temp.pick(array['Bersih Pantai', 'Tukar Buku', 'Jalan Sore', 'Meet & Greet'], 'nm/' || n)
    end) || ' ' || s.area_name end,
  case when pg_temp.r('ds/' || n) < 0.8 then pg_temp.pick(array[
    'Santai aja, semua level boleh ikut.', 'Bawa air minum sendiri ya.',
    'Friendly session, beginners welcome. We split into groups on arrival.',
    'Kumpul 15 menit sebelum mulai di lobby.',
    'Biaya sudah termasuk sewa tempat. Bayar di lokasi.',
    'Kita lanjut makan bareng setelahnya kalau ada yang mau.'], 'dsc/' || n) end,
  case when pg_temp.r('cv/' || n) < 0.4 then s.id || '/' || pg_temp.uid('cover/' || n) || '.jpg' end,
  s.start_time, s.end_time,
  case when s.phase = 'draft' and pg_temp.r('dn/' || n) < 0.3 then null else
    (case s.category_id when 1 then 'GOR ' when 2 then 'Game Corner ' when 3 then 'Rest Area '
       when 4 then 'Warung ' when 5 then 'Bioskop ' when 6 then 'Studio ' else 'Taman ' end) || s.area_name end,
  case when s.phase = 'draft' and pg_temp.r('dn/' || n) < 0.3 then null else
    'Jl. ' || pg_temp.pick(array['Melati', 'Kenanga', 'Sudirman', 'Gatot Subroto', 'Raya Bogor',
      'Margonda', 'Ahmad Yani', 'Pahlawan', 'Merdeka', 'Cendrawasih'], 'st/' || n)
    || ' No. ' || (1 + pg_temp.h('no/' || n) % 200) || ', ' || s.area_name || ', ' || s.district || ', ' || s.city end,
  case when pg_temp.r('pid/' || n) < 0.9 then 'ChIJperf' || substr(md5('place/' || n), 1, 19) end,
  case when s.phase = 'draft' and pg_temp.r('dn/' || n) < 0.3 then null
       else extensions.st_setsrid(extensions.st_makepoint(s.lng, s.lat), 4326)::extensions.geography end,
  case when pg_temp.r('ln/' || n) < 0.2 then 'Masuk lewat pintu samping, parkir motor di basement.' end,
  s.fee_type, s.fee_amount, s.min_p, s.max_p, s.reserved, s.privacy, s.auto_cancel,
  s.confirmation_deadline, s.status, s.cancel_reason, s.rescheduled_from_id, s.created_at,
  least(s.created_at + interval '1 hour' * (pg_temp.h('up/' || n) % 48), :'t0'::timestamptz - interval '150 minutes')
from s;

insert into participations (id, session_id, user_id, status, joined_at, attended)
select pg_temp.uid('participation/' || p.session_id || '/' || p.user_id), p.session_id, p.user_id, p.status, p.joined_at,
  case when p.status = 'joined' and not p.is_host and s.status = 'finished' then
    (case when pg_temp.r('at/' || p.session_id || '/' || p.user_id) < 0.85 then true
          when pg_temp.r('at/' || p.session_id || '/' || p.user_id) < 0.95 then false end) end
from p join s on s.id = p.session_id
where p.status in ('joined', 'left');

insert into join_requests (session_id, user_id, status, requested_at)
select session_id, user_id, status, joined_at from p where status in ('pending', 'rejected', 'expired');

-- Invitations ----------------------------------------------------------------
-- Friend invitations to the host's friends who aren't in the session.
create temp table inv as
select s.n, s.id as session_id, s.host_id, x.friend_id as user_id, 'friend' as source,
  case when s.status in ('open', 'confirmed') and s.phase = 'before_deadline'
            and pg_temp.r('is/' || s.n || '/' || x.friend_id) < 0.65 then 'pending'
       when pg_temp.r('is/' || s.n || '/' || x.friend_id) < 0.75 and s.phase = 'before_deadline' then 'declined'
       when s.phase = 'before_deadline' then 'declined'
       when pg_temp.r('is/' || s.n || '/' || x.friend_id) < 0.5 then 'expired' else 'declined' end as status,
  s.created_at + (least(s.confirmation_deadline, :'t0'::timestamptz - interval '3 hours') - s.created_at)
    * pg_temp.r('it/' || s.n || '/' || x.friend_id) as sent_at
from s
cross join lateral (
  select fr.friend_id from fr where fr.user_id = s.host_id
    and not exists (select 1 from p where p.session_id = s.id and p.user_id = fr.friend_id)
  order by md5(s.n || '/' || fr.friend_id) limit 1 + pg_temp.h('ik/' || s.n) % 4
) x
where s.phase not in ('draft', 'live') and s.status <> 'cancelled' and s.rescheduled_from_id is null
  and pg_temp.r('iv/' || s.n) < 0.4;
-- Reschedule invitations to the original's joined people.
insert into inv
select r.n, r.id, r.host_id, op.user_id, 'reschedule',
  case when exists (select 1 from p where p.session_id = r.id and p.user_id = op.user_id) then 'accepted'
       when r.phase = 'before_deadline' and r.status = 'open' then 'pending'
       when pg_temp.r('ris/' || r.n || '/' || op.user_id) < 0.5 then 'declined' else 'expired' end,
  r.created_at + interval '5 minutes'
from s r join s o on o.id = r.rescheduled_from_id
join p op on op.session_id = o.id and op.status = 'joined' and not op.is_host;
insert into invitations (id, session_id, user_id, source, status, sent_at)
select pg_temp.uid('invitation/' || session_id || '/' || user_id), session_id, user_id, source, status, sent_at
from inv;

-- Reports that hide a session from its reporter's feed, and a few others.
insert into reports (id, reporter_id, session_id, offender_id, reason, details, hide_session, created_at)
select pg_temp.uid('report/s/' || k), u.id, s.id, s.host_id,
  pg_temp.pick(array['misleading_or_fake', 'spam_or_advertising', 'unsafe_or_illegal', 'wrong_category', 'something_else'], 'rr/' || k),
  case when k % 3 = 0 then 'Looks like an ad.' end, k % 4 <> 0,
  :'t0'::timestamptz - interval '3 hours' - interval '1 hour' * (k % 200)
from generate_series(1, 300) k
join u on u.i = 1 + pg_temp.h('rpu/' || k) % 4955
join s on s.n = 53 + pg_temp.h('rps/' || k) % 2948
where s.host_id <> u.id and s.phase <> 'draft'
on conflict do nothing;
create temp table ru as
select k, ua.id as reporter_id, ub.id as offender_id, k % 5 = 0 as reviewed
from generate_series(1, 120) k
join u ua on ua.i = 1 + pg_temp.h('rua/' || k) % 4955
join u ub on ub.i = 1 + pg_temp.h('rub/' || k) % 4955
where ua.i <> ub.i;
insert into moderation_decisions (id, offender_id, decision, is_strike, decided_at)
select pg_temp.uid('decision/' || k), offender_id, 'warn', true, :'t0'::timestamptz - interval '5 hours'
from ru where reviewed;
insert into reports (id, reporter_id, user_id, offender_id, reason, status, decision_id, created_at)
select pg_temp.uid('report/u/' || k), reporter_id, offender_id, offender_id,
  pg_temp.pick(array['no_show', 'asked_for_more_than_listed_fee', 'harassment_or_unsafe_behaviour', 'misleading_session_details', 'something_else'], 'ru/' || k),
  case when reviewed then 'reviewed' else 'pending' end,
  case when reviewed then pg_temp.uid('decision/' || k) end,
  :'t0'::timestamptz - interval '10 hours' - interval '1 hour' * (k % 300)
from ru;

-- Chat rooms -----------------------------------------------------------------
-- room kinds: session (every published session), direct (between friends),
-- request (pending / accepted / declined message requests), group.
create temp table room (
  id uuid primary key, kind text, type text, session_id uuid, name text, request_status text,
  is_archived boolean, created_by uuid, created_at timestamptz, last_at timestamptz,
  members uuid[], msg_n int, deep boolean default false
);
insert into room
select pg_temp.uid('room/session/' || s.n), 'session', 'session', s.id, null, null,
  s.status in ('cancelled', 'rescheduled'), s.host_id, s.created_at,
  case when s.phase in ('past') then least(s.end_time + interval '1 hour' * (pg_temp.h('rl/' || s.n) % 72),
                                           :'t0'::timestamptz - interval '125 minutes')
       else :'t0'::timestamptz - interval '125 minutes' - interval '1 minute' * (pg_temp.h('rl/' || s.n) % 2880) end,
  array(select p.user_id from p where p.session_id = s.id and p.status = 'joined' order by not p.is_host, p.joined_at, p.user_id),
  5 + floor(150 * pg_temp.r('rn/' || s.n) ^ 3)::int
from s where s.phase <> 'draft';
-- Direct rooms between about 7% of friend pairs.
insert into room
select pg_temp.uid('room/direct/' || f.id), 'direct', 'direct', null, null, null, false,
  f.requester_id, f.created_at + (:'t0'::timestamptz - interval '4 hours' - f.created_at) * pg_temp.r('dc/' || f.id) * 0.5,
  :'t0'::timestamptz - interval '125 minutes' - interval '1 minute' * floor(28800 * pg_temp.r('dl/' || f.id) ^ 2),
  array[f.requester_id, f.addressee_id],
  2 + floor(80 * pg_temp.r('dn/' || f.id) ^ 3)::int
from f where f.status = 'accepted' and pg_temp.h('dm/' || f.id) % 100 < 7;
-- Message requests from non-friends to people who accept them.
insert into room
select distinct on (least(ua.id, ub.id), greatest(ua.id, ub.id))
  pg_temp.uid('room/request/' || k), 'request', 'direct', null, null,
  case when pg_temp.r('rq/' || k) < 0.55 then 'pending' when pg_temp.r('rq/' || k) < 0.85 then 'accepted' else 'declined' end,
  false, ua.id, :'t0'::timestamptz - interval '3 hours' - interval '1 minute' * (pg_temp.h('rqc/' || k) % 43200),
  :'t0'::timestamptz - interval '125 minutes', array[ua.id, ub.id], 0
from generate_series(1, 1700) k
join u ua on ua.i = 1 + pg_temp.h('rqa/' || k) % 4955
join u ub on ub.i = ((ua.i - 1) / 250) * 250 + 1 + pg_temp.h('rqb/' || k) % 250
where ub.i <= 4955 and ua.i <> ub.i and ub.message_permission = 'everyone'
  and not exists (select 1 from fe where fe.a = least(ua.i, ub.i) and fe.b = greatest(ua.i, ub.i))
  and not exists (select 1 from bl where bl.x = least(ua.i, ub.i) and bl.y = greatest(ua.i, ub.i))
  and not exists (select 1 from bl where bl.x = greatest(ua.i, ub.i) and bl.y = least(ua.i, ub.i))
order by least(ua.id, ub.id), greatest(ua.id, ub.id), k;
-- Direct rooms are between friends and requests between strangers, so no
-- pair has both.
update room set
  last_at = created_at + (last_at - created_at) * (0.2 + 0.8 * pg_temp.r('rqlast/' || id)),
  msg_n = case request_status when 'pending' then 1 + pg_temp.h('rqn/' || id) % 4
                              when 'declined' then 1 + pg_temp.h('rqn/' || id) % 3
                              else 3 + floor(40 * pg_temp.r('rqn/' || id) ^ 3)::int end
where kind = 'request';
-- Groups: a creator and 2–30 of their friends.
insert into room
select pg_temp.uid('room/group/' || g), 'group', 'group', null,
  pg_temp.pick(array['Sunmori crew', 'Badminton Rabu', 'Anak Futsal Tebet', 'Kopi Pagi', 'Geng Lari BSD',
    'Board game squad', 'Kulineran Jaksel', 'Nobar FC', 'Pottery pals', 'Touring Puncak 2026',
    'Padel Kamis', 'Mabar ML'], 'gn/' || g) || ' ' || g,
  null, false, uc.id,
  uc.created_at + (:'t0'::timestamptz - interval '4 hours' - uc.created_at) * pg_temp.r('gc/' || g) * 0.6,
  :'t0'::timestamptz - interval '125 minutes' - interval '1 minute' * floor(20000 * pg_temp.r('gl/' || g) ^ 2),
  array[uc.id] || array(select fr.friend_id from fr where fr.user_id = uc.id
                        order by md5(g || '/' || fr.friend_id) limit 2 + pg_temp.h('gm/' || g) % 29),
  10 + floor(300 * pg_temp.r('gnn/' || g) ^ 2.5)::int
from generate_series(1, 520) g
join u uc on uc.i = 1 + pg_temp.h('gcr/' || g) % 4955;
delete from room where kind = 'group' and cardinality(members) < 3;
-- Deep rooms, for paging far back: 6 groups, 2 direct rooms, 2 session chats.
update room set msg_n = 5000 + 700 * g.k, deep = true,
  created_at = :'t0'::timestamptz - interval '75 days'
from (select id, row_number() over (order by id) as k from room where kind = 'group' and cardinality(members) >= 8) g
where room.id = g.id and g.k <= 6;
update room set msg_n = 6000, deep = true, created_at = least(created_at, :'t0'::timestamptz - interval '60 days')
where id in (select id from room where kind = 'direct' order by id limit 2);
update room set msg_n = 5500, deep = true
where id in (select r.id from room r join s on s.id = r.session_id
             where s.status = 'finished' and cardinality(r.members) >= 6
             and r.created_at < :'t0'::timestamptz - interval '20 days' order by r.id limit 2);
update room set last_at = greatest(last_at, created_at + interval '30 minutes');

-- A direct room's members are the one who started it, then the other.
insert into chat_rooms (id, type, session_id, name, request_status, created_by, recipient_id, created_at)
select id, type, session_id, name, request_status, created_by, case when type = 'direct' then members[2] end, created_at from room;

create temp table m as
select r.id as room_id, r.kind, x.user_id, x.k,
  case when r.kind = 'session' then coalesce((select p.joined_at from p where p.session_id = r.session_id and p.user_id = x.user_id), r.created_at)
       else r.created_at end as joined_at
from room r cross join lateral unnest(r.members) with ordinality as x(user_id, k);

-- Messages -------------------------------------------------------------------
-- Text messages seq 1..msg_n, evenly spread from the room's creation to its
-- last activity, so a read position maps to a time.
create temp table msg as
select r.id as room_id, r.kind, seq, r.msg_n,
  pg_temp.uid('msg/' || r.id || '/' || seq) as id,
  case when r.kind = 'request' and r.request_status <> 'accepted' then r.created_by
       else r.members[1 + pg_temp.h('snd/' || r.id || '/' || seq) % cardinality(r.members)] end as sender_id,
  r.created_at + (r.last_at - r.created_at) * seq / (r.msg_n + 0.5) as sent_at,
  pg_temp.h('mf/' || r.id || '/' || seq) % 1000 as f,
  greatest(1, r.msg_n / 2) as pin_seq
from room r, generate_series(1, r.msg_n) seq;

insert into messages (id, chat_room_id, sender_id, kind, content, sent_at, unsent_at, reply_to_id,
  edited_at, is_forwarded, location_lat, location_lng, location_name, location_address)
select id, room_id, sender_id, 'text',
  case when f < 10 and seq <> pin_seq then null                -- unsent
       when f between 10 and 14 then null                     -- shared location
       when f between 15 and 34 and f % 2 = 0 then null       -- attachments only
       else pg_temp.pick(array['Halo semua!', 'Jam berapa kumpulnya?', 'Aku otw ya', 'Besok jadi kan?',
         'Lapangannya di sebelah mana?', 'Siap, sampai ketemu!', 'Thanks for today, seru banget',
         'Ada yang mau nebeng?', 'Bayarnya transfer atau cash?', 'Aku telat 10 menit ya, macet',
         'Next week lagi yuk', 'Who is bringing the ball?', 'Parkir motor di mana?',
         'Mantap, aku ikut', 'Kalau hujan gimana?', 'Sudah sampai, aku di depan',
         'See you there!', 'Boleh ajak teman?', 'Foto-fotonya bagus banget', 'Wkwk iya bener',
         'Ok noted', 'Jangan lupa bawa raket', 'Aku pesan tempat untuk 6 orang ya',
         'Rutenya lewat tol atau bawah?', 'Makasih infonya'], 'mc/' || id)
         || case when f % 7 = 0 then ' ' || pg_temp.pick(array['Btw besok cerah katanya.',
           'Let me know ya.', 'Aku share lokasinya nanti.', 'Kabarin kalau berubah.'], 'mc2/' || id) else '' end
  end,
  sent_at,
  case when f < 10 and seq <> pin_seq then sent_at + interval '2 minutes' end,
  case when f between 100 and 159 and seq > 1
       then pg_temp.uid('msg/' || room_id || '/' || greatest(1, seq - 1 - (pg_temp.h('rp/' || id) % 6)::int)) end,
  case when f between 200 and 219 then sent_at + interval '3 minutes' end,
  f between 220 and 229,
  case when f between 10 and 14 then -6.2 - pg_temp.r('lat/' || id) * 0.3 end,
  case when f between 10 and 14 then 106.7 + pg_temp.r('lng/' || id) * 0.3 end,
  case when f between 10 and 12 then pg_temp.pick(array['Stasiun MRT Blok M', 'Pintu 3 GBK', 'Lobby Utara',
    'Parkiran Timur'], 'lnm/' || id) end,
  case when f between 10 and 11 then 'Jl. Melawai Raya, Kebayoran Baru, Jakarta Selatan' end
from msg;

-- System lines: group_created, and joined_session for each session member.
insert into messages (id, chat_room_id, sender_id, kind, event, sent_at)
select pg_temp.uid('msg/created/' || r.id), r.id, r.created_by, 'system', 'group_created', r.created_at
from room r where r.kind = 'group';
insert into messages (id, chat_room_id, sender_id, kind, event, sent_at)
select pg_temp.uid('msg/joined/' || m.room_id || '/' || m.user_id), m.room_id, m.user_id, 'system', 'joined_session', m.joined_at
from m join room r on r.id = m.room_id where m.kind = 'session' and m.user_id <> r.created_by;

-- Pinned messages in about 8% of rooms with something to pin.
create temp table pin as
select r.id as room_id, pg_temp.uid('msg/' || r.id || '/' || greatest(1, r.msg_n / 2)) as message_id,
  r.members[1 + pg_temp.h('pinby/' || r.id) % cardinality(r.members)] as pinned_by,
  r.created_at + (r.last_at - r.created_at) * (greatest(1, r.msg_n / 2) + 0.25) / (r.msg_n + 0.5) as pinned_at
from room r where r.kind <> 'request' and r.msg_n >= 5 and pg_temp.h('pin/' || r.id) % 100 < 8;
insert into messages (id, chat_room_id, sender_id, kind, event, sent_at)
select pg_temp.uid('msg/pinned/' || room_id), room_id, pinned_by, 'system', 'message_pinned', pinned_at from pin;
update chat_rooms c set pinned_message_id = pin.message_id from pin where pin.room_id = c.id;

-- Attachments: 2% of text messages, 1–3 each, 85% photos.
create temp table att as
select msg.id as message_id, msg.room_id, a.pos,
  pg_temp.uid('att/' || msg.id || '/' || a.pos) as id,
  pg_temp.r('av/' || msg.id || '/' || a.pos) < 0.15 as video
from msg cross join lateral generate_series(0, (pg_temp.h('an/' || msg.id) % 3)::int) a(pos)
where msg.f between 15 and 34;
insert into message_attachments (id, message_id, file_path, media_type, thumbnail_path, duration_seconds, width, height, position)
select id, message_id,
  room_id || '/' || message_id || '/' || pg_temp.uid('file/' || id) || case when video then '.mp4' else '.jpg' end,
  case when video then 'video' else 'photo' end,
  case when video then room_id || '/' || message_id || '/' || pg_temp.uid('thumb/' || id) || '.jpg' end,
  case when video then 5 + (pg_temp.h('dur/' || id) % 56)::int end,
  case when pg_temp.r('or/' || id) < 0.5 then 1600 else 1200 end,
  case when pg_temp.r('or/' || id) < 0.5 then 1200 else 1600 end,
  pos
from att;
-- The objects the API signs URLs for (Storage checks they exist).
insert into storage.objects (bucket_id, name, metadata, created_at, updated_at, last_accessed_at)
select 'chat-media', path, jsonb_build_object('size', 250000, 'mimetype', mime), :'t0'::timestamptz - interval '3 hours',
  :'t0'::timestamptz - interval '3 hours', :'t0'::timestamptz - interval '3 hours'
from (
  select file_path as path, case when media_type = 'video' then 'video/mp4' else 'image/jpeg' end as mime from message_attachments
  union all
  select thumbnail_path, 'image/jpeg' from message_attachments where thumbnail_path is not null
) o;

-- Reactions on 8% of text messages, mentions on 2% in groups and sessions,
-- and "Delete for me" on 0.3%.
insert into message_reactions (message_id, user_id, emoji, reacted_at)
select distinct on (msg.id, r.members[1 + (pg_temp.h('rx/' || msg.id) + j * 7) % cardinality(r.members)])
  msg.id, r.members[1 + (pg_temp.h('rx/' || msg.id) + j * 7) % cardinality(r.members)],
  (array['👍', '❤️', '😂', '😮', '😢', '🙏'])[1 + pg_temp.h('re/' || msg.id || '/' || j) % 6],
  msg.sent_at + interval '1 minute' * (1 + j)
from msg join room r on r.id = msg.room_id
cross join generate_series(0, (pg_temp.h('rc/' || msg.id) % 3)::int) j
where msg.f between 300 and 379 and not (msg.f < 10 and msg.seq <> msg.pin_seq)
  and (r.kind <> 'request' or r.request_status = 'accepted')
order by msg.id, r.members[1 + (pg_temp.h('rx/' || msg.id) + j * 7) % cardinality(r.members)], j;
insert into message_mentions (message_id, user_id)
select msg.id, r.members[1 + pg_temp.h('mn/' || msg.id) % cardinality(r.members)]
from msg join room r on r.id = msg.room_id
where msg.f between 400 and 419 and r.kind in ('group', 'session')
  and r.members[1 + pg_temp.h('mn/' || msg.id) % cardinality(r.members)] <> msg.sender_id;
insert into message_hides (message_id, user_id, hidden_at)
select msg.id, r.members[1 + pg_temp.h('hd/' || msg.id) % cardinality(r.members)], msg.sent_at + interval '10 minutes'
from msg join room r on r.id = msg.room_id
where msg.f between 500 and 502
  and r.members[1 + pg_temp.h('hd/' || msg.id) % cardinality(r.members)] <> msg.sender_id;

-- Members: read positions, own pins (at most 3 each), archives, mutes.
insert into chat_members (chat_room_id, user_id, is_muted, joined_at, last_read_at, pinned_at, archived_at)
select m.room_id, m.user_id, pg_temp.r('mu/' || m.room_id || '/' || m.user_id) < 0.08, m.joined_at,
  case when r.kind = 'request' and r.request_status = 'pending' and m.user_id <> r.created_by then null
       when pg_temp.r('rd/' || m.room_id || '/' || m.user_id) < 0.65 then r.last_at
       else r.created_at + (r.last_at - r.created_at)
            * floor(r.msg_n * pg_temp.r('rdp/' || m.room_id || '/' || m.user_id)) / (r.msg_n + 0.5) end,
  null, null
from m join room r on r.id = m.room_id;
update chat_members cm set pinned_at = :'t0'::timestamptz - interval '3 hours' - interval '1 minute' * (pg_temp.h('pt/' || x.chat_room_id || '/' || x.user_id) % 20000)
from (
  select cm2.chat_room_id, cm2.user_id, row_number() over (partition by cm2.user_id order by md5(cm2.chat_room_id::text || cm2.user_id)) as rk
  from chat_members cm2 join room r on r.id = cm2.chat_room_id
  where not r.is_archived and (r.kind <> 'request' or r.request_status = 'accepted')
    and pg_temp.r('pn/' || cm2.chat_room_id || '/' || cm2.user_id) < 0.06
) x
where x.rk <= 3 and cm.chat_room_id = x.chat_room_id and cm.user_id = x.user_id;
update chat_members cm set archived_at = :'t0'::timestamptz - interval '3 hours' - interval '1 minute' * (pg_temp.h('arc/' || chat_room_id || '/' || user_id) % 20000)
where pinned_at is null and pg_temp.r('ar/' || chat_room_id || '/' || user_id) < 0.03;

-- Notifications ----------------------------------------------------------------
-- Derived from the rows above (join requests, joins, approvals, invitations,
-- reminders, friend requests), then filled with recommendations so users
-- have tens to hundreds. The copy leaves out calendar dates, which would
-- change with T0's day and show up in the contract lock.
create temp table nt (user_id uuid, session_id uuid, actor_id uuid, type text, content text, sent_at timestamptz, k text);
-- join_request to the host for each pending request.
insert into nt
select s.host_id, s.id, p.user_id, 'join_request', ua.name || ' asked to join ' || sn.name || '.', p.joined_at, 'jr/' || s.id || '/' || p.user_id
from p join s on s.id = p.session_id join sessions sn on sn.id = s.id join u ua on ua.id = p.user_id
where p.status = 'pending';
-- participant_joined to the host, and request_approved to request joiners.
insert into nt
select s.host_id, s.id, p.user_id, 'participant_joined', ua.name || ' joined ' || sn.name || '.', p.joined_at, 'pj/' || s.id || '/' || p.user_id
from p join s on s.id = p.session_id join sessions sn on sn.id = s.id join u ua on ua.id = p.user_id
where p.status = 'joined' and not p.is_host;
insert into nt
select p.user_id, s.id, s.host_id, 'request_approved', 'Your request to join ' || sn.name || ' was approved.', p.joined_at + interval '10 minutes', 'ra/' || s.id || '/' || p.user_id
from p join s on s.id = p.session_id join sessions sn on sn.id = s.id
where p.status = 'joined' and not p.is_host and s.privacy = 'request';
-- Reminders 24 h before start and the confirmation, for joined people.
insert into nt
select p.user_id, s.id, null, 'session_reminder', sn.name || ' starts at ' || to_char(s.start_time at time zone 'Asia/Jakarta', 'HH24:MI') || ' at ' || sn.place_name || '.',
  s.start_time - interval '24 hours', 'sr/' || s.id || '/' || p.user_id
from p join s on s.id = p.session_id join sessions sn on sn.id = s.id
where p.status = 'joined' and sn.status in ('confirmed', 'finished') and s.start_time - interval '24 hours' < :'t0'::timestamptz - interval '2 hours';
insert into nt
select p.user_id, s.id, null, 'session_updated', sn.name || ' is confirmed.',
  s.confirmation_deadline, 'su/' || s.id || '/' || p.user_id
from p join s on s.id = p.session_id join sessions sn on sn.id = s.id
where p.status = 'joined' and not p.is_host and sn.status in ('confirmed', 'finished') and s.confirmation_deadline < :'t0'::timestamptz - interval '2 hours';
-- under_minimum to hosts of sessions left open under the minimum.
insert into nt
select s.host_id, s.id, null, 'under_minimum', sn.name || ' has ' || c.joined || ' of ' || s.min_p || ' minimum participants. Reschedule or cancel it.', s.confirmation_deadline, 'um/' || s.id
from s join sessions sn on sn.id = s.id
join (select session_id, count(*) filter (where status = 'joined') as joined from p group by session_id) c on c.session_id = s.id
where sn.status = 'open' and s.phase = 'after_deadline' and c.joined < s.min_p;
-- invitation for each invitation, from the host.
insert into nt
select i.user_id, i.session_id, i.host_id, 'invitation', uh.name || ' invited you to ' || sn.name || '.', i.sent_at, 'iv/' || i.session_id || '/' || i.user_id
from inv i join sessions sn on sn.id = i.session_id join u uh on uh.id = i.host_id;
-- Friend requests and acceptances.
insert into nt
select f.addressee_id, null, f.requester_id, 'friend_request', ur.name || ' sent you a friend request.', f.created_at, 'fq/' || f.id
from f join u ur on ur.id = f.requester_id where f.status = 'pending';
insert into nt
select f.requester_id, null, f.addressee_id, 'friend_accepted', ua.name || ' accepted your friend request.', f.created_at + interval '1 hour', 'fa/' || f.id
from f join u ua on ua.id = f.addressee_id
where f.status = 'accepted' and pg_temp.h('fan/' || f.id) % 100 < 35 and f.created_at + interval '1 hour' < :'t0'::timestamptz - interval '2 hours';
-- Recommendations: 5 to 85 per user.
create temp table rec_pool as
select row_number() over (order by s.id) as rn, s.id, sn.name, s.start_time, sn.place_name
from s join sessions sn on sn.id = s.id where s.phase not in ('draft', 'live');
select count(*) as rec_count from rec_pool \gset
insert into nt
select u.id, rp.id, null, 'session_recommended',
  'New near you: ' || rp.name || ' at ' || rp.place_name || '.',
  :'t0'::timestamptz - interval '3 hours' - interval '1 minute' * (pg_temp.h('rt/' || u.i || '/' || k) % 86400),
  'rec/' || u.i || '/' || k
from u cross join generate_series(1, 5 + floor(80 * pg_temp.r('rcn/' || u.i) ^ 3)::int) k
join rec_pool rp on rp.rn = 1 + pg_temp.h('rcs/' || u.i || '/' || k) % :rec_count
where not u.deleted;
-- System: terms update for everyone, a few warnings and password changes.
insert into nt
select u.id, null, null, 'terms_updated', 'We updated our Terms of Service.', :'t0'::timestamptz - interval '20 days', 'tu/' || u.i
from u where not u.deleted;
insert into nt
select u.id, null, null, 'password_changed', 'You''re signed out on your other devices.',
  :'t0'::timestamptz - interval '3 hours' - interval '1 hour' * (pg_temp.h('pw/' || u.i) % 900), 'pw/' || u.i
from u where not u.deleted and pg_temp.r('pwc/' || u.i) < 0.05;
insert into nt
select u.id, null, null, 'account_warning', 'You were reported for no-show.',
  :'t0'::timestamptz - interval '30 hours', 'aw/' || u.i
from u where u.suspended or (not u.deleted and pg_temp.r('sk/' || u.i) < 0.02);

insert into notifications (id, user_id, session_id, actor_id, type, content, is_read, sent_at)
select pg_temp.uid('notification/' || k), user_id, session_id, actor_id, type, content,
  -- Older ones read, the last two weeks partly unread.
  sent_at < :'t0'::timestamptz - interval '14 days' or pg_temp.r('nr/' || k) < 0.6,
  sent_at
from nt
where sent_at < :'t0'::timestamptz - interval '2 hours';

commit;

-- Row counts, for the report.
select 'profiles' as t, count(*) from profiles union all
select 'user_interests', count(*) from user_interests union all
select 'notification_settings', count(*) from notification_settings union all
select 'friendships', count(*) from friendships union all
select 'blocks', count(*) from blocks union all
select 'sessions', count(*) from sessions union all
select 'participations', count(*) from participations union all
select 'join_requests', count(*) from join_requests union all
select 'invitations', count(*) from invitations union all
select 'moderation_decisions', count(*) from moderation_decisions union all
select 'reports', count(*) from reports union all
select 'chat_rooms', count(*) from chat_rooms union all
select 'chat_members', count(*) from chat_members union all
select 'messages', count(*) from messages union all
select 'message_attachments', count(*) from message_attachments union all
select 'message_reactions', count(*) from message_reactions union all
select 'message_mentions', count(*) from message_mentions union all
select 'message_hides', count(*) from message_hides union all
select 'notifications', count(*) from notifications union all
select 'storage.objects', count(*) from storage.objects union all
select 'auth.users', count(*) from auth.users;

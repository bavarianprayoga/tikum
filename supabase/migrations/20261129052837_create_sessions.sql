create table public.sessions (
  id uuid primary key default gen_random_uuid(),
  host_id uuid not null references public.profiles (id) on delete restrict,
  category_id integer references public.categories (id) on delete restrict,
  custom_category text check (char_length(custom_category) <= 30),
  area_id integer references public.areas (id) on delete restrict,
  name text check (char_length(name) <= 80),
  description text check (char_length(description) <= 2000),
  cover_photo_path text,
  start_time timestamptz,
  end_time timestamptz,
  place_name text,
  address text,
  place_id text,
  location extensions.geography(point, 4326),
  location_note text check (char_length(location_note) <= 200),
  fee_type text check (fee_type in ('free', 'per_person', 'split_total')),
  fee_amount integer not null default 0 check (fee_amount >= 0),
  min_participants integer,
  max_participants integer,
  reserved_slots integer not null default 0,
  privacy text check (privacy in ('open', 'request', 'friend_only')),
  auto_cancel boolean not null default false,
  confirmation_deadline timestamptz,
  status text not null
    check (status in ('draft', 'open', 'confirmed', 'cancelled', 'rescheduled', 'finished')),
  cancel_reason text,
  rescheduled_from_id uuid unique references public.sessions (id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (end_time > start_time),
  check (fee_type <> 'free' or fee_amount = 0),
  check (
    min_participants >= 2
    and min_participants <= max_participants
    and max_participants <= 100
  ),
  check (reserved_slots >= 0 and reserved_slots < max_participants),
  check (confirmation_deadline <= start_time - interval '1 hour'),
  check ((status = 'cancelled') = (cancel_reason is not null)),
  -- Every column a published session needs; drafts may leave them empty.
  constraint sessions_complete_check check (
    status = 'draft'
    or num_nulls(
      name, category_id, area_id, start_time, end_time, confirmation_deadline,
      place_name, address, location, fee_type, min_participants, max_participants,
      privacy
    ) = 0
  )
);

alter table public.sessions enable row level security;

create index sessions_status_start_time_idx on public.sessions (status, start_time);
create index sessions_location_idx on public.sessions using gist (location);
create index sessions_host_id_start_time_idx on public.sessions (host_id, start_time);
create index sessions_host_id_updated_at_draft_idx on public.sessions (host_id, updated_at)
  where status = 'draft';
create index sessions_name_trgm_idx on public.sessions
  using gin (name extensions.gin_trgm_ops);
create index sessions_place_name_trgm_idx on public.sessions
  using gin (place_name extensions.gin_trgm_ops);
create index sessions_custom_category_trgm_idx on public.sessions
  using gin (custom_category extensions.gin_trgm_ops);

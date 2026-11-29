-- Profiles and the rows that belong to one user: interests, device tokens,
-- notification settings.

create table public.profiles (
  id uuid primary key references auth.users (id) on delete cascade,
  username text not null,
  name text not null check (char_length(name) between 1 and 50),
  photo_path text,
  home_district_code text references public.districts (code) on delete set null,
  language text not null default 'en' check (language in ('en', 'id')),
  text_size text not null default 'default'
    check (text_size in ('small', 'default', 'large', 'extra_large')),
  theme text not null default 'dark' check (theme in ('dark', 'light', 'system')),
  message_permission text not null default 'everyone'
    check (message_permission in ('everyone', 'friends', 'nobody')),
  created_at timestamptz not null default now(),
  deleted_at timestamptz,
  -- The anonymised `deleted-<short id>` of a deleted account doesn't match the
  -- pattern, so no live user can register it.
  constraint profiles_username_check
    check (deleted_at is not null or username ~ '^[a-z0-9][a-z0-9._]{2,29}$')
);

alter table public.profiles enable row level security;

create unique index profiles_username_key on public.profiles (lower(username));

create table public.user_interests (
  user_id uuid not null references public.profiles (id) on delete cascade,
  category_id integer not null references public.categories (id) on delete restrict,
  primary key (user_id, category_id)
);

alter table public.user_interests enable row level security;

create table public.device_tokens (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles (id) on delete cascade,
  token text not null unique,
  updated_at timestamptz not null default now()
);

alter table public.device_tokens enable row level security;

create index device_tokens_user_id_idx on public.device_tokens (user_id);

create table public.notification_settings (
  user_id uuid not null references public.profiles (id) on delete restrict,
  channel text not null check (channel in ('push', 'email')),
  type text not null
    check (type in ('session_updates', 'reminders', 'messages', 'invitations', 'recommendations')),
  is_enabled boolean not null,
  primary key (user_id, channel, type),
  -- No email for messages or recommendations (design decision 2.3).
  check (channel = 'push' or type in ('session_updates', 'reminders', 'invitations'))
);

alter table public.notification_settings enable row level security;

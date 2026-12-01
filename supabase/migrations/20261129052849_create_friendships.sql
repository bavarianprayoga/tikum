create table public.friendships (
  id uuid primary key default gen_random_uuid(),
  requester_id uuid not null references public.profiles (id) on delete restrict,
  addressee_id uuid not null references public.profiles (id) on delete restrict,
  status text not null check (status in ('pending', 'accepted')),
  created_at timestamptz not null default now(),
  check (requester_id <> addressee_id)
);

alter table public.friendships enable row level security;

-- One row per pair regardless of direction (design decision 13).
create unique index friendships_pair_key on public.friendships
  (least(requester_id, addressee_id), greatest(requester_id, addressee_id));
create index friendships_addressee_id_status_idx on public.friendships (addressee_id, status);
create index friendships_requester_id_status_idx on public.friendships (requester_id, status);

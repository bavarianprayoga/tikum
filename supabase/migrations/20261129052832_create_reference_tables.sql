-- Reference data: categories, kecamatan (districts) and kelurahan (areas).
-- Rows come from 20261129052851_insert_categories.sql and the area import.

create table public.categories (
  id integer generated always as identity primary key,
  name text not null,
  slug text not null unique
);

alter table public.categories enable row level security;

create table public.districts (
  code text primary key check (code ~ '^\d{2}\.\d{2}\.\d{2}$'),
  name text not null,
  city text not null,
  city_type text not null check (city_type in ('kota', 'kabupaten')),
  city_label text not null,
  center extensions.geography(point, 4326) not null
);

alter table public.districts enable row level security;

create table public.areas (
  id integer generated always as identity primary key,
  code text not null unique check (code ~ '^\d{2}\.\d{2}\.\d{2}\.\d{4}$'),
  district_code text not null references public.districts (code) on delete restrict,
  name text not null,
  district text not null,
  city text not null,
  center extensions.geography(point, 4326) not null,
  check (left(code, 8) = district_code)
);

alter table public.areas enable row level security;

create index areas_center_idx on public.areas using gist (center);
create index areas_district_code_idx on public.areas (district_code);
create index areas_city_name_idx on public.areas (city, name);

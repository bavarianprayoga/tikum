-- Share a location (docs/backend/api/chats.md § Share a location). The API
-- already running doesn't read the new columns, and they're nullable, so it
-- keeps working while this applies.

-- A single point with an optional name and address, on text messages only.
-- Unsending clears it with `content`.
alter table public.messages
  add column location_lat double precision check (location_lat between -90 and 90),
  add column location_lng double precision check (location_lng between -180 and 180),
  add column location_name text check (char_length(location_name) <= 100),
  add column location_address text check (char_length(location_address) <= 200),
  add constraint messages_location_pair_check
    check ((location_lat is null) = (location_lng is null)),
  add constraint messages_location_details_check
    check (location_lat is not null or (location_name is null and location_address is null)),
  add constraint messages_location_text_check
    check (kind = 'text' or location_lat is null),
  add constraint messages_location_unsent_check
    check (unsent_at is null or location_lat is null);

-- When the participation last became `pending`, so the host's request list is
-- oldest first (docs/backend/api/participation.md § GET /sessions/{id}/participants).
alter table public.participations add column requested_at timestamptz;

update public.participations set requested_at = now() where status = 'pending';

alter table public.participations
  add constraint participations_requested_at_check
  check ((status = 'pending') <= (requested_at is not null));

-- Tikum is English only: notification text and the app have no per-user
-- language (docs/backend/database.md § profiles).
alter table public.profiles drop column language;

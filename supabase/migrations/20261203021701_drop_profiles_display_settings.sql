-- Text size and theme are kept on each device, not in the profile
-- (docs/frontend/app-structure.md § Settings).
alter table public.profiles drop column text_size;
alter table public.profiles drop column theme;

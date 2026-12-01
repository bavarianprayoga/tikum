-- PostGIS for geography columns and distance queries, pg_trgm for keyword
-- search. Both live in the `extensions` schema, as Supabase recommends
-- (docs/backend/database.md § Conventions).
create extension if not exists postgis with schema extensions;
create extension if not exists pg_trgm with schema extensions;

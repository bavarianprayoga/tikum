-- Index fixes from the Supabase advisors (docs/backend/database.md § Indexes).
-- No column or constraint changes, so the API already running keeps working
-- while this applies.

-- The session search ORs ILIKE on name, place_name and custom_category with
-- EXISTS checks on the category and area names (GET /sessions `q`). A bitmap
-- OR needs an index for every arm, so Postgres can't use these for it, and no
-- other query reads them: they only cost writes.
drop index public.sessions_name_trgm_idx;
drop index public.sessions_place_name_trgm_idx;
drop index public.sessions_custom_category_trgm_idx;

-- Nothing uses trigram matching any more.
drop extension pg_trgm;

-- Recommendations join user_interests on category_id for every published
-- session; the primary key (user_id, category_id) can't serve that lookup.
create index user_interests_category_id_user_id_idx
  on public.user_interests (category_id, user_id);

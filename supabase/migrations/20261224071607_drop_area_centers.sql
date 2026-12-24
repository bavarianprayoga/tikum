-- An area is found by its boundary since 20261224045214_add_area_boundaries.sql
-- (docs/backend/api/reference-data.md § The area of a point), and the API
-- already running reads neither the centre nor the name and city indexes.
-- areas_center_idx goes with the column. The centres are still in
-- 20261209023020_import_districts_and_areas.sql. districts.center stays: it is
-- the origin of distances from the Home area.
alter table public.areas drop column center;
drop index public.areas_city_name_idx;

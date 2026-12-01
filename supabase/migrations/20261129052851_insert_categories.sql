-- The 7 categories of design decision 1.1. A migration, not seed.sql, because
-- the hosted project doesn't run seed files. Ids 1–7 follow this order.
insert into public.categories (name, slug) values
  ('Sports', 'sports'),
  ('Games', 'games'),
  ('Automotive', 'automotive'),
  ('Food & Drinks', 'food_drinks'),
  ('Entertainment', 'entertainment'),
  ('Creative & Learning', 'creative_learning'),
  ('Others', 'others');

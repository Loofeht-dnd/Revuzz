-- ============================================================
-- Revuzz online database - shop catalog alignment
-- Run after 04_seed.sql. Safe to re-run.
--
-- The browser sells 24 accessories and 12 themes, but the original seed only
-- knew 7 accessories and 6 themes. revuzz_buy prices items from this catalog,
-- so buying anything else failed with unknown_item and the local optimistic
-- purchase was rolled back. Keep these values in sync with PRICE and TH in
-- Revuzz-online.html.
-- ============================================================

begin;

insert into public.themes (id, name, price) values
  ('cosmic', 'Cosmic', 0),
  ('ocean',  'Ocean',  500),
  ('sunset', 'Sunset', 800),
  ('forest', 'Forest', 1100),
  ('neon',   'Neon',   1500),
  ('candy',  'Candy',  2000),
  ('aurora', 'Aurora', 2600),
  ('lava',   'Crystal', 3200),
  ('galaxy', 'Arcane',  3800),
  ('sakura', 'Sakura', 4500),
  ('matrix', 'Matrix', 5200),
  ('storm',  'Clockwork', 6000)
on conflict (id) do update
  set name = excluded.name, price = excluded.price;

insert into public.accessories (key, category, slot, price) values
  ('h5',  'h', 5,  900),
  ('h6',  'h', 6,  1400),
  ('h7',  'h', 7,  1100),
  ('h8',  'h', 8,  1600),
  ('h9',  'h', 9,  2200),
  ('h10', 'h', 10, 2600),
  ('h11', 'h', 11, 3200),
  ('h12', 'h', 12, 4000),
  ('g3',  'g', 3,  800),
  ('g4',  'g', 4,  850),
  ('g5',  'g', 5,  1500),
  ('g6',  'g', 6,  2100),
  ('g7',  'g', 7,  2800),
  ('g8',  'g', 8,  3600),
  ('x3',  'x', 3,  1000),
  ('x4',  'x', 4,  1200),
  ('x5',  'x', 5,  1800),
  ('x6',  'x', 6,  2400),
  ('x7',  'x', 7,  3000),
  ('x8',  'x', 8,  3800),
  ('x9',  'x', 9,  5000),
  ('e3',  'e', 3,  900),
  ('e4',  'e', 4,  1300),
  ('e5',  'e', 5,  1800)
on conflict (key) do update
  set category = excluded.category,
      slot = excluded.slot,
      price = excluded.price;

commit;

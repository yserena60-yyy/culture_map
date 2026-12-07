-- Vestige: how precise a place's year is (2026-12-07)
-- Run in Supabase Dashboard -> SQL Editor. Safe to re-run.
-- Compatible with the version of the app that is live now
-- (existing rows become 'exact', which is how they are shown today).

ALTER TABLE public.places
  ADD COLUMN IF NOT EXISTS year_precision TEXT NOT NULL DEFAULT 'exact';

ALTER TABLE public.places DROP CONSTRAINT IF EXISTS places_year_precision_check;
ALTER TABLE public.places ADD CONSTRAINT places_year_precision_check
  CHECK (year_precision IN ('exact', 'circa', 'decade', 'century', 'millennium'));

-- Saved places keep the precision of the year they were saved with.
ALTER TABLE public.bookmarks
  ADD COLUMN IF NOT EXISTS place_year_precision TEXT;

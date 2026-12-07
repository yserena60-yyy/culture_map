-- Vestige: "I've been here" visits to any landmark (2026-12-07)
-- Run in Supabase Dashboard -> SQL Editor. Safe to re-run.
-- Compatible with the version of the app that is live now.
--
-- One row per user per landmark. landmark_key is 'wd:<Wikidata id>' for
-- landmarks from Wikidata and 'place:<id>' for places added by users.

CREATE TABLE IF NOT EXISTS public.landmark_visits (
  id           UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id      UUID NOT NULL DEFAULT auth.uid(),
  landmark_key TEXT NOT NULL,
  name         TEXT NOT NULL,
  lat          DOUBLE PRECISION NOT NULL,
  lng          DOUBLE PRECISION NOT NULL,
  user_lat     DOUBLE PRECISION NOT NULL,
  user_lng     DOUBLE PRECISION NOT NULL,
  visited_at   TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (user_id, landmark_key)
);

ALTER TABLE public.landmark_visits ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS visits_select_own ON public.landmark_visits;
CREATE POLICY visits_select_own ON public.landmark_visits
  FOR SELECT TO authenticated USING (user_id = auth.uid());

DROP POLICY IF EXISTS visits_insert_own ON public.landmark_visits;
CREATE POLICY visits_insert_own ON public.landmark_visits
  FOR INSERT TO authenticated WITH CHECK (user_id = auth.uid());

DROP POLICY IF EXISTS visits_delete_own ON public.landmark_visits;
CREATE POLICY visits_delete_own ON public.landmark_visits
  FOR DELETE TO authenticated USING (user_id = auth.uid());

-- Server-side check: the user must be within 600 m (the app asks for 500 m;
-- the extra 100 m allows for GPS drift). Uses distance_m() from
-- 20261206b_checkin_validation.sql.
CREATE OR REPLACE FUNCTION public.validate_landmark_visit()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  NEW.visited_at := now();
  IF distance_m(NEW.user_lat, NEW.user_lng, NEW.lat, NEW.lng) > 600 THEN
    RAISE EXCEPTION 'You are too far away to mark this landmark as visited.';
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_validate_landmark_visit ON public.landmark_visits;
CREATE TRIGGER trg_validate_landmark_visit
  BEFORE INSERT ON public.landmark_visits
  FOR EACH ROW EXECUTE FUNCTION public.validate_landmark_visit();

-- Include visits when a user deletes their account.
CREATE OR REPLACE FUNCTION public.delete_my_account()
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  uid UUID := auth.uid();
BEGIN
  IF uid IS NULL THEN
    RAISE EXCEPTION 'Not signed in';
  END IF;

  DELETE FROM comments          WHERE user_id = uid;
  DELETE FROM bookmarks         WHERE user_id = uid;
  DELETE FROM saved_places      WHERE user_id = uid;
  DELETE FROM landmark_ratings  WHERE user_id = uid;
  DELETE FROM landmark_checkins WHERE user_id = uid;
  DELETE FROM landmark_stories  WHERE user_id = uid;
  DELETE FROM landmark_visits   WHERE user_id = uid;
  DELETE FROM stamp_checkins    WHERE user_id = uid;
  DELETE FROM stamp_reviews     WHERE user_id = uid;
  DELETE FROM user_stamps       WHERE user_id = uid;
  DELETE FROM routes            WHERE creator_id = uid;

  DELETE FROM places WHERE creator_id = uid AND wikidata_entity_id IS NULL;
  UPDATE places SET creator_id = NULL WHERE creator_id = uid;

  DELETE FROM reports       WHERE reporter_id = uid;
  DELETE FROM blocked_users WHERE blocker_id = uid OR blocked_id = uid;
  DELETE FROM profiles      WHERE id = uid;

  DELETE FROM auth.users WHERE id = uid;
END;
$$;

REVOKE ALL ON FUNCTION public.delete_my_account() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.delete_my_account() TO authenticated;

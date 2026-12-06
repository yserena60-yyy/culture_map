-- Vestige check-in validation (2026-12-06)
-- Run AFTER the new app version (which sends user_lat / user_lng) is live.
-- Run in Supabase Dashboard -> SQL Editor. Safe to re-run.

-- =========================================================
-- 3. stamp_checkins: server-side checks
-- =========================================================
ALTER TABLE public.stamp_checkins ADD COLUMN IF NOT EXISTS user_lat DOUBLE PRECISION;
ALTER TABLE public.stamp_checkins ADD COLUMN IF NOT EXISTS user_lng DOUBLE PRECISION;

-- Great-circle distance in metres.
CREATE OR REPLACE FUNCTION public.distance_m(
  lat1 DOUBLE PRECISION, lng1 DOUBLE PRECISION,
  lat2 DOUBLE PRECISION, lng2 DOUBLE PRECISION)
RETURNS DOUBLE PRECISION
LANGUAGE sql IMMUTABLE
AS $$
  SELECT 2 * 6371000 * asin(sqrt(
    power(sin(radians(lat2 - lat1) / 2), 2) +
    cos(radians(lat1)) * cos(radians(lat2)) *
    power(sin(radians(lng2 - lng1) / 2), 2)
  ));
$$;

CREATE OR REPLACE FUNCTION public.validate_stamp_checkin()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  target_lat DOUBLE PRECISION;
  target_lng DOUBLE PRECISION;
BEGIN
  -- The server decides the time, not the phone.
  NEW.checked_in_at := now();

  IF NEW.is_backfill THEN
    -- Back-fill needs a photo stored in the user's own folder.
    IF NEW.photo_url IS NULL
       OR (position('/user-content/' || NEW.user_id::text || '/' IN NEW.photo_url) = 0
           AND position('/user-content/checkins/' || NEW.user_id::text || '_' IN NEW.photo_url) = 0) THEN
      RAISE EXCEPTION 'A photo is required to back-fill a check-in.';
    END IF;
    RETURN NEW;
  END IF;

  -- Normal check-in: find the target point.
  SELECT w.lat, w.lng INTO target_lat, target_lng
  FROM stamp_route_waypoints w
  WHERE w.stamp_id = NEW.stamp_id AND w.step_order = NEW.waypoint_index;

  IF target_lat IS NULL THEN
    SELECT s.lat, s.lng INTO target_lat, target_lng
    FROM stamps s WHERE s.id = NEW.stamp_id;
  END IF;

  IF target_lat IS NULL THEN
    RAISE EXCEPTION 'This stamp has no location, so it can only be back-filled with a photo.';
  END IF;

  IF NEW.user_lat IS NULL OR NEW.user_lng IS NULL THEN
    RAISE EXCEPTION 'Your location is needed to check in.';
  END IF;

  -- App allows 500 m; 600 m here leaves room for GPS drift.
  IF distance_m(NEW.user_lat, NEW.user_lng, target_lat, target_lng) > 600 THEN
    RAISE EXCEPTION 'You are too far away to check in here.';
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_validate_stamp_checkin ON public.stamp_checkins;
CREATE TRIGGER trg_validate_stamp_checkin
  BEFORE INSERT ON public.stamp_checkins
  FOR EACH ROW EXECUTE FUNCTION public.validate_stamp_checkin();

-- Vestige security hardening (2026-12-06)
-- Run once in Supabase Dashboard -> SQL Editor. Safe to re-run.
--
-- 1. Storage: users can only overwrite/delete their own files.
-- 2. user_profiles: xp and level cannot be changed from the app.
-- 3. stamp_checkins: the server re-checks distance for normal check-ins
--    and requires a photo for back-filled check-ins.

-- =========================================================
-- 1. Storage bucket "user-content"
--    New uploads go to  <user_id>/<folder>/<file>.jpg
--    owner_id is filled in by Supabase automatically, so the
--    update/delete rules also cover files uploaded before this change.
-- =========================================================
DROP POLICY IF EXISTS "Allow authenticated uploads" ON storage.objects;
DROP POLICY IF EXISTS "Allow authenticated updates" ON storage.objects;
DROP POLICY IF EXISTS "Allow authenticated deletes" ON storage.objects;
DROP POLICY IF EXISTS "Users can upload their own content" ON storage.objects;
DROP POLICY IF EXISTS "Users can update their own content" ON storage.objects;
DROP POLICY IF EXISTS "Users can delete their own content" ON storage.objects;
DROP POLICY IF EXISTS "user_content_insert_own" ON storage.objects;
DROP POLICY IF EXISTS "user_content_update_own" ON storage.objects;
DROP POLICY IF EXISTS "user_content_delete_own" ON storage.objects;

CREATE POLICY "user_content_insert_own"
ON storage.objects FOR INSERT TO authenticated
WITH CHECK (
  bucket_id = 'user-content'
  AND (storage.foldername(name))[1] = auth.uid()::text
);

CREATE POLICY "user_content_update_own"
ON storage.objects FOR UPDATE TO authenticated
USING (bucket_id = 'user-content' AND owner_id = auth.uid()::text);

CREATE POLICY "user_content_delete_own"
ON storage.objects FOR DELETE TO authenticated
USING (bucket_id = 'user-content' AND owner_id = auth.uid()::text);

-- Public read stays as before ("Allow public reads").

-- Old avatar bucket "user_images": same problem, same fix.
DROP POLICY IF EXISTS "Anyone can update their own avatar." ON storage.objects;
CREATE POLICY "Anyone can update their own avatar."
ON storage.objects FOR UPDATE TO authenticated
USING (bucket_id = 'user_images' AND owner_id = auth.uid()::text);

-- =========================================================
-- 2. user_profiles: block changes to xp / level from the app.
--    Only the database itself (or the service role) may change them.
-- =========================================================
CREATE OR REPLACE FUNCTION public.protect_profile_progress()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  IF current_user IN ('anon', 'authenticated') THEN
    NEW.xp    := OLD.xp;
    NEW.level := OLD.level;
  END IF;
  RETURN NEW;
END;
$$;

DO $$
BEGIN
  IF EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'user_profiles'
      AND column_name = 'xp'
  ) AND EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'user_profiles'
      AND column_name = 'level'
  ) THEN
    DROP TRIGGER IF EXISTS trg_protect_profile_progress ON public.user_profiles;
    CREATE TRIGGER trg_protect_profile_progress
      BEFORE UPDATE ON public.user_profiles
      FOR EACH ROW EXECUTE FUNCTION public.protect_profile_progress();
  END IF;
END $$;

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
       OR position('/user-content/' || NEW.user_id::text || '/' IN NEW.photo_url) = 0 THEN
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

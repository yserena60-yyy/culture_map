-- Vestige security hardening (2026-12-06)
-- Run once in Supabase Dashboard -> SQL Editor. Safe to re-run.
--
-- 1. Storage: users can only overwrite/delete their own files.
-- 2. user_profiles: xp and level cannot be changed from the app.
--
-- Compatible with the version of the app that is live now, so it can be
-- run before the new version is released. The check-in rules are in
-- 20261206b_checkin_validation.sql: run that one AFTER the new version
-- is live, because the old app does not send the user's location.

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
  AND (
    -- new app: <user_id>/<folder>/<file>
    (storage.foldername(name))[1] = auth.uid()::text
    -- old app: <folder>/<user_id>_<timestamp>.jpg
    OR (
      (storage.foldername(name))[1] IN ('checkins', 'avatars', 'comments')
      AND storage.filename(name) LIKE auth.uid()::text || '\_%'
    )
  )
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

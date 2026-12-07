-- Vestige moderation and account deletion (2026-12-07)
-- Run in Supabase Dashboard -> SQL Editor. Safe to re-run.
-- Compatible with the version of the app that is live now.
--
-- 1. profiles: xp / level cannot be changed from the app
--    (the 2026-12-06 script looked for a table called user_profiles,
--    but the real table is profiles).
-- 2. reports + blocked_users tables.
-- 3. comments / places: hidden after 3 separate reports; content from
--    blocked users is filtered out by the database.
-- 4. places: new rows record who created them.
-- 5. delete_my_account(): removes the signed-in user's data and login.

-- =========================================================
-- 1. profiles: protect xp / level
--    (function protect_profile_progress() was created on 2026-12-06)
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

DROP TRIGGER IF EXISTS trg_protect_profile_progress ON public.profiles;
CREATE TRIGGER trg_protect_profile_progress
  BEFORE UPDATE ON public.profiles
  FOR EACH ROW EXECUTE FUNCTION public.protect_profile_progress();

-- =========================================================
-- 2. reports and blocked_users
-- =========================================================
CREATE TABLE IF NOT EXISTS public.reports (
  id           UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  reporter_id  UUID NOT NULL DEFAULT auth.uid(),
  content_type TEXT NOT NULL CHECK (content_type IN ('comment', 'place', 'route', 'profile')),
  content_id   TEXT NOT NULL,
  reason       TEXT NOT NULL CHECK (reason IN ('spam', 'offensive', 'misleading', 'personal_info', 'other')),
  details      TEXT CHECK (char_length(details) <= 500),
  status       TEXT NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'removed', 'dismissed')),
  created_at   TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (reporter_id, content_type, content_id)
);

ALTER TABLE public.reports ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS reports_insert_own ON public.reports;
CREATE POLICY reports_insert_own ON public.reports
  FOR INSERT TO authenticated
  WITH CHECK (reporter_id = auth.uid() AND status = 'open');

DROP POLICY IF EXISTS reports_select_own ON public.reports;
CREATE POLICY reports_select_own ON public.reports
  FOR SELECT TO authenticated
  USING (reporter_id = auth.uid());

CREATE TABLE IF NOT EXISTS public.blocked_users (
  blocker_id UUID NOT NULL DEFAULT auth.uid(),
  blocked_id UUID NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (blocker_id, blocked_id),
  CHECK (blocker_id <> blocked_id)
);

ALTER TABLE public.blocked_users ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS blocked_select_own ON public.blocked_users;
CREATE POLICY blocked_select_own ON public.blocked_users
  FOR SELECT TO authenticated USING (blocker_id = auth.uid());

DROP POLICY IF EXISTS blocked_insert_own ON public.blocked_users;
CREATE POLICY blocked_insert_own ON public.blocked_users
  FOR INSERT TO authenticated WITH CHECK (blocker_id = auth.uid());

DROP POLICY IF EXISTS blocked_update_own ON public.blocked_users;
CREATE POLICY blocked_update_own ON public.blocked_users
  FOR UPDATE TO authenticated
  USING (blocker_id = auth.uid()) WITH CHECK (blocker_id = auth.uid());

DROP POLICY IF EXISTS blocked_delete_own ON public.blocked_users;
CREATE POLICY blocked_delete_own ON public.blocked_users
  FOR DELETE TO authenticated USING (blocker_id = auth.uid());

-- Helper used by the select policies below.
CREATE OR REPLACE FUNCTION public.is_blocked_by_me(author UUID)
RETURNS BOOLEAN
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = public
AS $$
  SELECT author IS NOT NULL AND EXISTS (
    SELECT 1 FROM blocked_users
    WHERE blocker_id = auth.uid() AND blocked_id = author
  );
$$;

-- =========================================================
-- 3 + 4. comments and places
-- =========================================================
ALTER TABLE public.comments ADD COLUMN IF NOT EXISTS is_hidden BOOLEAN NOT NULL DEFAULT false;
ALTER TABLE public.places   ADD COLUMN IF NOT EXISTS is_hidden BOOLEAN NOT NULL DEFAULT false;
ALTER TABLE public.places   ADD COLUMN IF NOT EXISTS creator_id UUID DEFAULT auth.uid();

DROP POLICY IF EXISTS "Users can view all comments" ON public.comments;
DROP POLICY IF EXISTS comments_select_visible ON public.comments;
CREATE POLICY comments_select_visible ON public.comments
  FOR SELECT
  USING (
    user_id = auth.uid()
    OR (NOT is_hidden AND NOT public.is_blocked_by_me(user_id))
  );

DROP POLICY IF EXISTS places_select ON public.places;
DROP POLICY IF EXISTS places_select_visible ON public.places;
CREATE POLICY places_select_visible ON public.places
  FOR SELECT
  USING (
    creator_id = auth.uid()
    OR (NOT is_hidden AND NOT public.is_blocked_by_me(creator_id))
  );

DROP POLICY IF EXISTS places_insert_auth ON public.places;
CREATE POLICY places_insert_auth ON public.places
  FOR INSERT TO authenticated
  WITH CHECK (creator_id = auth.uid() AND NOT is_hidden);

-- Hide a comment or place once 3 different people have reported it.
CREATE OR REPLACE FUNCTION public.auto_hide_reported()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  n INT;
BEGIN
  SELECT count(DISTINCT reporter_id) INTO n
  FROM reports
  WHERE content_type = NEW.content_type
    AND content_id = NEW.content_id
    AND status = 'open';

  IF n >= 3 THEN
    IF NEW.content_type = 'comment' THEN
      UPDATE comments SET is_hidden = true WHERE id::text = NEW.content_id;
    ELSIF NEW.content_type = 'place' THEN
      UPDATE places SET is_hidden = true WHERE id::text = NEW.content_id;
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_auto_hide_reported ON public.reports;
CREATE TRIGGER trg_auto_hide_reported
  AFTER INSERT ON public.reports
  FOR EACH ROW EXECUTE FUNCTION public.auto_hide_reported();

-- =========================================================
-- 5. Delete my account
--    The app removes the user's uploaded files first (Supabase does not
--    allow deleting storage files directly from SQL), then calls this.
-- =========================================================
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
  DELETE FROM stamp_checkins    WHERE user_id = uid;
  DELETE FROM stamp_reviews     WHERE user_id = uid;
  DELETE FROM user_stamps       WHERE user_id = uid;
  DELETE FROM routes            WHERE creator_id = uid;

  -- Places the user wrote themselves are removed. Places copied from
  -- Wikidata stay (other people's saved places point to them).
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

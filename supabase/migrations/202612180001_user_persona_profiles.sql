-- Stores user persona inference snapshots (interests, passions, languages,
-- locations, behavioral characters, and optional faith/religion affinities)
-- synced from UserPersonaService.

CREATE TABLE IF NOT EXISTS public.user_persona_profiles (
  user_id UUID PRIMARY KEY REFERENCES public.profiles(id) ON DELETE CASCADE,
  interests JSONB NOT NULL DEFAULT '[]'::jsonb,
  passions JSONB NOT NULL DEFAULT '[]'::jsonb,
  religions JSONB NOT NULL DEFAULT '[]'::jsonb,
  locations JSONB NOT NULL DEFAULT '[]'::jsonb,
  languages JSONB NOT NULL DEFAULT '[]'::jsonb,
  characters JSONB NOT NULL DEFAULT '[]'::jsonb,
  primary_location TEXT,
  primary_language TEXT,
  allow_personalization BOOLEAN NOT NULL DEFAULT TRUE,
  allow_sensitive_inference BOOLEAN NOT NULL DEFAULT TRUE,
  raw_scores JSONB NOT NULL DEFAULT '{}'::jsonb,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_user_persona_location
  ON public.user_persona_profiles (primary_location);

CREATE INDEX IF NOT EXISTS idx_user_persona_language
  ON public.user_persona_profiles (primary_language);

ALTER TABLE public.user_persona_profiles ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Users can view own persona profile" ON public.user_persona_profiles;
CREATE POLICY "Users can view own persona profile"
  ON public.user_persona_profiles
  FOR SELECT
  USING (auth.uid() = user_id);

DROP POLICY IF EXISTS "Users can upsert own persona profile" ON public.user_persona_profiles;
CREATE POLICY "Users can upsert own persona profile"
  ON public.user_persona_profiles
  FOR INSERT
  WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "Users can update own persona profile" ON public.user_persona_profiles;
CREATE POLICY "Users can update own persona profile"
  ON public.user_persona_profiles
  FOR UPDATE
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "Users can delete own persona profile" ON public.user_persona_profiles;
CREATE POLICY "Users can delete own persona profile"
  ON public.user_persona_profiles
  FOR DELETE
  USING (auth.uid() = user_id);

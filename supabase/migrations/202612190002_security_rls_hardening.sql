-- ============================================================================
-- Necxa Security Hardening: Row Level Security (RLS) on All Exposed Tables
-- ============================================================================
-- Enables PostgreSQL RLS on user-private, financial, audit, and catalog tables
-- in the public schema so the public anon key cannot be abused over PostgREST.

-- 1. PRIVATE CHAT ROOMS & MESSAGES -------------------------------------------
ALTER TABLE public.chat_rooms ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "chat_rooms_participant_select" ON public.chat_rooms;
CREATE POLICY "chat_rooms_participant_select" ON public.chat_rooms
  FOR SELECT TO authenticated
  USING (auth.uid() = agent_id OR auth.uid() = client_id);

DROP POLICY IF EXISTS "chat_rooms_participant_insert" ON public.chat_rooms;
CREATE POLICY "chat_rooms_participant_insert" ON public.chat_rooms
  FOR INSERT TO authenticated
  WITH CHECK (auth.uid() = agent_id OR auth.uid() = client_id);

DROP POLICY IF EXISTS "chat_rooms_participant_update" ON public.chat_rooms;
CREATE POLICY "chat_rooms_participant_update" ON public.chat_rooms
  FOR UPDATE TO authenticated
  USING (auth.uid() = agent_id OR auth.uid() = client_id)
  WITH CHECK (auth.uid() = agent_id OR auth.uid() = client_id);

ALTER TABLE public.chat_messages ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "chat_messages_participant_select" ON public.chat_messages;
CREATE POLICY "chat_messages_participant_select" ON public.chat_messages
  FOR SELECT TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.chat_rooms r
      WHERE r.id = chat_messages.room_id
        AND (r.agent_id = auth.uid() OR r.client_id = auth.uid())
    )
  );

DROP POLICY IF EXISTS "chat_messages_participant_insert" ON public.chat_messages;
CREATE POLICY "chat_messages_participant_insert" ON public.chat_messages
  FOR INSERT TO authenticated
  WITH CHECK (
    auth.uid() = sender_id
    AND EXISTS (
      SELECT 1 FROM public.chat_rooms r
      WHERE r.id = chat_messages.room_id
        AND (r.agent_id = auth.uid() OR r.client_id = auth.uid())
    )
  );

-- 2. FINANCIAL LEDGERS & INTERNAL LOGS / FLAGS -------------------------------
-- Payout ledger: owners may view their own rows; mutations are service_role only.
ALTER TABLE public.artist_payout_ledger ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "artist_payout_owner_select" ON public.artist_payout_ledger;
CREATE POLICY "artist_payout_owner_select" ON public.artist_payout_ledger
  FOR SELECT TO authenticated
  USING (auth.uid() = artist_id);

-- AI fraud flags & system logs: internal service_role access only (no anon/user read/write).
ALTER TABLE public.ai_flags ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "ai_flags_owner_none" ON public.ai_flags;

ALTER TABLE public.system_logs ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "system_logs_none" ON public.system_logs;

-- 3. CREATOR PROFILES & BROADCAST CHANNELS -----------------------------------
ALTER TABLE public.creators ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "creators_public_read" ON public.creators;
CREATE POLICY "creators_public_read" ON public.creators
  FOR SELECT TO anon, authenticated
  USING (true);

DROP POLICY IF EXISTS "creators_owner_insert" ON public.creators;
CREATE POLICY "creators_owner_insert" ON public.creators
  FOR INSERT TO authenticated
  WITH CHECK (auth.uid() = id);

DROP POLICY IF EXISTS "creators_owner_update" ON public.creators;
CREATE POLICY "creators_owner_update" ON public.creators
  FOR UPDATE TO authenticated
  USING (auth.uid() = id)
  WITH CHECK (auth.uid() = id);

ALTER TABLE public.creator_broadcast_channels ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "broadcast_channels_read" ON public.creator_broadcast_channels;
CREATE POLICY "broadcast_channels_read" ON public.creator_broadcast_channels
  FOR SELECT TO authenticated
  USING (true);

DROP POLICY IF EXISTS "broadcast_channels_owner_write" ON public.creator_broadcast_channels;
CREATE POLICY "broadcast_channels_owner_write" ON public.creator_broadcast_channels
  FOR ALL TO authenticated
  USING (auth.uid() = creator_id)
  WITH CHECK (auth.uid() = creator_id);

ALTER TABLE public.creator_broadcast_messages ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "broadcast_messages_read" ON public.creator_broadcast_messages;
CREATE POLICY "broadcast_messages_read" ON public.creator_broadcast_messages
  FOR SELECT TO authenticated
  USING (true);

DROP POLICY IF EXISTS "broadcast_messages_owner_write" ON public.creator_broadcast_messages;
CREATE POLICY "broadcast_messages_owner_write" ON public.creator_broadcast_messages
  FOR ALL TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.creator_broadcast_channels c
      WHERE c.id = creator_broadcast_messages.channel_id
        AND c.creator_id = auth.uid()
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.creator_broadcast_channels c
      WHERE c.id = creator_broadcast_messages.channel_id
        AND c.creator_id = auth.uid()
    )
  );

-- 4. USER MUSIC PREFERENCES, UPLOADS & PUBLIC CATALOGS -----------------------
ALTER TABLE public.user_saved_music ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "user_saved_music_owner_all" ON public.user_saved_music;
CREATE POLICY "user_saved_music_owner_all" ON public.user_saved_music
  FOR ALL TO authenticated
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

ALTER TABLE public.music_uploads ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "music_uploads_owner_select" ON public.music_uploads;
CREATE POLICY "music_uploads_owner_select" ON public.music_uploads
  FOR SELECT TO authenticated
  USING (auth.uid() = uploaded_by);

DROP POLICY IF EXISTS "music_uploads_owner_insert" ON public.music_uploads;
CREATE POLICY "music_uploads_owner_insert" ON public.music_uploads
  FOR INSERT TO authenticated
  WITH CHECK (auth.uid() = uploaded_by);

ALTER TABLE public.music_tracks ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "music_tracks_public_read" ON public.music_tracks;
CREATE POLICY "music_tracks_public_read" ON public.music_tracks
  FOR SELECT TO anon, authenticated
  USING (COALESCE(is_active, true) = true);

DROP POLICY IF EXISTS "music_tracks_artist_write" ON public.music_tracks;
CREATE POLICY "music_tracks_artist_write" ON public.music_tracks
  FOR INSERT TO authenticated
  WITH CHECK (auth.uid() = artist_id);

ALTER TABLE public.music_playlists ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "music_playlists_read" ON public.music_playlists;
CREATE POLICY "music_playlists_read" ON public.music_playlists
  FOR SELECT TO anon, authenticated
  USING (true);

DROP POLICY IF EXISTS "music_playlists_owner_write" ON public.music_playlists;
CREATE POLICY "music_playlists_owner_write" ON public.music_playlists
  FOR ALL TO authenticated
  USING (auth.uid() = created_by)
  WITH CHECK (auth.uid() = created_by);

ALTER TABLE public.playlist_tracks ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "playlist_tracks_read" ON public.playlist_tracks;
CREATE POLICY "playlist_tracks_read" ON public.playlist_tracks
  FOR SELECT TO anon, authenticated
  USING (true);

ALTER TABLE public.music_genres ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "music_genres_read" ON public.music_genres;
CREATE POLICY "music_genres_read" ON public.music_genres
  FOR SELECT TO anon, authenticated
  USING (true);

ALTER TABLE public.music_licenses ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "music_licenses_read" ON public.music_licenses;
CREATE POLICY "music_licenses_read" ON public.music_licenses
  FOR SELECT TO anon, authenticated
  USING (true);

ALTER TABLE public.music_catalog_imports ENABLE ROW LEVEL SECURITY;

ALTER TABLE public.video_music_usage ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "video_music_usage_read" ON public.video_music_usage;
CREATE POLICY "video_music_usage_read" ON public.video_music_usage
  FOR SELECT TO authenticated
  USING (true);

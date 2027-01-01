-- =============================================================================
-- NECXA Weekly Relations Campaigns (5-Week Continuous Rotation, 7-Day Gap)
-- Sender: NECXA <hello@necxa.uk>
-- Assets: https://media.necxa.uk/campaigns/v1/*.png (Cloudflare R2 necxa-media)
-- Isolated from finance-engine (no financial data touched).
-- =============================================================================

-- 1. Extend notifications.notification_type CHECK constraint to allow 'campaign_weekly'
--    (dynamically preserves any existing notification_type values already in the table)
DO $$
DECLARE
  v_allowed TEXT;
BEGIN
  IF EXISTS (
    SELECT 1
    FROM information_schema.table_constraints
    WHERE table_schema = 'public'
      AND table_name = 'notifications'
      AND constraint_name = 'notifications_notification_type_check'
  ) THEN
    ALTER TABLE public.notifications
      DROP CONSTRAINT notifications_notification_type_check;
  END IF;

  SELECT string_agg(quote_literal(t), ', ' ORDER BY t)
  INTO v_allowed
  FROM (
    SELECT unnest(ARRAY[
      'listing_verified', 'property_unlocked', 'escrow_created', 'escrow_completed',
      'escrow_expired', 'dispute_initiated', 'dispute_resolved', 'commission_earned',
      'new_buyer_alert', 'listing_viewed', 'trust_score_changed', 'wallet_credited',
      'new_message', 'virtual_tour_scheduled', 'reservation_reminder',
      'campaign_weekly'
    ]) AS t
    UNION
    SELECT DISTINCT notification_type
    FROM public.notifications
    WHERE notification_type IS NOT NULL
  ) all_types;

  EXECUTE format(
    'ALTER TABLE public.notifications ADD CONSTRAINT notifications_notification_type_check CHECK (notification_type IN (%s))',
    v_allowed
  );
END $$;

-- 2. Campaign templates (5 unique, deduplicated weekly themes)
CREATE TABLE IF NOT EXISTS public.campaign_templates (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  week_order INT NOT NULL UNIQUE CHECK (week_order >= 1),
  slug TEXT NOT NULL UNIQUE,
  title TEXT NOT NULL,
  in_app_body TEXT NOT NULL,
  email_subject TEXT NOT NULL,
  email_preheader TEXT NOT NULL,
  email_headline TEXT NOT NULL,
  email_body_html TEXT NOT NULL,
  banner_url TEXT NOT NULL,
  deep_link TEXT NOT NULL,
  cta_label TEXT NOT NULL,
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 3. Continuous per-user rotation state (enforces 7-day gap + signup cooldown)
CREATE TABLE IF NOT EXISTS public.user_campaign_state (
  user_id UUID PRIMARY KEY REFERENCES public.profiles(id) ON DELETE CASCADE,
  last_week_order INT NOT NULL DEFAULT 0,
  last_campaign_id UUID REFERENCES public.campaign_templates(id) ON DELETE SET NULL,
  last_sent_at TIMESTAMPTZ,
  total_sent INT NOT NULL DEFAULT 0,
  email_opt_in BOOLEAN NOT NULL DEFAULT TRUE,
  inapp_opt_in BOOLEAN NOT NULL DEFAULT TRUE,
  unsubscribe_token UUID NOT NULL UNIQUE DEFAULT gen_random_uuid(),
  unsubscribed_at TIMESTAMPTZ,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_user_campaign_state_last_sent
  ON public.user_campaign_state(last_sent_at);

-- 4. Delivery audit log (one row per channel per send)
CREATE TABLE IF NOT EXISTS public.user_campaign_log (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  campaign_id UUID NOT NULL REFERENCES public.campaign_templates(id) ON DELETE CASCADE,
  week_order INT NOT NULL,
  channel TEXT NOT NULL CHECK (channel IN ('in_app', 'email')),
  status TEXT NOT NULL CHECK (status IN ('sent', 'skipped', 'failed')),
  provider_message_id TEXT,
  error_message TEXT,
  sent_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  opened_at TIMESTAMPTZ
);

CREATE INDEX IF NOT EXISTS idx_user_campaign_log_user_sent
  ON public.user_campaign_log(user_id, sent_at DESC);

-- 5. Row-Level Security
ALTER TABLE public.campaign_templates ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.user_campaign_state ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.user_campaign_log ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "campaign_templates_read_active" ON public.campaign_templates;
CREATE POLICY "campaign_templates_read_active"
  ON public.campaign_templates FOR SELECT
  TO authenticated
  USING (is_active = TRUE);

DROP POLICY IF EXISTS "user_campaign_state_select_own" ON public.user_campaign_state;
CREATE POLICY "user_campaign_state_select_own"
  ON public.user_campaign_state FOR SELECT
  TO authenticated
  USING (auth.uid() = user_id);

DROP POLICY IF EXISTS "user_campaign_state_update_own" ON public.user_campaign_state;
CREATE POLICY "user_campaign_state_update_own"
  ON public.user_campaign_state FOR UPDATE
  TO authenticated
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

-- user_campaign_log has no client policies -> service_role only.

-- 6. Seed the 5 unique campaign templates (idempotent upsert)
INSERT INTO public.campaign_templates (
  week_order, slug, title, in_app_body, email_subject, email_preheader,
  email_headline, email_body_html, banner_url, deep_link, cta_label, is_active
) VALUES
(
  1,
  'client-relations',
  'A Message from NECXA Client Relations',
  'Need help with your account, wallet, or bookings? Our Client Relations team is always one tap away.',
  'We''re here for you — NECXA Client Relations',
  'Dedicated support whenever you need help on NECXA.',
  'A Message from NECXA Client Relations',
  '<p>Thank you for being part of the NECXA community. Whether you have a question about your wallet, bookings, listings, or account setup, our Client Relations team is ready to help you every step of the way.</p><p>Open NECXA anytime to chat directly with support or manage your account smoothly.</p>',
  'https://media.necxa.uk/campaigns/v1/client_relations.png',
  'necxa://support',
  'Open NECXA Support',
  TRUE
),
(
  2,
  'upload-earn-gifts',
  'Upload Content & Earn from Gifts',
  'Share videos and photos to receive Roses, Diamonds & NCX Coins from your family, friends, and community.',
  'Turn your content into NECXA Coins (NCX)',
  'Upload videos & photos and earn gifts from your audience.',
  'Upload Content & Earn from Gifts',
  '<p>Every post you share can grow your audience and reward your creativity. Upload videos, photos, and updates on NECXA to receive gifts like Roses and Diamonds and earn NECXA Coins (NCX) from friends, family, and supporters.</p><p>Start sharing today and watch your community grow.</p>',
  'https://media.necxa.uk/campaigns/v1/upload_earn_gifts.png',
  'necxa://upload',
  'Upload & Start Earning',
  TRUE
),
(
  3,
  'necxa-chat',
  'Connect & Share More on NECXA Chat',
  'Message, call, and share moments with friends, family, and business contacts all in one place.',
  'Stay closer with NECXA Chat & Calls',
  'Chat with friends, family, and business contacts inside NECXA.',
  'Connect & Share More on NECXA Chat',
  '<p>Staying in touch should be effortless. With NECXA Chat, you can send messages, make voice and video calls, share updates, and coordinate with friends, family, and business contacts without leaving the app.</p><p>Jump back into your conversations anytime.</p>',
  'https://media.necxa.uk/campaigns/v1/necxa_chat.png',
  'necxa://chat',
  'Open NECXA Chat',
  TRUE
),
(
  4,
  'necxa-shop',
  'Discover the NECXA Shop Experience',
  'Shop verified vendors, discover trending products, and enjoy exclusive offers right inside NECXA.',
  'Explore what''s new in NECXA Shop',
  'Browse curated products and verified sellers on NECXA.',
  'Discover the NECXA Shop Experience',
  '<p>Looking for something great? NECXA Shop brings together verified vendors, trending commodities, and seamless discovery so you can shop, discover, and enjoy directly inside the app.</p><p>Check out today''s latest arrivals and deals.</p>',
  'https://media.necxa.uk/campaigns/v1/necxa_shop.png',
  'necxa://shop',
  'Explore NECXA Shop',
  TRUE
),
(
  5,
  'necxa-properties',
  'Find Properties to Buy, Rent or Lease',
  'Homes, apartments, offices, short stays & land — search, connect, and move in on NECXA.',
  'Search. Connect. Move In — Properties on NECXA',
  'Buy, rent, short-stay, or lease verified properties on NECXA.',
  'Find Properties for Buying, Rent & Short Stay',
  '<p>Finding your next home, office, short-stay booking, or piece of land is simpler on NECXA. Browse verified listings, connect directly with property owners and agents, and move in with confidence.</p><p>Explore properties available right now.</p>',
  'https://media.necxa.uk/campaigns/v1/necxa_properties.png',
  'necxa://listings',
  'Explore Listings on NECXA',
  TRUE
)
ON CONFLICT (slug) DO UPDATE SET
  week_order = EXCLUDED.week_order,
  title = EXCLUDED.title,
  in_app_body = EXCLUDED.in_app_body,
  email_subject = EXCLUDED.email_subject,
  email_preheader = EXCLUDED.email_preheader,
  email_headline = EXCLUDED.email_headline,
  email_body_html = EXCLUDED.email_body_html,
  banner_url = EXCLUDED.banner_url,
  deep_link = EXCLUDED.deep_link,
  cta_label = EXCLUDED.cta_label,
  is_active = EXCLUDED.is_active,
  updated_at = NOW();

-- 7. Helper RPC: fetch users strictly eligible for their next weekly campaign
--    Rules enforced in SQL:
--      a) Account must be at least 7 days old (wait 7 days after signup)
--      b) Strict 7-day gap since last campaign send
--      c) Continuous rotation: 1 -> 2 -> 3 -> 4 -> 5 -> 1 ...
CREATE OR REPLACE FUNCTION public.get_eligible_weekly_campaign_users(p_limit INT DEFAULT 100)
RETURNS TABLE (
  user_id UUID,
  email TEXT,
  full_name TEXT,
  last_week_order INT,
  next_week_order INT,
  email_opt_in BOOLEAN,
  inapp_opt_in BOOLEAN,
  total_sent INT,
  unsubscribe_token UUID
)
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
AS $$
  WITH active_count AS (
    SELECT GREATEST(COUNT(*)::INT, 1) AS total
    FROM public.campaign_templates
    WHERE is_active = TRUE
  )
  SELECT
    p.id AS user_id,
    COALESCE(NULLIF(TRIM(p.email), ''), au.email) AS email,
    COALESCE(NULLIF(TRIM(p.full_name), ''), 'NECXA Member') AS full_name,
    COALESCE(s.last_week_order, 0) AS last_week_order,
    ((COALESCE(s.last_week_order, 0) % ac.total) + 1) AS next_week_order,
    COALESCE(s.email_opt_in, TRUE) AS email_opt_in,
    COALESCE(s.inapp_opt_in, TRUE) AS inapp_opt_in,
    COALESCE(s.total_sent, 0) AS total_sent,
    s.unsubscribe_token
  FROM public.profiles p
  LEFT JOIN auth.users au ON au.id = p.id
  LEFT JOIN public.user_campaign_state s ON s.user_id = p.id
  CROSS JOIN active_count ac
  WHERE
    -- Wait 7 days after account creation before sending Week 1
    p.created_at <= NOW() - INTERVAL '7 days'
    -- Strict 7-day gap since last campaign message
    AND (s.last_sent_at IS NULL OR s.last_sent_at <= NOW() - INTERVAL '7 days')
    -- At least one channel opted in
    AND (COALESCE(s.email_opt_in, TRUE) = TRUE OR COALESCE(s.inapp_opt_in, TRUE) = TRUE)
  ORDER BY COALESCE(s.last_sent_at, p.created_at) ASC
  LIMIT GREATEST(1, LEAST(p_limit, 500));
$$;

REVOKE ALL ON FUNCTION public.get_eligible_weekly_campaign_users(INT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.get_eligible_weekly_campaign_users(INT) TO service_role;

-- 8. Optional daily pg_cron schedule (run manually once R2 banners + secrets are deployed):
-- SELECT cron.schedule(
--   'necxa-weekly-relations-digest',
--   '0 6 * * *', -- Daily at 06:00 UTC (09:00 EAT)
--   $$
--   SELECT net.http_post(
--     url := 'https://<PROJECT_REF>.supabase.co/functions/v1/weekly-relations-digest',
--     headers := jsonb_build_object(
--       'Content-Type', 'application/json',
--       'x-cron-secret', '<CRON_SECRET>'
--     ),
--     body := '{"limit": 100}'::jsonb
--   );
--   $$
-- );

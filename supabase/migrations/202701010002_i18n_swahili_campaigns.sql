-- =============================================================================
-- NECXA Multi-Language Support: Swahili (sw) + Device Locale/Region Sync
-- Isolated from finance-engine (no ledger/currency rules modified).
-- =============================================================================

-- 1. Store on-device language & region on profiles (nullable, safe fallback to 'en')
ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS preferred_language TEXT,
  ADD COLUMN IF NOT EXISTS device_region TEXT;

-- 2. Add translations JSONB column to campaign_templates (keyed by ISO language code)
ALTER TABLE public.campaign_templates
  ADD COLUMN IF NOT EXISTS translations JSONB NOT NULL DEFAULT '{}'::jsonb;

-- 3. Seed natural Swahili (sw) translations for all 5 weekly rotating campaigns
UPDATE public.campaign_templates
SET translations = jsonb_set(
  COALESCE(translations, '{}'::jsonb),
  '{sw}',
  '{
    "title": "Ujumbe kutoka Mahusiano ya Wateja ya NECXA",
    "in_app_body": "Unahitaji msaada kuhusu akaunti yako, pochi, au uhifadhi? Timu yetu ya Mahusiano ya Wateja ipo karibu nawe.",
    "email_subject": "Tupo hapa kwa ajili yako — Mahusiano ya Wateja NECXA",
    "email_preheader": "Msaada wa karibu wakati wowote unapouhitaji kwenye NECXA.",
    "email_headline": "Ujumbe kutoka Mahusiano ya Wateja ya NECXA",
    "email_body_html": "<p>Asante kwa kuwa sehemu ya jamii ya NECXA. Ikiwa una swali lolote kuhusu pochi yako, uhifadhi, matangazo, au akaunti yako, timu yetu ya Mahusiano ya Wateja iko tayari kukusaidia kila hatua.</p><p>Fungua NECXA wakati wowote ili kuwasiliana na msaada au kusimamia akaunti yako kwa urahisi.</p>",
    "cta_label": "Fungua Msaada wa NECXA"
  }'::jsonb,
  true
), updated_at = NOW()
WHERE slug = 'client-relations';

UPDATE public.campaign_templates
SET translations = jsonb_set(
  COALESCE(translations, '{}'::jsonb),
  '{sw}',
  '{
    "title": "Pakia Maudhui na Upate Zawadi",
    "in_app_body": "Shiriki video na picha ili kupokea Waridi, Almasi na Sarafu za NCX kutoka kwa familia, marafiki na jamii yako.",
    "email_subject": "Badilisha maudhui yako kuwa Sarafu za NECXA (NCX)",
    "email_preheader": "Pakia video na picha na upate zawadi kutoka kwa wafuasi wako.",
    "email_headline": "Pakia Maudhui na Upate Zawadi",
    "email_body_html": "<p>Kila chapisho unaloshiriki linaweza kukuza hadhira yako na kukuingizia zawadi. Pakia video, picha na habari kwenye NECXA ili kupokea zawadi kama Waridi na Almasi na kupata Sarafu za NECXA (NCX) kutoka kwa marafiki, familia na mashabiki wako.</p><p>Anza kushiriki leo na ukuze jamii yako.</p>",
    "cta_label": "Pakia na Anza Kuchuma"
  }'::jsonb,
  true
), updated_at = NOW()
WHERE slug = 'upload-earn-gifts';

UPDATE public.campaign_templates
SET translations = jsonb_set(
  COALESCE(translations, '{}'::jsonb),
  '{sw}',
  '{
    "title": "Wasiliana na Shiriki Zaidi kwenye NECXA Chat",
    "in_app_body": "Tuma ujumbe, piga simu, na shiriki matukio na marafiki, familia na washirika wa biashara sehemu moja.",
    "email_subject": "Kuwa karibu zaidi na NECXA Chat & Simu",
    "email_preheader": "Zungumza na marafiki, familia na biashara ndani ya NECXA.",
    "email_headline": "Wasiliana na Shiriki Zaidi kwenye NECXA Chat",
    "email_body_html": "<p>Kuwasiliana na wapendwa wako kunapaswa kuwa rahisi. Kupitia NECXA Chat, unaweza kutuma ujumbe, kupiga simu za sauti na video, kushiriki matukio na kuratibu biashara bila kutoka nje ya app.</p><p>Rudi kwenye mazungumzo yako wakati wowote.</p>",
    "cta_label": "Fungua NECXA Chat"
  }'::jsonb,
  true
), updated_at = NOW()
WHERE slug = 'necxa-chat';

UPDATE public.campaign_templates
SET translations = jsonb_set(
  COALESCE(translations, '{}'::jsonb),
  '{sw}',
  '{
    "title": "Gundua Uzoefu wa Duka la NECXA",
    "in_app_body": "Nunua kutoka kwa wauzaji waliothibitishwa, gundua bidhaa zinazovuma, na furahia ofa maalum ndani ya NECXA.",
    "email_subject": "Tazama bidhaa mpya kwenye NECXA Shop",
    "email_preheader": "Vinjari bidhaa bora na wauzaji waliothibitishwa kwenye NECXA.",
    "email_headline": "Gundua Uzoefu wa Duka la NECXA",
    "email_body_html": "<p>Unatafuta kitu kizuri? NECXA Shop inawaleta pamoja wauzaji waliothibitishwa, bidhaa zinazovuma na utafutaji rahisi ili ununue, ugundue na ufurahie moja kwa moja ndani ya app.</p><p>Tazama bidhaa na ofa mpya za leo.</p>",
    "cta_label": "Gundua NECXA Shop"
  }'::jsonb,
  true
), updated_at = NOW()
WHERE slug = 'necxa-shop';

UPDATE public.campaign_templates
SET translations = jsonb_set(
  COALESCE(translations, '{}'::jsonb),
  '{sw}',
  '{
    "title": "Pata Mali za Kununua, Kukodisha au Kupanga",
    "in_app_body": "Nyumba, vyumba, ofisi, malazi ya muda mfupi na ardhi — tafuta, wasiliana na uhamie kupitia NECXA.",
    "email_subject": "Tafuta. Wasiliana. Hamia — Mali kwenye NECXA",
    "email_preheader": "Nunua, panga, kaa kwa muda mfupi au kodisha mali zilizothibitishwa.",
    "email_headline": "Pata Mali za Kununua, Kukodisha na Malazi",
    "email_body_html": "<p>Kupata nyumba yako inayofuata, ofisi, malazi ya muda mfupi au kiwanja ni rahisi zaidi kwenye NECXA. Vinjari matangazo yaliyothibitishwa, wasiliana moja kwa moja na wamiliki au madalali, na uhamie kwa ujasiri.</p><p>Tazama mali zinazopatikana sasa hivi.</p>",
    "cta_label": "Tazama Mali kwenye NECXA"
  }'::jsonb,
  true
), updated_at = NOW()
WHERE slug = 'necxa-properties';

-- 4. Update eligible-users RPC to expose preferred_language & device_region
DROP FUNCTION IF EXISTS public.get_eligible_weekly_campaign_users(INT);

CREATE FUNCTION public.get_eligible_weekly_campaign_users(p_limit INT DEFAULT 100)
RETURNS TABLE (
  user_id UUID,
  email TEXT,
  full_name TEXT,
  preferred_language TEXT,
  device_region TEXT,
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
    COALESCE(NULLIF(LOWER(TRIM(p.preferred_language)), ''), 'en') AS preferred_language,
    UPPER(NULLIF(TRIM(p.device_region), '')) AS device_region,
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
    p.created_at <= NOW() - INTERVAL '7 days'
    AND (s.last_sent_at IS NULL OR s.last_sent_at <= NOW() - INTERVAL '7 days')
    AND (COALESCE(s.email_opt_in, TRUE) = TRUE OR COALESCE(s.inapp_opt_in, TRUE) = TRUE)
  ORDER BY COALESCE(s.last_sent_at, p.created_at) ASC
  LIMIT GREATEST(1, LEAST(p_limit, 500));
$$;

REVOKE ALL ON FUNCTION public.get_eligible_weekly_campaign_users(INT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.get_eligible_weekly_campaign_users(INT) TO service_role;

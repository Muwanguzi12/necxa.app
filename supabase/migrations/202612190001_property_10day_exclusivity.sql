-- ============================================================================
-- 10-Day Property Exclusivity & Transparency Policy
-- ============================================================================
-- While a property is within its 10-day Necxa exclusivity window, the listing
-- owner or agent is not allowed to delist or give the house out outside Necxa
-- (unless completed through an official Necxa Escrow reservation). After 10
-- days, the owner/agent is free to delist and give it out on or off Necxa.

ALTER TABLE public.properties
  ADD COLUMN IF NOT EXISTS exclusivity_started_at timestamptz NOT NULL DEFAULT now(),
  ADD COLUMN IF NOT EXISTS exclusivity_ends_at timestamptz NOT NULL DEFAULT (now() + interval '10 days'),
  ADD COLUMN IF NOT EXISTS exclusivity_days integer NOT NULL DEFAULT 10,
  ADD COLUMN IF NOT EXISTS exclusivity_policy_accepted boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS exclusivity_policy_accepted_at timestamptz,
  ADD COLUMN IF NOT EXISTS exclusivity_extensions_count integer NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS last_extended_at timestamptz;

UPDATE public.properties
SET
  exclusivity_started_at = COALESCE(created_at, now()),
  exclusivity_ends_at = COALESCE(created_at, now()) + interval '10 days',
  exclusivity_days = 10
WHERE exclusivity_ends_at IS NULL
   OR exclusivity_started_at IS NULL;

CREATE OR REPLACE FUNCTION public.enforce_property_10day_exclusivity()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  has_necxa_escrow boolean;
BEGIN
  -- Initial lock start timestamp is immutable once set.
  IF OLD.exclusivity_started_at IS NOT NULL THEN
    NEW.exclusivity_started_at := OLD.exclusivity_started_at;
  END IF;

  -- Owners may extend exclusivity_ends_at forward (+10 days), but no one may shorten it.
  IF OLD.exclusivity_ends_at IS NOT NULL THEN
    IF NEW.exclusivity_ends_at IS NULL OR NEW.exclusivity_ends_at < OLD.exclusivity_ends_at THEN
      NEW.exclusivity_ends_at := OLD.exclusivity_ends_at;
    END IF;
  END IF;

  -- Check attempts to take a property off Necxa (delist or mark taken)
  IF (OLD.is_active = true AND COALESCE(NEW.is_active, false) = false)
     OR (COALESCE(OLD.is_sold, false) = false AND COALESCE(NEW.is_sold, false) = true)
     OR (COALESCE(OLD.escrow_status, 'available') <> 'sold' AND COALESCE(NEW.escrow_status, 'available') = 'sold') THEN

    IF OLD.exclusivity_ends_at IS NOT NULL AND now() < OLD.exclusivity_ends_at THEN
      SELECT EXISTS (
        SELECT 1
        FROM public.escrow_reservations er
        WHERE er.property_id = OLD.id
          AND er.status IN ('pending', 'active', 'held', 'completed', 'confirmed')
      ) INTO has_necxa_escrow;

      IF NOT has_necxa_escrow THEN
        RAISE EXCEPTION USING
          ERRCODE = 'P0001',
          MESSAGE = format(
            '10-day Necxa exclusivity active until %s. Agents and owners cannot give out this house outside Necxa before the 10-day transparency period ends.',
            to_char(OLD.exclusivity_ends_at AT TIME ZONE 'UTC', 'YYYY-MM-DD HH24:MI UTC')
          );
      END IF;
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_enforce_property_10day_exclusivity ON public.properties;
CREATE TRIGGER trg_enforce_property_10day_exclusivity
  BEFORE UPDATE ON public.properties
  FOR EACH ROW
  EXECUTE FUNCTION public.enforce_property_10day_exclusivity();

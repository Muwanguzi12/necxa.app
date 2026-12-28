-- ============================================================================
-- SP2 Finance Engine Hardening: Strict RLS & Immutable Ledger Trigger
-- ============================================================================
-- Apply on SP2 (ayvescksetiuekoyfqar) after review.
-- Ensures:
--   1. Authenticated users can ONLY SELECT their own wallets, payments, and
--      ledger rows.
--   2. Zero direct client INSERT / UPDATE / DELETE policies on financial tables
--      (all mutations must execute via trusted backend service_role / RPCs).
--   3. immutable_financial_ledger rows cannot be updated or deleted even by
--      accidental application queries.

ALTER TABLE public.wallets ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "wallets_owner_select" ON public.wallets;
CREATE POLICY "wallets_owner_select" ON public.wallets
  FOR SELECT TO authenticated
  USING (auth.uid() = user_id);

ALTER TABLE public.payments ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "payments_owner_select" ON public.payments;
CREATE POLICY "payments_owner_select" ON public.payments
  FOR SELECT TO authenticated
  USING (auth.uid() = user_id);

ALTER TABLE public.immutable_financial_ledger ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "ledger_owner_select" ON public.immutable_financial_ledger;
CREATE POLICY "ledger_owner_select" ON public.immutable_financial_ledger
  FOR SELECT TO authenticated
  USING (auth.uid() = user_id);

-- Enforce append-only immutability on immutable_financial_ledger.
CREATE OR REPLACE FUNCTION public.prevent_ledger_mutation()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN
  RAISE EXCEPTION 'immutable_financial_ledger is append-only; % is prohibited', TG_OP;
END;
$$;

DROP TRIGGER IF EXISTS trg_prevent_ledger_mutation ON public.immutable_financial_ledger;
CREATE TRIGGER trg_prevent_ledger_mutation
  BEFORE UPDATE OR DELETE ON public.immutable_financial_ledger
  FOR EACH ROW EXECUTE FUNCTION public.prevent_ledger_mutation();

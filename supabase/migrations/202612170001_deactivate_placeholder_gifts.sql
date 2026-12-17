-- Deactivate non-working placeholder gifts while preserving existing gift_items
-- rows for historical gift_transactions and notification lookups.

update public.gift_items
set is_active = false
where id in (
  'trophy',
  'money_bag',
  'sports_car',
  'yacht',
  'mansion',
  'jet',
  'globe',
  'stadium',
  'ressort'
);

update public.gift_items
set is_active = true
where id in (
  'rose',
  'clap',
  'heart',
  'coffee',
  'star',
  'fire',
  'rocket',
  'crown',
  'diamond'
);

-- Register search scans the plan's live rows for a substring, so no index can
-- seek to the matches. This one holds every column the search predicate reads
-- (names are tested by id against small sets of matching payees, categories
-- and accounts), so the scan reads the index alone instead of each row and
-- three joins. Additive: older Workers ignore it. Newer Workers name it with
-- INDEXED BY, so apply this before deploying them.
CREATE INDEX IF NOT EXISTS idx_transactions_plan_live_search
  ON transactions(plan_id, date DESC, created_at DESC, id DESC,
    account_id, payee_id, category_id, amount_milli,
    memo, payee_name_snapshot, category_name_snapshot)
  WHERE deleted = 0;

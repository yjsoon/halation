-- The "New" badge counts, and the approval list reads, only the few live rows
-- still awaiting approval. Without this index both walked every live row of
-- the plan (about 100 ms on 56,000 transactions), on every register load and
-- after every write. Additive: older Workers ignore it.
CREATE INDEX IF NOT EXISTS idx_transactions_plan_unapproved
  ON transactions(plan_id, date DESC)
  WHERE deleted = 0 AND approved = 0;

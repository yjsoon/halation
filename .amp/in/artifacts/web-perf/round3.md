# Web and API performance, round 3: unapproved index (migration 0026)

Base: `d7c2d143` (round 2 on origin/main). Approved by YJ in this thread:
"Yes, add the unapproved index; take the production backup first".

## Change

- `apps/api/d1-migrations/0026_transaction_unapproved_index.sql`: partial
  index `idx_transactions_plan_unapproved ON transactions(plan_id, date DESC)
  WHERE deleted = 0 AND approved = 0`. Additive; older Workers ignore it.
- The approval list (`?type=unapproved`) reads it through the same
  `INDEXED BY` map as the to-confirm and to-claim lists. The "New" badge
  count picks it without a hint.
- `apps/api/tests/api.test.ts`: the count's query-plan assertion now names the
  new index instead of the register index.
- iOS engine rebuilt with Bun 1.4.0 (bundle plus the 0026 migration copy).

## Production (Tinkertanker, `howmuch-production-sg`, d13295f9)

1. Backup: `scripts/backup-d1.sh` with the Tinkertanker API token from the orb
   environment (account b8b1032c verified, database listed as d13295f9).
   "backup-d1: OK", 234,478,544 bytes, 40 tables, counts within tolerance of
   live (transactions 56,300, subtransactions 832, payees 2,342), sha256
   `f4b90565325c561790a14a1db6b89f71e6c16ead2a84788f889d6592906936b3`.
   The dump lives only in that orb's gitignored `data/backups/`, mode 600.
2. `wrangler d1 migrations list DB --env tk --remote`: only 0026 pending.
3. `wrangler d1 migrations apply DB --env tk --remote`: "Executed 2 commands
   in 398.68ms", 0026 ✅.
4. Read-only checks: the index exists; `EXPLAIN QUERY PLAN` of the badge count
   is "SEARCH t USING COVERING INDEX idx_transactions_plan_unapproved
   (plan_id=?)", D1 duration 0.11 ms. `scripts/check-d1-migrations.sh --env tk
   --remote`: "26 applied, none pending". `https://howmuch.tk.sg/health` 200.

The running production Worker already uses the index for the badge count.
The approval list's index hint ships with the next web release, which needs
YJ's own approval.

## Local measurements (56,000 synthetic transactions, as round 1)

SQLite, same fixture: badge count all-time 153 ms to 0.10 ms; approval list
page 153 ms to 0.58 ms.

API (median of 5): unapproved count all-time 82 to 8 ms; unapproved list
154 to 10 ms (both now at the local HTTP floor).

Browser (median of 3, against origin/main before round 1):

| Action | Done before | Done after | Speed-up |
| --- | --- | --- | --- |
| Cold load Ledger (first rows 942 to 523) | 1237 | 619 | 2.0x |
| Warm reload Ledger | 914 | 422 | 2.2x |
| Switch to account (checking) | 229 | 99 | 2.3x |
| Back to Ledger | 807 | 182 | 4.4x |
| Filter: last 3 months | 361 | 127 | 2.8x |
| Search "merchant 0042" | 460 | 406 | 1.1x |
| Keystroke in an open row | 45 | 13 | 3.5x |
| Save an edit (memo) | 1551 | 323 | 4.8x |

## Checks

`bun test apps/api scripts`: 413 pass after the plan assertion update. See the
landing report for `scripts/check.sh`.

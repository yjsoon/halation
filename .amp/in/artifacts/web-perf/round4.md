# Web and API performance, round 4: register search index (migration 0027)

Base: `9c3e9b5f` (origin/main). YJ asked to start the full-text search
migration, then to have Claude Fable 5.2 (xhigh) review the design and follow
its advice. The review thread is
https://ampcode.com/threads/T-01a23be2-52b4-75a0-ab03-94070e0f8bea.

## Why not FTS5

`wrangler d1 export` refuses databases that hold virtual tables (Cloudflare D1
docs, Known limitations; local Wrangler 4.112.0 fails with "cannot export
databases with Virtual Tables (fts5)"). `scripts/backup-d1.sh` relies on that
export, so an FTS5 table would break the monthly and pre-migration backups.

## Change

- `apps/api/d1-migrations/0027_transaction_search_index.sql`: partial covering
  index `idx_transactions_plan_live_search` on `transactions(plan_id, date
  DESC, created_at DESC, id DESC, account_id, payee_id, category_id,
  amount_milli, memo, payee_name_snapshot, category_name_snapshot) WHERE
  deleted = 0`. No backfill, no triggers. Additive; older Workers ignore it.
- `packages/register-query` `transactionSearchSql`: the predicate reads only
  indexed columns of `t`. Linked payee, category and account names match by id
  against the small set of names containing the needle; snapshots count only
  when the row has no id. Matching semantics are unchanged.
- `apps/api/src/repository.ts` `buildTransactionQuery`: a paged statement
  carries each row's live split lines as a JSON column, so the filter and
  search scan runs once per page instead of twice. A search names the new
  index; an account register (with or without search) names
  `idx_transactions_account_live_register`; the short lists keep their hints.
- Two query-plan assertions now check for a date-bounded seek rather than one
  index name (the balance trigger's month sum and account usage may now seek
  the covering index).
- `docs/deployment.md`: order for 0027 and the read-only dangling-id count.
- iOS engine rebuilt with Bun 1.4.0 (bundle plus the 0027 migration copy).

## Equivalence (main vs this change, identical data)

Two local Workers (`scripts/local-worker.sh start`), one on `origin/main`, one
on this change, each on a copy of the 56,000-transaction fixture with 20,000
synthetic split lines added on 8,000 parents (800 deleted lines, shared
`created_at` values so the id tiebreak matters, non-ASCII memos, unlinked
snapshot payees). 152 needles (payee, category and account names and
fragments, memo and split memo fragments, amounts, 1 to 2 characters,
`%`, `_`, non-ASCII) times six scopes (none, date, account, unapproved,
approved, to-claim), second pages, and every unsearched list shape (deep
offsets, every account, every type, `last_knowledge_of_server`).

Result: 1,113 responses compared, 1,113 byte-identical, 852 non-empty,
49,937 rows with split lines, 0 different. Run twice (before and after the
account-index ordering change), both 0 different.

## Local API timings (median of 5, same split-line fixture)

| Request | main | this change |
| --- | --- | --- |
| search "merchant 0042" | 570 ms | 50 ms |
| search, no match | 571 ms | 46 ms |
| search amount 12.34 | 663 ms | 51 ms |
| search one character | 616 ms | 50 ms |
| search split-line memo | 577 ms | 69 ms |
| search in one account (18 accounts, hit plus miss) | 1,142 ms total | 973 ms total |
| ledger page 0 / deep offset 20,000 | 19 / 22 ms | 19 / 22 ms |

On the fixture without split lines, main's search was about 400 ms.

## Production (read-only)

The dangling-id count from `docs/deployment.md` on `howmuch-production-sg`
returned `dangling: 0` (212,254 rows read), so id matching agrees with the
older search on real data. 0027 is not applied to production.

## Checks

`bun test apps/api packages`: 418 pass, 0 fail. Web and Worker typechecks
pass. iOS engine check: up to date.

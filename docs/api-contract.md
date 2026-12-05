# API Contract

This contract is intentionally smaller than the full YNAB write API. It covers the endpoints and fields used by existing local projects and OpenClaw, while retaining a lossless, read-only source mirror of imported YNAB objects. Halation-owned overlays provide safe mutations without rewriting that source.

## Compatibility Principles

- Keep YNAB-style response envelopes: `{ "data": ... }`.
- Store and return amounts as integer milliunits on `/v1`.
- Use ISO `YYYY-MM-DD` dates.
- Support both `/plans/{id}` and `/budgets/{id}` aliases.
- Accept `PATCH` and `PUT` on individual transactions, and `PATCH` on the transaction collection for up to 100 rows.
- Return `server_knowledge` where practical, even if early clients do not need strict deltas.

## Authentication

Browser clients authenticate with `POST /api/auth/login` and receive an `HttpOnly`, `Secure`, same-origin session cookie. Native clients exchange the same username/password credentials at `POST /api/auth/token`, then send the returned opaque session as:

```http
Authorization: Bearer <token>
```

The first owner is created once with `POST /api/auth/setup` from the server's own origin. When the optional `HOWMUCH_API_TOKEN` secret is set, setup also needs it as the bearer; without it, the first same-origin request with no `Authorization` header creates the owner. That static token remains valid for integrations, but only against `HOWMUCH_DEFAULT_PLAN_ID`. Session users can access only plans where they hold an owner, editor, or viewer membership; viewers cannot change a plan's data. The one write a viewer may make is `PUT /v1/plans/{plan_id}/account_preferences`, which stores that user's own account order, favourites and groups and needs only read access to the plan.

`POST /api/auth/setup` also accepts three optional fields that seed the new plan: `currency_format`, `date_format` and `time_zone`. `currency_format` must contain exactly `iso_code` (three capital letters), `example_format` (1 to 40 characters), `decimal_digits` (integer 0 to 4), `decimal_separator` (must be `"."`), `symbol_first` (boolean), `group_separator` (must be `","`), `currency_symbol` (1 to 8 characters) and `display_symbol` (boolean). The clients only parse `.` and `,`, so other separators are rejected. `date_format` must be `{"format": "DD/MM/YYYY" | "MM/DD/YYYY" | "YYYY-MM-DD"}`. `time_zone` must be an IANA zone name the server knows, such as `Europe/London`; it decides "today" for scheduled transactions and card payments, and `GET /v1/plans/{plan_id}/settings` returns it (null when unset, in which case the Worker's `HOWMUCH_TIME_ZONE`, then UTC, applies). An invalid value returns `400 bad_request` and creates nothing. Omitted fields keep the schema default (SGD, `DD/MM/YYYY`). The seed applies only when the plan row does not exist yet, and is ignored otherwise. Change any of them afterwards with `PATCH /api/plans/{plan_id}/settings` (see [Changing plan formats](#changing-plan-formats)).

Signed-in users manage long-lived personal credentials at `GET`/`POST /api/auth/personal-tokens` and `DELETE /api/auth/personal-tokens/{id}`. Creation returns the `hm_pat_…` bearer value once; Halation stores only its SHA-256 fingerprint. Personal tokens inherit the user's current plan memberships, remain valid until revoked, and cannot create or manage other tokens. Management requires a signed-in user session: the browser cookie, which must pass the same-origin check on `POST` and `DELETE`, or a native bearer session token, which the iOS app uses. The global integration token and personal API tokens are refused with `401`.

`GET /api/auth/status` reports `setup_required` (no owner exists yet) and `bootstrap_required` (setup needs the `HOWMUCH_API_TOKEN` bearer). It returns `user` (`{ id, username }`, or `null` when signed out or when the caller is the static API token) and `session_expires_at` (unix seconds for a session, otherwise `null`). It also returns `roles` (plan id to `owner`, `editor` or `viewer`) when the caller holds a user session. Clients use it to show owner-only controls; the server enforces the role on every write regardless, apart from the account preferences route above.

It also returns `categoriser_enabled`: `true` when the server has a `TYPESAFE_API_KEY`, so new transactions are sent to TypeSafe for a category (see [Automatic categorisation on create](#category-suggestions-jev)). It needs no session; the iOS app reads it when signing in, before switching to the server. Servers older than this field omit it, so clients treat a missing value as unknown, not as `false`.

`native_personal_tokens` is `true` when the server accepts a native bearer session at `/api/auth/personal-tokens`. Older servers omit it and answer such a request with `401`, which a native client reads as an expired session, so the iOS app offers API tokens only when this is `true`.

`POST /api/auth/logout` revokes the calling session, clears the session cookie and returns `{ "data": { "ok": true } }`. It accepts the browser cookie, which must pass the same-origin check (`403 forbidden` otherwise), or a native bearer session. The static API token and personal tokens get `401 not_authorized`.

### Changing your password

`POST /api/auth/password` with `{ "current_password": "...", "new_password": "..." }`.

- Requires a signed-in user session, either the browser cookie (which must pass the same-origin check) or a native bearer session token. The static `HOWMUCH_API_TOKEN` and personal API tokens are refused with `401`.
- `new_password` must meet the setup rule (at least 15 characters, at most 256 bytes) and differ from `current_password`, otherwise `400 bad_request`.
- A wrong `current_password` returns `401 invalid_credentials` with a generic message. So does a request that verified the old password but lost to another password change that committed first: it changes nothing and issues no session. Attempts have their own budget, keyed on the account and separate from the login counters, so failed sign-ins by others cannot block the owner. More than 10 in a 15 minute window returns `429 rate_limited` with `retry-after: 900`, even for the correct password. A `current_password` over 256 bytes, or a body that is not a JSON object, returns `400 bad_request`.
- On success the credential is replaced, every session of that user (the caller's included) is revoked, and a fresh session is issued to the caller, all in one step. The old token stops working. A cookie request receives a new `__Host-howmuch_session` cookie (same attributes as login) and `{ "data": { "ok": true, "session_expires_at": <unix seconds> } }`. A bearer request receives `{ "data": { "ok": true, "token": "...", "expires_at": <unix seconds> } }` and must use the new `token` from then on. Personal API tokens are separate credentials and are not revoked; manage them with `/api/auth/personal-tokens`.
- A login that verified the old password but commits after a password change creates no session and returns `401 invalid_credentials`.

Expired sessions and rate-limit windows that ended more than a day ago are deleted opportunistically (a bounded batch at each successful sign-in or setup), so no scheduled job is needed.

Error responses follow the YNAB wrapper shape:

```json
{
  "error": {
    "id": "401",
    "name": "not_authorized",
    "detail": "Invalid credentials"
  }
}
```

## YNAB-Compatible Endpoints

### User

`GET /v1/user`

A session or personal token returns its own user:

```json
{
  "data": {
    "user": {
      "id": "user-id",
      "username": "owner"
    }
  }
}
```

The static API token returns `{ "data": { "user": { "id": "local-user" } } }`, with no `username`.

### Plans/Budgets

`GET /v1/plans`

`GET /v1/budgets`

Returns `plans` for `/plans` and `budgets` for `/budgets`, with the same records.

`GET /v1/plans/{plan_id}`

`GET /v1/budgets/{budget_id}`

Returns `plan` (`budget` under the alias) with `id`, `name`, `last_modified_on`, `first_month`, `last_month`, `date_format`, `currency_format` and `server_knowledge`.

### Settings

`GET /v1/plans/{plan_id}/settings`

Returns `settings` with `date_format`, `currency_format`, `time_zone` (an IANA name, or `null` to use the server's) and `display.flag_names` (custom flag names).

Plan owners change the formats with `PATCH /api/plans/{plan_id}/settings`; see [Changing plan formats](#changing-plan-formats) under Native Endpoints.

### Account preferences (Halation extension)

`GET /v1/plans/{plan_id}/account_preferences`

`PUT /v1/plans/{plan_id}/account_preferences`

Each user's own way of organising the account list in a plan. Any member may read and write their own, viewers included; the static API token gets `403 forbidden`.

`GET` returns `account_preferences` (`null` when none are saved) and `account_preferences_revision` (0 when none are saved).

`PUT` body:

```json
{
  "account_preferences": {
    "favourite_account_ids": [],
    "account_order": [],
    "account_order_by_group": {},
    "account_group_sorts": {},
    "custom_account_groups": []
  },
  "expected_revision": 0
}
```

All five fields are required. `account_order_by_group` maps a group id to an ordered list of account ids, and `account_group_sorts` maps a group id to `manual`, `alphabetical` or `mostUsedLast30Days`. A group id is `favourites`, `cash`, `credit`, `tracking`, `closed` or the id of a custom group. Each custom group is `{ id, name, account_ids }` and may not reuse a built-in id or name. `expected_revision` is the revision last read (0 for the first save). The response is the saved `account_preferences` with `account_preferences_revision` raised by one; a stale `expected_revision` returns `409 account_preferences_conflict` and changes nothing. One retry is safe: repeating the request that produced the current revision, with the same body and the same `expected_revision`, returns `200` with that revision and saves nothing new.

### Accounts

`GET /v1/plans/{plan_id}/accounts`

`GET /v1/budgets/{budget_id}/accounts`

`GET /v1/plans/{plan_id}/accounts/{account_id}`

`GET /v1/plans/{plan_id}/accounts/usage`

`POST /v1/plans/{plan_id}/accounts`

`PUT /v1/plans/{plan_id}/accounts/{account_id}`

`PATCH /v1/plans/{plan_id}/accounts/{account_id}`

`DELETE /v1/plans/{plan_id}/accounts/{account_id}`

`POST /v1/plans/{plan_id}/accounts/{account_id}/reconcile`

Create body: `{ "account": { "name": "Savings", "type": "savings", "balance": 0, "icon": "💰" } }`.
`icon` is optional. `on_budget` defaults from `type` when it is not sent, so a
mortgage, loan or asset account is a tracking account. A leading emoji on `name` is lifted into `icon` and
stripped from the stored name. A trailing emoji stays on the name. Accounts
without a leading emoji receive a type default such as 🏦 for checking or 💳
for credit cards.

Update body: `{ "account": { "icon": "🐷", "name": "Everyday", "type": "savings" } }`.
Supply `icon`, `name`, `type`, or any combination. `type` is optional and must
be one of the Halation account kinds. `on_budget` is derived from `type` and is
rejected if sent. `icon` must be a single emoji; `name` has surrounding spaces
trimmed, as on create, and is otherwise stored as typed. A blank `name` is `400`.
Account records never return a leading emoji in `name`, though: reads strip
it, and show it as `icon` when the stored icon is still the type default. A name change also renames the matching
`Transfer : …` payee. A type change that omits `icon` follows the new type
default when the stored icon is missing or still the old type default.

`closed` (true or false) closes or reopens an account and may be sent alone or
with the other fields. A closed account keeps its transactions and stays in
reports; clients list it under Closed and do not offer it for new entries.

`DELETE` removes an account only when nothing refers to it: no live
transaction in it or transferring to it, no split line transferring to it and
no scheduled transaction using it. Otherwise it answers `409 conflict` and
the account stays; close it instead. A delete also removes the account's
`Transfer : …` payee, its card payment terms and its rewards card.

Without an `id` the server generates one and treats `balance` as the opening
balance. With a client-chosen `id`, `balance` is not an opening balance and is
lost at the account's first transaction, so send `opening_balance`. On its own
`opening_balance` leaves `balance` at 0 until that first transaction, so send
`balance` and `cleared_balance` with the same value as well. A
`POST` whose `id` already exists in the plan returns `201` and overwrites that
account. Every account also owns a `Transfer : <name>` payee (created on demand
and backfilled by migration), exposed through `transfer_payee_id`. Account
records include `icon` alongside `name`.

Count recent per-account activity with:

```http
GET /v1/plans/{plan_id}/accounts/usage?days=30&until=2026-08-31
```

This read-only route answers "most used in the last N days" with one grouped
query instead of a paginated register scan. Response data contains `usage`
(`{ account_id, count }` ordered by `account_id`), `days`, `since`, `until`, and
`server_knowledge`.

`days` is an integer from 1 to 366 and defaults to 30. `until` is an ISO date
and defaults to the current UTC date; the window is the inclusive range
`since`..`until`, where `since` is `until` minus `days - 1` days. Clients that
mean their own local "today" should pass `until` explicitly, which is what the
web client does — the day boundary stays client-defined.

A count is one live transaction row of the plan dated inside the window. Each
leg of a transfer therefore counts in its own account, a split parent counts
once (its subtransactions are not separate rows and are never counted), deleted
rows are excluded, scheduled transactions are excluded until they materialise,
and rows dated after `until` are excluded. Accounts with no rows in the window
are absent from `usage` rather than listed with a zero.

Preview reconciliation for a statement date with:

```http
GET /v1/plans/{plan_id}/accounts/{account_id}/reconciliation?statement_date=2026-08-31
```

This read-only route is available to owners, editors, and viewers. Response data contains `account`, `statement_date`, `current_reconciled_balance`, `projected_reconciled_balance`, ordered `candidate_transaction_ids`, `candidate_transaction_count`, and `server_knowledge`. The projection starts with the opening balance and all existing non-deleted reconciled transactions, then adds non-deleted `cleared` transactions in that account dated on or before the statement date.

Commit that preview with:

```http
POST /v1/plans/{plan_id}/accounts/{account_id}/reconcile
Idempotency-Key: <stable-client-key>
Content-Type: application/json

{ "statement_date": "2026-08-31", "statement_balance": 245670 }
```

The caller must be an owner or editor; the default-plan API token is also accepted. `statement_balance` is an integer milliunit amount. The write proceeds only when the live projected balance exactly equals the statement balance. It changes precisely the preview's eligible `cleared` rows to `reconciled`; it never changes uncleared, deleted, future-dated, other-account, or other-plan rows.

Response data contains `account`, ordered `reconciled_transaction_ids`, `reconciled_transaction_count`, `statement_date`, `statement_balance`, `prior_reconciled_balance`, `final_reconciled_balance`, `replayed`, and `server_knowledge`. An exact idempotent retry replays its receipt without changing knowledge or adding another audit event. Reusing the key for another request returns `409 conflict`.

A statement mismatch returns `409 reconciliation_mismatch` with `current_reconciled_balance`, `projected_reconciled_balance`, `statement_balance`, and `difference` (`statement_balance - projected_reconciled_balance`). The write verifies the exact preview snapshot inside the guarded write batch, so a concurrent clearing change returns `409 conflict` without a partial reconciliation.

Account fields to return:

- `id`
- `name`
- `icon`
- `type`
- `on_budget`
- `closed`
- `balance`
- `cleared_balance`
- `uncleared_balance`
- `last_reconciled_date` (ISO date, or `null`)
- `transfer_payee_id`
- `direct_import_linked`
- `direct_import_in_error`
- `deleted`

Reconciliation requires an `Idempotency-Key` and an unwrapped body containing
integer milliunits: `{ "statement_date": "2026-08-31", "statement_balance": 123450 }`.
It reconciles only non-deleted `cleared` transactions dated on or before the
statement date, and only when their projected reconciled balance exactly matches
the supplied statement balance. A mismatch returns `409 reconciliation_mismatch`
with the current, projected, statement, and difference values; no rows change.
Successful retries return the original receipt. Reconciliation is a cutover-only
Halation write: it does not alter the YNAB raw mirror and a later YNAB
re-import must not be used to overwrite local ledger state.

### Payees

`GET /v1/plans/{plan_id}/payees`

`POST /v1/plans/{plan_id}/payees`

`GET /v1/plans/{plan_id}/payees/{payee_id}/transactions`

Create body:

```json
{
  "payee": {
    "name": "Merchant Name"
  }
}
```

Returns `201` with `payee` and `server_knowledge`. A name that matches an
existing payee, ignoring the case of ASCII letters only, returns that payee,
still with `201`, and creates nothing. `CAFE` matches `Cafe`; `école` does not
match `École` and becomes a second payee.

#### Payee defaults (Halation extension)

`GET /v1/plans/{plan_id}/payee_defaults?payee_name={name}&account_id={account_id}`

What a new transaction to this payee usually gets, for entry forms to pre-fill: `{ "payee_defaults": { "category_id": "…" | null, "flag_color": "purple" | null } }`. The category is the most common one across the payee's five most recent categorised, non-transfer transactions in the plan; the flag colour is the most common one (unflagged counts) across its five most recent transactions in `account_id`, because each card gives its colours its own meaning. Ties go to the newer value. Rows match on the payee name each transaction carries, ignoring ASCII letter case and leading or trailing spaces, since a payee typed by name may have no payee record. It is read from the live ledger each time, so every save, edit, move and delete counts at once. Without `account_id`, `flag_color` is null. The flag name is not returned: a save stamps it from the account's rewards card.

The same defaults fill new transactions created through the API. `POST /v1/plans/{plan_id}/transactions` (single and batch) and `POST /api/mobile/quick-entry` give a transaction that names a payee (`payee_name`, or a `payee_id` that is not a transfer payee) but leaves out the `category_id` key the payee's usual category, and one that leaves out the `flag_color` key the payee's usual flag colour in that account, with the flag name the account's rewards card gives it. Only a missing key is filled: `"category_id": null` or `"flag_color": null` is not filled from history, and a `flag_name` sent without `flag_color` leaves the flag unfilled. With a `payee_id`, the payee record's name is looked up rather than a differing `payee_name`. Splits get no parent category. This runs before [automatic categorisation](#category-suggestions-jev), so a payee with categorised history needs no model call; Jev is then asked about every transaction still without a category, including an explicit `null`. Imports (`/transactions/import`, CSV, YNAB, snapshots) and scheduled materialisation are not filled: CSV rows are approved by default, so a guessed category would reach the budget without review, and a payee's habits today say little about an old statement.

### Categories

`GET /v1/plans/{plan_id}/categories`

Return category groups with categories. Halation has no budgeting, so the YNAB-shaped assignment fields on each category (`budgeted`, `activity`, `balance`, `goal_*`) are always zero or null.

#### Managing categories (Halation-native plans only)

- `POST /v1/plans/{plan_id}/category_groups` with `{ "category_group": { "id"?, "name", "hidden"? } }`
- `PATCH /v1/plans/{plan_id}/category_groups/{category_group_id}` with `{ "category_group": { "name"?, "hidden"? } }`
- `POST /v1/plans/{plan_id}/categories` with `{ "category": { "id"?, "category_group_id", "name", "hidden"? } }`
- `PATCH /v1/plans/{plan_id}/categories/{category_id}` with `{ "category": { "name"?, "hidden"?, "category_group_id"? } }`
- `DELETE /v1/plans/{plan_id}/categories/{category_id}`

A plan is **native** unless the YNAB importer has marked it as YNAB-sourced (`plans.ynab_sourced`), which it does when the import carried YNAB months. On a YNAB-mirror plan, such as the owner's production plan, every route above returns `409 ynab_mirror_plan` and changes nothing.

Owners and editors may call these routes; the default-plan API token is also accepted. Creates return `201`, updates and deletes `200`. Each response carries the `category_group` (with its live `categories`) or the `category`, plus `server_knowledge`. Every write moves `server_knowledge`, so clients revalidate cached categories.

Rules:

- Ids are chosen by the client and must be 1–128 letters, digits, dots, underscores, colons or hyphens. Without an id, the server derives a stable one from the `Idempotency-Key`, or generates one. An id that already exists anywhere on the server returns `409 conflict`.
- Names are trimmed and must be 1–100 visible characters. Unknown fields return `400`.
- `category_group_id` must name a live group in the same plan, otherwise `400`. A missing category or group in the path returns `404`.
- Internal groups and categories (YNAB's bookkeeping rows, flagged `internal`) are read-only, and new categories cannot be added to an internal group.
- `DELETE` is a soft delete (`deleted: true`). It returns `409 category_in_use` while a live transaction, split line, schedule or schedule split still names the category.
- Send an `Idempotency-Key` (the rules under [Scheduled transactions](#scheduled-transactions) apply). An exact retry replays the result; reusing the key for a different request returns `409 conflict`.

The write repeats every check inside the guarded write batch, so a concurrent change aborts the whole write.

### Budgeting (removed)

Halation has no budgeting. The YNAB month routes (`GET /v1/plans/{plan_id}/months/{month}`, `PATCH …/months/{month}/categories/{category_id}` for assignments and targets, and `GET …/months/{month}/transactions`) and the money-movement routes now return `404`.

The YNAB importer still mirrors months, month categories and money movements into `ynab_raw_objects`, which is provenance only: nothing that serves schedules or gates category edits reads it. The importer records a plan that carried months in `plans.ynab_sourced`. Migration 0020 dropped the tables behind the old overlays (`plan_month_assignments`, `plan_month_category_targets`) and the materialised `ynab_source_month_activity` baseline.

### Scheduled transactions

`GET /v1/plans/{plan_id}/scheduled_transactions`

`GET /v1/plans/{plan_id}/scheduled_transactions/{scheduled_transaction_id}`

`GET /v1/plans/{plan_id}/scheduled_subtransactions`

Every schedule, imported or created here, is a row in `scheduled_transaction_edits` (with its lines in `scheduled_subtransaction_edits`), and the collection reads only those tables. An imported schedule is stored with `origin = ynab-overlay` and its payload exactly as YNAB sent it; a delete hides it with a tombstone. The importer adds a schedule only when none with that ID exists, so a later import never overwrites a local change. Migration `0019` copied the schedules imported before that. The source rows in `ynab_raw_objects` are not read or changed by schedule requests.

Create, update, or delete an effective schedule with:

- `POST /v1/plans/{plan_id}/scheduled_transactions`
- `PATCH /v1/plans/{plan_id}/scheduled_transactions/{scheduled_transaction_id}`
- `PUT /v1/plans/{plan_id}/scheduled_transactions/{scheduled_transaction_id}`
- `DELETE /v1/plans/{plan_id}/scheduled_transactions/{scheduled_transaction_id}`

The write envelope is `{ "scheduled_transaction": { ... } }`. `PUT` behaves exactly like `PATCH`: fields left out keep their stored values. Create requires `account_id`, `date_first`, `frequency`, and an integer-milliunit `amount`; `date_next` defaults to `date_first`. Writable fields are `account_id`, `date_first`, `date_next`, `frequency`, `amount`, `payee_id`, `category_id`, `transfer_account_id`, `memo`, `flag_color`, and `subtransactions`. IDs are immutable. References must belong to the same plan and not be deleted. `date_next` cannot precede `date_first`.

Supported frequencies are `never`, `daily`, `weekly`, `everyOtherWeek`, `twiceAMonth`, `every4Weeks`, `monthly`, `everyOtherMonth`, `every3Months`, `every4Months`, `twiceAYear`, `yearly`, and `everyOtherYear`.

Supplying `subtransactions` replaces the complete split. It must be empty or contain at least two lines, line amounts must sum to the parent amount, and a split parent cannot have a `category_id`. Payee, category, and transfer-account references on split lines receive the same ownership validation as the parent.

Clients should send an `Idempotency-Key` on every schedule mutation. It must contain 8–128 ASCII letters, digits, dots, underscores, colons, or hyphens. An exact retry replays the original result without another version or audit event; reuse for a different request returns `409 conflict`. Create returns `201`; update and delete return `200`. Every response includes the effective `scheduled_transaction`, its `subtransactions`, and `server_knowledge`. Delete returns a tombstone with `deleted: true`.

Enter one occurrence immediately with `POST /v1/plans/{plan_id}/scheduled_transactions/{scheduled_transaction_id}/materialize`. The request requires an `Idempotency-Key` and body `{ "occurrence_date": "2026-08-24", "date": "2026-08-20" }`. Only an owner or the default-plan API token may call it; editors get `403 forbidden`. `occurrence_date` must be the current `date_next`; `date` is the register date and may be the client's local today for YNAB-style Enter Now. Response data contains `transaction`, the advanced `scheduled_transaction`, `occurrence_date`, `entered_date`, `completed`, `replayed`, and `server_knowledge`. A one-off (`never`) schedule returns its deleted tombstone and `completed: true`.

An owner or the default-plan API token can explicitly catch up all due schedules with `POST /v1/plans/{plan_id}/scheduled_transactions/materialize`. It requires an `Idempotency-Key` and body `{ "through_date": "2026-08-24" }`; an optional `maximum` (integer 1 to 5000, default 5000) lowers the safety limit. It does not cap what is entered: a request with more due occurrences than the limit returns `400 bad_request` and enters nothing, and one with exactly that many is refused too when the plan has further schedules to check. Response data contains `through_date`, `occurrences`, `skipped_closed_schedule_ids`, and `server_knowledge`. The action preflights the complete batch, enters every missed recurrence, leaves schedules in closed accounts untouched, and has a 5,000-occurrence safety limit.

Materialised transactions use deterministic occurrence IDs and immutable receipts, so retries do not duplicate register rows. They are unapproved and uncleared except in cash accounts, where they are cleared. Parent and split transfers create paired ledger legs; each leg's cleared state follows its own account type. Month recurrences retain the original day anchor, including returning to the 31st after a shorter month; twice-monthly schedules use the chosen day and a second date exactly 15 days later. Schedule advancement uses a compare-and-set snapshot and never overwrites a concurrent user edit.

The owner's production Worker invokes a separate, private automatic materialiser at `16:05 UTC` each day (`00:05 Asia/Singapore`); the self-hosting template runs it hourly, at five past. It is not the owner bulk route: each invocation is capped at 25 occurrences, takes one stable-order due occurrence per schedule before starting another round, re-reads the schedule before entry, and continues past an invalid schedule. Its count-only Worker log reports occurrence, closed-skip, failure, and remaining-work counts; no schedule or transaction payloads are logged. A retry uses deterministic daily and per-occurrence seeds and never duplicates already committed rows. Preview has no cron, so it remains an explicit verification environment. The Worker cron is Halation-only and never reads a YNAB token or starts a YNAB sync.

### Card payment terms and payments due

A card's payment terms say when its statement is generated and how long until payment is due. Terms belong to the plan, so every member and local mode see the same ones, and they travel in [plan snapshots](#plan-snapshots). Only `creditCard` and `lineOfCredit` accounts can have terms.

- `GET /v1/plans/{plan_id}/card_payment_terms` lists every card's terms: `{ "card_payment_terms": [ … ], "server_knowledge": 41 }`.
- `GET /v1/plans/{plan_id}/accounts/{account_id}/card_payment_terms` returns one card's terms as `{ "card_payment_terms": { … }, "server_knowledge": 41 }`, or `404` when the card has none.
- `PUT /v1/plans/{plan_id}/accounts/{account_id}/card_payment_terms` replaces them.
- `DELETE /v1/plans/{plan_id}/accounts/{account_id}/card_payment_terms` removes them and returns the removed terms, or `404` when there were none.

Reads are open to owners, editors and viewers; writes need an owner or editor, and the default-plan API token (which local mode uses) is accepted for both. The PUT body is:

```json
{
  "card_payment_terms": {
    "statement_day": 3,
    "due_gap_days": 25,
    "due_weekend_rule": "next",
    "default_funding_account_id": "acct_everyday",
    "default_amount_rule": "statement",
    "default_amount_milli": null,
    "minimum_floor_milli": 50000,
    "minimum_rate_bp": 300,
    "pay_days_before_due": 2,
    "lead_days": 7,
    "delivery_hour": 8,
    "enabled": true
  }
}
```

| Field | Rule | Default |
|---|---|---|
| `statement_day` | required, 1 to 31; a day past the month's end means its last day | |
| `due_gap_days` | 1 to 60 calendar days from statement date to due date | 25 |
| `due_weekend_rule` | `next` or `previous`: which way a due date on a Saturday or Sunday moves | `next` |
| `default_funding_account_id` | a live account in the same plan other than the card, or `null` | `null` |
| `default_amount_rule` | `statement`, `minimum` or `fixed` | `statement` |
| `default_amount_milli` | positive milliunits or `null`; required when the rule is `fixed` | `null` |
| `minimum_floor_milli` | 0 or more milliunits | 50000 |
| `minimum_rate_bp` | 0 to 10000 basis points of the statement balance | 300 |
| `pay_days_before_due` | 0 to 10 working days | 2 |
| `lead_days` | 0 to 30 days before the due date for the main reminder | 7 |
| `delivery_hour` | 0 to 23, the phone's local hour for reminders | 8 |
| `enabled` | `true` or `false` | `true` |

Responses also carry the card's `account_id` and `created_at`, when the card's terms were first saved (ISO 8601, UTC, for example `"2026-10-18T12:01:48Z"`). The server sets it on the first PUT and keeps it on later ones; a PUT body may send it back and it is ignored.

PUT replaces the whole row: an omitted field takes its default, not its stored value. `account_id` may be sent and must match the path. Unknown fields, a missing or deleted card (`404`), a non-card account, or a funding account outside the plan return `400`. Send an `Idempotency-Key` (the schedule rules above apply): an exact retry replays, and reusing the key for a different request returns `409 conflict`. Every write moves `server_knowledge`. D1 writes are guarded batches that re-check the card and funding account inside the batch.

`GET /v1/plans/{plan_id}/card_payments?as_of=2026-10-18` returns the derived view. `as_of` is optional and defaults to today in the plan's time zone (its `time_zone` setting, else `HOWMUCH_TIME_ZONE` on the Worker; the configured zone in local mode). Viewers may read it. Nothing is stored; every number is computed by `apps/api/src/card-payments.ts`.

```json
{
  "data": {
    "as_of": "2026-10-18",
    "cycles": [
      {
        "account_id": "acct_card_a",
        "cycle": "current",
        "statement_date": "2026-10-03",
        "due_date": "2026-10-28",
        "last_safe_pay_date": "2026-10-26",
        "default_pay_date": "2026-10-26",
        "window_start": "2026-10-04",
        "window_end": "2026-11-03",
        "statement_balance": 1234560,
        "minimum_due": 50000,
        "current_balance": 1400000,
        "coverage": { "state": "unscheduled" },
        "previous_unpaid": null
      }
    ],
    "server_knowledge": 41
  }
}
```

`cycles` holds the current and the next cycle of every enabled card whose account is live, open and still a card, ordered by due date. The rules:

- **Payment window.** Windows follow each other without gaps or overlap. A cycle's window ends on the later of its next statement date and its own due date (`window_end`), and the next cycle's window starts the day after (`window_start`). A payment dated on a statement day therefore pays the previous statement, and when the gap is longer than the month (statement day 1, gap 28 in February) the cycle keeps its window until its due date.
- **Cycle.** The current cycle is the one with the latest statement date on or before `as_of`, unless the cycle before it is not yet past its due date, in which case that earlier cycle stays current until its due date. `next` is the cycle after the current one.
- **Dates.** `due_date` is the statement date plus `due_gap_days`, moved to the next (or previous) working day if it lands on a weekend. Saturdays and Sundays are the only non-working days for now; public holidays are not applied yet. `last_safe_pay_date` is `pay_days_before_due` working days before the due date. `default_pay_date` is the last safe day, or `as_of` once that has passed or while the cycle is overdue, always kept inside the window.
- **Amounts** are positive when owed. `statement_balance` is what the register says was owed at the end of the statement date (opening balance plus live rows dated on or before it, negated), so it is an estimate to check against the real statement. For the next cycle it is a projection: what has been recorded so far, less payments still waiting as schedules into the card dated on or before its statement date. Zero or negative means nothing is due. `minimum_due` is the higher of `minimum_floor_milli` and `minimum_rate_bp` of the statement balance (rounded up to a cent), capped at the statement balance, and `0` when nothing is due. `current_balance` is the amount owed now (the account balance negated).
- **Coverage.** A payment is a transfer into the card dated in the window. The states, best first:
  - `paid` `{ transaction_id, amount, date }`: approved or cleared payments add up to at least `minimum_due` (`amount` is their sum, `transaction_id` and `date` the latest).
  - `posted` `{ transaction_id, approved: false, amount, date }`: counting unapproved, uncleared payments too, they reach `minimum_due` (typically a materialised schedule waiting for approval).
  - `scheduled` `{ scheduled_transaction_id, pay_date, amount, funding_account_id }`: a schedule moving money into the card (a `never` one-off or any recurrence, split schedules excluded) has an occurrence in the window; `pay_date` is the first one.
  - `settled` `{}`: nothing is owed on the card now (`current_balance` is zero or less), for example after a payment entered as a plain inflow rather than a transfer. It replaces `partial`, `overdue` and `unscheduled`. Payees are never used to guess payments.
  - `overdue` `{ since, paid_amount }`: a due date on or after the day the terms were created has passed with a positive statement balance and no payment reaching the minimum. `since` is the missed due date and `paid_amount` what was paid in this cycle's window. When the previous statement is overdue and the current cycle is not paid, posted or settled, the current cycle carries it: `previous_unpaid` is `{ statement_date, due_date, statement_balance, minimum_due }` of that statement, and an otherwise uncovered current cycle is `overdue` with `since` set to the previous due date. A current cycle that is `scheduled` keeps that state and still reports `previous_unpaid`. For this carry-over decision only, every inflow into the card counts, not just transfers: the previous statement is not carried when inflows (transfers or plain positive amounts, never judged by payee) dated in its window reach its minimum, and the carry clears once inflows in the current window, dated after the previous due date, reach the previous `minimum_due` (a late payment). The previous cycle's own coverage rules are unchanged.
  - `partial` `{ transaction_id, date, paid_amount, remaining_amount }`: payments in the window, but less than `minimum_due`, before the due date. `remaining_amount` is `statement_balance - paid_amount`, floored at zero.
  - `unscheduled` `{}`: nothing yet.

  `paid`, `posted`, `scheduled` and `settled` count as covered; `partial`, `overdue` and `unscheduled` do not, so reminders continue. A due date before the terms were created (in the plan's time zone) is never overdue, so setting up a card does not report old statements as missed. `previous_unpaid` is always `null` on the next cycle.

### Imported read-only collections

`GET /v1/plans/{plan_id}/payee_locations` returns exact objects from the imported YNAB mirror. It has no Halation mutation endpoint yet.

### Transactions

List:

`GET /v1/plans/{plan_id}/transactions`

Supported query parameters:

- `since_date`
- `until_date`
- `type`: `unapproved`, `approved`, `uncategorized`, `needs_confirmation`
  (rows whose amount is still to be confirmed; see [To confirm](#to-confirm)),
  `to_claim` or `claimed` (see [To claim](#to-claim))
- `last_knowledge_of_server`
- `limit` — whole number from 1 to 250; defaults to 100
- `offset` — zero-based whole-number offset; defaults to 0
- `q` — optional free-text needle, 1–200 characters after trimming. A row
  matches when `q` is a case-insensitive substring of its payee, memo,
  category or account name, or of any split line’s payee, memo or category;
  or when `q` parses as a money amount at the typed precision. `142` matches
  142.00–142.99; `142.30` and `$142.30` match 142.30. A leading `-` restricts
  to outflows, `+` to inflows. `q` composes with every other filter by AND.
  Page size, ordering, `has_more` and `next_offset` are unchanged. Omit `q`
  for the unfiltered register page.

Transaction lists are always bounded, including the account, payee and
category-scoped variants. Results are ordered newest first by date, creation
time, and transaction ID. The response retains the `transactions` array and
adds `has_more` plus `next_offset` (an integer or `null`) so clients can load
older pages without requesting an unbounded ledger.

When `last_knowledge_of_server` is provided, the transaction list returns transactions changed since that knowledge value, including deleted rows so incremental clients can tombstone local copies.

Scoped lists:

- `GET /v1/plans/{plan_id}/accounts/{account_id}/transactions`
- `GET /v1/plans/{plan_id}/payees/{payee_id}/transactions`
- `GET /v1/plans/{plan_id}/categories/{category_id}/transactions`

Unapproved count:

`GET /v1/plans/{plan_id}/transactions/unapproved_count`

`GET /v1/plans/{plan_id}/accounts/{account_id}/transactions/unapproved_count`

Returns `{ "data": { "count": 12, "server_knowledge": 4821 } }`. `count` is the
number of live, unapproved transactions in scope — the same rows
`?type=unapproved` lists, counted rather than returned. `since_date` and
`until_date` narrow it exactly as they narrow the list, and the account-scoped
path narrows it to one account, so a badge drawn from this endpoint always
agrees with the queue the user then opens. `limit`, `offset`, `q` and
`last_knowledge_of_server` do not apply — this is always a count of live rows.

The count and `server_knowledge` are read in one batch, so the number is always
labelled with the knowledge value it was counted at. Clients show the "New"
badge from this and load the queue rows only when the approval flow is opened,
instead of paging the whole queue before the register is usable.

To-confirm count:

`GET /v1/plans/{plan_id}/transactions/needs_confirmation_count`

`GET /v1/plans/{plan_id}/accounts/{account_id}/transactions/needs_confirmation_count`

Same shape and rules as the unapproved count, over the rows
`?type=needs_confirmation` lists.

To-claim count:

`GET /v1/plans/{plan_id}/transactions/to_claim_count`

`GET /v1/plans/{plan_id}/accounts/{account_id}/transactions/to_claim_count`

Same shape and rules again, over the rows `?type=to_claim` lists.

Bulk import:

`POST /v1/plans/{plan_id}/transactions/import`

Request body:

```json
{
  "transactions": [
    {
      "account_id": "account-id",
      "date": "2026-06-10",
      "amount": -12340,
      "payee_name": "Merchant",
      "import_id": "source-unique-id"
    }
  ]
}
```

Response fields:

- `transaction_ids`
- `duplicate_import_ids`
- `duplicate_transaction_ids`
- `server_knowledge`

Returns `201`. Unlike create, the array has no item limit and may be empty. A
row carrying the `id` of an existing transaction replaces that transaction,
but only when the duplicate rule under Create below does not match it first: a
row that matches by `import_id` or by the fuzzy match is skipped and nothing
is changed, even when it carries an `id`.

Create:

`POST /v1/plans/{plan_id}/transactions`

The body is `{ "transaction": { ... } }` or `{ "transactions": [ ... ] }`, not both.
A `transactions` array may contain at most 100 items. An empty array is `400`.
Many-create returns `201` with `transaction_ids`, `transactions`,
`duplicate_import_ids`, and `server_knowledge`. An item whose `import_id`
already exists on that account is listed in `duplicate_import_ids` and is
not inserted. The matching existing id still appears in `transaction_ids`.
Items are written one at a time, not as one atomic batch: an item that fails
when written, such as one that repeats an existing `id`, fails the request,
but the items before it stay committed. Send an `import_id` on every item so
that retrying the whole array is safe.

Minimum create body:

```json
{
  "transaction": {
    "account_id": "account-id",
    "date": "2026-06-10",
    "amount": -12340,
    "payee_id": null,
    "payee_name": "Merchant",
    "category_id": null,
    "memo": "source note",
    "flag_color": "yellow"
  }
}
```

A single create returns `201` with `transaction`, `transaction_ids` and `server_knowledge`. If the request includes an `import_id` that already exists on that account, the API returns the existing transaction rather than creating a duplicate: `200` with `transaction`, `transaction_ids`, `duplicate_import_ids` and `server_knowledge`. This check comes first, so a create that repeats both an existing `id` and that row's `import_id` gets this `200`, not the `400` for a repeated `id`. A new `import_id` never matches an existing row on a single create, even when account, date, amount, and payee match one: the row is inserted unless the create fails for another reason, such as an `id` that already exists (`400`). Bulk `POST /transactions/import` checks `import_id` on the account first and then still fuzzy-matches: the same account, date and amount, plus the first of `payee_id`, `payee_name` (ignoring the case of ASCII letters only, so `école` does not match `École`), `memo` or `category_id` that the row carries. A row with none of those four never fuzzy-matches. A fuzzy-matched row is not inserted even when its `import_id` is new: its `import_id` is listed in `duplicate_import_ids` and the existing row's id in `duplicate_transaction_ids`. So retrying an OpenClaw or iOS write with the same `import_id` is safe, and a single create never collapses two identical same-day captures, but a bulk import can.

Collection update:

`PATCH /v1/plans/{plan_id}/transactions`

```json
{
  "transactions": [
    { "id": "txn-1", "claim_status": "claimed", "claimed_on": "2026-01-02" },
    { "import_id": "source-unique-id", "approved": true }
  ]
}
```

Each item must include `id` or `import_id`. If both are present, `id` is the
lookup and `import_id` is ignored. `import_id` never changes the stored import
id. Collection PATCH ignores `deleted`. Use `DELETE` to tombstone a row. The
`import_id` lookup searches the whole plan, while import ids are unique only
per account, so a live `import_id` that matches more than one row is `400`;
use `id` for those rows. The array may contain at
most 100 items. An empty array is `400`. A missing target is `404`
and none of the batch is applied. The response is `200` with
`transaction_ids`, `transactions`, `duplicate_import_ids` (always empty here)
and `server_knowledge`.

Bulk cleared and bulk delete:

- `POST /v1/plans/{plan_id}/transactions/cleared`
- `POST /v1/plans/{plan_id}/transactions/delete`

These are bounded commands of at most 100 items, for register bulk actions that
must keep the single-row guards. They are deliberately **not** all-or-nothing:
D1 commits each row as its own guarded command, so a command can stop partway.
The response is `200` with an ordered `outcomes` array — one entry per requested
row, in request order — plus `applied_count`, `conflict_count`,
`already_removed_count`, `unresolved_count`, `unattempted_count`, and
`server_knowledge`. Duplicate ids are rejected with `400` before anything is
written, because a repeated id would apply twice in one command and report a
second, misleading outcome.

```json
{
  "transactions": [
    { "id": "txn-1", "expected_cleared": "uncleared", "cleared": "cleared" }
  ]
}
```

Cleared items each repeat the single-item body plus `id`, so every row keeps its
own `expected_cleared` compare-and-set and its own reconciled-state protection.
Delete items are `{ "id": "...", "expected_approved": false }`; the guard is
optional and never inferred. A transfer leg or split node still cascades to its
linked side, exactly as the single-row routes do.

Outcome statuses are:

- `applied` — the server confirmed this row's own write. This is the only status
  that counts as work the command did.
- `conflict` — an expected-state precondition failed. This item's write was not
  applied, and the command continues to the next item.
- `already_removed` — the row was already gone when this item was reached. This
  is an observation, not an attribution: a transfer pair this command cascaded
  to, a row another client deleted, and an id that never existed all look the
  same here, so the command never claims it removed the row and never counts it
  as its own work. An item whose own command conflicted and that a later sibling
  delete then cascaded over stays `conflict`; a sound cascade report would
  require the owning command to return the ids it actually committed.
- `unresolved` — an infrastructure or ambiguous failure. The write may or may
  not have landed; the command stops here and the caller must refetch. Nothing
  is replayed, and the detail is a generic message rather than raw
  infrastructure text.
- `unattempted` — never sent, because the command stopped at an earlier failure.

The collection PATCH remains the route for bulk categorisation and approval. It
has no per-item outcomes, so a client that chunks it must treat a failed chunk
as uncertain rather than assuming it applied cleanly, and must read the returned
rows back — a `200` does not by itself mean the requested category survived the
server's normalisation. The web client reports a category mismatch as a local
`conflict` outcome (for example, when a row has become a split parent or
transfer). This is derived from the returned category, not a server-provided
PATCH outcome or a guarantee that the row was left unchanged.

Individual transaction:

- `GET /v1/plans/{plan_id}/transactions/{transaction_id}`
- `PUT /v1/plans/{plan_id}/transactions/{transaction_id}`
- `PATCH /v1/plans/{plan_id}/transactions/{transaction_id}`
- `DELETE /v1/plans/{plan_id}/transactions/{transaction_id}`

`PUT` behaves like `PATCH`: fields left out keep their stored values. Both
ignore `deleted` and `import_id`.

The register's cleared-state toggle uses
`PATCH /v1/plans/{plan_id}/transactions/{transaction_id}/cleared` with a body
such as `{ "expected_cleared": "uncleared", "cleared": "cleared" }`. Both
values must be `uncleared` or `cleared`. The update changes only that ledger
side, including for transfers, and returns `409 transaction_state_conflict` if
the live state no longer matches `expected_cleared`. Reconciled transactions
cannot be changed back through either update route.

Review clients reject new rows with
`DELETE /v1/plans/{plan_id}/transactions/{transaction_id}?expected_approved=false`.
The delete is atomic and returns `409 transaction_state_conflict` if another
client approved the transaction after it was loaded. Omitting the query
parameter retains the ordinary unconditional delete behavior.

Updatable fields:

- `account_id` (moves the row to another account)
- `date`
- `amount`
- `payee_id`
- `payee_name`
- `category_id`
- `memo`
- `cleared`
- `approved`
- `flag_color`
- `flag_name`
- `needs_confirmation`
- `claim_status`
- `claimed_on`
- `transfer_account_id` (on a row that is not a transfer, makes it one when
  the row has no `payee_id` or the same request sets `payee_id` to `null`. On
  a row that is already a transfer it is ignored. To point a transfer at
  another account, send that account's `transfer_payee_id` as `payee_id`.
  Do not send `payee_id: null` to an existing transfer: with or without
  `transfer_account_id`, that deletes the other side and leaves the row an
  ordinary transaction, and no new transfer is made)
- `matched_transaction_id`
- `import_payee_name`
- `import_payee_name_original`
- `subtransactions` (replaces the whole split)

#### To confirm

`needs_confirmation` is a boolean on every transaction. `true` means the
amount in the plan currency is an estimate that still has to be checked
against the statement. It is HowMuch's own field, not part of the YNAB API:
YNAB clients can ignore it, and an omitted or `null` value on create means
`false`. The web and iOS apps show these rows with an amber ≈ before the
amount and list them under "to confirm".

Guidance for MCP servers, agents and scripts that add transactions:

- Set `needs_confirmation: true` when you cannot know the exact amount the
  account will be charged. Typical cases: a foreign-currency purchase
  converted at an estimated rate, a hold or pre-authorisation (hotels, fuel,
  car hire), a bill whose tip, service charge or surcharge is still pending,
  and an amount read from a photo or email you are not sure of.
- Leave it `false` (or omit it) when the amount is exact, for example a
  plan-currency card purchase or a figure copied from the statement itself.
- Put what you do know in the memo so the user can check it later, such as
  `JPY 4,900 at ~0.0086`. There are no separate foreign-amount fields.
- It is not a review flag. A row the user has not looked at yet is
  `approved: false`; flags (`flag_color`) carry reward subcategories. Do not
  use either to mean "estimated", and do not use `needs_confirmation` to mean
  "please review".
- It is independent of [To claim](#to-claim). A row can be both. Never use
  `claim_status` or a `TODO` memo to mean "check this later": that files the
  row as a receipt to claim. Use `needs_confirmation` for estimates.

Confirming:

- Set it back with a plain update, for example
  `PATCH /v1/plans/{plan_id}/transactions/{transaction_id}` with
  `{ "transaction": { "needs_confirmation": false } }`, usually together with
  the corrected `amount`.
- Clearing confirms. Moving a row from `uncleared` to `cleared` or
  `reconciled` (the cleared toggle, the bulk cleared command, or an update
  that sets `cleared`) sets `needs_confirmation` to `false`, because ticking
  a row off against the statement is the check. An update that sets
  `needs_confirmation` explicitly keeps that value. Reconciling an account
  also confirms every row it reconciles.
- Editing the amount alone keeps the marker, so an early correction to a
  better estimate does not hide the row.

Each side of a transfer, and the linked side of a split-line transfer, keeps
its own `needs_confirmation`, like `cleared` and flags. Split lines have no
marker of their own; set it on the parent.

#### To claim

`claim_status` marks a spend to be claimed back, such as a work expense paid
on a personal card. It is `"to_claim"` until the claim is made, `"claimed"`
afterwards, and `null` for an ordinary row. `claimed_on` is the day it was
claimed (`YYYY-MM-DD`) or `null`; it is only kept while the row is
`claimed`. Both are HowMuch fields, not part of the YNAB API. The web and iOS
apps show a To claim or Claimed mark before the amount on these rows and can
list them on their own.

- Set `claim_status: "to_claim"` when the user says a spend is to be claimed
  or reimbursed. The claims tool lists those rows, and sets
  `claim_status: "claimed"` with `claimed_on` once it has billed them.
- Moving back to `"to_claim"` or `null` drops `claimed_on`. Clearing,
  reconciling and amount edits never change the claim.
- A transfer holds one claim, as it holds one memo: writing it on either side
  sets both, and the claims tool lists the outflow side. The other side of a
  transfer made from a split line keeps its own. Split lines have none; set
  it on the parent.

Memo words from older clients: before these fields existed, clients marked a
claim in the memo. The API still accepts those words at the start of a
transaction memo on create and update (and in a schedule's memo, on each
occurrence it enters) and turns them into fields, removing
them from the stored memo:

| Memo starts with | Becomes |
| --- | --- |
| `TODO`, then `:`, a space or the end | `claim_status: "to_claim"` |
| `CLAIMED - 2026-01-02:`, `CLAIMED:` or `CLAIMED` | `claim_status: "claimed"`, `claimed_on` the day; without a day, the day a claimed row already has, otherwise `null` |
| `TOCHECK` | `needs_confirmation: true` |

A word counts when it is in capitals, as above, or when it is followed by a
colon in any case (`todo: Taxi`). Ordinary prose such as `Todo list app` or
`Claimed back from Sam` is left as it is.

Rows stored before these fields keep their words. An edit that sends a
row's stored memo back unchanged (a client saving another field) leaves the
words in place; only a new or changed memo, or a write that also sends a
follow-up field, is converted. Clients and the claims tool therefore read a
leading word on a row whose field is `null` as that follow-up. A memo that
is the stored one with a `TODO` word in front (a save from a client that
cached the row before it was marked claimed) does not reopen a claimed row,
and words in a memo sent back exactly as stored never change a claim the
field already holds.

So `{ "memo": "TODO: Client dinner" }` stores the memo `Client dinner` with
`claim_status: "to_claim"`. Several words can lead one memo (`TOCHECK TODO:
Hotel`); a word later in the memo is ordinary text. A field sent in the same
write wins over the word. Split-line memos and bulk bank imports
(`POST /transactions/import`) are stored as sent. New clients should send
the fields and not the words.

Transfers (YNAB semantics):

- Creating a transaction whose `payee_id` is another account's
  `transfer_payee_id` (or that carries a `transfer_account_id`) creates the
  mirrored transaction in the target account. Both sides link through
  `transfer_account_id`/`transfer_transaction_id` and use `Transfer : <account>`
  payees.
- Transfers between two on-budget accounts carry no category; transfers to a
  tracking account keep the category supplied on the on-budget side.
- Updating one side keeps the other in step (date, amount negated, memo).
  Changing the payee to a regular payee deletes the mirrored side; changing it
  to a different transfer payee moves the mirrored side to the new account.
- Deleting either side deletes both.
- `cleared`, flags and `needs_confirmation` stay per-side.

Splits:

- Create bodies may include `subtransactions` (each with `amount`,
  `category_id`, optional `payee_id`/`payee_name`/`memo`). Amounts must sum to
  the transaction amount or the API returns `400 bad_request`.
- Split parents carry no category of their own and report `category_name`
  `"Split"`.
- A subtransaction whose payee is a transfer payee creates a mirrored
  transaction in the target account, linked through the subtransaction's
  `transfer_transaction_id`. Deleting the split deletes the mirrored sides;
  removing a split line deletes its mirrored side.
- Patching other fields preserves existing subtransactions.

Validation errors use the YNAB shape with `"name": "bad_request"` and HTTP 400.

Transaction response fields:

- `id`
- `date`
- `amount`
- `memo`
- `cleared`
- `approved`
- `flag_color`
- `flag_name`
- `needs_confirmation`
- `claim_status`
- `claimed_on`
- `account_id`
- `account_name`
- `payee_id`
- `payee_name`
- `category_id`
- `category_name`
- `transfer_account_id`
- `transfer_transaction_id`
- `parent_transaction_id` (on the mirrored side of a split-line transfer, the split parent's id; otherwise `null`)
- `matched_transaction_id`
- `import_id`
- `import_payee_name`
- `import_payee_name_original`
- `deleted`
- `subtransactions`

### Export everything

`GET /v1/plans/{plan_id}/export`

`GET /v1/plans/{plan_id}/export/transactions.csv`

Owners and editors (and the default-plan API token) may export; viewers get `403`. Both responses are files, not `{ "data": … }` envelopes: they carry `Content-Disposition: attachment` (`halation-export-YYYY-MM-DD.json`, `halation-transactions-YYYY-MM-DD.csv`) and `Cache-Control: no-store`. Web **Settings → Export everything** and iOS **Settings → Export everything** download them.

The JSON archive (`format: "howmuch-export"`, `version: 1`) has:

- `exported_at`: ISO timestamp.
- `plan` and `settings`: as `GET /v1/plans/{plan_id}` and `GET /v1/plans/{plan_id}/settings` return them.
- `snapshot` and `server_knowledge`: exactly what `export_snapshot` returns (below).
- `account_preferences`: the caller's own account organisation, or `null` for the API token or when none was saved. Other members' preferences are not included.
- `rewards`: `cards` (the Rewards card set), `tracker_snapshot` (the stored Rewards Tracker import, or `null`), `imported_at`, `updated_at`. Both copies drop, at any depth, keys that look like credentials (`token`, `secret`, `password`, `mnemonic`, `credential`, `api key`, `private key`, `cloud sync`, `pat`, `authorization`) and cached YNAB data (`cachedData`), as the portable Rewards export does.

Passwords, sessions, API tokens and other users are never included. Because `import_snapshot` reads the `snapshot` key of its body, the archive file can be posted to it unchanged to restore the ledger into an empty plan. `import_snapshot` accepts at most 8 MiB, so when Rewards data pushes an archive past that, post `{ "snapshot": … }` with just the archive's `snapshot` instead. Preferences and Rewards cards are then restored through their own endpoints.

The CSV is UTF-8 with a byte-order mark and CRLF line endings, one row per live transaction, oldest first: `Date`, `Account`, `Payee`, `Category group`, `Category`, `Memo`, `Amount`, `Cleared`, `Approved`, `Flag`, `Transfer account`, `Transaction ID`, `Split of`, `To confirm` (`yes` or empty), `Claim` (`to claim`, `claimed` with its day, or empty). A split is written as one row per line, with the parent's id in `Split of` and no parent row, so the amounts sum to the ledger. `Amount` is a decimal in the plan currency's decimal places, widened to three when a milliunit would otherwise be lost. Text cells starting with `=`, `+`, `-`, `@`, tab or carriage return get a leading `'` so spreadsheets do not run them as formulas.

### Plan snapshots

A snapshot moves a whole ledger between installs, for example from a phone's local database to a self-hosted server.

`GET /v1/plans/{plan_id}/export_snapshot`

Owners and editors (and the default-plan API token) may export; viewers get `403`. The response is `{ "data": { "snapshot": { … }, "server_knowledge": 12 } }`. All reads come from one consistent batch.

`POST /v1/plans/{plan_id}/import_snapshot`

```http
POST /v1/plans/{plan_id}/import_snapshot
Idempotency-Key: <stable-client-key>
Content-Type: application/json

{ "snapshot": { "format": "howmuch-plan-snapshot", "version": 1, … } }
```

Only an owner (or the default-plan API token) may import, and an `Idempotency-Key` is required. The response is `201` with `imported` (row counts per section), `replayed`, and `server_knowledge`. An exact retry replays and writes nothing; the same key with a different snapshot returns `409 conflict`.

Snapshot format, version 1. Every section may be omitted; each is an array except `rewards`, which is an object. Amounts are integer milliunits, dates `YYYY-MM-DD`, and ids follow the category id rules above.

- `category_groups`: `id`, `name`, `hidden`, `internal`, `deleted`
- `categories`: `id`, `category_group_id`, `name`, `hidden`, `internal`, `deleted`
- `payees`: `id`, `name`, `transfer_account_id`, `deleted`
- `accounts`: `id`, `name`, `icon`, `type`, `on_budget`, `closed`, `opening_balance`, `transfer_payee_id`
- `transactions`: `id`, `account_id`, `date`, `amount`, `memo`, `cleared`, `approved`, `flag_color`, `flag_name`, `needs_confirmation`, `claim_status`, `claimed_on`, `payee_id`, `payee_name`, `category_id`, `transfer_account_id`, `transfer_transaction_id`, `matched_transaction_id`, `import_id`, `import_payee_name`, `import_payee_name_original`, `subtransactions` (`id`, `amount`, `memo`, `payee_id`, `payee_name`, `category_id`, `transfer_account_id`, `transfer_transaction_id`)
- `scheduled_transactions`: `id`, `account_id`, `date_first`, `date_next`, `frequency`, `amount`, `memo`, `flag_color`, `payee_id`, `category_id`, `transfer_account_id`, `subtransactions` (`id`, `amount`, `memo`, `payee_id`, `category_id`, `transfer_account_id`)
- `card_payment_terms`: the [card payment terms](#card-payment-terms-and-payments-due) fields, one entry per card account. Each `account_id` must be a `creditCard` or `lineOfCredit` account in the snapshot and `default_funding_account_id`, when set, another account in the snapshot; the field rules of the PUT apply. `created_at` is exported and, when present on import, kept (any `YYYY-MM-DDTHH:MM:SSZ` value); without it the import time is used. Export writes this section only when the plan has terms, so a snapshot without card terms is still accepted by a server that predates the section; terms for a deleted card are left out and a deleted funding account is exported as `null`.
- `rewards`: an object with `cards` (the Rewards cards, each as the Rewards routes store it) and `settings` (the Rewards settings object). Each card needs an `id`, a `name` and a `ynabAccountId` naming an account in the snapshot, at most one card per account; `issuer`, when set, is a string and `type`, when set, is `cashback` or `miles`. Every other card field travels as it is. Keys that look like credentials are dropped at any depth, as the [Export everything](#export-everything) archive does. Export writes this section only when the plan has a live card on a live account or saved settings, so a snapshot without it is still accepted by a server that predates it. Import replaces Rewards settings the empty plan already had, and the response's `imported` counts gain `rewards_cards`.

`payee_name` (optional, at most 500 characters) is the free-text payee of a row or split line that has no payee row. Export sets it only when `payee_id` is null; import ignores it when `payee_id` is set and takes the name from that payee, as reads do. It was added without a version bump: the parser rejects unknown top-level sections but not unknown fields inside a row, so a server that predates it accepts a snapshot carrying it and simply drops the name, as before.

Export writes live accounts, transactions and schedules, and every group, category and payee (tombstones included, because live transactions may still name them). An account's `opening_balance` is exported as the value that reproduces its displayed balance from its live transactions. Budgeting data, YNAB raw objects, account preferences (per user) and the rest of a Rewards Tracker import (its rules, tag mappings, theme groups and hidden cards, which nothing reads) are not included; set preferences through their own endpoint after importing. The iPhone app carries its own account arrangement to the server when a local ledger moves there. The [Export everything](#export-everything) archive carries the caller's preferences alongside the snapshot. Some derived or server-side state is also not carried:

- `last_reconciled_date` on an account comes from the reconciliation history, which is not exported. After import it is the date of the latest reconciled transaction, which is earlier than the original when the last statement date fell after that transaction.
- `direct_import_linked` and `direct_import_in_error` are YNAB bank-link flags; imported accounts read `false`.
- Imported transactions are stamped `source_kind: snapshot-import` with no `source_ref`. A materialised schedule occurrence therefore loses its link to the schedule, so replaying an already-entered occurrence on the new server is refused rather than replayed. The schedule's `date_next` travels, so future occurrences are unaffected.

Import rules:

- The plan must be native (`409 ynab_mirror_plan` otherwise) and empty, as a freshly created plan is: no live accounts, transactions, schedules, payees, or non-internal categories or category groups. Anything else returns `409 plan_not_empty`. Internal groups and categories may already exist.
- Every reference must resolve inside the snapshot: groups, categories, payees, accounts, transfer accounts, and transfer links to a transaction or split line. Split lines must sum to their parent, which then has no category. Schedules may only name live payees and categories. Violations return `400` and write nothing.
- Transfer links must be two-sided, as the server writes them. A row with `transfer_transaction_id` must also set `transfer_account_id`, and its counterpart must link back to it, sit in that account, carry the negated amount, and name the row's account as its own `transfer_account_id`. A split line's counterpart is a top-level transaction, never another split line. A `transfer_account_id` without a `transfer_transaction_id` (a one-sided transfer) is allowed.
- A top-level key other than `format`, `version`, `exported_at` and the sections above (for example `month_assignments`) returns `400`, so nothing is dropped silently. `deleted: true` transactions, split lines and schedules are skipped; an account with `deleted: true` returns `400`.
- `needs_confirmation`, `claim_status` and `claimed_on` on a transaction are optional on import: absent means not to confirm and no claim. `claimed_on` is exported as `null` unless `claim_status` is `claimed`.
- `on_budget` defaults from `type`. An account without a transfer payee gets a `Transfer : <name>` payee with an id stable for that plan and account. Balances are recomputed from `opening_balance` and the imported transactions.
- An id that already exists anywhere on the server returns `409 conflict`, and nothing is imported.
- The request body is limited to 8 MiB (`413 payload_too_large`). Imports are meant for device-sized ledgers. A very large ledger (tens of thousands of transactions) should be loaded with the offline bootstrap procedure in [Restoring or bulk-loading D1 data](deployment.md#restoring-or-bulk-loading-d1-data) instead.

The import is one atomic write. Each table's rows are bound as JSON chunks of at most 512 KiB and expanded in SQL with `json_each`, so the statement count grows with the snapshot's size in bytes, not its row count. It is one guarded batch that re-checks emptiness and the native-plan rule inside the batch. A failure leaves the plan exactly as it was, never partly imported.

## Native Endpoints

Unless a route names the plan in its path, the `/api` routes below act on the plan named by the `plan_id` query parameter, defaulting to `HOWMUCH_DEFAULT_PLAN_ID`. Quick entry, the imports and the Rewards writes also accept `plan_id` in the JSON body, which wins. `POST /api/import/rewards-tracker` is stricter: it checks write access to the query or default plan before it reads the body, and then to the body's plan, so name the target plan in the query as well. A caller with no access to that plan gets `404 resource_not_found`; a viewer gets `403 forbidden` on writes.

`GET /health` returns `{ "ok": true }` without credentials and without the `data` wrapper.

### Changing plan formats

`PATCH /api/plans/{plan_id}/settings` with any of `currency_format`, `date_format` and `time_zone`. Each is validated exactly as at setup (see `POST /api/auth/setup` above), so only `.` and `,` separators and the three date formats are accepted. An invalid value, or a body with none of them, returns `400 bad_request` and writes nothing; a valid field is not applied if another is invalid.

- Plan owners only: editors and viewers receive `403 forbidden`. The static `HOWMUCH_API_TOKEN` works only for `HOWMUCH_DEFAULT_PLAN_ID`; a personal API token acts with its user's role.
- Returns `{ "data": { "settings": ... } }` in the same shape as `GET /v1/plans/{plan_id}/settings`.
- The plan's `server_knowledge` increases and `last_modified_on` updates, so clients that validate cached plan data against them refetch.
- Changing the currency changes only how clients display amounts (symbol and decimal places). No stored value is converted.
- The three `date_format` values name an ordering: `DD/MM/YYYY` is day first (24 May 2026), `MM/DD/YYYY` is month first (May 24, 2026) and `YYYY-MM-DD` is year first (2026-05-24). The web app renders them that way. The iOS app always shows dates as 24 May 2026 and picks up a new currency on its next refresh.

### Reports

`GET /api/reports/spending-breakdown`

`GET /api/reports/income-vs-spending`

`GET /api/reports/income-vs-spending-groups`

`GET /api/reports/net-worth`

`GET /api/reports/age-of-money`

`GET /api/reports/rewards`

Rewards reads imported Rewards Tracker cards and the Halation ledger. It does not call YNAB. Spend and reward figures are currency units, not milliunits.

Rewards has two date modes:

- **No `from`:** each card's own current calendar, billing, promotional or anchored reward period, evaluated as of `to` (or today). `as_of` is clamped to today's **Asia/Singapore** date; future purchases never earn early.
- **With `from`:** historical attribution from that date through `to` (or today). Calculations retain the complete history within each actual reward period before attributing rewards to the selected transactions. A range boundary does not reset caps, minimums or spending tiers.
- **`mode=range` without `from`:** historical attribution across all history, starting at the earliest selected transaction (or `as_of` when there is none). The response `from` stays `null`; `period` names the dates used.

Dates must be real `YYYY-MM-DD` dates and `from` must not follow an explicit `to`; invalid values return 400. Account filters select cards. Reward rules use transaction flags, not the general report category/transfer filters described below.

The response retains `cards`, `groups`, `totals`, `from`, `to`, `group_by` and `miles_valuation`, and adds:

- `as_of` and a human-readable `period` label.
- `transaction_rewards[id] = { reward, reward_dollars }` for every selected transaction, including explicit zeros for non-earning rows and refunds. Missing IDs are outside the selected accounts/date windows. `reward` is native miles or cashback; `reward_dollars` applies miles valuation, including a valuation of zero.
- Each card's calculation exposes `qualification_status` (`not_required`, `met`, `pending`, `failed`), `minimum_met_on` (the date in the period on which the minimum spend was reached, or `null`), optional `monthly_minimum_spend`, and optional `monthly_qualifications`: `{ start, end, spend, minimumSpend, status }` (the nested `minimumSpend` retains the engine's camelCase spelling).
- Tier state: `active_spending_tier_id`, `has_next_spending_tier`, `next_spending_tier_id`, `next_spending_tier_threshold`, `should_stop_using`. Hitting a cap while another tier is available does not set `should_stop_using`.
- `calculation.periods[] = { start, end, calculation }` contains full-period totals and qualification context. Top-level card amounts are attributed to the selected range; top-level qualification/progress describes the cutoff period. Do **not** sum the nested full-period amounts: calendar windows can overlap a one-off promotional window. The top-level totals and transaction map already handle attribution.

Common filters:

- `from`
- `to`
- `account_ids`
- `category_ids`
- `category_group_ids`
- `payee_ids`
- `include_transfers`

By default reports count categorised transfer lines (for example a categorised
payment to a tracking account) as spending, matching YNAB; only uncategorised
transfer legs are excluded. `include_transfers=true` includes every transfer
line.

Two reports do not take all of these. Net Worth uses only `from`, `to`,
`account_ids`, `interval` and `include_closed_accounts`. Age of Money always
counts every transfer line, so `include_transfers` has no effect on it.

`spending-breakdown`, `income-vs-spending` and `income-vs-spending-groups` count
by sign by default: every inflow is income and every outflow is spending.
`net_refunds=true` treats an inflow filed under a spending category as a refund.
It leaves `income` and comes off `spending`, under the category and payee it is
filed under, so a category's, payee's or period's amount can be negative; `net`
does not change. These stay income: an uncategorised inflow, a category named
`Inflow: ...` (where a YNAB import files income), and a group named `Income`
(the starter Salary and Other income categories). With `net_refunds`, `share` is
the share of the positive amounts and is `0` for a negative one.
`income-vs-spending` returns `net_refunds: true` when it netted them, so a
client can tell a server from before the option, which ignores it. The iOS
Insights tab asks for every one of these reports net of refunds, and shows the
month's `income` as earned; the other reports do not take the option.

`income-vs-spending-groups` uses those same line-item rules for one `from`/`to`
window and returns `income`, `spending`, `net`, `income_by_payee`,
`income_by_category`, and `spending_by_category`. Each group carries `amount`,
`share`, and `transaction_count`. Payee rows add `category_count` and either
the single category or `Multiple categories`. Spending rows add `refund_count`,
how many of the category's lines are refunds (`0` by sign): a client listing
the category's lines takes outflows only unless it has refunds. Empty windows return zeros and
empty arrays — they do not invent period rows. The period list on
`income-vs-spending` still omits months, weeks, and years with no activity.

Extra filters:

- `interval` on Income vs Spending, Net Worth and Age of Money: `day`, `week`,
  `month` (the default) or `year`. Net Worth and Age of Money return 400 for
  any other value, for a `from` after `to`, and for a range of more than 3,660
  periods. Income vs Spending does not validate it: any other value groups
  by month
- `include_closed_accounts` on Net Worth
- `top_payees_limit` on Spending Breakdown
- `group` on Rewards (`flag`, `payee`, `category`, `memo`)
- `mode=range` on Rewards (historical attribution when `from` is absent)

### Mobile Quick Entry

`POST /api/mobile/quick-entry`

Body:

```json
{
  "client_id": "ios-generated-id",
  "account_id": "account-id",
  "date": "2026-06-10",
  "amount": "-12.34",
  "payee_id": null,
  "payee_name": "Merchant",
  "category_id": null,
  "memo": "optional",
  "flag_color": null,
  "needs_confirmation": false,
  "claim_status": null,
  "subtransactions": [
    { "amount": "-8.34", "category_id": "cat-a", "memo": "optional" },
    { "amount": "-4.00", "category_id": "cat-b" }
  ]
}
```

`needs_confirmation` (optional boolean) marks an estimated amount; see
[To confirm](#to-confirm). `claim_status` (optional, `"to_claim"`, `"claimed"` or `null`)
marks a spend to claim back; see [To claim](#to-claim). The memo words
described there apply here too.

`payee_id` may be an account's `transfer_payee_id` to record a transfer, and
`subtransactions` (optional, decimal amounts) records a split; both follow the
`/v1` transfer and split semantics above.

Each `amount` may instead be sent as `amount_milli` (integer milliunits), which
the web app does. A JSON number `amount` is read with a plain dot and no
grouping, and digits beyond the currency's decimal places are a 400 (`1.234`
in a two-decimal plan). A
string `amount` is read with the plan's `currency_format`:
in a comma-decimal plan `"12,50"` is 12.50 and `"1.234"` is 1,234. Anything the
server cannot read exactly is a 400: hex or exponent spellings, malformed
grouping, digits beyond the currency's `decimal_digits`, and any amount beyond
±1,000,000,000,000 units (±10^15 milliunits), the cap on every amount write.

Returns `201` with `transaction` and `server_knowledge`; unlike the `/v1` create there is no `transaction_ids`. `client_id` becomes the transaction's id, so a second request with the same `client_id` returns `400 bad_request`. `date` defaults to today in UTC, `payee` is accepted as another name for `payee_name`, split lines may carry `payee_id` and `payee_name`, and the row is created approved.

### Imports

`POST /api/import/ynab`

Starts a YNAB migration using a supplied token and plan id. The body is `{ "token", "plan_id"?, "since_date"?, "accept_ynab_notice": true }`. `plan_id` is the YNAB plan's id and also the Halation plan the data is written to. `since_date` defaults to `1900-01-01`, which fetches full history. Returns `201`. The YNAB API base URL is operator configuration (`HOWMUCH_YNAB_BASE_URL`, default `https://api.ynab.com/v1`); a `base_url` in the request body is ignored so callers cannot make the server fetch arbitrary URLs.

The body must include `"accept_ynab_notice": true`, the caller's acknowledgement that the importer is not officially supported by YNAB (YNAB's Terms of Service require it before a program uses YNAB's API). Without it the request is refused with 400 `ynab_notice_required` before anything is fetched; the error detail carries the notice to show the user.

`POST /api/import/rewards-tracker`

Accepts a Rewards Tracker for YNAB settings export (`cards` required). Official Settings exports are the Cloud Sync portable payload: cards, rules, tag mappings, theme groups, hidden cards, and budget selection. Older localStorage dumps may also include `cachedData` with YNAB-shaped accounts, flag names, and dashboard transactions. Those objects are upserted through the same ledger IDs the tracker already syncs over `/v1`. Secrets (`pat`, `howmuchToken`, Cloud Sync phrases, formatter API keys) are stripped. Replaying the same file updates existing cards and transactions instead of duplicating them.

Legacy `points` configurations migrate to miles; absent earning rates use the first active legacy rule's rate or the tracker's default. Explicit modern null/zero rates are preserved. Cached transaction omissions preserve existing fields; explicit nulls clear nullable metadata, and tombstones remain deleted. Name-only cached categories reuse a unique matching ledger category or receive a stable plan-scoped imported identity; existing matched transaction category IDs remain authoritative. This preserves purchase-refund versus inflow classification without inventing source category IDs.

Import replaces the stored card set: omitted cards are removed, and `cards: []` removes all cards. Export configuration before replacing it. A portable configuration export contains no transaction history; importing it alone does not migrate the ledger.

`GET /api/import/rewards-tracker`

Returns the stored portable snapshot and live cards for the plan.

`GET /api/rewards/accounts/:accountId/config?plan_id=...`

Returns `{ "data": { "format": "rewards-account-config", "version": 1, "card": { ... } } }`.
The downloadable file is the `data` object. `card` uses the allowlisted `CreditCard`
configuration fields below, excluding `id`, `ynabAccountId` and `featured`. Nested
subcategory/tier IDs remain for tier references. No transactions, global settings or
credentials are exported. Missing accounts or configuration return 404; multiple
cards on the same account return 400 rather than choosing arbitrarily.

`PUT /api/rewards/accounts/:accountId/config`

Body: `{ "plan_id"?: string, "payload": { "format": "rewards-account-config", "version": 1, "card": { ... } } }`.
Requires a live destination account. Replaces only its rewards configuration,
clearing omitted optional fields, while preserving its existing card ID, name,
account link and featured preference. Creates a card named after the account if
none exists. Other cards, global settings and all ledger rows are unchanged.
Returns `{ "data": { "card" } }`; repeated imports reuse the destination card ID.
Malformed format/version/configuration, duplicate category/tier IDs, repeated flag
colours or tier override references, and dangling tier references return 400.
Account not found returns 404. Normal plan authorization
and cookie CSRF checks apply. `name`, string `issuer` (may be empty), and
`type: "cashback" | "miles"` are required in the file. Numeric/date rules match
card writes below; boolean fields must be booleans. Optional `flagNames` maps
supported colours (including `unflagged`) to strings and is card metadata, not a
request to rewrite transaction labels. Currency-unit amounts are not converted.
Unknown properties are discarded recursively through known-field projection.

`POST /api/rewards/cards`

Creates a Rewards Tracker card mapped to a live Halation account. Body is `{ "plan_id"?: string, "card": { ... } }`. If `card.id` is omitted, the server assigns one. Native writes allowlist the `CreditCard` fields and strip secrets (`pat`, `howmuchToken`, Cloud Sync fields, cached data). Unknown or missing `ynabAccountId` returns 422. Closed accounts are still live. Returns `201 { "data": { "card" } }`.

Rates, spend limits and block sizes must be finite and nonnegative. Repeating reward periods require integer `monthCount` from 2 through 24 and a real anchor date; billing days are integers from 1 through 31. Promotional dates must be real and ordered. Additional tier thresholds must be unique. Card/tier optional rates and limits accept null; category and category-override rates require numbers. `subcategoriesEnabled` is independent of retained category definitions.

`PATCH /api/rewards/cards/:id`

Body is `{ "plan_id"?: string, "card": { ... }, "applies_from"?: string }`. Merges the supplied card fields onto the live card. `applies_from` says from when a rule change applies: a `YYYY-MM-DD` date, `current_period`, `next_period` or `everywhere`; any other value returns 400. The server keeps the card's `ruleHistory` and ignores one sent by the client. Missing cards return 404. Unknown or missing `ynabAccountId` after the merge returns 422. Returns `{ "data": { "card" } }`.

`DELETE /api/rewards/cards/:id`

Soft-deletes the card (`deleted = 1`) and removes that id from the stored snapshot card list. Returns `{ "data": { "card" } }` of the deleted payload, or 404. Does not replace the snapshot with an empty cards array.

`PATCH /api/rewards/settings`

Merges `milesValuation` (a finite nonnegative number, including zero) into the stored Rewards Tracker settings without replacing cards. Other body keys, including Cloud Sync secrets, are ignored. Returns `{ "data": { "settings" } }` parsed as app settings.

`POST /api/import/csv`

Accepts rows shaped like:

```json
{
  "account_id": "account-id",
  "rows": [
    {
      "date": "2026-06-10",
      "payee": "Merchant",
      "memo": "optional",
      "outflow": "12.34",
      "inflow": ""
    }
  ]
}
```

A row may also carry `account_id` (overriding the top-level one), `payee_id`,
`payee_name` (the same as `payee`), a signed `amount` (used instead of
`outflow` and `inflow` unless it is null or blank), `import_id`, `category_id`, `cleared`
(default `uncleared`), `approved` (default `true`), `flag_color` and
`flag_name`.

Amounts are read with the plan's `currency_format`, by the same rules as quick
entry. A row whose amount cannot be read exactly is recorded as failed rather
than stored as a guess.

Returns `201` with `import_session_id` and the counts `imported`, `duplicate`
and `failed`. A row is a duplicate by the bulk import rule (`import_id` on the
account, then the fuzzy match); it is counted and not inserted.

### Category suggestions (Jev)

`POST /api/tools/categorise?plan_id=...`

Suggests a category per transaction using TypeSafe's Jev model. Requires
authentication and write access to `plan_id`; cookie sessions also pass the usual
same-origin check, and bearer clients (iOS, personal tokens) may call it. The
TypeSafe key is the server's `TYPESAFE_API_KEY` secret and never reaches clients.
Nothing is written: apply accepted suggestions through the transaction PATCH.

Body: `{ transactions: [{ key?, payee_id?, payee_name?, memo?, amount, date?,
account_name? }], exclude_transaction_ids?: string[] }`, 1 to 25 items, `amount`
in signed milliunits, each with a payee name or memo. `key` defaults to the item's
index; use the transaction ID for existing rows so they cannot count as their
own history. For a review spanning multiple requests, send all reviewed IDs in
`exclude_transaction_ids` on every request (at most 100 nonblank strings).
These IDs and the current request's keys are excluded from both history sources
before counting evidence or sending it to Jev. The optional field defaults to
empty; clients omitting it receive only request-local exclusion.

Returns `{ data: { model, usage, suggestions: [{ key, suggestion, confidence,
alternatives }] } }`. `suggestion` is `{ category_id, category_name, group_name,
probability }`, or `null` when Jev chose "none of these". `alternatives` lists up
to three other categories by probability. `confidence` describes how concentrated
Jev's distribution was, not whether the answer is correct.

Jev chooses only among the plan's live, visible categories (plus inflow
categories; credit card payment categories are excluded), so payee or memo text
cannot make it return anything else. Bank payee names are cleaned before
matching: reference codes, card numbers, anything containing a digit, payment
words (NETS, PayNow, FAST, POS), processor prefixes (`SQ *`, `TST*`, `PAYPAL *`),
company suffixes and common place names are dropped, so "GRAB*A-5X7K9 SINGAPORE
SG" reads as "grab". Jev receives that cleaned name, the category counts from the
exact payee's last 50 transactions, and up to eight categorised past examples with
similar cleaned names. The first merchant words of both names must match, a word
that only starts the other ("Grab" in "Grabfood") counts half, and names that run
together are also compared joined up ("DIANXIAOERGROUPPTELTD" and "Dian Xiao Er").
Common spellings such as "7-11" and "7-Eleven", HTML entities and PayNow "(Mobile
ending …)" suffixes are normalised first. Examples that differ
only in codes are grouped with a count and a `name_similarity` score.
Candidate retrieval combines a raw-name stem search (150 rows) with the latest
50 transactions for each of up to eight matching normalised payees per item.
Payee reads are shared across items, and overlapping transactions count once.
Each suggestion reports `evidence: { same_payee, similar_names }`, the number of
past transactions behind it. The request sends payee names, memos, amounts, dates, account names,
category names and those past examples to TypeSafe. Errors: `503 categoriser_not_configured` without a key,
`502 categoriser_unavailable` when TypeSafe fails or rejects the key,
`429 categoriser_rate_limited`.

**Automatic categorisation on create.** When `TYPESAFE_API_KEY` is set,
`POST /v1/plans/{plan_id}/transactions` (single and batch) and
`POST /api/mobile/quick-entry` ask Jev for a category for each new transaction
that names a payee (`payee_name` or `payee_id`) but no `category_id`, after the
[payee's usual category](#payees) has been tried for a missing key. Jev's pick is
stored only when it is not "none of these" and its confidence is at least 0.6,
or at least 0.85 when there is no past evidence (no history for the payee and no
similarly named transactions); otherwise the transaction is created uncategorised. Transfers, splits and rows with
an explicit category are never changed. The step is best effort: it has a 5-second
budget with no retries, and a slow or failing TypeSafe never fails the create.
A single create that repeats an existing transaction id returns `400 bad_request`
and changes nothing, unless its `import_id` already exists on that account, which
gets the `import_id` replay instead (see Create). Send an `import_id` to make a
create safe to retry. Imports, CSV uploads and scheduled
materialisation are not auto-categorised.

### AI-assisted reward tools

Both routes require authentication, same-origin CSRF validation and write access to
`plan_id`. Keys are transient and requests use fixed provider endpoints, without
fallbacks. Neither route persists keys, drafts, images or extracted rows.

`POST /api/tools/reward-terms?plan_id=...`

Body: `{ provider: "openai" | "openrouter" | "opencode", apiKey, model,
cardType: "cashback" | "miles", terms?, url?, instructions?, consent: true }`.
Returns `{ data: { raw } }` containing validated model JSON. URL fetching permits
only the exact bank HTTPS hosts listed in the UI; redirects and PDFs are rejected.
Paste text for other sources. The browser compiles the draft against the selected
card, shows the proposed categories/limits/tiers, and requires an explicit save
through the normal card PATCH endpoint. Notes do not become executable rules.
Null/omitted card limits and bucket minimum/maximum spend or block size preserve
matched existing values (normalized name, or unflagged default identity); zero
remains explicit. An omitted catch-all preserves the existing unflagged rule's
rate/constraints, otherwise uses the proposed/preserved card base rate.
Null/omitted `spendingTiers` preserves existing tier IDs and relinks overrides;
`[]` removes tiers. Explicit tiers replace them and can include
`subcategories: [{ name, rewardValue, maximumSpend? }]`: unique normalized bucket
names are resolved to compiled IDs; unknown/duplicate references are rejected.
A nonnull tier `earningRate` overrides the default bucket rate (retaining its cap)
unless explicitly overridden; named buckets retain their rates unless overridden.
Null/omitted tier `earningRate` adds no default override. Explicit tier category
overrides require a nonnegative rate; their null/omitted cap means no cap, zero
also means unlimited, and positive caps limit eligible spend. Tier card caps use
the same null/zero/positive semantics. Overrides retain category minimums, blocks,
and exclusions; tier nulls do not preserve values from replaced tiers.

`POST /api/tools/statement-formatter?plan_id=...`

Body: `{ provider: "gemini" | "openai" | "openrouter", apiKey, model,
image: "data:image/...;base64,...", instructions?, consent: true }`.
Accepts PNG, JPEG or WebP, up to 5 MiB per image. Returns
`{ data: { rows: [{ date, payee, memo, outflow, inflow }] } }`.
The browser handles sequential images, cancellation, review and CSV export;
this endpoint does not import transactions. Consent is mandatory for both tools.

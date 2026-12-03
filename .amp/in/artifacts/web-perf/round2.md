# Web performance, round 2: on-screen-only register

Base: `7e864efd` (round 1 on origin/main) plus this round's changes:
`apps/web/src/lib/register-window.ts` (new), `apps/web/src/pages/Transactions.tsx`,
`apps/web/src/styles/app/register.css`.

## What changed

- Registers of 150 rows or more render only the rows within about 900px of
  the viewport (in steps of 25 rows). Spacer rows of the measured height stand
  in for the rest, so the page keeps its full height and scroll position.
  Shorter lists render every row, as before.
- The row being edited, a linked row (`?transaction=`) and the last focused
  row always render, wherever they are.
- The register's first page is requested before the badge and pill counts,
  so D1, which answers one query at a time, serves the rows first.
- Known trade-off, agreed with YJ: the browser's Find and printing only reach
  rendered rows. The Search box still searches the whole plan.

## Fixture and method

As round 1 (`round1.md`): local Worker over 56,000 synthetic transactions,
production web build, Chromium over CDP, median of 3 runs, no added latency.
"Before" is origin/main before round 1 (`dd6029d4`).

## Browser (ms, median of 3)

| Action | First before | First after | Done before | Done after | Speed-up (done) |
| --- | --- | --- | --- | --- | --- |
| Cold load Ledger | 942 | 428 | 1237 | 646 | 1.9x |
| Warm reload Ledger | 259 | 214 | 914 | 391 | 2.3x |
| Switch to account (checking) | 53 | 34 | 229 | 104 | 2.2x |
| Switch to account (card) | 18 | 17 | 144 | 91 | 1.6x |
| Back to Ledger | 95 | 33 | 807 | 231 | 3.5x |
| Filter: last 3 months | 86 | 17 | 361 | 123 | 2.9x |
| Filter: 2022 | 42 | 11 | 112 | 67 | 1.7x |
| Search "merchant 0042" | 76 | 17 | 460 | 403 | 1.1x |
| Search clear | 67 | 25 | 66 | 25 | 2.6x |
| Report: Spending (leaving the Ledger) | 114 | 33 | 143 | 66 | 2.2x |
| Keystroke in an open row | | | 45 | 12 | 3.8x |
| Save an edit (memo) | 241 | 131 | 1551 | 467 | 3.3x |

The Ledger now has 50 to 100 rows in the DOM instead of 750. What is left on
the Ledger is mostly the all-time unapproved count (about 100 ms, no index),
which a partial index migration would remove.

## Behaviour checks, 56,000-row stack

- 750-row Ledger: 50 rows rendered, page height 29,569px against 29,574px
  with every row rendered.
- Scrolled to 6,000, 15,000 and 28,000px: 24 rows in view each time, no
  spacer in view. Phone width (390px): cards fill the screen, no spacer in view.
- Open a row's editor, type, scroll 20,000px away: the editor stays mounted
  with its value and focus; back at the top, Save shows the new memo.
- `?plan=local-plan&transaction=<row 701>`: the row renders highlighted and
  focused at scroll 27,050px.
- Click row 3, scroll, shift-click a row 300 further down: "303 selected".
  Select all: "750 selected". Cleared toggle: cleared to uncleared.

## Recipe: transactions-register (control-howmuch stack, demo seed)

The demo has 18 rows, so this covers the unchanged short-list path.

- First-owner setup, then Ledger: title `Ledger · Halation`, `Balance
  $554,677.70`, `$541,000.00 cleared · $13,677.70 uncleared`.
- Search `FairPrice`, `142.30`, `142`, `$142.30`: one row each, FairPrice
  Finest, meta "1 matching transaction". Select all and Backspace: 18 rows.
- Everyday Account: title `Everyday Account · Halation`, `Balance $198,008.50`,
  no Scoot or Candlenut, FairPrice Finest present.
- HTTP: `GET /v1/plans/local-plan/transactions?since_date=2026-03-01&until_date=2026-05-31`
  includes `"payee_name":"FairPrice Finest"`.
- Phone (390px): `scrollWidth` 390; Tekka Market card `−$96.10` over
  `7 Apr 2026`, Groceries, Everyday Account. Double-click opens fields Date,
  Repeat, Payee, Memo, Outflow, Inflow; memo `Fresh produce verify` saved;
  `GET …/transactions/txn-2026-04-market` has `"memo":"Fresh produce verify"`.

## Checks

See the landing report for `scripts/check.sh` at this revision.

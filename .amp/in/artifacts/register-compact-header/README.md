# Compact account register header (web)

Feature: `transactions-register` (`register-balances`, `register-masthead`, `register-search`, `register-account`).
Revision: base `5990e85e` plus this round's changes to `FilterRail.tsx`, `Transactions.tsx`, `register.css` and `responsive.css`.

## Setup

- `control-howmuch launch` (wrangler dev over local D1 in `/tmp/howmuch-verify/…`, demo seed), `control-howmuch doctor` passed.
- First-owner setup as `verifier`, then on Travel Card (`acct-credit`), with invented values only: the rewards fixture's card with a minimum of 800 (stage `gate`), six transactions dated today (one unapproved, three `needs_confirmation`, two `claim_status: to_claim`) and the March Grab row marked reconciled.
- Driven with agent-browser at 1440×900, 1280×800, 820×1000 and 390×844 (2x).

## What changed

- Reconcile and Account settings are small buttons beside the account title (Ledger has Reconcile only).
- One controls line under the header: Filters and its summary, the approve, confirm, claim and uncategorised chips, then Search (180 to 420px) and + Add transaction. It wraps only when they do not fit. Opening Filters adds the rail as a second line.
- An account register's summary drops "1 account", which the title already says.
- Wider than 720px, the cleared/uncleared split and Last reconciled stand beside the balance figure instead of under it. Phones keep them stacked.
- The masthead's padding and sky band are tighter. The rewards ground is unchanged.
- Wider than 720px the status chips are 22px tall (11.5px text, 2px 9px padding, 6px apart) instead of 27px, and Search and + Add transaction are 32px tall like Filters. Phones keep 27px chips for touch.
- Phones keep the top bar's + Add (Add transaction stays hidden there); Search is full width under the chips.

## Observed

| State | Table header top before | After |
| --- | --- | --- |
| Travel Card, 1440×900 | 463px | 259px |
| Travel Card, 1280×800 | 532px | 328px |
| Travel Card, 1280×800, Filters open | n/a | 377px |
| Everyday Account and Ledger, 1280×800 | n/a | 219px |
| Travel Card, 390×844, first row card | about 665px | about 530px |

- `document.documentElement.scrollWidth` equals the viewport at 1440, 1280, 1100, 820 and 390. At 1100 the controls still fit on one line.
- Account settings (header) sets `aria-expanded=true` and shows `#account-settings`; Reconcile (header) opens the reconcile form; + Add transaction opens the compose row.
- Choosing `3 to confirm` turns it into `Showing to confirm · clear` (`aria-pressed=true`) on the same line and leaves 3 rows.
- Ledger: title `Ledger · Halation`; Search `FairPrice` leaves only FairPrice Finest; `142.30` keeps FairPrice Finest.
- Everyday Account (plain header): `Balance / $198,008.50 / $185,000.00 cleared · $13,008.50 uncleared`.
- Travel Card masthead: `data-stage=gate`; ground label `Rewards, Travel Card. $646.00 to minimum. $154.00 of $800.00, …`; balance text `Balance / −$64,984.80 / −$64,026.40 cleared · −$958.40 uncleared / Last reconciled 11 Mar 2026`.
- Filters expanded, dark mode, Ledger, a plain account and 820px checked by screenshot (kept out of git).
- `scripts/check.sh`: web and worker typechecks, `verify-ios-focus-zoom`, `bun test` (769 pass, 0 fail), `check: pass`.
- Recipe rerun on the final code over `5990e85e`: Ledger `Ledger · Halation`, `Balance / $554,523.70 / $540,973.60 cleared · $13,550.10 uncleared`, FairPrice Finest, Scoot and Candlenut listed; `FairPrice` search gives FairPrice Finest only with meta `1 matching transaction`; `142.30`, `142` and `$142.30` keep FairPrice Finest; Everyday Account title, `$198,008.50`, Scoot absent, FairPrice present; `GET …/transactions?since_date=2026-03-01&until_date=2026-05-31` returns 200.
- Known issue, not from this round: clearing the Search box leaves the list on the matches (`1 matching transaction`, 1 row, still after 12s) instead of the full register (24 rows). It reproduces on `5990e85e` with this round's changes stashed.

## Follow-up round: clearing Search, and Search at 900px

Revision: base `a3c3aeab` plus changes to `Transactions.tsx`, `register.css` and the `transactions-register` recipe's Gotchas.

### Clearing Search

Cause: the Search box's `onChange` set its state inside `startTransition`. A controlled input updated in a transition can drop keystrokes, so the box and the list disagreed. It now sets the state directly; `useDeferredValue` already keeps the list's work off the typing.

Steps on Ledger (`/transactions?range=all&accounts=all`, 24 rows on the fresh seed): type `FairPrice` with the keyboard, select all and Backspace; type `142.30`, press Escape; type `Scoot`, click the box's clear button.

| Step | Before (`a3c3aeab`) | After |
| --- | --- | --- |
| Type `FairPrice` | box shows `e`, `24 matching transactions` | box `FairPrice`, 1 row, `1 matching transaction` |
| Select all, Backspace | 24 rows | 24 rows, Scoot listed |
| Type `142.30` | box shows `0`, `0 matching transactions` | box `142.30`, 1 row |
| Escape | 24 rows | 24 rows, Scoot listed |
| Type `Scoot` | box shows `t`, `24 matching transactions` | box `Scoot`, 1 row |
| Clear button | 24 rows | 24 rows |

Keystroke by keystroke on Ledger and on Everyday Account: `Fair` gives 1 match, back to `F` gives 8 (Everyday: 5), emptying the box restores 24 (Everyday: 12) rows. A scripted `agent-browser fill … ""` still leaves the matches: it fires `input` with the value already set, so React sees no change. That is the tool, not the app, and the recipe's Gotchas now say how to clear the box.

### Search at 900px

Cause: `.search-input` keeps `min-width: 240px` from `tables-charts.css` while the register's `.search-stack` may shrink to 180px. At 900px the box ran 682 to 922px against a bar ending at 868px (over at 900, 903, 916, 929 and 942px). The register's Search input now has `min-width: 0`.

Sweep of 58 widths from 721 to 1440px (13px steps, plus 900 and 1440) on Travel Card, Ledger and Everyday Account: no descendant of the filter bar ends past the bar and `scrollWidth` equals the viewport at every width. At 900px the box runs 682 to 868px (186px wide), ending at the bar's edge.

# Follow-up marks in the web register (To confirm, To claim, Claimed)

Feature: `maintain-follow-up-marks` in `.cursor/skills/verify-howmuch/features/register-maintenance.md`. Entry point: **Ledger** (`/transactions?range=all&accounts=all`) and one account's register.

## Revision and setup

- `origin/main` `4b5f1795` plus this round's worktree changes to `apps/web/src/components/RegisterEditableRow.tsx`, `apps/web/src/components/FollowUpChips.tsx`, `apps/web/src/styles/app/register.css` and `apps/web/src/styles/app/responsive.css`. The work began on `b795a668`; the worktree was moved onto `7b7ed395` (which adds the Repeat select to the row editor in three of these files) with no conflicts, and everything under Observed was rerun there on a fresh stack. The worktree then moved onto `5990e85e` (iOS and docs only, no web or Worker file); the card edges, card heights, editor figures, captures and `scripts/check.sh` were rerun there after the card reach changed from 8px to 12px. The worktree then moved onto `a3c3aeab` (the shorter register header: `register.css`, `responsive.css`, `FilterRail.tsx`, `Transactions.tsx`), again with no conflicts; the row offsets, card edges against the new filter bar, card heights, editor figures, captures (before and after) and `scripts/check.sh` were rerun there. Last, the worktree moved onto `4b5f1795` (the header's Search fixes: `Transactions.tsx` and `register.css`), with no conflicts, and the same set was rerun there; the figures under Observed are from that run. The one-click confirm and the Repeat save are from `7b7ed395`.
- `control-howmuch launch`, `control-howmuch doctor` (all `ok`), first-owner setup as `verifier` with currency SGD and day-first dates.
- Synthetic rows only: `seed-followups.sh` posts eight rows through the API (an estimate, a claim with no memo, a claimed row, a transfer that is both, an unapproved row that is both, and plain rows).
- Browser: agent-browser Chromium, device pixel ratio 2. `capture.sh <web_url> before|after` takes the screenshots (`before` with `apps/web` stashed, so it is `7b7ed395` as it stands). `measure-rows.js`, `measure-edge.js`, `measure-cards.js` and `measure-editor.js` (run with `agent-browser eval`) print the figures below.

## What was wrong (before; measured at `b795a668`, unchanged at `7b7ed395`)

- The `To claim` tag was an `inline-flex` pill whose first child was the SVG glyph, so its baseline came from the icon's bottom edge. Measured in the first tagged row at 1440px: tag label top 330.5px against memo text top 333.0px (2.5px high), tag row payee 7.0px from the row top against 5.5px in untagged rows (1.5px low). `Claimed`, with no glyph, sat 1px lower than `To claim`. The `≈` box alone pushed its row's text 0.5px low.
- The two follow-ups spoke different languages: `To confirm` was an amber row wash, a left bar and `≈` before the amount; `To claim` was a tag in the memo.
- On cards (1000px and below) a row had no side padding, so its checkbox began at the row's edge and covered the 3px wash bar (`gapBarToCheckbox: -3` at 390 and 900px; 4px clear on desktop). It showed on every washed card: unapproved and to confirm at `b795a668`, and to claim once that had a wash.
- At 900px a claim with no memo (Taxi) showed nothing: the empty memo line is hidden. At 390px no claim showed at all. An estimate on a card read `− ≈ $123.45`.

## What it does now

A first attempt turned both follow-ups into memo tags and dropped the amber wash; the owner rejected that look. This version keeps `To confirm` as it was and gives `To claim` the same language:

- To confirm: amber `≈` before the amount, amber wash, left bar. Unchanged.
- To claim: the blue sheet glyph of the `to claim` pill before the amount, a blue wash and left bar.
- Claimed: the same sheet, faint and ticked, no wash; its tooltip and accessible name give the day.
- A row with several shows every mark (claim, then `≈`, then the figure) and one wash: unapproved, else to confirm, else to claim.
- The memo cell holds only the memo, so the alignment fault has nowhere to occur.
- On cards the amount cell's baseline comes from the figure, not from a mark, so a marked card is as tall as an unmarked one and its text sits at the same offsets.
- Cards reach 12px past their text into the page gutter (the wrap makes room for it; on phones that is the whole gutter, so a card runs edge to edge), so the bar is 9px clear of the checkbox and no text moves. A first pass reached 8px (5px clear); the owner asked for more room left of the checkbox.

## Steps and expected results

1. Open Ledger at 1440x900. Expected: marks and washes as above; no tag in any memo.
2. `agent-browser eval "$(cat measure-rows.js)"`. Expected: every row 39px tall, with payee, memo and amount text at the same offsets in every row.
3. Press `Confirm estimated amount` on Electricity Retailer. Expected: toast, `≈` and the amber wash go, and the API has `needs_confirmation: false`.
4. Repeat the look at 900px and 390px, and at 390px on Travel Card alone. Expected: marks beside every marked amount, estimates read `≈ −$…`, no horizontal scroll.

## Observed

Step 2 (text bottom in px from the row top):

```
Transfer : Travel Card | rowH 39 | payee 23.5 | memo 22.5 | amount 22.5 '≈$123.45' | claim To claim | estimate True | wash ['to-confirm', 'to-claim']
Example Payee | rowH 39 | payee 23.5 | memo 22.5 | amount 22.5 '$2,476.20' | claim None | estimate False | wash []
Fruit Juice Stall | rowH 39 | payee 23.5 | memo 22.5 | amount 22.5 '$6.71' | claim None | estimate False | wash []
Transfer : Rainy Day Saver | rowH 39 | payee 23.5 | memo 22.5 | amount 22.5 '$123.45' | claim To claim | estimate False | wash ['to-claim']
Conference Hotel | rowH 39 | payee 23.5 | memo 22.5 | amount 22.5 '$312.00' | claim Claimed 10 Nov 2026 | estimate False | wash []
Taxi | rowH 39 | payee 23.5 | memo 22.5 | amount 22.5 '$48.90' | claim To claim | estimate False | wash ['to-claim']
Team Lunch | rowH 39 | payee 23.5 | memo 22.5 | amount 22.5 '≈$18.30' | claim To claim | estimate True | wash ['unapproved', 'to-confirm', 'to-claim']
Electricity Retailer | rowH 39 | payee 23.5 | memo 22.5 | amount 22.5 '$95.00' | claim None | estimate False | wash []
Employer | rowH 39 | payee 23.5 | memo 22.5 | amount 22.5 '$4,850.00' | claim None | estimate False | wash []
```

`wash` lists the classes on the row; the last of unapproved, to-confirm, to-claim in the stylesheet paints (Transfer : Travel Card is amber, Team Lunch has the approval wash).

Column widths at 1440px, measured at `b795a668` and not repeated (checkbox, date, account, payee, category, memo, outflow, inflow, cleared): base `30,102,132,219,175,193,97,89,59`; now `30,100,129,218,172,193,108,89,59`. The Outflow column is 11px wider because one row carries both marks; it stays within the column's 108px allowance and no account name is cut.

Accessibility tree: `cell "To claim Confirm estimated amount $123.45"` with `image "To claim"`; `cell "Claimed 10 Nov 2026 $312.00"` with `image "Claimed 10 Nov 2026"`.

Step 3:

```
before click:
"{\"wash\":true,\"mark\":\"Confirm estimated amount\",\"amount\":\"≈$95.00\",\"pill\":\"≈ 3 to confirm\"}"
{'payee_name': 'Electricity Retailer', 'amount': -95000, 'needs_confirmation': True, 'claim_status': None, 'memo': 'November estimate'}
toast: Electricity Retailer confirmed.
after click:
"{\"wash\":false,\"mark\":null,\"amount\":\"$95.00\",\"pill\":\"≈ 2 to confirm\"}"
{'payee_name': 'Electricity Retailer', 'amount': -95000, 'needs_confirmation': False, 'claim_status': None, 'memo': 'November estimate'}
```

Step 4: `scrollWidth` equals the viewport at 1440, 900 and 390 (Ledger) and at 390 (Travel Card). Marks show on every marked card at 900 and 390, including Taxi (claim, no memo). Estimates read `≈ −$123.45`.

Card edges against the filter bar of `4b5f1795`, `agent-browser eval "$(cat measure-toolbar.js)"` on a washed row (px):

```
320 scrollWidth 320 | filter bar 12 308 | Filters left 12 | first pill left 12 h 27.4 | search 12 308 | card 0 320 | checkbox left 12 | bar-to-checkbox 9 | cleared right 308
390 scrollWidth 390 | filter bar 12 378 | Filters left 12 | first pill left 12 h 27.4 | search 12 378 | card 0 390 | checkbox left 12 | bar-to-checkbox 9 | cleared right 378
720 scrollWidth 720 | filter bar 12 708 | Filters left 12 | first pill left 12 h 27.4 | search 12 708 | card 0 720 | checkbox left 12 | bar-to-checkbox 9 | cleared right 708
721 scrollWidth 721 | filter bar 32 689 | Filters left 32 | first pill left 329.6 h 22.1 | search 118.2 538.2 | card 20 701 | checkbox left 32 | bar-to-checkbox 9 | cleared right 689
900 scrollWidth 900 | filter bar 32 868 | Filters left 32 | first pill left 329.6 h 22.1 | search 646.4 868 | card 20 880 | checkbox left 32 | bar-to-checkbox 9 | cleared right 868
1000 scrollWidth 1000 | filter bar 32 968 | Filters left 32 | first pill left 329.6 h 22.1 | search 646.4 968 | card 20 980 | checkbox left 32 | bar-to-checkbox 9 | cleared right 968
1001 scrollWidth 1001 | filter bar 32 969 | Filters left 32 | first pill left 329.6 h 22.1 | search 646.4 969 | card 32 969 | checkbox left 39 | bar-to-checkbox 4 | cleared right 953.4
1440 scrollWidth 1440 | filter bar 312 1408 | Filters left 312 | first pill left 609.6 h 22.1 | search 926.4 1257.2 | card 312 1408 | checkbox left 319 | bar-to-checkbox 4 | cleared right 1392.4
```

The checkbox is where it was (12px on phones, 32px at 721 to 1000px) in line with the Filters button and the filter bar's left edge, and the bar is 9px clear of it, with the cleared toggle 12px from the card's right edge and in line with the filter bar's right edge. Desktop (1001px and up) is unchanged. Also looked at with a row selected and a row open in the editor at 390px: both backgrounds reach the same edges and the editor's fields fit.

Card heights, `agent-browser eval "$(cat measure-cards.js)"` (px from the card's top; 76.3px cards have a memo line):

```
== 390
Transfer : Travel Card | rowH 57 | payeeTop 9 | amountTop 9 | dateTop 30.6 | marks ['claim-mark', 'estimate-mark']
Example Payee | rowH 57 | payeeTop 9 | amountTop 9 | dateTop 30.6 | marks []
Fruit Juice Stall | rowH 57 | payeeTop 9 | amountTop 9 | dateTop 30.6 | marks []
Transfer : Rainy Day Saver | rowH 57 | payeeTop 9 | amountTop 9 | dateTop 30.6 | marks ['claim-mark']
Conference Hotel | rowH 57 | payeeTop 9 | amountTop 9 | dateTop 30.6 | marks ['claim-mark']
Taxi | rowH 57 | payeeTop 9 | amountTop 9 | dateTop 30.6 | marks ['claim-mark']
Team Lunch | rowH 57 | payeeTop 9 | amountTop 9 | dateTop 30.6 | marks ['claim-mark', 'estimate-mark']
Electricity Retailer | rowH 57 | payeeTop 9 | amountTop 9 | dateTop 30.6 | marks []
Employer | rowH 57 | payeeTop 9 | amountTop 9 | dateTop 30.6 | marks []
== 900
Transfer : Travel Card | rowH 76.3 | payeeTop 9 | amountTop 9 | dateTop 30.6 | marks ['claim-mark', 'estimate-mark']
Example Payee | rowH 76.3 | payeeTop 9 | amountTop 9 | dateTop 30.6 | marks []
Fruit Juice Stall | rowH 57 | payeeTop 9 | amountTop 9 | dateTop 30.6 | marks []
Transfer : Rainy Day Saver | rowH 76.3 | payeeTop 9 | amountTop 9 | dateTop 30.6 | marks ['claim-mark']
Conference Hotel | rowH 76.3 | payeeTop 9 | amountTop 9 | dateTop 30.6 | marks ['claim-mark']
Taxi | rowH 57 | payeeTop 9 | amountTop 9 | dateTop 30.6 | marks ['claim-mark']
Team Lunch | rowH 76.3 | payeeTop 9 | amountTop 9 | dateTop 30.6 | marks ['claim-mark', 'estimate-mark']
Electricity Retailer | rowH 76.3 | payeeTop 9 | amountTop 9 | dateTop 30.6 | marks []
Employer | rowH 76.3 | payeeTop 9 | amountTop 9 | dateTop 30.6 | marks []
```

Before the amount cell took its baseline from the figure, a card with a claim mark was 58px tall with its payee at 10.1px.

Row editor with the Repeat select from `7b7ed395`, `agent-browser eval "$(cat measure-editor.js)"` (px; first block with this change at `4b5f1795`, on the Conference Hotel row; second `7b7ed395` as it stands):

```
390 scrollWidth 390 | editor 0 390 | label "Date and repeat" | date {'left': 12, 'right': 378, 'top': 33.4, 'h': 40} | repeat {'left': 12, 'right': 378, 'top': 81.4, 'h': 40} 'Does not repeat' | fields 12 378
900 scrollWidth 900 | editor 20 880 | label "Date and repeat" | date {'left': 32, 'right': 868, 'top': 33.4, 'h': 40} | repeat {'left': 32, 'right': 868, 'top': 81.4, 'h': 40} 'Does not repeat' | fields 32 868
1440 scrollWidth 1440 | editor 312 1408 | label none | date {'left': 352, 'right': 492.5, 'top': 8.3, 'h': 28} | repeat {'left': 352, 'right': 492.5, 'top': 40.3, 'h': 28} 'Does not repeat' | fields 352 1392.4

390 scrollWidth 390 | editor 12 378 | label "Date and repeat" | date {'left': 24, 'right': 366, 'top': 33.4, 'h': 40} | repeat {'left': 24, 'right': 366, 'top': 81.4, 'h': 40} 'Does not repeat' | fields 24 366
900 scrollWidth 900 | editor 32 868 | label "Date and repeat" | date {'left': 44, 'right': 856, 'top': 33.4, 'h': 40} | repeat {'left': 44, 'right': 856, 'top': 81.4, 'h': 40} 'Does not repeat' | fields 44 856
1440 scrollWidth 1440 | editor 312 1408 | label none | date {'left': 352, 'right': 492.5, 'top': 8.3, 'h': 28} | repeat {'left': 352, 'right': 492.5, 'top': 40.3, 'h': 28} 'Does not repeat' | fields 352 1392.4
```

On cards the editor and its fields are 12px wider on each side, so on phones the fields span the same 12 to 378px as the search box above; the Date field, the Repeat select beneath it and the `Date and repeat` label are otherwise where they were, and nothing overflows. Desktop is identical. At `7b7ed395`, with the 8px reach, choosing `Monthly` on the Taxi row at 390px and saving gave the toast `Taxi saved. Repeats monthly from 19 Dec 2026.` and `GET …/scheduled_transactions` lists `{'payee_name': 'Taxi', 'amount': -48900, 'frequency': 'monthly', 'date_first': '2026-11-19', 'date_next': '2026-12-19'}`.

Dark mode (`data-mode="dark"`) was checked at `b795a668` and not repeated: both washes and all three marks readable.

## Checks

`scripts/check.sh` at `4b5f1795` plus the worktree (`check: base origin/main (4b5f1795…)`): web typecheck exit 0, worker typecheck exit 0, `verify-ios-focus-zoom` exit 0, `bun test` 769 pass, 0 fail. `check: pass`. (The count was 770 on `b795a668`; this round adds and removes no tests.)

## Seen on `a3c3aeab`, fixed upstream in `4b5f1795`

At `a3c3aeab` the Search box at 900px ran from 646.4 to 886.4px while the filter bar ended at 868px. It was not part of this round and was passed to the header's own thread. At `4b5f1795` the box ends at 868px, in line with the bar and the cards' cleared toggle.

## Not covered

- Touch input: the narrow captures are Chromium at 900 and 390px, not a phone.
- Hover styling of the `≈` button was not changed and not re-recorded.
- iOS is unchanged: it still shows `To claim` as a tag in the memo line.

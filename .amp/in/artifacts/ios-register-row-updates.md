# iOS register rows skip unchanged re-renders (speed round 1)

Revision: working tree on `2ba161ae` with this round's change (`TransactionRow` is `Equatable` and applied with `.equatable()`; `LedgerDate.friendlyString` caches parsed and formatted dates).
Device: iPhone 17 simulator (iOS 27.2) on an Amp Mac satellite, both accessibility defaults set.

## Behaviour: a live register follows every row change

Scratch E2E, not committed: one `RegisterView(scope: .account("acct-a"))` kept on screen in a `SnapshotSurface` the whole time, backed by the `OutboxSyncTests` stub server and a synthetic plan with two rows ("Corner Cafe" -$10.00 and "Book Shop" -$2.00, both uncleared). Each step waits up to 3 s for the accessibility labels to show the expected state.

1. Initial render. Expected: "Mark Corner Cafe cleared", "Mark Book Shop cleared", no "Not sent yet". PASS.
2. Server offline, `toggleTransactionCleared(row-1)`. Expected: "Mark Corner Cafe uncleared" and "Not sent yet" on that row only. PASS.
3. `commit` an edit of row-2 (payee "Paper Stop", memo "probe memo"). Expected: "Paper Stop, Uncategorised, probe memo, Not sent yet, -$2.00" and no "Book Shop". PASS.
4. Server online, `drainOutbox(trigger: .manual)`. Expected: no "Not sent yet"; both edits kept. PASS.
5. Server changes row-1 (payee "Corner Cafe Two", uncleared), `refreshAll()`. Expected: "Mark Corner Cafe Two cleared". PASS.

Control: the same test with `TransactionRow ==` forced to `true` fails steps 4 and 5 (the rows stay stale), so the test does detect a row that misses an update.

Observed labels at step 5:

```
-$12.00 | Not reconciled yet | Paper Stop, Uncategorised, probe memo, -$2.00 | Mark Paper Stop cleared | Corner Cafe Two, Uncategorised, -$10.00 | Mark Corner Cafe Two cleared | Couldn’t load scheduled transactions | No older transactions, Earliest transaction here: 20 Sep 2026. | Sun 20 Sep 2026 | ...
```

"Couldn’t load scheduled transactions" is the stub server lacking the schedules route; it is not part of this change. Screenshots of steps 3 and 5 were inspected (date header "Sun 20 Sep 2026", edited payee and memo in place, cloud glyph only while unsent) and are kept out of git.

## Speed: production-scale local ledger

Perf probe (scratch XCTest, not committed) against a synthetic plan of about 56,000 transactions in local mode, Everyday Account register with five older pages loaded, medians of 5 runs. The probe now settles the switch back to the Accounts tab before measuring the editor and save; earlier save numbers included that tab switch.

| Action | Before (`2ba161ae`) | After | Row bodies re-run (before → after) |
| --- | --- | --- | --- |
| Save edited transaction (commit, send, refresh) | 505 ms | 449 ms | 140 → 0 |
| Sync (pull to refresh) | 502 ms | 465 ms | 136 → 10 |
| Open account register | 208 ms | 230 ms | within noise |
| Load older x5 | 455 ms | 469 ms | within noise |
| Fling, main-thread ms per new row | 5.9 | 5.8 | |

What remains: after a save the register `List` re-diffs and re-lays-out about 1,000 loaded rows on each of nine passes (outbox enqueue, drain start, acknowledgement, refresh), and the first pass alone takes about 160 ms. Row bodies are no longer part of that cost. A trivial `Text` row still costs 4.2 ms per new row when flinging, so scrolling needs UIKit cells (round 2), not further SwiftUI tuning.

# iOS register on UIKit rows (speed round 2, switch off by default)

Revision: working tree on `c16c0d4d` with this round's change. The register can draw its transaction rows, date headers and bar items (account title, Select, Search, actions menu) with UIKit, behind the defaults key `howmuch.register.uikitList` (off by default). Balance, filters, Scheduled, pending and schedule rows and the footer stay SwiftUI, hosted in cells. Accessibility text sizes, selection mode and the approval inbox keep the SwiftUI list or bar.
Device: iPhone 17 simulator (iOS 26.5) on an Amp Mac satellite, both accessibility defaults set.

## Behaviour: a live register follows every row change, both lists

Scratch E2E, not committed: one `RegisterView(scope: .account("acct-a"))` in a `NavigationStack`, kept on screen in a `SnapshotSurface`, backed by the `OutboxSyncTests` stub server and a synthetic plan with two rows ("Corner Cafe" -$10.00 and "Book Shop" -$2.00, both uncleared). The same steps run with the switch off, then on. Each step waits up to 3 s for the accessibility labels.

1. Initial render: "Mark Corner Cafe cleared", "Mark Book Shop cleared", "Actions for Account A", no "Not sent yet". PASS both.
2. Server offline, clear row-1: "Mark Corner Cafe uncleared" and "Not sent yet". PASS both.
3. Commit an edit of row-2 (payee "Paper Stop", memo "probe memo"): new payee and memo shown, "Book Shop" gone. PASS both.
4. Server online, drain the outbox: "Not sent yet" gone, both edits kept. PASS both.
5. Server changes row-1 (payee "Corner Cafe Two", uncleared), `refreshAll()`: "Mark Corner Cafe Two cleared". PASS both.
6. The "No older transactions" footer is still shown after that refresh. PASS both. (This step failed on the UIKit list before the fix in this round: a hosted cell that was empty during the refresh stayed at zero height.)

Screenshots of step 3 for both lists were compared (rows, date header, colours, unsent glyph, bar) and are kept out of git.

## Speed: production-scale local ledger

Perf probe (scratch XCTest, not committed): synthetic plan of about 56,000 transactions in local mode, Everyday Account register, medians of 5 runs, switch off against on. Scrolling steps now let the window lay out as the run loop does, instead of forcing the root view to re-render.

| Action | Switch off | Switch on |
| --- | --- | --- |
| Fling, main-thread ms per new row | 10.1 | 3.0 |
| Fling, frames over 16 ms (of 120) | 120 | 1 |
| Scroll 40 x 400 pt, main-thread work | 1,089 ms, 33 dropped frames | 401 ms, 0 dropped |
| Load older x5 | 297 ms | 154 ms |
| Save edited transaction | 377 ms | 286 ms |
| Sync (pull to refresh) | 472 ms | 326 ms |
| Open account register | 426 ms | 407 ms |
| Open Ledger | 83 ms | 66 ms |

Not yet checked: swipe actions and the context menu by touch, VoiceOver on a device, iPad split view, the reward masthead sky while scrolling, and hosted mode.

# Follow-up marks in the iOS register (To claim, Claimed, To confirm)

The iOS half of `.amp/in/artifacts/claim-confirm-indicators/RECORD.md`: the register row in `apps/ios` now shows a claim the way the web register does since `59bb8993`. No recipe in `.cursor/skills/verify-howmuch/features/` covers follow-up marks on iOS, and the Mac satellite has no tool to tap through the Simulator, so this record is a render of the real `RegisterView` and `AppModel` over the in-memory ledger the outbox tests use. It is not a run against a local Worker.

## Revision and setup

- `origin/main` `7e864efd` plus this round's worktree changes to `apps/ios/HowMuch/Views/Components.swift`, `Views/RegisterView.swift`, `Views/TransactionFormView.swift`, `Models/LedgerModels.swift`, `Support/Theme.swift` and one sentence in `docs/api-contract.md`. The captures were taken on `dd6029d4`; `7e864efd` changes none of these files. The worktree then moved onto `d7c2d143` (web only, no overlap) and onto `e262e099`, whose relaunch restore also edits `Views/Components.swift` (`AppTab`, `RootNavigationMemory`, `RootChromeState`) in other parts of the file; both sets of edits are kept, with no conflict. It landed on top of `cb0bd01e` (three more commits, none in these files), where the checks below were rerun.
- Amp Mac satellite, macOS 27.2, Xcode 27.3 (27C5035i), iPhone 17 Pro simulator on iOS 27.3, with the two accessibility defaults from `apps/ios/AGENTS.md` set.
- Synthetic rows only. `capture-test.swift.txt` is the harness: paste it into `OutboxSyncTests` (it uses that file's private helpers), run it, and take it out again. It seeds eight sent rows and one unsent row, renders `RegisterView(scope: .account("acct-a"))` at 390pt wide, and writes a PNG and the accessibility labels for each state into `/tmp/ios-claim-mark/<phase>/`.

```sh
mkdir -p /tmp/ios-claim-mark && echo after > /tmp/ios-claim-mark/phase
SIMULATOR_UDID="$UDID" scripts/ios-xcodebuild.sh test -- \
  -only-testing:HowMuchTests/OutboxSyncTests/testScratchFollowUpMarkCaptures
```

`before` is the same run with the app sources as they were on `dd6029d4`.

## Rows

| Payee | Stored | Memo |
| --- | --- | --- |
| Train Ticket (unsent) | to claim, estimate | none |
| Stationery Supplier With A Long Name | nothing stored | `TODO: Markers` (an older client's memo word) |
| Print Shop | to claim, red flag | two lines long |
| Corner Grocer | plain | Weekly shop |
| Team Lunch | to claim, estimate | Eight people |
| Electricity Retailer | estimate | Bill not out yet |
| Conference Hotel | claimed 2026-11-10 | Two nights |
| Airport Coffee | to claim | none |
| Taxi | to claim | Client visit |

## What it was (before)

- To claim and Claimed were capsule tags at the start of the memo line; To confirm was an amber `≈` before the amount with an amber row wash. Two follow-ups, two languages, as on the web before `59bb8993`.
- A claim with no memo gave the row a third line holding only the tag.
- At accessibility sizes the tag took the memo's first line and pushed a long memo into a narrow column beside it (`handouts for t…`).
- An unsent row did not stack at accessibility sizes: its payee and category were cut (`Train T…`, `Uncateg…`) and its amount broke after the minus.

## What it does now

- To claim: the To claim chip's sheet (`doc.text`) in blue before the amount, and a blue row wash (`Theme.toClaim` at 10%).
- Claimed: a ticked sheet (`checkmark.rectangle.portrait`) in the tertiary colour, no wash. Its accessibility label gives the day (`Claimed Nov 10, 2026` in this simulator's locale), which the old tag did not.
- To confirm: unchanged.
- A row with both shows the sheet, then `≈`, then the figure, and one wash: amber wins over blue.
- The memo line holds only the memo, without an older client's claim word. A row with a claim and no memo is two lines tall.
- The flag rail still sits on the trailing edge over the wash. iOS has no left bar for any follow-up, and none was added.
- An unsent row shows the same marks. It has no wash, as before (it never had the amber one). At accessibility sizes it now stacks as a sent row does.

## Expected and observed

1. Light and dark at the default size. Expected: marks and washes as above, no tag in any memo. Observed: as expected in `after-light`, `after-light-tall`, `after-dark` and `after-dark-tall`. Stationery Supplier (memo word only) shows the sheet, the wash and the memo `Markers`.
2. Extra-extra-extra-large. Expected: marks stay beside the amount; nothing is cut that was not cut before. Observed: as expected.
3. Accessibility 2. Expected: the amount and its marks go under the payee as one line. Observed: `sheet -$7.20`, `sheet ≈ -$64.20`, `≈ -$86.30`; Print Shop's memo runs the row's full width; Train Ticket reads `Train Ticket`, `Uncategorised`, `sheet ≈ -$22.00`.
4. Accessibility labels (`after-light-tall.labels.txt`). Expected: each row still says its follow-ups. Observed:

```
Stationery Supplier With A Long Name, Office, Markers, To claim, -$7.20
Print Shop, Office, Workshop handouts for the long afternoon session, To claim, -$31.00
Corner Grocer, Groceries, Weekly shop, -$12.30
Team Lunch, Dining, Eight people, To claim, Estimate, to confirm, -$64.20
Electricity Retailer, Utilities, Bill not out yet, Estimate, to confirm, -$86.30
Conference Hotel, Travel, Two nights, Claimed Nov 10, 2026, -$412.00
Airport Coffee, Dining, To claim, -$9.50
Taxi, Transport, Client visit, To claim, -$18.40
```

   The follow-up is now read after the memo and just before the amount it marks; before it was read ahead of the memo (`before-light.labels.txt`).

## Checks

`scripts/check.sh` on the Mac at `cb0bd01e` plus the worktree changes, after passing runs at `7e864efd`, `d7c2d143` and `e262e099` (the Mac's mirror has no `.git`, so it was given one by fetching `main` from GitHub and resetting the index to it without touching the files):

```
check: exit=0: bun run --cwd apps/web typecheck
check: exit=0: bun run --cwd apps/worker typecheck
check: exit=0: bun scripts/verify-ios-confirm-presentation.ts
check: exit=0: bun scripts/verify-ios-disclosure-chevron.ts
 769 pass
 0 fail
runner: build-for-testing finished in 105s exit=0
runner: build-for-testing succeeded; products match this worktree (HowMuchTests last linked 2026-12-03 11:09:22 +0000)
	 Executed 824 tests, with 1 test skipped and 0 failures (0 unexpected) in 156.000 (156.222) seconds
** TEST EXECUTE SUCCEEDED **
check: exit=0: scripts/ios-xcodebuild.sh test -- -only-testing:HowMuchTests
check: pass
```

The last run was a cold build on a new Mac satellite, so its products are this worktree's. From that Mac some of GitHub's and npm's addresses timed out, which stopped the Swift package fetch and `bun install`; `github.com` and `registry.npmjs.org` were pinned in its `/etc/hosts` to addresses that answered, and the run above followed.

`OutboxSyncTests.testOfflineTransferClaimIsVisibleInBothAccountRegisters`, which waits for `To claim` in both account registers, passed unchanged.

## Not covered

- The app in the Simulator against a local Worker, and a physical iPhone.
- iPad and the sidebar layout: the row is the same view, not captured here.
- The transaction form's chips, which this round did not change.

Screenshots are shown in the thread and are not in git.

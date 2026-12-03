# Inbox direct import: E2E record

Recipe: `.cursor/skills/verify-howmuch/features/ios-share-and-screenshots.md` (`inbox-import`, `inbox-drop`, plus `share-needs-you`, `share-approve` and the duplicate check they reuse).

## Setup

- Base revision: `dd6029d4` plus this round's changes (uncommitted at test time; the commit is the one that adds this file).
- Mac satellite image macos-27, Xcode 27.3 beta 2. Built with `SIMULATOR_UDID=<udid> scripts/ios-xcodebuild.sh build`, installed with `xcrun simctl install`.
- Simulators: iPhone 17 (iOS 27) and iPad Air 11-inch (iOS 27), local mode, one account `Everyday Account`.
- Synthetic fixtures (fake data only), made with a Swift generator kept outside the repo:
  - `everyday-statement-nov-2026.pdf`: a one-page statement with a text layer and five spends (TOAST BOX TANJONG PAGAR −6.80, NTUC FAIRPRICE TIONG BAHRU −54.35, SAMPLE BOOKSHOP −23.90 and two more), no account name or number.
  - `fake-receipt.png`: `SAMPLE KOPITIAM`, `28 NOV SAMPLE KOPITIAM 9.40`.
  - A screenshot of a fake card app with three spends, added to Photos with `xcrun simctl addmedia`.
  - `unsupported.csv`: 39 bytes of CSV.
- Ledger counts read with a read-only `sqlite3` `SELECT count(*) FROM transactions` on the app's local database.

## iPhone 17

| Step | Expected | Observed |
| --- | --- | --- |
| Open the Inbox from Accounts More menu with nothing waiting | `Nothing waiting`, import copy without the drop phrase, Choose File and Choose Photo | As expected, light and dark |
| Choose File | Files shows PDF and images; CSV greyed out | CSV greyed out |
| Import the statement PDF | Batch under Needs you, `Couldn’t tell which account` | As expected |
| Choose account → Everyday Account | 5 NEW rows; ledger still 0 | 5 NEW rows; ledger 0 |
| Approve all 5 | Ledger 5, batch Applied | Ledger 5, Applied |
| Import the same PDF again | `Already in Halation` / `You added this on Dec 3.` | As expected |
| Add Anyway, choose account | ALREADY IN rows, ledger unchanged; reject batch | 5 ALREADY IN rows, ledger 5, batch rejected |
| Choose Photo → screenshot | Batch with 3 NEW rows, nothing posted | 3 NEW rows, ledger 5 (left unapproved) |
| Dark mode, Choose File → receipt image | Batch with SAMPLE KOPITIAM −$9.40 | As expected |
| More menu | `Inbox` above Assistant and Settings | As expected |

## iPad Air 11-inch (Files and Halation side by side, Windowed Apps)

| Step | Expected | Observed |
| --- | --- | --- |
| Empty Inbox, light | Copy includes `or drop one here` | As expected |
| Drag the CSV over the empty Inbox | Dashed `Drop to add to the Inbox` frame | Frame shown |
| Drop the CSV | `Couldn’t import` / `Halation can import a PDF or an image.` | As expected |
| Drop the statement PDF on the empty Inbox | PDF batch under Needs you; after choosing the account, 5 NEW rows | As expected; batch discarded afterwards |
| Drop the receipt on a row of a non-empty list (before the fix) | A batch | Nothing happened: UIKit log showed the drop session reach the app with `operation=0`, so the List refused it even with `onDrop` on the List, on each row and with `onInsert` |
| Drop the receipt on the new `Drop a PDF or image here` strip | Screenshot batch | Batch at 8:11 under Needs you |
| Drop the CSV on the strip | `Couldn’t import` alert | As expected |
| Dark mode, populated Inbox | Rows and strip legible | As expected |

## Checks

Run at the head rebased onto `1ae9bcec` (web speed, migration 0026 and the rebuilt iOS engine), which also carries `debf0838` (VoiceOver Needs attention rotor), `e262e099` and `646d1ae7`.

- `HowMuchTests` on iPhone 17 (`AccessibilityEnabled` and `ApplicationAccessibilityEnabled` set with `simctl spawn defaults write`): `scripts/ios-xcodebuild.sh test -- -only-testing:HowMuchTests` → `Executed 824 tests, with 1 test skipped and 0 failures`, `** TEST EXECUTE SUCCEEDED **`.
- `scripts/check.sh` steps (the Mac mirror has no `.git`, so the script's diff and non-iOS steps ran on the orb at the same commit): no committed media; web and worker `tsc --noEmit` exit 0; `verify-ios-confirm-presentation` and `verify-ios-disclosure-chevron` exit 0; `bun test` 769 pass, 0 fail.
- After the rebase, an imported screenshot batch still opens in batch review with NEW rows, **Approve all 3** and **Reject batch**.

Screenshots (not committed): `iphone-*` and `ipad-*` captures under `.amp/in/artifacts/inbox-import/proof/`.

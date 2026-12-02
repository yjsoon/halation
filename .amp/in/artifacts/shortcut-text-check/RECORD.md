# Check Text for a Transaction (Shortcuts action into the Inbox)

- Base revision: 7b7ed395 plus this round's uncommitted changes
- Recipe: `.cursor/skills/verify-howmuch/features/ios-share-and-screenshots.md`, sub-feature `shortcut-text`
- Device: Amp Mac satellite (macos-27, Xcode 27.3 beta 2), iPhone 17 simulator, iOS 27.3, both accessibility settings on
- Data: synthetic only. Local mode ("Start on this iPhone"), accounts `Everyday Account`, `DBS Altitude` (Skill & Memory note `My DBS Altitude Visa is the card ending 1234.`), `UOB One 5678`, `GrabPay Wallet`. No AI provider; Apple Intelligence fails on this simulator, so every row is read by the line rules.
- Driver: AXe 2.2.0 against the real Shortcuts app. Shortcut: Receive input from Share Sheet, Check Text for a Transaction (Text = Shortcut Input), Show Content. Each sample ran with `xcrun simctl openurl "$UDID" "shortcuts://run-shortcut?name=New%20Shortcut&input=text&text=<encoded>"` while Halation was in the background. Source of truth: `{appGroup}/Jobs/*/job.json`.

## Results

Before the change, `IntakeLineParser` returned no row for any of the five alert sentences below and read `Amount` as the payee of the labelled alert (red run of the new `IntakeLineParserTests`).

| Text sent | Shortcut answer / job | Account and Why reason |
| --- | --- | --- |
| `DBS Card Alert: A purchase of SGD 12.50 was made on your card ending 1234 on 29 Nov at GRAB*GRABFOOD. …` | first run (before the background fix) `Still reading…`; job read on opening: New, outflow 12.50, payee GRABFOOD, 29 Nov | DBS Altitude, `Card ending 1234 is DBS Altitude` (from the account note) |
| `UOB: You made a payment of SGD 45.00 at NTUC FAIRPRICE using card ending 5678 on 28/11/26.` | `$45.00 to NTUC FAIRPRICE on UOB One 5678, waiting in your Inbox to approve.` | UOB One 5678, `Card ending 5678 is UOB One 5678` |
| `You have received SGD 30.00 from TAN AH KOW via PayNow on 29 Nov 14:02.` | Needs you, inflow 30.00 | none: `Couldn’t tell which account this belongs to.` |
| `You paid $8.40 to Kopitiam Bedok` | Needs you, outflow 8.40 | none |
| `Refund of S$19.90 from LAZADA has been credited to your card ending 1234.` | New, inflow 19.90 | DBS Altitude, card digits |
| `Paid $15.00 to Ah Hock Fishball from GrabPay Wallet on 29 Nov` | New, outflow 15.00 | GrabPay Wallet, `Named in the text` |
| `Lunch at Maxwell 6.50` | Needs you, payee `Lunch at Maxwell`, 6.50 | none |
| `Card transaction alert / Amount: SGD 6.80 / Merchant: YA KUN KAYA TOAST / Your available balance is SGD 1,020.00.` | Needs you, 6.80 (not the balance), payee YA KUN KAYA TOAST | none |
| `Your OTP for a SGD 25.00 transaction at SHOPEE is 482913. Do not share it.` | `Not a transaction. Nothing was added.`, no job | |
| `Your transaction of SGD 12.50 at ZARA was declined.` | `Not a transaction…`, no job (13 jobs before and after) | |
| `Your card ending 1234 statement balance of SGD 1,234.56 is due on 15 Dec.` | `Not a transaction…`, no job | |
| `See you at 7pm at Maxwell!`, `Get 20% off your next ride with code RIDE20` | `Still reading…` (no reader could run in the background); opening Halation read them and discarded both, no batch, no notification | |

History, category and parameters:

1. Approved the GRABFOOD row with category Eating out (Just this once, no learned rule). Then `You paid $9.80 to GRABFOOD`: `$9.80 to GRABFOOD on DBS Altitude, waiting in your Inbox to approve.`, category Eating out filled from the payee's history, Why `GRABFOOD was last paid from DBS Altitude`.
2. Source `GrabPay`, Usual Account `Everyday Account`: `Payment successful. You paid S$9.90 to Toast Box` went to GrabPay Wallet (`Account from the source “GrabPay”`). `UOB: … COLD STORAGE using card ending 5678 …` still went to UOB One 5678: digits in the text beat the source and the usual account.
3. Source that names no account (`Bank SMSGrabPay`, a typing slip that still names none), Usual Account `Everyday Account`: the PayNow receipt went to Everyday Account (`Usual account for this shortcut`).
4. Final build: `DBS Card Alert: … SGD 7.20 … card ending 1234 … KOUFU PTE LTD.` went to DBS Altitude with Everyday as the usual account; `Your OTP is 551203…` made no job.
5. Inbox list titles batches by payee; Accounts band, review screen and Why sheet as in the screenshots shown in the thread.

## Checks

- `scripts/ios-xcodebuild.sh test -- -only-testing:HowMuchTests` on the iPhone 17 (fresh: `build-for-testing succeeded; products match this worktree`): 824 tests, 1 skipped, 0 failures. `IntakeLineParserTests` 50 tests, 0 failures.
- `scripts/check.sh` steps on the orb (the Mac mirror has no git checkout to diff against): web and worker typecheck pass, `verify-ios-confirm-presentation` and `verify-ios-disclosure-chevron` pass, `bun test` 769 pass, 0 fail. No media in the index.

# iPad key commands: ⌘N and ⌘F

Feature: `capture-key-command` ([iOS capture](../../../../.cursor/skills/verify-howmuch/features/ios-capture.md)) and ⌘F register search.

## Setup

- Code: this commit. The full table below ran before the rebase onto `2ba161ae`; the rows marked (rebased) were driven again on builds of the head rebased onto `2ba161ae` and then `b99625e8`. The landing run below covers the head on `68ed891f`.
- Amp Mac satellite, macos-27 image, Xcode 27.3 beta 2. Simulator `iPad Pro 11-inch (M5)`, iOS 26.5, portrait, I/O > Keyboard > Connect Hardware Keyboard on.
- `scripts/ios-xcodebuild.sh build` with `SIMULATOR_UDID` set to the iPad, then `simctl install` and `launch`.
- Local mode (**Start on this iPad**), no server. One synthetic account, `Test Wallet` (Checking, 0.00). The local stack recipe was not run: the satellite could not reach github.com.
- Keys sent as real macOS keystrokes to Simulator (System Events `keystroke "n" using command down`); taps as CGEvent clicks.

## Steps and results

| Step | Expected | Observed |
| --- | --- | --- |
| All Transactions register, ⌘F | Search drawer opens, field focused | Pass; typing "zz" filled the field |
| Test Wallet register, ⌘F, type "lunch" | Search opens in this register | Pass, "0 matching transactions" |
| Test Wallet register, ⌘N | Add Transaction, Account `Test Wallet` | Pass |
| Rewards tab, ⌘F | Nothing | Pass |
| Back to Accounts (Test Wallet), ⌘F (rebased: type "lunch") | Search opens | Pass, also rebased |
| Switch to All from the sidebar, ⌘F | Search opens in All | Pass |
| New Account sheet up, ⌘F then ⌘N, then save | Nothing behind or after | Pass, register unchanged, no capture after save |
| Add Transaction up with −0.29 typed, ⌘N then ⌘F, then Cancel | Amount kept, nothing after | Pass |
| Edit Account sheet (from register title) up, ⌘F then ⌘N, then Escape | Nothing behind or after | Pass |
| Rewards tab, then Accounts, ⌘N | Add Transaction opens | Pass, also rebased |
| (rebased) Add Transaction up, ⌘F, then Cancel | No search behind or after | Pass |
| (rebased) Switch to All from the sidebar, ⌘F | Search opens in All | Pass |

## Failures found and fixed while driving

- A ⌘F shortcut added only while a register was on screen fired at launch but never again once removed and re-added. Disabling and re-enabling it failed the same way (logged: no key event reached the action). The root now keeps ⌘F mounted and enabled; it does nothing when no register is on screen.
- Switching registers from the sidebar runs the new register's `onAppear` before the old one's `onDisappear` on the same state, so a Boolean "on screen" flag ended false. Registers now register and unregister by ID in `RootChromeState`.

## Landing run on `68ed891f`

On a fresh satellite, a clean clone of `origin/main` at `68ed891f` with this commit applied. iPad Pro 11-inch (M5), iOS 26.5, local mode, accounts `Test Wallet` and `Second`.

| Step | Observed |
| --- | --- |
| New Account up, ⌘F then ⌘N, then Save | Nothing opened; Save still created `Second` |
| Test Wallet register, ⌘N | Add Transaction, Account `Test Wallet` |
| Add Transaction up with −0.02 typed, ⌘N then ⌘F, then Cancel | Amount kept; no search behind or after |
| Rewards, ⌘F | Nothing |
| Back to Accounts (Test Wallet), ⌘F, type "lunch" | Search opened with "Lunch" |
| All, ⌘F | Search opened |
| Edit Account up (from the register title), ⌘F then ⌘N, then Escape | Nothing behind or after |

`scripts/check.sh` with `SIMULATOR_UDID` set to iPhone 17 and both accessibility settings written: web and worker typechecks, `verify-ios-confirm-presentation`, `verify-ios-disclosure-chevron` and `bun test` (769 pass, 0 fail) exit 0; `scripts/ios-xcodebuild.sh test -- -only-testing:HowMuchTests` ran a fresh build-for-testing, 824 tests, 1 skipped, 0 failures; `check: pass`.

## Earlier checks at the head rebased onto `b99625e8`

- `HOWMUCH_SIM_DEVICE="iPhone 17" scripts/ios-xcodebuild.sh test` (simulator accessibility settings written first): fresh build-for-testing, products match this worktree; 824 tests, 1 skipped, 0 failures.
- Linux: `apps/web` and `apps/worker` typecheck, `verify-ios-confirm-presentation`, `verify-ios-disclosure-chevron`, `bun test` 769 pass, 0 fail.

Screenshots stay out of git; they are attached to the thread.

# iOS relaunch restore: last tab and open register

Root navigation (tab, iPhone More destination, open account register) is kept in the window's scene storage and restored when Halation relaunches after iOS terminated it. Only navigation identifiers are stored: the connection fingerprint (server, plan, user), the tab, the tab bar tab under Assistant and the account id. Nothing else (no balances, no search text).

## Setup

- Mac satellite (macos-27, Xcode 27.3 beta 2). Simulators: iPhone 17 (`B2F00C55-…`, iOS 27) and iPad Pro 11-inch (M5) (`D7EE0C96-…`).
- `control-howmuch launch` isolated stack, `doctor` all `ok`. Owner `verifier` created through `/api/auth/setup` with the disposable bootstrap token.
- A second, empty plan `second-plan` (`Second Demo`) added to the local D1 database with `verifier` as owner, so sign-in offers two plans.
- App built with `scripts/ios-xcodebuild.sh build`, installed with `simctl install`, signed in to `http://127.0.0.1:{api_port}` as `verifier`, plan `HowMuch Demo`.

## Method

Each case: put the app in the state, press Home (`axe button home`) so iOS saves scene state, `xcrun simctl terminate`, then `xcrun simctl launch` (or `simctl openurl` for the deep link) and read the accessibility tree with `axe describe-ui` about six seconds later.

- Switched plan: while the app was terminated, `planID` in `HowMuch.APISettings` was rewritten in the app container's preferences with `simctl spawn … defaults write <container plist path>`.
- Deleted account: while the app was terminated, `accounts.deleted = 1` was set for the account, and the plan's `server_knowledge` bumped. `GET /v1/plans/local-plan/accounts` no longer listed it.

## Results

| Device | Case | Before terminate | After relaunch | Expected |
| --- | --- | --- | --- | --- |
| iPhone 17 | Open register | Everyday Account register | Everyday Account register | ✓ |
| iPhone 17 | Rewards tab | Rewards | Rewards | ✓ |
| iPhone 17 | Insights tab | Insights | Insights | ✓ |
| iPhone 17 | Assistant (More, opened from Insights) | Assistant over Insights | Assistant; Back returns to Insights | ✓ |
| iPhone 17 | Deleted account | Rainy Day Saver register, then account deleted | Accounts overview listing Everyday Account and Travel Card | ✓ |
| iPhone 17 | Switched plan | Rewards on HowMuch Demo, plan set to Second Demo | Accounts, "No Accounts" | ✓ |
| iPhone 17 | Control, no link | Rewards | Rewards | ✓ |
| iPhone 17 | Deep link `howmuch://inbox` cold launch | Rewards | Accounts › Inbox, "Nothing waiting" | ✓ |
| iPad Pro 11 | Open register | Travel Card register (split) | Travel Card register | ✓ |
| iPad Pro 11 | Assistant sidebar tab | Assistant | Assistant | ✓ |
| iPad Pro 11 | Insights tab | Insights | Insights | ✓ |
| iPad Pro 11 | Deleted account | Travel Card register, then account deleted | Accounts, default split Everyday Account | ✓ |
| iPad Pro 11 | Switched plan | Insights on HowMuch Demo, plan set to Second Demo | Accounts, "No Accounts" | ✓ |
| iPad Pro 11 | Deep link `howmuch://inbox` cold launch | Rewards | Accounts › Inbox, "Nothing waiting" | ✓ |

## Not exercised

- Home-screen Add Expense quick action and card-reminder notification taps on a cold launch: `simctl` cannot trigger them. The quick action leaves a pending capture, which skips the restore; the reminder uses `RootChromeState.showAccount`, which also routes the Inbox notification and link, and marks the launch as explicitly routed so the restore does not replace it.
- On a cold launch with a cached snapshot that still lists a since-deleted account, the register can show from the snapshot until the first fresh load removes the account. By 1.5 seconds after launch the app was already on the Accounts overview.

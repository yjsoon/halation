# Register reward rows: refresh after a write, not on older pages

- Revision: measured on `dd6029d4`, landed on `d7c2d143`, with the diff to `apps/ios/HowMuch/Views/RewardsView.swift` (`RegisterRewardsLoader.fetchKey`) and `apps/ios/HowMuch/AppModel.swift` (`storeRegisterRewards`).
- Stack: the real Worker (`scripts/local-worker.sh start`, env `local`) over a local D1 holding a synthetic 56,000-transaction plan `perf-plan`. The plan was imported with `scripts/import-ynab-export.ts` from a generated register: 18 accounts, fake merchant names, ten years. Owner `perfowner` was created through `POST /api/auth/setup`; the app session came from `POST /api/auth/token`.
- Card: `fixtures/rewards-account-config.json` put on the synthetic "Travel Card" account with `PUT /api/rewards/accounts/{id}/config`.
- App: Release optimisation, iPhone 17 simulator (iOS 26.5), Xcode 27.3 beta 2. A scratch XCTest, not committed, hosts the real `RootTabView` and `AppModel` signed in to that Worker and does the following:
  1. Opens Travel Card with `RootChromeState.showAccount`.
  2. Waits for the register's reward row.
  3. Loads three older pages with `loadOlderTransactions`.
  4. Saves a new $100.00 outflow on the card with `AppModel.commit`, then `waitForOutboxDrain`.
  5. Waits up to 20 s for the row's period spend to rise by 100.
- Request counts come from the Worker log, with a marker request before each step.

## Expected

The reward row shows the new purchase without leaving the register. Loading older pages makes no Rewards requests.

## Observed

| Step | Before (origin/main) | After (this change) |
|---|---|---|
| Open card register | 2 `GET /api/reports/rewards` | 2 (unchanged) |
| Load 3 older pages | 3 `GET /api/reports/rewards` (98, 99, 130 ms server) | 0 |
| Save $100 purchase | `POST /v1/plans/perf-plan/transactions` 201, then 1 `GET /api/reports/rewards` | same |
| Reward row period spend | 52,351.02 → 52,451.02, test passed | 52,251.02 → 52,351.02, test passed |

The two runs used the same plan one after the other, so the "before" run starts from the "after" run's purchase.

## Checks

- `scripts/ios-xcodebuild.sh test` on iPhone 17 (accessibility settings on): 824 tests, 0 failures, 1 skipped (opt-in live model test).
- `scripts/check.sh` on the Mac satellite: pass, at `dd6029d4` and again rebased on `d7c2d143`. The mirror has no git, so the base was recreated from `origin/main`'s versions of the two files.

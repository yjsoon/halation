# Privacy cover in the app switcher: verification record

- Base revision: a3c3aeab (origin/main at the time was 4b5f1795), plus the uncommitted round: `apps/ios/HowMuch/Support/PrivacyCover.swift` (new), `HowMuchApp.swift`, `SettingsView.swift`, `project.pbxproj`.
- Machine: Amp Mac satellite, macos-27 image, Xcode 27.3 beta 2, simulators on iOS 26.5 (iPhone 17, iPad Pro 11-inch M5) and iOS 27.3 (iPhone Duo).
- Data: local mode ("Start on this iPhone/iPad"), one synthetic account `Demo Saver` with balance 4321.00. No server, no real data.

## Steps

1. Enable both simulator accessibility defaults on the iPhone 17, then `scripts/ios-xcodebuild.sh test`, then install and launch the app.
2. Add the synthetic account through the New Account sheet (AXe taps and typing).
3. For each appearance (`xcrun simctl ui <udid> appearance light|dark`): open the app switcher (Simulator Device > App Switcher), screenshot, tap the card to return; repeat with the Add Transaction sheet open.
4. Settings > Privacy > Hide in app switcher: switch off (`hide-in-app-switcher`, accessibility value 1 -> 0), repeat step 3.
5. Repeat steps 2 to 4 on the iPad.
6. iPhone Duo: open the switcher on the outer display (hinge 0), then set the hinge to 180 and open it on the inner display.

## Expected and observed

| Case | Expected | Observed |
| --- | --- | --- |
| Toggle on, light/dark, with and without sheet (iPhone 17, iPad) | Card shows only the Welcome wordmark and full-width landscape (rerun after replacing the brand-mark design) | Pass, 8 of 8 |
| Toggle off, same states | Card shows the live screen as before | Pass, 8 of 8 |
| Return from switcher | Same screen, sheet still open, no prompt | Pass: `Heading 'Add Transaction'` still in the accessibility tree after return |
| Preference persisted | `HowMuch.privacyCover.enabled` false after toggling off | Pass (app container plist) |
| iPhone Duo outer and inner display, toggle on | Both covered | Pass |

## Checks

- `scripts/ios-xcodebuild.sh test` (iPhone 17, fresh build-for-testing exit=0): 824 tests, 1 skipped, 0 failures.
- `scripts/check.sh` on a clean clone at a3c3aeab with the round applied: web and worker typecheck exit=0, `verify-ios-confirm-presentation` and `verify-ios-disclosure-chevron` exit=0, `bun test` 769 pass 0 fail, HowMuchTests 824 tests 0 failures, `check: pass`.

## Not exercised

- A second iPad window (two scenes side by side); the Duo run covers two scenes of one app.
- Reduce Motion: the code removes the cover without the 0.2 s fade when it is on; not captured on video.

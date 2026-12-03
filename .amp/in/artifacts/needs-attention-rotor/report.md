# Needs attention rotor in statement batch review

Base: `origin/main` d7c2d143 plus the uncommitted change to `IntakeReviewView.swift` and `IntakeProposalRow.swift`. Amp Mac satellite, Xcode 27.3 beta 2, simulators iPhone 17 (B2F00C55-FEA2-43F5-83CA-1449E571CA10) and iPad Pro 13-inch (M5) (AE947EB0-823E-4FE1-A048-64EF4393A9FA), both with `AccessibilityEnabled` and `ApplicationAccessibilityEnabled` set before any test run.

## Fixture

A synthetic `proposed` job of 30 New rows, `Payee 00` to `Payee 29`, saved through `IntakeJobStore` and rendered in `IntakeReviewView` inside the `SnapshotSurface` harness at full screen size. Rows 02, 09, 15 and 21 have no account and row 27 has no amount, so 5 rows are incomplete. The probe was a temporary XCTest appended to `CaptureSnapshotTests.swift` for the run and then removed. It is not committed.

## Steps

1. Find the custom rotor named `Needs attention` on the screen's accessibility elements.
2. Step it as VoiceOver does: call its search block with `.previous` until it runs out, then with `.next` until it runs out. After each step, wait 0.6 s and record the target's label and whether its frame is inside the window.
3. Read the approval warning from the accessibility tree at each checkpoint.
4. Through `IntakeCoordinator`: pick an account for row 09 and skip row 21; include row 21 again; then fix rows 02, 15 and 21 and skip row 27.

## Results

At the start, rows 04 to 29 (iPhone) and 08 to 29 (iPad) were offscreen.

| Checkpoint | Warning | Rotor entries (iPhone 17 and iPad, the same) |
|---|---|---|
| Initial | 5 rows can’t be approved yet | 02, 09, 15, 21, 27 |
| Fixed 09, skipped 21 | 3 rows | 02, 15, 27 |
| Included 21 again | 4 rows | 02, 15, 21, 27 |
| All fixed or skipped | no warning | none |

Every jump left its target row onscreen, including the rows that started offscreen: iPhone frames near y=272 of 874 and iPad frames near y=447 to 658 of 1376. The screenshots show no new visible control. Approve still reads `Approve all 25`, as before.

## Checks

- `scripts/ios-xcodebuild.sh test` on iPhone 17: build-for-testing exit 0, products match the worktree, 824 tests, 0 failures, 1 skipped.
- `scripts/check.sh` steps for this diff: web and worker typecheck exit 0, `verify-ios-confirm-presentation` and `verify-ios-disclosure-chevron` exit 0, `bun test` 769 pass and 0 fail, `scripts/ios-xcodebuild.sh test -- -only-testing:HowMuchTests` exit 0 with 824 tests, 0 failures, 1 skipped. The Bun steps ran on the orb and the iOS step ran on the Mac, because the Mac mirror has no git history for the script to diff against.

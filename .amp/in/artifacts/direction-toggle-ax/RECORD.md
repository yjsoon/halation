# Transaction form: Outflow/Inflow stacks at accessibility sizes

Base revision: `59bb8993` (main), plus the uncommitted change to `apps/ios/HowMuch/Views/TransactionFormView.swift`.

## Change

- `directionToggle` no longer caps its text at XXXL. At accessibility Dynamic Type sizes (`dynamicTypeSize.isAccessibilitySize`) the two choices stack vertically, each the full width of the amount header, and the labels wrap instead of shrinking.
- At standard sizes, up to XXXL, it is the same side-by-side capsule as before, with the same 32pt inset.
- Stacked, the track and the selected fill are rounded rectangles (16pt and 13pt, concentric) instead of capsules, whose radius would clip the rows.
- Each choice is still its own button with the `isSelected` trait on the chosen one. Nothing else in the file changed; the floating Save and Date & Schedule repeat code is untouched.

## Setup

- Amp Mac satellite, macos-27 image, Xcode 27.3, iOS 26 simulators: iPhone 17 (402x874pt) and iPhone SE (3rd generation) (375x667pt), with `AccessibilityEnabled` and `ApplicationAccessibilityEnabled` set on both.
- A scratch XCTest (not committed) rendered `TransactionFormView(draft:isEditing: false)` from `SnapshotHarness` with a synthetic draft (account `acct-everyday`, amount 0), at `.large` (default), `.xxxLarge`, `.accessibility1` and `.accessibility5`, light and dark, with Outflow and with Inflow selected. It saved each render and read the Outflow and Inflow nodes (label, button and selected traits, frame) from the accessibility tree through `SnapshotSurface`. At AX5 it activated Inflow through accessibility and read the traits again.

## Results

Accessibility tree, both phones, light and dark alike:

| Size | iPhone 17 frames (x, y, w, h) | iPhone SE frames | Layout |
| --- | --- | --- | --- |
| Default | Outflow (63, 143, 138, 34), Inflow (201, 143, 138, 34) | (63, 101, 124.5, 34), (187.5, 101, 124.5, 34) | Side by side, unchanged |
| XXXL | Outflow (63, 143, 138, 41.3), Inflow (201, 143, 138, 41.3) | (63, 101, 124.5, 41.5), (187.5, 101, 124.5, 41.5) | Side by side, unchanged |
| AX1 | Outflow (31, 143, 340, 46), Inflow (31, 189, 340, 46) | (31, 101, 313, 46), (31, 147, 313, 46) | Stacked |
| AX5 | Outflow (31, 143, 340, 74.7), Inflow (31, 217.7, 340, 74.7) | (31, 101, 313, 74.5), (31, 175.5, 313, 74.5) | Stacked |

- Labels read `− Outflow` and `+ Inflow`, both with the button trait, in every case.
- The selected trait is on Outflow for an outflow draft and on Inflow for an inflow draft. At AX5, activating Inflow moved it from Outflow to Inflow on both phones.
- Screenshots: no clipped or shrunk labels at any size; the inflow lime header and the dark-mode fills draw correctly around the stacked rows.

Raw accessibility dumps: `17-ax.txt` and `se-ax.txt` in this folder. Screenshots are kept out of git and shown in the thread instead.

## Checks

Fresh clone of `59bb8993` on the Mac with the change applied, `SIMULATOR_UDID=<iPhone 17> scripts/check.sh`, after removing the scratch test:

- web and worker typecheck, `verify-ios-confirm-presentation`, `verify-ios-disclosure-chevron`: exit 0
- `bun test`: 769 pass, 0 fail
- `scripts/ios-xcodebuild.sh test -- -only-testing:HowMuchTests`: `runner: build-for-testing finished in 144s exit=0`, `products match this worktree`, `Executed 824 tests, with 1 test skipped and 0 failures (0 unexpected)` (the skipped test is the live Foundation Models test)
- `check: pass`

The `ios-capture` recipe was not run: it drives a local stack through save and duplicate, which this change does not touch.

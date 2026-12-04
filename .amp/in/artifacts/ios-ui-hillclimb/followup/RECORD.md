# iOS UI hillclimb follow-up: low notes, coverage gaps and VoiceOver

Thread: https://ampcode.com/threads/T-01a1f3cf-8128-710e-a8ba-2186e0e57d4f. It reviews what the hillclimb (`../lead/RECORD.md`) left open. The findings, scores and the decision list for YJ are in the hillclimb artifact, section "Follow-up review, 19 Nov".

## Revision and setup

- Base: `origin/main` `3d9eb8e2` ("before"). One commit per fix on top, each with a `Finding:` trailer where it closes a numbered finding.
- Amp Mac satellite `macos-27`, `mac.large`, Xcode 27.3. Simulators on iOS 27.3: iPhone 18 Pro, iPhone SE (3rd generation), iPhone Duo, iPad Pro 13-inch (M5). Both accessibility settings written on each simulator first.
- Disposable verify stack on the orb (`control-howmuch launch`), seeded with `../kit/seed-audit.ts`, API port forwarded to the Mac. Payment terms (statement day 1, due gap 25) put on Travel Card and Platinum Cashback Card through the API so Payments due shows. Synthetic data only.
- "Before" is a build of `3d9eb8e2` and "after" a build of the branch, both with `scripts/ios-xcodebuild.sh build`, installed with `xcrun simctl install`. Driven with `axe` (tap, touch, swipe, rotate, hinge, describe-ui). iPhone SE landscape comes from Device Hub's Device > Orientation menu, scripted with `osascript`.
- Frames are `[x, y, width, height]` in points. "Largest size" is `accessibility-extra-extra-extra-large`. Screenshots are not in git.

## Fixes

| Finding | Device and state | Before | After |
| --- | --- | --- | --- |
| 2PD-23 | iPad Pro, portrait, More > Settings > Skill & Memory | iPhone symbol beside "Stored on this iPad" | iPad symbol; iPhones keep the iPhone symbol |
| 2PD-21 | iPad Pro, largest size, same page | chevron alone on a fourth line at x 270, row `[242,634,548,336]` | chevron `[745,662,22,39]` at the trailing edge on the symbol's line, row `[242,634,548,284]`. iPhone SE at the largest size: chevron `[314,388,22,39]`, "documents" whole |
| 2PD-20 | iPad Pro, `large`, Rewards > Summary | caption and Flag menu at x 20 (the 4pt padding put the caption's text at about x 24), "Qualifying spend" at x 40 | caption, Flag menu and "Totals" all start at x 40 in the screenshot; Range Report's filter bar keeps its zero insets |
| 2IP-33 | Accounts > Scheduled, "Transfer to Rainy Day Saver" | 18 Pro `extra-extra-large` `[32,318,108,77]` (3 lines), SE `large` `[32,246,140,20]` (cut) | 18 Pro `extra-extra-large` `[32,318,166,51]` (2 lines), `extra-large` `[32,304,166,23]`; SE `large` `[32,246,166,20]`. SE from `extra-extra-large` up unchanged ("Repeats monthly" sets the amount column there). Amount on one line at every size |
| 2IP-29 | iPhone 18 Pro, largest size, Rewards > Travel Card open | Period "1 Nov to 30 N…" `[32,458,319,50]`; button "View / Transaction / s" `[32,661,338,187]` | Period whole on three lines `[32,370,297,148]`; button "View / Transactions" `[32,672,338,124]`. iPhone SE the same. `large`: Period beside its title `[154,285,216,16]`, button 44pt high, as before |
| 2IP-32 | iPhone SE, `large`, long press Wallet | lifted preview about 183pt wide, a pill | preview the row's width (343pt). A pressed middle row's wash is still square across the card (2IP-27 holds) |
| 2DU-12, 2IP-30 (chart label) | iPhone SE, largest size, Insights | Income vs Spending "Jan 26" `[8,…,118,48]`, "Nov" `[300,…,69,48]`, both cut at the card's edges; Net Worth "Jan 26" at x −4 | "Jan 26" at x 24 and "Nov" ends at x 351, inside the card on both charts. Duo closed display, dark, largest size: "Jan 26" x 24, "Nov" ends at x 358, inside its 350pt card |
| VoiceOver | iPhone 18 Pro, Spending Breakdown | month arrows read "Back" and "Forward" | "Previous month" and "Next month" |
| VoiceOver | iPhone 18 Pro, Add Transaction | memo field `TextField ''` (prompt only) | `TextField 'Memo'`, value "Enter a memo…" while empty. `testAddTransactionMemoFocusHidesCalculatorKeypad` finds the field by the new label |

## Coverage checks, no code change

- Duo Conversation dock (after 2IP-31's fix `5a34c539`), dark, keyboard up, draft "Lunch at Toast Box 7.60": closed portrait `large` Send `[312,312,44,44]` above the keyboard's top at about y 373; closed portrait and closed landscape at the largest size and at `large`, and open flat at `large` and the largest size: Send and + whole above the keyboard in each screenshot.
- iPhone SE, portrait, largest size: tours of groups A (Settings, AI provider, Connection, Import & Export), C (Platinum Cashback Card, Travel Card, New, All), D (Add Transaction), F (board, open card, Summary), G (Insights, Spending Breakdown, Net Worth) and I (Payments due, Schedule payment). Only known items seen: "Re- / wards import & export" (2IP-23), "Ever…ount" (2IP-12), "Not reconciled yet" / the sun (IP-17, LEAD-02).
- iPhone 18 Pro, portrait, `large`: the same groups. Nothing new.
- iPhone SE, landscape, `large` and largest size: Accounts, Scheduled, Schedule payment, New, Add Transaction, Rewards and an open card, Insights, Spending Breakdown, Settings, Assistant. Nothing cut or covered beyond the portrait items. The register tour missed Platinum Cashback Card (the scroll did not reach it), so a register in SE landscape is not checked.
- VoiceOver, iPhone 18 Pro, `large`, by the accessibility tree (no VoiceOver run): Accounts, Scheduled, a register, New, Add Transaction, Rewards, Insights, Spending Breakdown, Settings, Assistant, Conversation. Unlabelled controls found: the month arrows and the memo field (fixed). The other unlabelled nodes are system children of labelled menus and switches ("Organise accounts", "Options for …", "Cards, Featured", the switches in Settings and the form), which VoiceOver reads by their parent.

## Round 2, 4 Dec: YJ's held decisions

YJ decided the nine held findings and asked for the recommended fixes. This round builds the seven that change something; 2IP-12 stays as it is.

- Base: `origin/main` `d29a44c7`. Same Mac setup on Xcode 27.3 with iOS 27.2 simulators (iPhone 18 Pro, iPhone SE, iPad mini A20 Pro). New disposable stack, seeded with `../kit/seed-audit.ts`. Travel Card got one synthetic red-flagged $250.00 spend dated 2 Dec, so its minimum is met.
- After: build of the branch, signed in on each simulator, at `large` and light appearance.

| Finding | Device and state | Before | After |
| --- | --- | --- | --- |
| IP-17 | 18 Pro, Everyday Account register | `Button 'Not reconciled yet'` | `Button 'Not reconciled' [16,167,83,14]`, the same words as the sunrise header |
| IP-19 | 18 Pro, Accounts > Scheduled | `Refresh scheduled transactions` and `Add scheduled transaction` in the bar | only `Add scheduled transaction [346,66,36,36]`; pull to refresh unchanged |
| 2PD-13 | 18 Pro, long press Everyday Account | "Groups" | `Button 'Groups…' [76,494,250,42]` |
| 2IP-08 | iPhone SE, New register | title "…" beside "Approve all (2)" | `Heading 'New' [72,32,36,21]` beside `Button 'Approve all' [142,24,102,36]` |
| IP-18 | 18 Pro, Accounts > + | ✕ and ✓ icons | `Button 'Cancel' [20,82,78,36]`, `Button 'Save' [320,82,62,36]` (dimmed until a name is typed) |
| 2PD-08 | iPhone SE, Travel Card register | "💳 Travel Card" title | title "Travel Card" `[72,32,112,20]`, no icon. The 18 Pro (402pt) keeps the icon. The UIKit bar behind the Experimental switch follows the same rule |
| 2PD-05 | iPad mini, portrait, sidebar hidden, Rewards | card 640pt wide in a 756pt board | `Button 'Travel Card' [0,190,756,82]`, the board's width. Accessibility sizes and phones keep their caps |
| 2PD-07 | unit test | `testLedgerLoadDuringHorizonFillStillEndsTheFill` failed: "the parked fill must end once its response lands" | passes; `NarrowRefreshTests` and `RegisterApprovalTests` 20 tests, 0 failures |

2PD-07's cause: a register horizon fill only ended its count if no newer ledger load had started, so a load during a fill (as after a cold launch) left `isFillingHorizon` true for good. Each fill now ends its own token. The cold-launch blank register itself was not reproduced on a simulator in this round.

## Round 3, 4 Dec: the proposals YJ approved

YJ approved the tabled proposals and the follow-up's recommendations. This round builds the six that are small; proposal 7 is tabled again (below).

- Base: `origin/main` `e82c7e36` (the UIKit register is on by default, so every register check here is on the UIKit list). Same Mac and stack as round 2.
- Before: a build of `e82c7e36`. After: a build of the branch. Both installed in turn on the same simulators, light appearance.
- Steps: `capture.sh before|after` drives each screen with `axe` (Settings > Skill & Memory; Insights > Money Age; Accounts at `extra-extra-extra-large` on the SE; Organise accounts > Manage Groups and Choose Favourites; Travel Card register, its rewards row, Actions > Reconcile).

| Proposal | Device and state | Before | After |
| --- | --- | --- | --- |
| 4 Skill & Memory | 18 Pro, `large` | large title on the beige canvas, white card rows | inline title `Heading 'Skill & Memory'`, the grey grouped list of Settings; the two skill editors also use the grey colours |
| 5 Money Age | 18 Pro, `large`, by month | September to June as full rows with "—" and "Matched $0.00" | `GenericElement 'September 2026, no activity' [32,604,338,18]` and the same for August, July and June; months with figures unchanged |
| 6 Shortcut tiles | iPhone SE, `extra-extra-extra-large` | New, Scheduled and All stacked tiles, 106pt each; the first account is off screen | `Button 'Scheduled' [16,199,343,59]`, icon and title in a row; Everyday Account at y 442 on the first screen. The 18 Pro at `large` keeps three tiles side by side |
| 8 Sheet pass | 18 Pro, `large` | Account Groups white with a large title; Choose Favourites grey with a large title; Reconcile and Rewards card details grey | all four on the beige canvas with small centred titles; New Group, Edit Group, Groups for, Reorder, Payment reminders and Schedule payment the same. Settings stays grey |
| 10 Reconcile caption | 18 Pro, Travel Card register, minimum met | "Not reconciled" beside the balance | `Button 'Not reconciled'` under the balance, as in the plain header |
| 13 Dates | iPad Pro, `accessibility-extra-extra-extra-large`, Insights > Net Worth | `StaticText '-$250.00 since 30 Nov 2026'` wrapped as "since 30 / Nov 2026" | `StaticText '-$250.00 since 30\xa0Nov 2026'` wraps as "since / 30 Nov 2026" |

Proposal 7 (sheet actions on the iPhone Duo's outer display), tested on the Duo, closed, portrait, `large`, at `e82c7e36` plus a throwaway change: Settings' Done and Payment reminders' Cancel and Save scroll away with the list (reproduced). A toolbar button with an icon (`Button("Done", systemImage: "checkmark")`) moves into the display's side column and stays after scrolling, but the same button shows ✓ instead of "Done" on the 18 Pro too. `.labelStyle(.titleOnly)` keeps the word and scrolls away; `.labelStyle(.titleAndIcon)` still draws only the icon. Keeping words (IP-18) and visible actions needs an outer-display check, which the system does not document, across 52 toolbar actions in 20 files. Not small, so tabled; the throwaway change was not kept.

HowMuchTests on the branch, iPhone 18 Pro: "Executed 825 tests, with 1 test skipped and 0 failures (0 unexpected)". No test compared the date strings, so none changed.

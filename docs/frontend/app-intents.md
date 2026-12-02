# App Intents — Shortcuts capture

Design only. No Swift in this slice. Paired with [#87](https://github.com/yjsoon/halation/issues/87) intake (compose, share, reader) and the capture UI in [`intake-ui.md`](./intake-ui.md).

**v1 is structured.** Shortcuts exposes amount, payee, category, flag, memo, account, date, direction, cleared. The user lands on the existing **Add Transaction** sheet, already filled. They tap Save. Nothing is recorded until then.

**Later** is unstructured: a second intent (or the share sheet) hands text or an image to the same inbox + `SlipReader` + density rule. Not a third confirmation UI. Not Foundation Models inside the intent process.

## Shared door

Today four doors already fight:

| Door | What it does now |
| --- | --- |
| Tab + | `isShowingCapture = true` → `AddTransactionSheet` always seeds a **fresh** draft |
| Home-screen Quick Action | `QuickAction.pendingCapture` bool + notification → same blank sheet |
| Duplicate for Today | **Separate** `.sheet(item:)` with `TransactionFormView(draft:)` |
| Intake / share (planned) | Prefill `TransactionDraft`, or review list when `N > 1` |

The App Intent is a fifth door. Do not add a sixth sheet.

Replace the bool with one **identifiable** request, presented with `.sheet(item:)` (same trick as Duplicate’s `DuplicateDraft` wrapper). `@State` in `TransactionFormView` only honours its initial value; `isPresented` cannot swap a live form.

```
struct CaptureRequest: Identifiable, Equatable {
  let id: UUID
  let connectionFingerprint: String?   // catalog / plan; drop on mismatch or signed-out
  enum Kind {
    case blank
    case draft(TransactionDraft)
    case inbox                          // later: share / screenshot / text-or-image intent
  }
  var kind: Kind
}
```

`AppModel.presentCapture(_ request:)` only **writes** the slot. It does not present over an existing sheet.

Handoff: `@MainActor @Observable CaptureRouter.shared.pending`. `AddTransactionIntent.perform()` and the Quick Action scene delegate write this. `RootView` consumes it on `onAppear`, `.onChange(of: pending)`, and `scenePhase == .active`, **only when no other sheet is up**. Count presented sheets (`TransactionEditorSheet`, Settings, reconciliation, …) and refuse while the count is nonzero; consume from each sheet’s `onDisappear`. A second shortcut while the capture sheet is already up **replaces** by assigning a new `id` (SwiftUI re-presents). Decide: replacing discards an unsaved form — that is the spec.

Cold launch: `perform()` on iOS 26 uses `static let supportedModes: IntentModes = .foreground(.immediate)` (not deprecated `openAppWhenRun`). The scene is already up; `onAppear` may have run before `perform()` writes. The observable slot + `onChange` is what makes that race work. Delete `QuickAction.pendingCapture` and the `NotificationCenter` hop.

`.draft` IDs are validated against **IntentCatalog** inside `perform()`, not against live `AppModel` (reference data may not have loaded yet). On consume: drop the request if signed out or fingerprint mismatches. Stale IDs already dropped in `perform()` stay empty on the sheet.

`.inbox` is not a form. When that case is consumed, RootView claims `Inbox/` → reader → density rule (`N == 1` becomes `.draft` with a new id, `N > 1` is the review list). Declare the case in v1; do not `fatalError` on it.

`TransactionDraft` stays the only editable DTO. Do not invent `ProposedTransaction`.

## v1 intent

One intent, main target `com.tinkertanker.halation`. Not a split “Add Expense” / “Add Income”.

| | |
| --- | --- |
| Type | `AddTransactionIntent` |
| Shortcuts title | **Add Transaction** |
| Description | **Opens HowMuch with a transaction ready to review and save. Nothing is saved until you tap Save.** |
| App Shortcut | “Add a transaction in HowMuch” |
| Modes | `static let supportedModes: IntentModes = .foreground(.immediate)` (iOS 26; do not use deprecated `openAppWhenRun`) |
| `ForegroundContinuableIntent` | **No.** Always foreground. Signed-out: consume drops the draft; user sees the connection screen. |

`perform()` builds a `TransactionDraft`, calls `presentCapture(.draft)`, returns no transaction value. It never calls `commit`, never POSTs, never fills the outbox.

### Parameters (all optional except as noted)

Shortcuts can expose any subset. A bare “Add a transaction in HowMuch” is today’s blank sheet. A daily coffee shortcut fills amount, payee, category, account.

| Shortcuts label | Type | Default | `TransactionDraft` |
| --- | --- | --- | --- |
| Amount | `Decimal` | omitted → `$0`, keypad up | `amountMagnitudeMilli` via `MoneyCodec.milliunits(from: Decimal)` (new overload, same overflow / 3-decimal guards as the string path). **Magnitude only.** Sign is discarded. Direction owns the sign. |
| Direction | `AppEnum` on `EntryDirection` | Outflow | `direction` |
| Account | `AccountEntity` | omitted → `seedIfNeeded` | `accountID` |
| Payee | `PayeeEntity` (`EntityStringQuery`) | omitted | matched: `payeeID` + name; transfer: `transferAccountID` and drop category (same as `PayeePicker`); unmatched search: synthetic **Create “…”** → `payeeName` only, `payeeID` nil |
| Category | `CategoryEntity` | omitted | `categoryID` |
| Date | `Date` (day) | today, local calendar | `date` |
| Flag | `AppEnum` on `FlagColour` | None | `flag` (user-facing “Flag”, not “label”) |
| Memo | `String` | omitted | `memo` |
| Cleared | `Bool` | false | `isCleared` |

No split lines in v1. No free-text ledger IDs. Amount `0` / omitted is allowed (sheet opens; keypad up; `canSave` stays false until they type one). Negative Decimal does **not** flip direction. More than three fractional digits: throw `$amount.needsValueError` — do not round.

`@Parameter(title: "Date", kind: .date)` for day granularity.

Transfer payee + both accounts on-budget: nil `categoryID` even if the shortcut also sent a category (picker rule). Transfer to the selected account: drop the payee, leave a placeholder.

Stale entity IDs (renamed/deleted since the shortcut was saved): **drop that field in `perform()` against IntentCatalog**, leave the picker empty. Never silent-substitute another account.

Shortcuts landing must look like Duplicate for Today: no compose text, so no parse chips. Missing account is plain **Choose Account**. No toast.

## Entities and catalog

`AppModel` is `@State`. EntityQuery often runs with no scene. Do not read `@State` from the query.

`IntentCatalog` is a **projection** of the same `Account` / `Category` / `Payee` arrays `refreshReferenceData` already loaded. Written after a successful refresh (off the main thread). Wiped in `clearConnectionOwnedState` and `handleAuthenticationExpiry`, not only an explicit sign-out. Keyed by connection fingerprint so a second plan cannot leak. v1 lives in Application Support. When `group.sg.soon.howmuch` lands for share, move the file there — same IDs, not a second ledger.

Payload must be enough to apply picker rules without `AppModel`: accounts include `onBudget` and `closed`; payees include `transferAccountId` and `deleted`; categories include group name plus the quiet/hidden predicate.

Filters match the pickers:

- Accounts: open only (`openAccounts`).
- Categories: not deleted; quiet groups last; group name as subtitle. Hidden bookkeeping excluded the same way `CategoryPickerView` does.
- Payees: not deleted; transfers included, subtitle **Transfer**; recents as suggestions if cheap.

Synthetic **Create “…”** payee entities use a stable id `new:<name>`. `entities(for:)` must round-trip that id without throwing.

Signed out / empty catalog: pickers empty. `perform` still opens the app. Copy: **Sign in to HowMuch, then run this shortcut again.**

## Later: text and image

Do **not** grow `AddTransactionIntent` with a `String`/`IntentFile` that bypasses the reader.

Thin intents (`Add from Text`, `Add from Image`) copy bytes into the #87 App Group inbox and `presentCapture(.inbox)`. Share extension already planned to do the same. Main app: claim → `SlipReader` → density rule. Intent process does not run Foundation Models.

v1 must not: shrink `CaptureRequest` to `TransactionDraft?` (no room for inbox / `N > 1`); return a saved `Transaction` from `perform`; parse in the intent.

## Check Text for a Transaction

For text Shortcuts sends without the owner watching: a bank SMS, a payment app notification, a sentence typed or dictated. `CheckTextForTransactionIntent` (in `Intents/AddFromTextIntent.swift`) runs in the background and never opens the app. It hands the text to the Inbox, not the conversation, as a share with **Let Halation decide** would: the job (`IntakeOrigin.shortcut`) is read by the owner's AI provider, then Apple Intelligence, then the line rules, matched against the register, and waits for **Approve**. Nothing is saved without approval: text from an automation is read with no one checking it, and a misread SMS or a duplicate of a shared screenshot must not reach the ledger.

Parameters: **Text** (usually Shortcut Input), optional **Source** ("DBS SMS", "GrabPay") and optional **Usual Account**. The action returns one line of text for Show Content or Show Notification: `$12.50 to GRABFOOD on DBS Altitude, waiting in your Inbox to approve.`, `Not a transaction. Nothing was added.`, or `Still reading. If it’s a transaction, it will wait in your Inbox to approve.` when the read takes longer than 15 seconds or has to wait for the app.

Not a transaction: text with no figure, a one-time password, a declined or failed payment, or a reminder or statement balance with nothing paid is dropped before a job exists. Text the reader finds no transaction in is discarded without a batch or a notification. In the background a failed Apple Intelligence read still waits for the app, except when the line rules can read the text, so a bank SMS reaches the Inbox at once.

Account, for a row whose text names none the reader matched, first match wins: an open account named in full in the text; card or account digits in the text ("card ending 1234", "x1234") that appear in exactly one account's name or Skill & Memory notes; the **Source** when its words name exactly one account (name or notes); the **Usual Account**; the account the payee was most recently paid from. Each pick is a Why reason ("Card ending 1234 is DBS Altitude", "Usual account for this shortcut"). None of them replaces an account the reader took from the text. With no clue the batch is **Needs you**. Category comes from the reader, learned rules and the payee's history, as for shares.

## Reuse

| Need | Code |
| --- | --- |
| DTO | `TransactionDraft` |
| Prefill UI | `TransactionFormView(draft:isEditing:)` |
| Blank seed | `seedIfNeeded` |
| Milliunits | `MoneyCodec` + Decimal overload |
| Direction / flag | existing enums + thin `AppEnum` |
| Picker filters / transfer | extract predicates from `Pickers.swift` |
| Save | `AppModel.commit` from the sheet only |
| Cold-launch pending | generalise `QuickAction.pendingCapture` |

New files (when built): `Intents/AddTransactionIntent.swift`, entities + queries, `AppShortcutsProvider`, `IntentCatalog` store, `CaptureRequest` next to `AppModel`.

## Rejected

- Auto-save from Shortcuts.
- URL scheme as the only handoff (no entity pickers).
- Parse text/image in the intent process.
- Parallel proposed-transaction DTO.
- Separate expense/income intents.
- Intents extension target (needs App Group now; parse would leak there).

## Build order

1. `CaptureRequest` + `CaptureRouter` + `presentCapture`. Retarget tab +, Quick Action, Duplicate. `.sheet(item:)`. Delete the pending bool and notification. Behaviour unchanged for humans.
2. `AddTransactionSheet` / `TransactionFormView` honour an incoming draft.
3. `IntentCatalog` written on refresh, wiped on connection clear.
4. Entities + queries. Confirm Shortcuts lists live names. `MoneyCodec.milliunits(from: Decimal)`.
5. `AddTransactionIntent` writes `CaptureRouter.pending`. Prove nothing hits the outbox until Save.
6. `AppShortcutsProvider`.
7. Later, after #87 inbox/reader: text and image intents.

## Acceptance (v1)

- [ ] Shortcuts shows **Add Transaction** with pickers for account, payee, category, flag, plus amount, direction, date, memo, cleared.
- [ ] Running it opens the existing Add Transaction sheet, prefilled. Save still goes through `commit`.
- [ ] A shortcut with only amount + account is enough for `canSave` after open (payee optional).
- [ ] Bare “Add a transaction in HowMuch” opens a blank sheet, same as +.
- [ ] Transfer payee follows the picker (category dropped when required).
- [ ] Stale or missing entity IDs leave the field empty.
- [ ] Signed out: app opens to connection; no crash; no other plan’s catalog.
- [ ] Duplicate, +, and Quick Action still work after the shared door lands.

## Verification

When this is in the app, drive `.cursor/skills/verify-howmuch` recipe `ios-app-intents` (and `ios-capture` for the shared door). Nothing may hit the outbox until Save.

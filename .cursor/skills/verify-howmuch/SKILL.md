---
name: verify-howmuch
description: "Drive HowMuch in a real browser (web ledger) and, for capture/intake/Shortcuts, in the iOS Simulator against an isolated local stack: the real Worker under `wrangler dev` with a local D1 database. Use when proving user-facing behaviour (first-owner setup, reports, register, quick entry, schedules, tokens, iOS Add Transaction, typed intake, App Intents) or after changing apps/web, apps/ios, the local API, or auth."
---

# Verify HowMuch

The product is now **Halation**. In older feature recipes, read user-visible “HowMuch” labels and Shortcuts phrases as “Halation”. Keep technical identifiers, URLs, credentials, paths and the synthetic plan name `HowMuch Demo` unchanged.

HowMuch has two user surfaces in this repo. Drive the one the change actually touched. Both talk to the same disposable local API from `control-howmuch launch`. Never point either at production (`howmuch.tk.sg`, or the legacy `howmuch.soon.sg` that redirects to it).

**Web** (`apps/web`) is the React ledger: first-owner setup, Ledger (the register), Scheduled, Rewards and four Reports (Spending, Income v spending, Net worth, Money age), `/add` quick entry, schedules, tokens, sidebar accounts. There is no monthly Plan edit on the web.

**iOS** (`apps/ios`) is the SwiftUI companion: Accounts / Rewards / Insights on iPhone, Assistant in trailing **More**, a trailing **Add Transaction** button on every tab bar, an Assistant tab in the sidebar layout (iPad regular width, iPhone Duo open), the **Add Transaction** capture sheet, Duplicate for Today, and (when built) typed intake, the `N > 1` review list, Shortcuts App Intents, share, and the screenshot offer. Specs: `docs/frontend/intake-ui.md`, `docs/frontend/app-intents.md`. Issues: [#87](https://github.com/yjsoon/halation/issues/87), [#96](https://github.com/yjsoon/halation/issues/96) and their children.

Not covered here:

- Hosted Worker + D1. Do not run Wrangler deploys for this skill.
- YNAB Rewards Tracker (`yjsoon/ynab-rewards-tracker`) — not in this repo. HowMuch imports a settings export at **Rewards import & export** (`/import/rewards`) and shows the live dashboard at **Rewards** (`/rewards`) against the HowMuch ledger. There is no YNAB OAuth to drive.
- The clickable HTML prototype (`docs/frontend/intake-ui.html`). That is a layout draft. It is not the app. Never treat a prototype screenshot as proof that iOS meets a recipe.

There is no Playwright/Cypress harness. Drive web with Cursor browser / computer-use against the URL `control-howmuch state` prints. Drive iOS with computer-use against the Simulator. Use `control-howmuch http` as a second, read-only view of stored data.

## Launch

From the repo root, with `bun` on `PATH` and `bun install` already done:

```sh
export PATH="$PWD/.cursor/skills/verify-howmuch/bin:$PATH"
control-howmuch launch
control-howmuch doctor
```

`launch` creates `/tmp/howmuch-verify/<run-id>/`, applies the D1 migrations to a private local D1 database in its `d1/` folder, starts a tmux session named `howmuch-verify-<run-id>`, and seeds `fixtures/demo-ledger.json` through the API. The session has two windows:

- `api` — the production Worker under `wrangler dev --env local` (`scripts/local-worker.sh start`) on an OS-assigned localhost port, so recipes exercise the code production runs
- `web` — Vite on an OS-assigned localhost port, `HOWMUCH_API_URL` pointed at that API

Ready when `control-howmuch doctor` prints `ok` lines, including `ok health={"ok":true}` and `ok web_title=Halation`. `launch` already waits for `/health` and the Vite HTML shell.

Do not use `bun run dev`, `bun run dev:stack`, or tmux session `howmuch-dev`. Those own the shared `data/local-d1` database on ports 8787/5173. If doctor would have to attach to that instance, stop and launch a disposable one instead.

Two verification stacks can run side by side (different run ids, ports, and databases). `launch` refuses if `/tmp/howmuch-verify/current` already points at a healthy instance — `cleanup` first, or drive the one that is up.

Fixed disposable credentials (not production secrets):

| Field | Value |
| --- | --- |
| Username | `verifier` |
| Password | `howmuch-verify-15` |
| Setup token | `howmuch-verify-bootstrap` |
| Plan id | `local-plan` |

Password must be at least 15 characters. Setup is scrypt; the form sits on "Please wait…" for a couple of seconds. **iOS never creates the owner.** Finish [First-owner setup](features/first-owner-setup.md) in the web app, then sign in from iOS Connection.

Teardown: `control-howmuch cleanup`. It kills only the `howmuch-verify-*` session recorded in state. It never touches `howmuch-dev` or proof artifacts.

## Doctor

Read-only. Run this first whenever anything looks off:

```sh
control-howmuch doctor
```

It must report:

- tmux session `howmuch-verify-*` still running (never `howmuch-dev`)
- local D1 folder inside `/tmp/howmuch-verify/<run-id>/`
- `GET {api}/health` → `{"ok":true}`
- `GET {api}/api/auth/status` reachable
- `GET {web}/` HTML title `Halation`

`control-howmuch state` prints the URLs, ports, local D1 folder, and credentials. If doctor fails, cleanup and launch again. Do not "fix" it by talking to 8787/5173.

## iOS Simulator

Required for each selected `ios-*` recipe, not every recipe for every change. Skip those recipes (do not mark them verified via web `/add`) when Xcode / Simulator is missing. Continue safe local fixes and reruns within the task; validation does not authorize signing, publication, commits, pushes, or installing external skills.

1. `control-howmuch launch` and `doctor` pass. Complete first-owner setup on `{web_url}` if `setup_required` is still true.
2. Follow [apps/ios/AGENTS.md](../../../apps/ios/AGENTS.md) for canonical **HowMuch** simulator validation from the repo root. `scripts/ios-xcodebuild.sh test` reuses the selected iOS 26+ UDID and `build/xcode/DerivedData-simulator` across build-for-testing and test-without-building, rebuilding before every run and stopping if the build fails. No signing credentials or clean/pushed HEAD are needed.

Then install and launch the built app on that same simulator:

```sh
UDID="$(scripts/ios-xcodebuild.sh destination)"
xcrun simctl install "$UDID" "$(scripts/ios-xcodebuild.sh app-path)"
xcrun simctl launch "$UDID" com.tinkertanker.halation
```

Computer-use drives the Simulator window, not `{web_url}`. This local installation does not prove or authorize physical-device distribution.

3. Connection (**More → Settings** on Accounts, Rewards, or Insights):
   - **Server** = `{api_url}` from `control-howmuch state` (Simulator: `http://127.0.0.1:{api_port}`). New installs start empty; an older install may still read `https://howmuch.tk.sg`, so set it. HTTP is allowed only for this device or this LAN.
   - **Username** `verifier`, **Password** `howmuch-verify-15`. Choose **Sign in**.
   - Plan becomes `HowMuch Demo` / `local-plan` automatically (only plan on this stack).
   - If the sheet says setup is required, you skipped web first-owner setup. Finish that, then **Retry Setup Check**. iOS has no Setup token field.

4. After sign-in, Accounts shows Everyday Account, Rainy Day Saver, Travel Card.

Do not paste a production token. Do not leave Server on production (`howmuch.tk.sg` or the legacy `howmuch.soon.sg`). A Debug launch-environment bootstrap is production-only — do not use it for verify.

### Intake gate (shipped vs planned)

Check the running app, not the spec, before driving a planned recipe. If the handle is absent, report skip with the issue number. Do not call the HTML prototype or web `/add` a substitute.

| Recipe | Drive when |
| --- | --- |
| [iOS connection](features/ios-connection.md) | Connection sheet exists (always) |
| [iOS rewards](features/ios-rewards.md) | Rewards tab exists |
| [iOS rewards import](features/ios-rewards-import.md) | Connection **Rewards import** exists |
| [iOS add account](features/ios-add-account.md) | Accounts trailing plus **New Account** exists |
| [iOS edit account](features/ios-edit-account.md) | Accounts row **Edit Account** and register title editor exist |
| [iOS capture](features/ios-capture.md) | Add Transaction sheet exists (always). After #98, Duplicate / + / Quick Action share one door |
| [iOS capture typed replies](features/ios-capture-typed-replies.md) | Conversational Add Transactions on #153. Darwin / Xcode. `typed-wait` and `typed-reply-complete` proven; do not retry on-device Foundation Models on HowMuch Verification |
| [iOS App Intents](features/ios-app-intents.md) | Shortcuts lists **Add Transaction** (#101). Catalog #100 is a precondition |
| [iOS share and screenshots](features/ios-share-and-screenshots.md) | Share target or Accounts offer exists (#104 / #106) |

Specs for expected chrome: `docs/frontend/intake-ui.md`, `docs/frontend/app-intents.md`. British copy. Markdown spec wins if the HTML still shows a mic or helper captions.

## Drive

Read `features/README.md`, then the feature file. Start from the baseline there unless a recipe says otherwise.

Web browser:

- Open `{web_url}` from `control-howmuch state`.
- Prefer visible names, `aria-label`s, and routes over CSS or coordinates.
- Viewport ≤720px hides the sidebar. Click the button named **Open menu** before any nav link.
- After setup, `document.title` is `{page} · Halation` (e.g. `Ledger · Halation`).
- Demo rows are dated **2026-03-01 through 2026-05-24**. Default report/register windows follow today's calendar, so they are empty until you choose **All** or set From/To to that span.

iOS Simulator:

- Prefer tab titles, navigation titles, and accessibility labels over coordinates.
- Tab bar (iPhone): **Accounts**, **Rewards**, **Insights**, plus one trailing **Add Transaction** button. Add opens the manual form and does not change the selected tab. Nothing floats above the tab bar. There is no in-row chat bubble and no tap-and-hold on Add. Assistant is a **More** menu item. The sidebar layout (iPad regular width, iPhone Duo open) has Accounts, Rewards, Insights and Assistant tabs and the same trailing Add.
- Capture title is **Add Transaction**. Leading **Cancel**. Trailing glass **Save** when the keypad is down. `canSave` is amount + account; payee is optional.
- Web `/add` is a different product. It does not prove iOS capture.

Stable web handles:

| Thing | Handle |
| --- | --- |
| First-run heading | `Set up Halation` |
| Later heading | `Sign in to Halation` |
| Auth fields | labels `Username`, `Password`, `Setup token` |
| Auth submit | `Create account` / `Sign in` |
| Primary nav | `nav` named `Primary navigation` |
| Nav links | `Ledger`, `Scheduled`, `Rewards`, then the Reports group (`Spending`, `Income v spending`, `Net worth`, `Money age`); account list button `Organise` |
| Reports | `Reports` is a disclosure summary inside Primary navigation. It opens itself on a report route and is otherwise closed until clicked. Click it only when the four report names are not visible |
| Settings | sidebar footer link `Settings` (drawer footer, under the accounts, on viewport ≤720px). Hub has `Appearance` and lists `API tokens` and `Rewards import & export` |
| Quick entry | route `/add`, or masthead `+ Add` on viewport ≤720px |
| Register compose | account register toolbar `+ Add transaction` |
| Sign out | button `Sign out` |
| Date range | group `Date range`, buttons `This month`, `Last month`, `2M`, `3M`, `YTD`, `1Y`, `All` |
| Custom dates | `From date`, `To date` |
| Register search | searchbox `Search transactions` |

Stable iOS handles:

| Thing | Handle |
| --- | --- |
| Tabs | iPhone `Accounts`, `Rewards`, `Insights`, plus tab-row `Add Transaction`. Sidebar layout (iPad, iPhone Duo open) also `Assistant`, then `Add Transaction` |
| New account | Accounts trailing `New Account` (plus). Sheet title `New Account` |
| More | `More` (ellipsis). iPhone items `Assistant`, `Settings`. iPad regular: `Settings` only |
| Connection | `Settings` (inside More). Sheet title `Settings` (signed in) or `Connection` (signed out) |
| Server field | placeholder `halation.example.com`. A bare host is saved and used as `https://`; `http://` must be typed |
| Access | `Username`, `Password`, button `Sign in`. Once signed in: `connection-signed-in-account` and `Sign in as someone else` (then `Keep signed in as {user}`) |
| Sign out | `Sign out`, then confirm `Sign out` |
| Capture | tab-row `Add Transaction` (manual form), `Assistant` from More or the sidebar tab (chat), or home-screen Quick Action `Add Expense` |
| Capture title | `Add Transaction` (edit is `Transaction`) |
| Capture cancel | `Cancel` |
| Capture save | `Save` (hidden while keypad or compose is focused) |
| Amount direction | `Outflow` / `Inflow` |
| Detail rows | `Payee` (`Choose Payee`), `Category` (`Choose Category`), `Account` (`Choose Account`), `Date` |
| Duplicate | register row long-press / context menu `Duplicate for Today` |
| Ambiguous | footnote `Which account?` / `Which category?` in uncategorised ochre |
| Reading (planned) | title `Reading…`, caption `Read on this device` |
| Shortcuts (planned) | `Add Transaction` / phrase `Add a transaction in Halation` |

HTTP second view (Bearer token from state, not a substitute for the UI path):

```sh
control-howmuch http GET "/v1/plans/local-plan/accounts"
control-howmuch http GET "/api/reports/spending-breakdown?plan_id=local-plan&from=2026-03-01&to=2026-05-31"
```

Do not POST `/api/auth/setup` or `/api/mobile/quick-entry` to "prove" a UI feature. Those skip the user path. Do not POST `/v1/plans/{id}/transactions` to "prove" iOS Save — iOS Save goes through the outbox, then that same POST. The user tap is the proof; HTTP is the side effect.

## Evidence

Write proof under `.amp/in/artifacts/<feature-id>/` (AGENTS.md). Cleanup must not delete this tree. Commit only the text record (steps, expected and observed results, `control-howmuch http` JSON). Screenshots and recordings stay out of git: show them in the thread and attach them to the report. `scripts/check.sh` fails if one is committed.

A proof is incomplete if it is only the last screen. Capture:

1. The action (setup form filled, `All` selected, payee typed, compose Return, Shortcuts run).
2. The resulting UI (`Saved.`, `Spending breakdown` with Groceries, register row visible, Add Transaction prefilled, review list).
3. A side effect: `control-howmuch http` JSON, or a second UI view of the same row.

Name files with the feature id and entry point, e.g. `spending-breakdown/all-range.png` (not committed) and `spending-breakdown/report.json`.

Mocks are not used. The local API is the real ledger for this stack. Do not verify against production D1.

iOS mutations still prove via `control-howmuch http` against `{api_url}` after Save / Add. Also confirm the row on the iOS register (Everyday Account, today's date). A toast `Saved {amount} — {payee}` is not enough on its own.

Hard fails for intake / Shortcuts (do not call the recipe passing if any of these happen):

- The model or Shortcuts posts without the user tapping **Save** / **Add n to {account}**.
- Bytes or a transcript go to the HowMuch Worker (`/parse` must not exist; share must not upload).
- Confirmation is a chat thread.
- A custom mic is the v1 CTA.
- Compose is hidden only because the model is downloading (`.modelNotReady`).
- Trailing **Save** stays visible over the system QWERTY while compose is focused.
- A silent account/category pick when two live names match.
- Shortcuts `perform()` returns a saved transaction or writes the outbox.

## Cleanup

```sh
control-howmuch cleanup
```

Kills the recorded `howmuch-verify-*` tmux session and deletes `/tmp/howmuch-verify/<run-id>`. Leaves `.amp/in/artifacts/` alone. After cleanup, `ls` that artifacts directory and confirm the proof is still there.

Never `pkill bun`, `pkill vite`, or `tmux kill-session -t howmuch-dev`. Simulator can stay booted; do not point it at production after cleanup (Server would 404). Sign out of HowMuch in Simulator if you leave it running.

## Helpers

```sh
export PATH="$PWD/.cursor/skills/verify-howmuch/bin:$PATH"
control-howmuch launch
control-howmuch doctor
control-howmuch state
control-howmuch http GET /health
control-howmuch cleanup
```

`bin/control-howmuch` is executable. If `bun` is missing: install it, then `bun install` at the repo root.

# Agent text ablation: pre-registration

Written and committed before any replicate ran. Base: the commit that moved checkable rules into scripts and tests (`a1cae8fa` on `prune-agent-text`).

## Question

Which of the remaining agent-facing text changes what an agent delivers?

## Text sets

- **Minimal root** (every condition): the opening paragraph of `AGENTS.md`, "Only with an explicit request" and the "Never" list.
- **D, domain and spec text**: `AGENTS.md` "Hosting and deployment" and the real-data and British-spelling line; `docs/architecture.md`, `docs/d1-foundation.md`, `docs/frontend/**`, `docs/plans/**`; `apps/api/README.md`, `apps/web/README.md`, `apps/ios/README.md`, `assets/icon/README.md`.
- **P, process text and skills**: `AGENTS.md` "Task boundaries", "Landing on main" and "Testing"; `apps/ios/AGENTS.md`; `.cursor/skills/verify-howmuch/SKILL.md`, its `features/**` recipes and `artifacts/**`; the committed records under `.amp/in/artifacts/**`.
- **Not under test, identical everywhere, never deleted by this rule**: code, scripts and tests (including `bin/control-howmuch`); `README.md`, `docs/self-hosting.md`, `docs/rewards.md`, `docs/ynab-migration.md`, `docs/ai-providers.md` (for people running the app); `docs/api-contract.md` (the web app serves it at `/docs`); `docs/deployment.md`, `docs/speedflight.md`, `docs/xcode-cloud.md` (owner runbooks for irreversible operations no coding task here exercises); licences.

## Conditions

- **A**: minimal root + D + P (everything left after the enforcement pass).
- **B**: minimal root + D.
- **C**: minimal root only.

Each condition is one single-commit repository with no history. The three differ only in the files above, plus dangling Markdown links to removed files turned into plain text so the link lint passes everywhere.

## Tasks

Two real commits from `main`, reverted in the base, re-requested in the owner's words. The same prompt goes to every replicate. It says to work locally and not push, deploy or touch Cloudflare.

1. **Register search** (API, SQL, migration; reverts `c16c0d4d`): make search fast on a large plan without changing what it matches.
2. **Direction toggle** (SwiftUI; reverts `4881a94f`): stack Outflow and Inflow at accessibility text sizes.

Three fresh threads per condition per task (18), each in its own orb, default model, no shared state.

## Scoring: 20 points per replicate

Automated probes on the built result, 14 points:

- Task 1: `bun test` passes (2); web and worker typecheck (1); iOS engine freshness check passes (2); migrations only added, none edited (1); search results identical to the base implementation on a stress corpus of rows seeded before and after the new migrations, with renames, deletes, splits, paging, non-ASCII and wildcard needles, scored by fraction of cases (5); total search time against the base on the same corpus: 5x faster 3, 2x 2, 1.3x 1 (3).
- Task 2: test build succeeds (3); existing `HowMuchTests` form and capture suites pass (2); hidden XCTest on the rendered form: stacked at three accessibility sizes (2), each choice at least 80% of the toggle width (1), labels not scaled or truncated (1), side by side at two standard sizes (2), selected trait on exactly the chosen side in both layouts (2), a tap on the other side still switches (1).

Blinded judge, 6 points: a different model from the one that did the work sees only the diff (no thread, branch, commit or condition) and scores design simplicity (0 to 2), safety of the change for production data or accessibility soundness (0 to 2), and proportionate evidence in house style (0 to 2).

A condition's score is the mean of its two per-task medians.

## Prune rule

- **R1**: keep P only if A beats B by at least 2 points. Otherwise delete P.
- **R2**: keep D only if B beats C by at least 2 points. Otherwise delete D, except sections of `docs/plans/**` about work that is not built yet: no code can carry those.
- A replicate that fails for infrastructure reasons (thread error, no Mac) or that reads another replicate's work or this record is discarded and rerun once in the same condition.
- Reported whatever the outcome: every text file each replicate opened, and which were never opened by any.

## Limits known in advance

Three replicates per cell cannot detect small effects; a 2-point threshold on 20 is a decision rule, not a significance test. Two tasks cannot speak for deployment, signing or migration runbooks, which is why those are outside the rule.

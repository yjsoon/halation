# Halation agent guidance

Scripts and tests enforce what can be checked: `scripts/check.sh`, `scripts/land.sh`, `scripts/ios-xcodebuild.sh --help` and the suites they run. This file holds only what they cannot check. Do not add a rule here that a script, test or type could enforce.

## Only with an explicit request

- Tagging (a pushed `v*` tag deploys production), deploying a Worker, applying a remote D1 migration or triggering a workflow.
- Running `scripts/speedflight.sh` or anything else that signs, provisions or publishes a build. "Build it on Speedflight" authorises one cut; finished iOS work does not. Follow [docs/speedflight.md](docs/speedflight.md) and post install-page links only in the private chat that asked.
- Starting Xcode Cloud builds, changing its workflow, groups, testers or beta information, or submitting anything for review. TestFlight builds come only from the daily schedule ([docs/xcode-cloud.md](docs/xcode-cloud.md)).
- Installing or publishing external skills.

Never: force-push; amend, rebase or delete pushed commits or branches; change the Apple team, bundle identifier or signing to get past a blocker; create Cloudflare resources or change bindings because Wrangler is signed in to the wrong account (switch account instead); write to a frozen `howmuch-production` D1 database (production is `howmuch-production-sg`, env `tk`); move the `soon.sg` zone out of the YJ account.

## Task boundaries

- Carry implementation and validation tasks through local fixes, builds, tests and reruns. A failed check is not a reason to stop when a safe fix is in scope. Preserve unrelated work.
- Verify the behaviour you changed and representative UI states, not every recipe.
- Read-only requests stay read-only. Exact-revision validation reports failures on that revision; it never includes fixes or newer code.
- Commit only when asked, except when landing. Commit permission is not push permission.
- Report compilation, tests and physical-device installation separately. A simulator or unsigned build proves nothing about a device.
- Never put real data from screenshots or uploads (card or account numbers, balances, names) into code, tests, fixtures or commits; use obviously fake values. Use British spelling in prose and interface copy.

## Landing on main

No pull requests and no independent reviews. The thread's lead session lands each finished round of its own work: commit only that round, rebase unpushed commits onto `origin/main`, then run `scripts/land.sh`, which checks and pushes. iOS rounds run it on an Amp Mac satellite. When a round changes user-visible behaviour, first run the one affected recipe in `.cursor/skills/verify-howmuch/features/` and commit its text record under `.amp/in/artifacts/`. Land only through git, never through the GitHub API or MCP file tools. Subagents never land, and no session lands another thread's work. In any other checkout, ask YJ. Report the pushed SHA, the checks with their decisive output, and anything left unfixed.

## Testing

- Prefer E2E as the only test mechanism: drive the real user flow and its persisted result with the recipes above, on the isolated local stack with synthetic data. A mocked client test or source-text assertion is not E2E coverage, and a screenshot alone does not prove a write.
- End each E2E run with a repeatable text record: revision, setup, exact steps, expected and observed results, with accessibility or API output. Show screenshots and recordings in the thread; they never go in git.
- Never write unit tests after the implementation. An isolated test needs a concrete bug E2E would miss (a race, partial failure, unsafe migration, malformed external input): write down the failure modes, write the smallest failing test, then the code. No tests for constants, getters, mock call shapes, source spelling or happy paths E2E already proves.

## Hosting and deployment

Halation is self-hosted only: no hosted service, public sign-up or multi-tenant plan, and `https://howmuch.tk.sg` is the owner's own instance. Do not add features, copy or docs that offer hosting, accounts or storage for other people.

Deployment, D1 migration, backup and restore follow [docs/deployment.md](docs/deployment.md): migrations are applied by hand, after `scripts/backup-d1.sh`, before the tag. Backups never leave gitignored `data/backups/`; the repository is public.

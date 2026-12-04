# Halation agent guidance

Scripts and tests enforce what can be checked: `scripts/check.sh`, `scripts/land.sh`, `scripts/ios-xcodebuild.sh --help` and the suites they run. This file holds only what they cannot check. Do not add a rule here that a script, test or type could enforce.

## Only with an explicit request

- Tagging (a pushed `v*` tag deploys production), deploying a Worker, applying a remote D1 migration or triggering a workflow.
- Running `scripts/speedflight.sh` or anything else that signs, provisions or publishes a build. "Build it on Speedflight" authorises one cut; finished iOS work does not. Follow [docs/speedflight.md](docs/speedflight.md) and post install-page links only in the private chat that asked.
- Starting Xcode Cloud builds, changing its workflow, groups, testers or beta information, or submitting anything for review. TestFlight builds come only from the daily schedule ([docs/xcode-cloud.md](docs/xcode-cloud.md)).
- Installing or publishing external skills.

Never: force-push; amend, rebase or delete pushed commits or branches; change the Apple team, bundle identifier or signing to get past a blocker; create Cloudflare resources or change bindings because Wrangler is signed in to the wrong account (switch account instead); write to a frozen `howmuch-production` D1 database (production is `howmuch-production-sg`, env `tk`); move the `soon.sg` zone out of the YJ account.

## Landing on main

No pull requests and no independent reviews. The thread's lead session has standing permission to land each finished round of its own work: commit only that round, rebase unpushed commits onto `origin/main`, then run `scripts/land.sh`, which checks and pushes. Land only through git, never through the GitHub API or MCP file tools. Subagents never land, and no session lands another thread's work. In any other checkout, ask YJ. Report the pushed SHA, the checks with their decisive output, and anything left unfixed.

## Testing policy

- Never write unit tests after writing the implementation. Do not backfill tests that merely describe the code you just wrote. Verify existing code through E2E flows; for a regression that genuinely needs isolation, write the failing test before the fix.

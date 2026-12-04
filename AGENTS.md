# Halation agent guidance

Scripts and tests enforce what can be checked: `scripts/check.sh`, `scripts/land.sh`, `scripts/ios-xcodebuild.sh --help` and the suites they run. This file holds only what they cannot check. Do not add a rule here that a script, test or type could enforce.

## Only with an explicit request

- Tagging (a pushed `v*` tag deploys production), deploying a Worker, applying a remote D1 migration or triggering a workflow.
- Running `scripts/speedflight.sh` or anything else that signs, provisions or publishes a build. "Build it on Speedflight" authorises one cut; finished iOS work does not. Follow [docs/speedflight.md](docs/speedflight.md) and post install-page links only in the private chat that asked.
- Starting Xcode Cloud builds, changing its workflow, groups, testers or beta information, or submitting anything for review. TestFlight builds come only from the daily schedule ([docs/xcode-cloud.md](docs/xcode-cloud.md)).
- Installing or publishing external skills.

Never: force-push; amend, rebase or delete pushed commits or branches; change the Apple team, bundle identifier or signing to get past a blocker; create Cloudflare resources or change bindings because Wrangler is signed in to the wrong account (switch account instead); write to a frozen `howmuch-production` D1 database (production is `howmuch-production-sg`, env `tk`); move the `soon.sg` zone out of the YJ account.

## Conventions

Never put real data from screenshots or uploads (card or account numbers, balances, names) into code, tests, fixtures or commits; use obviously fake values. Use British spelling in prose and interface copy.

## Hosting and deployment

Halation is self-hosted only: no hosted service, public sign-up or multi-tenant plan, and `https://howmuch.tk.sg` is the owner's own instance. Do not add features, copy or docs that offer hosting, accounts or storage for other people.

Deployment, D1 migration, backup and restore follow [docs/deployment.md](docs/deployment.md): migrations are applied by hand, after `scripts/backup-d1.sh`, before the tag. Backups never leave gitignored `data/backups/`; the repository is public.

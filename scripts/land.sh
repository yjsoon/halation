#!/bin/bash
# Lands this checkout's finished commits on origin/main: fetch, confirm HEAD
# sits on top of origin/main, run scripts/check.sh there, push without force,
# then confirm the remote really has the commit. It never commits, rebases,
# force-pushes, tags or deploys; it stops and says what to do instead.
#
#   scripts/land.sh            land HEAD on origin/main
#   scripts/land.sh --dry-run  everything except the push
set -euo pipefail
cd "$(dirname "$0")/.."

DRY_RUN=0
if [[ "$#" == 1 && "$1" == --dry-run ]]; then
  DRY_RUN=1
elif [[ "$#" != 0 ]]; then
  echo "Usage: scripts/land.sh [--dry-run]" >&2; exit 2
fi
stop() { echo "land: $*" >&2; exit 1; }

[[ -z "$(git status --porcelain)" ]] \
  || stop "the tree is not clean. Commit this round's changes (and only those) first; stop anything still writing to the checkout."

if [[ "$(git rev-parse --is-shallow-repository)" == true ]]; then
  git fetch --quiet --unshallow origin main
else
  git fetch --quiet origin main
fi
BASE="$(git rev-parse 'FETCH_HEAD^{commit}')"
HEAD_SHA="$(git rev-parse HEAD)"
[[ "$HEAD_SHA" != "$BASE" ]] || stop "nothing to land: HEAD is origin/main ($BASE)."
git merge-base --is-ancestor "$BASE" "$HEAD_SHA" \
  || stop "HEAD is not on top of origin/main ($BASE). Rebase your unpushed commits onto it (git rebase origin/main), then run this again. Never rebase or amend commits that are already pushed."

echo "land: $(git rev-list --count "$BASE..$HEAD_SHA") commit(s) on top of origin/main $BASE"
HOWMUCH_CHECK_BASE="$BASE" scripts/check.sh \
  || stop "checks failed at $HEAD_SHA; nothing was pushed. Fix what this round broke and rerun. If the same check fails on origin/main alone, report 'BLOCKED: checks' to the owner and do not push."

if ((DRY_RUN)); then echo "land: dry run, not pushing $HEAD_SHA"; exit 0; fi

git push -v origin "$HEAD_SHA:refs/heads/main" \
  || stop "push rejected; nothing landed. If origin/main moved, rerun this script after rebasing onto it. For any other rejection, stop and tell the owner. Never force-push."

# Plain pushes have reported success without updating the remote before.
REMOTE="$(git ls-remote origin refs/heads/main | cut -f1)"
[[ "$REMOTE" == "$HEAD_SHA" ]] \
  || stop "the push reported success but origin/main is ${REMOTE:-missing}, not $HEAD_SHA. Nothing can be assumed landed; tell the owner."
echo "land: origin/main is now $HEAD_SHA"

#!/bin/bash
# Quick pre-push checks for landing on main; scripts/land.sh runs them before
# it pushes. Selects checks from the paths this round changes against
# origin/main, committed or not:
#   every round          -> no committed media, no new em-dashes
#   any Markdown         -> scripts/agent-text.test.ts (budgets, skills, links)
#   docs/artefacts only  -> nothing more to run
#   anything else        -> bun test, web and worker typecheck
#   web or iOS sources   -> scripts/verify-ios-* source lints
#   api/engine/packages  -> iOS engine freshness (pinned Bun 1.4.0)
#   iOS app or project   -> scripts/ios-xcodebuild.sh test on a Mac; on Linux,
#                           HOWMUCH_IOS_TEST_LOG=<its log> for the same sources
# HOWMUCH_CHECK_BASE overrides the base ref. Exits non-zero on any failure,
# including iOS changes checked on a machine without Xcode.
# Use --full on a Mac when scope is uncertain or to validate an unchanged
# revision. Runs every check without needing a base ref; never reuses a pass.
set -euo pipefail
cd "$(dirname "$0")/.."

FULL=0
if [[ "$#" == 1 && "$1" == --full ]]; then
  FULL=1
elif [[ "$#" != 0 ]]; then
  echo "Usage: scripts/check.sh [--full]" >&2; exit 2
fi

BASE_REF="${HOWMUCH_CHECK_BASE:-origin/main}"
CHANGED=""
if ((FULL)); then
  REVISION="$(git rev-parse HEAD)"
  echo "check: full suite at $REVISION (including worktree changes)"
else
  BASE="$(git merge-base "$BASE_REF" HEAD)"
  CHANGED="$( { git diff --name-only "$BASE"; git ls-files --others --exclude-standard; } | sort -u)"
  if [[ -z "$CHANGED" ]]; then echo "check: no changes against $BASE_REF"; exit 0; fi
  echo "check: base $BASE_REF ($BASE)"; sed 's/^/  /' <<<"$CHANGED"
fi

has() { ((FULL)) || grep -Eq "$1" <<<"$CHANGED"; }
step() {
  local status=0
  local TIMEFORMAT='check: wall=%3Rs user=%3Us sys=%3Ss'
  echo; echo "==> $*"
  time "$@" || status=$?
  echo "check: exit=$status: $*"
  return "$status"
}

# Verification media stays out of git (#371). Artefacts are often
# force-added past the ignore rule, so check the index too.
MEDIA="$(git ls-files -- .amp/in/artifacts .cursor/skills/verify-howmuch/artifacts | grep -Ei '\.(png|jpe?g|gif|webp|mp4|webm|mov)$' || true)"
if [[ -n "$MEDIA" ]]; then
  echo "check: screenshots and recordings must not be committed; keep the text record only:" >&2
  sed 's/^/  /' <<<"$MEDIA" >&2; exit 1
fi

# No em-dashes in new prose, comments or interface copy. Only lines this round
# adds are checked, so existing text is left alone. Skipped: the generated iOS
# engine bundle, and verification records, which quote observed output.
if (( ! FULL )); then
  DASH=$'\xe2\x80\x94'
  DASHES="$(git diff -U0 --no-color "$BASE" -- . ':(exclude)apps/ios/HowMuch/Engine/howmuch-engine.js' ':(exclude).amp/in' \
    | awk -v dash="$DASH" '/^\+\+\+ /{file=substr($0,7); next} /^\+/ && index($0,dash){print file ": " substr($0,2)}')"
  while IFS= read -r -d '' file; do
    case "$file" in .amp/in/*) continue ;; esac
    DASHES+="$(grep -IHn -- "$DASH" "$file" 2>/dev/null || true)"
  done < <(git ls-files --others --exclude-standard -z)
  if [[ -n "$DASHES" ]]; then
    echo "check: new text must not use em-dashes; use a comma, colon or full stop:" >&2
    sed 's/^/  /' <<<"$DASHES" >&2; exit 1
  fi
fi

# Instruction, skill and doc lints: byte budgets, loadable skills, live links.
# Markdown-only rounds skip the suites below, so run these here.
if has '\.(md|mdc)$'; then
  step bun test scripts/agent-text.test.ts
fi

if (( ! FULL )) && ! grep -Evq '(\.md$|^\.amp/in/)' <<<"$CHANGED"; then
  echo "check: docs and artefacts only, nothing more to run"; exit 0
fi

IOS_TESTS=0
if ((FULL)) || { grep -Ev '(\.md$|^apps/ios/engine/)' <<<"$CHANGED" | grep -Eq '^(apps/ios/|scripts/ios-xcodebuild\.sh)'; }; then
  IOS_TESTS=1
  if [[ "$(uname)" != Darwin ]]; then
    # A Mac satellite mirrors this checkout without .git, so this script cannot
    # run there. Accept the wrapper's own log instead, but only for exactly
    # these sources, the whole HowMuchTests target, and a clean exit.
    LOG="${HOWMUCH_IOS_TEST_LOG:-}"
    if [[ -z "$LOG" ]]; then
      echo "check: iOS tests required. On a Mac run" >&2
      echo "  scripts/ios-xcodebuild.sh test -- -only-testing:HowMuchTests" >&2
      echo "then copy build/xcode/logs/xcodebuild-test-without-building-*.log here and rerun with HOWMUCH_IOS_TEST_LOG=<that log>." >&2
      exit 1
    fi
    source scripts/lib/ios-tree-fingerprint.sh
    TREE="$(ios_tree_fingerprint .)"
    ios_log_refused() { echo "check: iOS tests required; $LOG $1" >&2; exit 1; }
    [[ -f "$LOG" ]] || ios_log_refused "does not exist"
    grep -q '^=== start .* action=test-without-building ===' "$LOG" || ios_log_refused "is not a test-without-building log from scripts/ios-xcodebuild.sh test"
    grep -q "^=== tree=$TREE ===" "$LOG" || ios_log_refused "tested other sources than this checkout ($TREE); rerun the tests on the Mac"
    grep '^=== argv: ' "$LOG" | grep -q -- '-only-testing:HowMuchTests\( \|$\)' || ios_log_refused "did not run the whole HowMuchTests target"
    [[ "$(grep '^=== argv: ' "$LOG" | grep -o -- '-only-testing:' | wc -l)" -eq 1 ]] || ios_log_refused "ran a narrower selection than HowMuchTests"
    grep -q '^=== end .* exit=0 ===' "$LOG" || ios_log_refused "did not end with exit=0"
    grep -Eq 'Executed [1-9][0-9]* tests?, with .*0 failures' "$LOG" || ios_log_refused "reports no executed tests"
  fi
fi

# Cheap failures should not wait behind the full Bun suite. Successful rounds
# still run the same checks and every Bun test; no affected-test inference.
step bun run --cwd apps/web typecheck
step bun run --cwd apps/worker typecheck

# Source lints for iOS behaviour that simulator runs miss. Plain Bun, so they
# run on Linux too. Focus zoom measures the web CSS that iOS Safari renders.
if has '^(apps/web/|scripts/verify-ios-focus-zoom)'; then
  step bun scripts/verify-ios-focus-zoom.ts
fi
if has '^(apps/ios/|scripts/verify-ios-|scripts/lib/ios-disclosure-chevron)'; then
  step bun scripts/verify-ios-confirm-presentation.ts
  step bun scripts/verify-ios-disclosure-chevron.ts
fi

if has '^(apps/api/|apps/ios/engine/|apps/ios/HowMuch/Engine/|packages/|scripts/build-ios-engine\.ts|bun\.lock)'; then
  # The engine bundle is only reproducible with this exact Bun.
  step bunx bun@1.4.0 scripts/build-ios-engine.ts check
fi

step bun test

if ((IOS_TESTS)); then
  if [[ "$(uname)" == Darwin ]]; then
    step scripts/ios-xcodebuild.sh test -- -only-testing:HowMuchTests
  else
    echo; echo "check: iOS tests passed on a Mac for these sources ($TREE): $LOG"
  fi
fi

echo; echo "check: pass"

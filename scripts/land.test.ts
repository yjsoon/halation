import { afterEach, expect, test } from "bun:test";
import { mkdtempSync, mkdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

// Failure modes the landing prose used to carry and no other suite can see:
// pushing work that was never checked on top of the current main, pushing a
// dirty or stale checkout, and trusting a push that did not move the remote.
// Runs the real script against a throwaway origin; only scripts/check.sh is
// replaced, by one that fails on request.
const roots: string[] = [];
afterEach(() => { for (const root of roots.splice(0)) rmSync(root, { recursive: true, force: true }); });

function fixture() {
  const root = mkdtempSync(join(tmpdir(), "howmuch-land-"));
  roots.push(root);
  const origin = join(root, "origin.git");
  const checkout = join(root, "checkout");
  const env: Record<string, string> = { PATH: process.env.PATH!, HOME: root, GIT_CONFIG_NOSYSTEM: "1", GIT_CONFIG_GLOBAL: "/dev/null", GIT_TERMINAL_PROMPT: "0" };
  const git = (cwd: string, ...args: string[]) => {
    const result = Bun.spawnSync(["git", "-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid", ...args], { cwd, env });
    if (result.exitCode) throw new Error(result.stderr.toString());
    return result.stdout.toString().trim();
  };
  mkdirSync(origin);
  git(origin, "init", "-q", "--bare", "--initial-branch=main");
  git(root, "clone", "-q", origin, checkout);
  mkdirSync(join(checkout, "scripts"));
  writeFileSync(join(checkout, "scripts/land.sh"), readFileSync(new URL("./land.sh", import.meta.url)), { mode: 0o755 });
  writeFileSync(join(checkout, "scripts/check.sh"), '#!/bin/bash\necho "checked against $HOWMUCH_CHECK_BASE" >&2\n[[ ! -e fail-checks ]]\n', { mode: 0o755 });
  git(checkout, "add", ".");
  git(checkout, "commit", "-qm", "base");
  git(checkout, "push", "-q", "origin", "HEAD:refs/heads/main");
  const commit = (name: string) => {
    writeFileSync(join(checkout, name), name);
    git(checkout, "add", name);
    git(checkout, "commit", "-qm", name);
    return git(checkout, "rev-parse", "HEAD");
  };
  const land = (args: string[] = [], extra: Record<string, string> = {}) => {
    const result = Bun.spawnSync(["bash", "scripts/land.sh", ...args], { cwd: checkout, env: { ...env, ...extra } });
    return { code: result.exitCode, output: result.stdout.toString() + result.stderr.toString() };
  };
  return { root, origin, checkout, git, commit, land, remote: () => git(origin, "rev-parse", "refs/heads/main") };
}

test("lands checked commits and proves the remote moved", () => {
  const { commit, land, remote } = fixture();
  const before = remote();
  const head = commit("feature");
  const dry = land(["--dry-run"]);
  expect(dry.code).toBe(0);
  expect(remote()).toBe(before);
  const result = land();
  expect(result.code).toBe(0);
  expect(result.output).toContain(`checked against ${before}`);
  expect(remote()).toBe(head);
  expect(land().output).toContain("nothing to land");
});

test("refuses a dirty tree, failed checks and an unknown option without pushing", () => {
  const { checkout, commit, land, remote } = fixture();
  const before = remote();
  commit("feature");
  writeFileSync(join(checkout, "untracked"), "left behind");
  expect(land().output).toContain("tree is not clean");
  rmSync(join(checkout, "untracked"));
  commit("fail-checks");
  const failed = land();
  expect(failed.code).not.toBe(0);
  expect(failed.output).toContain("nothing was pushed");
  expect(land(["--force"]).code).toBe(2);
  expect(remote()).toBe(before);
});

test("refuses work that is not on top of the current main, and never forces", () => {
  const { root, origin, git, commit, land, remote } = fixture();
  commit("feature");
  const other = join(root, "other");
  git(root, "clone", "-q", origin, other);
  writeFileSync(join(other, "elsewhere"), "landed first");
  git(other, "add", "elsewhere");
  git(other, "commit", "-qm", "elsewhere");
  git(other, "push", "-q", "origin", "HEAD:refs/heads/main");
  const moved = remote();
  const result = land();
  expect(result.code).not.toBe(0);
  expect(result.output).toContain("not on top of origin/main");
  expect(remote()).toBe(moved);
});

test("fails when a push reports success but the remote did not move", () => {
  const { root, commit, land, remote } = fixture();
  const before = remote();
  commit("feature");
  // A git that accepts `push` and does nothing, as a proxy or hook once did.
  mkdirSync(join(root, "bin"));
  const real = Bun.which("git")!;
  writeFileSync(join(root, "bin/git"), `#!/bin/bash\nif [[ "$1" == push ]]; then exit 0; fi\nexec ${real} "$@"\n`, { mode: 0o755 });
  const result = land([], { PATH: `${root}/bin:${process.env.PATH}` });
  expect(result.code).not.toBe(0);
  expect(result.output).toContain("push reported success but origin/main is");
  expect(remote()).toBe(before);
});

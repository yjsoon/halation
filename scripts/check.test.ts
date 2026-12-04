import { afterEach, expect, test } from "bun:test";
import { mkdtempSync, mkdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

// Exercise the gate as a CLI in real Git repositories. Substitute only the
// expensive checks: their own suites cannot detect a gate silently skipping
// them on a clean checkout, swallowing failures, or accepting a mistyped flag.
const roots: string[] = [];
afterEach(() => { for (const root of roots.splice(0)) rmSync(root, { recursive: true, force: true }); });

function fixture() {
  const root = mkdtempSync(join(tmpdir(), "howmuch-check-"));
  roots.push(root);
  mkdirSync(join(root, "scripts"));
  mkdirSync(join(root, "bin"));
  writeFileSync(join(root, "scripts/check.sh"), readFileSync(new URL("./check.sh", import.meta.url)));
  mkdirSync(join(root, "scripts/lib"));
  writeFileSync(join(root, "scripts/lib/ios-tree-fingerprint.sh"), readFileSync(new URL("./lib/ios-tree-fingerprint.sh", import.meta.url)));
  const checker = '#!/bin/bash\nif [[ "$*" == "$FAIL_COMMAND" ]]; then exit 23; fi\n';
  for (const name of ["bun", "bunx"]) writeFileSync(join(root, "bin", name), checker, { mode: 0o755 });
  writeFileSync(join(root, "scripts/ios-xcodebuild.sh"), checker, { mode: 0o755 });
  writeFileSync(join(root, "bin/uname"), '#!/bin/bash\necho "${CHECK_TEST_OS:-Darwin}"\n', { mode: 0o755 });
  const env = { PATH: `${root}/bin:${process.env.PATH}`, HOME: root,
    GIT_CONFIG_NOSYSTEM: "1", GIT_CONFIG_GLOBAL: "/dev/null", HOWMUCH_CHECK_BASE: "HEAD" };
  for (const args of [["init", "-q"], ["add", "."], ["-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid", "commit", "-qm", "fixture"]]) {
    const result = Bun.spawnSync(["git", ...args], { cwd: root, env });
    if (result.exitCode) throw new Error(result.stderr.toString());
  }
  return {
    root,
    run(args: string[] = [], extra: Record<string, string> = {}) {
      const result = Bun.spawnSync(["bash", "scripts/check.sh", ...args], { cwd: root, env: { ...env, ...extra } });
      return { code: result.exitCode, output: result.stdout.toString() + result.stderr.toString() };
    },
  };
}

test("full checks cannot report success when any check fails, even on a clean checkout without a base", () => {
  const { run } = fixture();
  for (const command of [
    "test", "run --cwd apps/web typecheck", "run --cwd apps/worker typecheck",
    "scripts/verify-ios-focus-zoom.ts", "scripts/verify-ios-confirm-presentation.ts",
    "scripts/verify-ios-disclosure-chevron.ts", "bun@1.4.0 scripts/build-ios-engine.ts check",
    "test scripts/agent-text.test.ts",
    "test -- -only-testing:HowMuchTests",
  ]) {
    const result = run(["--full"], { HOWMUCH_CHECK_BASE: "missing-base", FAIL_COMMAND: command });
    expect(result.code).toBe(23);
    expect(result.output).not.toContain("check: pass");
  }
  expect(run(["--full"], { HOWMUCH_CHECK_BASE: "missing-base" }).code).toBe(0);
  const unsupported = run(["--full"], { CHECK_TEST_OS: "Linux", FAIL_COMMAND: "test" });
  expect(unsupported.code).toBe(1);
  expect(unsupported.output).toContain("iOS tests required");
});

test("a mistyped option fails rather than claiming an empty or docs-only round passed", () => {
  const { run, root } = fixture();
  expect(run().code).toBe(0);
  expect(run(["--ful"]).code).not.toBe(0);
  writeFileSync(join(root, "README.md"), "Documentation only\n");
  expect(run([], { FAIL_COMMAND: "test" }).code).toBe(0);
  expect(run(["--full"], { FAIL_COMMAND: "test" }).code).toBe(23);
  expect(run([], { HOWMUCH_CHECK_BASE: "missing-base" }).code).not.toBe(0);
  rmSync(join(root, ".git"), { recursive: true });
  expect(run(["--full"]).code).not.toBe(0);
});

test("new em-dashes and broken instruction text fail even a Markdown-only round", () => {
  const { run, root } = fixture();
  writeFileSync(join(root, "old.md"), "Existing prose \u2014 left alone\n");
  for (const args of [["add", "."], ["-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid", "commit", "-qm", "old prose"]]) {
    Bun.spawnSync(["git", ...args], { cwd: root });
  }
  writeFileSync(join(root, "old.md"), "Existing prose \u2014 left alone\nA new plain line\n");
  expect(run().code).toBe(0);
  // The text lints run although nothing but Markdown changed.
  expect(run([], { FAIL_COMMAND: "test scripts/agent-text.test.ts" }).code).toBe(23);
  writeFileSync(join(root, "new.md"), "Untracked prose \u2014 refused\n");
  const untracked = run();
  expect(untracked.code).toBe(1);
  expect(untracked.output).toContain("new.md");
  rmSync(join(root, "new.md"));
  writeFileSync(join(root, "old.md"), "Existing prose \u2014 left alone\nAn added line \u2014 refused\n");
  const added = run();
  expect(added.code).toBe(1);
  expect(added.output).toContain("An added line");
  expect(added.output).not.toContain("check: pass");
});

// Failure modes: an iOS round passing on Linux with no iOS tests at all, with
// tests of other sources, with a narrower selection, or with a failed run.
test("on Linux an iOS round passes only with the Mac test log for exactly these sources", () => {
  const { run, root } = fixture();
  mkdirSync(join(root, "apps/ios/HowMuch"), { recursive: true });
  writeFileSync(join(root, "apps/ios/HowMuch/View.swift"), "struct A {}\n");
  const linux = (extra: Record<string, string> = {}) => run([], { CHECK_TEST_OS: "Linux", ...extra });
  expect(linux().output).toContain("iOS tests required");
  const fingerprint = Bun.spawnSync(["bash", "-c", "source scripts/lib/ios-tree-fingerprint.sh; ios_tree_fingerprint ."], { cwd: root }).stdout.toString().trim();
  expect(fingerprint).toMatch(/^[0-9a-f]{64}$/);
  const log = (overrides: { tree?: string; argv?: string; exit?: number; executed?: string } = {}) => {
    const path = join(root, "..", `ios-${Math.random().toString(36).slice(2)}.log`);
    roots.push(path);
    writeFileSync(path, [
      "=== start 2026-01-01T00:00:00+0000 action=test-without-building ===",
      `=== tree=${overrides.tree ?? fingerprint} ===`,
      `=== argv: xcodebuild -project apps/ios/HowMuch.xcodeproj ${overrides.argv ?? "-only-testing:HowMuchTests"} ===`,
      overrides.executed ?? "\t Executed 824 tests, with 1 test skipped and 0 failures (0 unexpected) in 481.494 (481.733) seconds",
      `=== end 2026-01-01T00:10:00+0000 elapsed=600s exit=${overrides.exit ?? 0} ===`,
      "=== memory_pressure=1 ===", "",
    ].join("\n"));
    return { HOWMUCH_IOS_TEST_LOG: path };
  };
  const passed = linux(log());
  expect(passed.output).toContain("check: pass");
  expect(passed.code).toBe(0);
  for (const refused of [
    log({ tree: "0".repeat(64) }), log({ argv: "-only-testing:HowMuchTests/CaptureSnapshotTests" }),
    log({ argv: "-only-testing:HowMuchTests -only-testing:HowMuchTests/CaptureSnapshotTests" }), log({ argv: "" }),
    log({ exit: 65 }), log({ executed: "\t Executed 0 tests, with 0 failures (0 unexpected) in 0.0 (0.0) seconds" }),
    { HOWMUCH_IOS_TEST_LOG: join(root, "missing.log") },
  ]) {
    const result = linux(refused);
    expect(result.code).toBe(1);
    expect(result.output).not.toContain("check: pass");
  }
  expect(linux({ ...log(), FAIL_COMMAND: "test" }).code).toBe(23);
  // Editing a source after the run invalidates the log.
  const stale = log();
  writeFileSync(join(root, "apps/ios/HowMuch/View.swift"), "struct B {}\n");
  expect(linux(stale).output).toContain("tested other sources");
});

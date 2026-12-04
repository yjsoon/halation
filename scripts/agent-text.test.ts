import { expect, test } from "bun:test";
import { existsSync, readFileSync, statSync } from "node:fs";
import { dirname, join, normalize } from "node:path";

// Lints for the text agents read. Each one is a failure that has already
// happened here: a skill no agent could load because its front matter was not
// valid YAML, instructions pointing at files that had moved, and root
// instructions growing until most of every context window restated code.
const root = new URL("../", import.meta.url).pathname;
const tracked = Bun.spawnSync(["git", "ls-files", "-z"], { cwd: root }).stdout.toString().split("\0").filter(Boolean);
const read = (path: string) => readFileSync(join(root, path), "utf8");
const isRecord = (path: string) => path.startsWith(".amp/in/") || path.includes("/verify-howmuch/artifacts/");

// Always-loaded instructions are paid for in every thread. Anything a script,
// test or type can enforce belongs there instead; raise a budget only with a
// measured reason (see the ablation record in .amp/in/artifacts/agent-text-audit).
const BUDGET_BYTES: Record<string, number> = { "AGENTS.md": 4500 };
const NESTED_BUDGET_BYTES = 1200;

test("always-loaded instructions stay inside their byte budget", () => {
  const sizes = tracked.filter((path) => /(^|\/)AGENTS\.md$/.test(path) || /^\.cursor\/rules\//.test(path))
    .map((path) => ({ path, bytes: statSync(join(root, path)).size, budget: BUDGET_BYTES[path] ?? NESTED_BUDGET_BYTES }));
  expect(sizes.filter(({ bytes, budget }) => bytes > budget)).toEqual([]);
});

test("every skill has front matter an agent can load", () => {
  const skills = tracked.filter((path) => /^\.(agents|cursor|claude)\/skills\/[^/]+\/SKILL\.md$/.test(path));
  const problems: string[] = [];
  for (const path of skills) {
    const frontMatter = read(path).match(/^---\n([\s\S]*?)\n---\n/)?.[1];
    if (!frontMatter) { problems.push(`${path}: no front matter`); continue; }
    try {
      const meta = Bun.YAML.parse(frontMatter) as { name?: unknown; description?: unknown };
      if (meta.name !== path.split("/")[2]) problems.push(`${path}: name must match its directory`);
      if (typeof meta.description !== "string" || !meta.description.trim()) problems.push(`${path}: description missing`);
    } catch (error) {
      problems.push(`${path}: front matter is not valid YAML (${String(error).split("\n")[0]}); quote values that contain a colon`);
    }
  }
  expect(problems).toEqual([]);
});

test("instructions, skills and docs point only at files that exist", () => {
  const broken: string[] = [];
  const check = (from: string, target: string, base: string) => {
    const path = normalize(join(base, decodeURIComponent(target.split("#")[0])));
    if (!path || path.startsWith("..") || existsSync(join(root, path))) return;
    // A gitignored path (a local secrets file, a build product) is a real pointer.
    if (Bun.spawnSync(["git", "check-ignore", "-q", path], { cwd: root }).exitCode === 0) return;
    broken.push(`${from}: ${target}`);
  };
  for (const path of tracked.filter((file) => /\.(md|mdc)$/.test(file) && !isRecord(file))) {
    const text = read(path).replace(/```[\s\S]*?```/g, "");
    // Markdown links, relative to the file.
    for (const [, target] of text.matchAll(/\]\((?!https?:|mailto:|#)([^)\s]+)\)/g)) check(path, target, dirname(path));
    // Backticked repository paths, in instruction and skill files only.
    if (!/(^|\/)(AGENTS|SKILL)\.md$/.test(path) && !path.includes("/skills/")) continue;
    for (const [, target] of text.matchAll(/`((?:scripts|docs|apps|packages|fixtures|\.cursor|\.agents|\.github)\/[\w./@-]+\.\w+)`/g)) check(path, target, "");
  }
  expect(broken).toEqual([]);
});

test("the verification recipe index lists every recipe and nothing else", () => {
  const recipes = tracked.filter((path) => /\/verify-howmuch\/features\/(?!README)[^/]+\.md$/.test(path));
  if (!recipes.length) return;
  const index = read(join(dirname(recipes[0]), "README.md"));
  const listed = [...index.matchAll(/\]\(\.\/([^)]+\.md)\)/g)].map((match) => match[1]).sort();
  expect(listed).toEqual(recipes.map((path) => path.split("/").pop()!).sort());
});

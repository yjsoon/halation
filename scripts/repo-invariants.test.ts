import { expect, test } from "bun:test";
import { readdirSync, readFileSync } from "node:fs";

// Rules that used to be prose in AGENTS.md and the Speedflight skill. Each one
// guards a mistake no feature test or E2E recipe would notice until a deploy or
// a signed build went wrong. apps/api/tests/d1.test.ts already pins the Worker
// environments (databases, routes, crons, vars); this file pins the rest.
const root = new URL("../", import.meta.url);
const read = (path: string) => readFileSync(new URL(path, root), "utf8");
const jsonc = (path: string) => Bun.JSONC.parse(read(path)) as any;

const TINKERTANKER = "b8b1032c61d9475cd00229c74db7ec72";

// Failure modes: the frozen pre-cutover KIX snapshot is bound again and takes
// writes, or a secret is committed as a plain config var in this public
// repository. A deploy from the wrong account already fails by itself: the
// database IDs pinned in d1.test.ts do not exist there.
test("Wrangler configs bind no frozen database and carry no secrets", () => {
  expect(read("apps/worker/wrangler.jsonc")).not.toContain("df039dbc-6dda-4150-9dc3-5854a8ca6818");
  for (const path of ["apps/worker/wrangler.jsonc", "apps/worker/wrangler.self-host.example.jsonc", "wrangler.jsonc"]) {
    const { vars = {}, env = {} } = jsonc(path);
    const names = [vars, ...Object.values(env).map((e: any) => e.vars ?? {})].flatMap((v) => Object.keys(v));
    expect(names.filter((name) => /TOKEN|KEY|SECRET|PASSWORD/.test(name))).toEqual([]);
  }
});

// Failure mode: a deploy script loses its --env or --profile and publishes the
// redirect Worker over production, or production from the wrong login.
test("owner deploy scripts name their environment and profile, and a bare deploy refuses", () => {
  const { scripts } = JSON.parse(read("apps/worker/package.json"));
  expect(scripts["deploy:tk"]).toEndWith("wrangler deploy --env tk --profile tinkertanker");
  expect(scripts["deploy:preview"]).toEndWith("wrangler deploy --env preview --profile yj");
  expect(scripts["deploy:yj-redirect"]).toEndWith("wrangler deploy --profile yj");
  expect(scripts["deploy:self-host"]).toEndWith("wrangler deploy --config wrangler.self-host.jsonc");
  expect(scripts.deploy).toContain("exit 1");
  expect(JSON.parse(read("package.json")).scripts.deploy).toBe("./scripts/deploy-button.sh");
  expect(read("scripts/deploy-button.sh")).toContain('if [ "${WORKERS_CI:-}" != "1" ]; then');
  const workflow = read(".github/workflows/deploy.yml");
  expect(workflow).not.toContain("migrations apply");
  expect(workflow.match(/CLOUDFLARE_ACCOUNT_ID: (\w+)/g)).toEqual(Array(2).fill(`CLOUDFLARE_ACCOUNT_ID: ${TINKERTANKER}`));
});

// Failure mode: the Deploy to Cloudflare button template drifts from the
// manual self-hosting template, so the two install paths behave differently.
test("the Deploy button template matches the self-hosting template apart from paths", () => {
  const button = jsonc("wrangler.jsonc");
  const manual = jsonc("apps/worker/wrangler.self-host.example.jsonc");
  const comparable = (config: any) => ({
    name: config.name,
    compatibility_date: config.compatibility_date,
    compatibility_flags: config.compatibility_flags,
    vars: config.vars,
    crons: config.triggers.crons,
    assets: { ...config.assets, directory: config.assets.directory.replace(/^(\.\.|apps)\//, "") },
    d1: config.d1_databases.map((db: any) => ({ binding: db.binding, name: db.database_name, migrations: db.migrations_dir.replace(/^(\.\.|apps)\//, "") })),
    observability: config.observability,
  });
  expect(comparable(button)).toEqual(comparable(manual));
  expect(button.env).toBeUndefined();
});

// Failure modes: a wrong-team key "fixed" by switching DEVELOPMENT_TEAM, a
// renamed bundle that orphans the installed app, and build numbers that differ
// between targets so iOS refuses to replace the previous build.
test("the iOS project keeps its team, bundle identifiers and one build number", () => {
  const project = read("apps/ios/HowMuch.xcodeproj/project.pbxproj");
  const values = (key: string) => [...new Set([...project.matchAll(new RegExp(`\\b${key} = ([^;]+);`, "g"))].map((match) => match[1]))].sort();
  expect(values("DEVELOPMENT_TEAM")).toEqual(["PQ6U5ESLN2"]);
  expect(values("PRODUCT_BUNDLE_IDENTIFIER")).toEqual([
    "com.tinkertanker.halation",
    "com.tinkertanker.halation.share",
    "com.tinkertanker.halation.tests",
  ]);
  expect(values("CURRENT_PROJECT_VERSION")).toHaveLength(1);
  expect(values("MARKETING_VERSION")).toHaveLength(1);
  const speedflight = read("scripts/speedflight.sh");
  expect(speedflight).toContain('BUNDLE_ID="com.tinkertanker.halation"');
  expect(speedflight).toContain('TEAM_ID="PQ6U5ESLN2"');
  expect(speedflight).not.toContain("CODE_SIGNING_ALLOWED=NO archive");
});

// Failure mode: a migration drops and rebuilds an index or table that is
// already live. Migrations are applied by hand before the Worker that needs
// them is deployed, so the running Worker reads through whatever a migration
// removes, and every other query that used it gets a new plan. Add beside what
// exists instead. A drop that is really meant goes in MEANT_DROPS with its
// reason, where a reviewer sees it.
const LAST_MIGRATION_BEFORE_THIS_RULE = 27;
const MEANT_DROPS: Record<string, string> = {};

test("new migrations add; they do not drop what earlier migrations created", () => {
  const dir = "apps/api/d1-migrations/";
  const created = new Set<string>();
  const dropped: string[] = [];
  for (const file of readdirSync(new URL(dir, root)).filter((name) => name.endsWith(".sql")).sort()) {
    const sql = read(dir + file).replace(/--[^\n]*/g, "");
    const earlier = new Set(created);
    for (const [, name] of sql.matchAll(/\bCREATE\s+(?:UNIQUE\s+)?(?:INDEX|TABLE|TRIGGER|VIEW)\s+(?:IF\s+NOT\s+EXISTS\s+)?["`]?(\w+)/gi)) created.add(name.toLowerCase());
    if (Number(file.slice(0, 4)) <= LAST_MIGRATION_BEFORE_THIS_RULE) continue;
    for (const [, name] of sql.matchAll(/\bDROP\s+(?:INDEX|TABLE|TRIGGER|VIEW)\s+(?:IF\s+EXISTS\s+)?["`]?(\w+)/gi)) {
      if (earlier.has(name.toLowerCase()) && !MEANT_DROPS[`${file}: ${name}`]) dropped.push(`${file}: ${name}`);
    }
  }
  expect(dropped).toEqual([]);
});

// Failure mode: a card number copied from a real statement or screenshot lands
// in code, a test or a fixture in this public repository. Only the published
// test numbers below are allowed; anything else that passes the Luhn check and
// is laid out like a card number fails.
test("no card-like numbers outside the published test numbers", async () => {
  const published = new Set(["4111111111111111", "4012888888881881", "4242424242424242", "5555555555554444", "378282246310005"]);
  const luhn = (digits: string) => {
    let sum = 0;
    for (let i = digits.length - 1, double = false; i >= 0; i--, double = !double) {
      const d = Number(digits[i]) * (double ? 2 : 1);
      sum += d > 9 ? d - 9 : d;
    }
    return sum % 10 === 0;
  };
  const tracked = Bun.spawnSync(["git", "ls-files", "-z", "--", "apps", "packages", "fixtures", "scripts"], { cwd: root.pathname });
  const found: string[] = [];
  for (const path of tracked.stdout.toString().split("\0")) {
    if (!/\.(ts|tsx|js|mjs|css|html|json|swift|sql|sh|md|txt|csv|ya?ml|plist|strings|xcstrings)$/.test(path)) continue;
    if (path === "apps/ios/HowMuch/Engine/howmuch-engine.js") continue;
    let text: string;
    try { text = read(path); } catch { continue; }
    // Sixteen digits in fours, or one unbroken run of 15 or 16, not part of a longer token.
    for (const match of text.matchAll(/(?<![\w.-])(?:\d{4}[ -]\d{4}[ -]\d{4}[ -]\d{4}|\d{15,16})(?![\w.-])/g)) {
      const digits = match[0].replace(/\D/g, "");
      if (luhn(digits) && !published.has(digits) && !/^(\d)\1+$/.test(digits)) found.push(`${path}: ${match[0]}`);
    }
  }
  expect(found).toEqual([]);
});

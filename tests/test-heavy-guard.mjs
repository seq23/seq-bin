// Behaviour test for the heavy-command rule of the command guard (heavy-guard.mjs, called by command-guard.mjs):
// a heavy local command is refused with the exact command to run instead; a light one passes; the guard never
// refuses its own suggestion; a missing or broken `heavy` warns and lets the command run; a broken rule file
// never stops the dangerous-command rules. `heavy --check` is a stub here, so this runs on any system.
// Run: node tests/test-heavy-guard.mjs
import { spawnSync } from "node:child_process";
import { chmodSync, copyFileSync, mkdirSync, mkdtempSync, realpathSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { heavyFix, heavyGate } from "../heavy-guard.mjs";

const BIN = join(dirname(fileURLToPath(import.meta.url)), "..");
// The real path: command-guard runs only when the path it is called by is its real one (macOS /var is a link).
const T = realpathSync(mkdtempSync(join(tmpdir(), "heavy-guard-")));
let failed = 0, ran = 0;
const check = (ok, label) => { ran++; if (!ok) { failed++; console.log(`FAIL: ${label}`); } };

const stub = (name, body) => { const p = join(T, name); writeFileSync(p, `#!/bin/sh\n${body}\n`); chmodSync(p, 0o755); return p; };
const good = stub("heavy-ok", "exit 0");
const brokenOne = stub("heavy-broken", 'echo "heavy: cannot read process memory" >&2; exit 78');

const app = join(T, "app"), plain = join(T, "plain");
mkdirSync(app); mkdirSync(plain);
writeFileSync(join(app, "package.json"), JSON.stringify({ scripts: { test: "vitest run", typecheck: "tsc --noEmit", check: "tsc --noEmit && eslint .", ship: "vite build", lint: "eslint .", dev: "vite", "test:watch": "vitest --watch" } }));

// [the command, the one to run instead]
const HEAVY = [
  ["npx vitest run", "~/bin/heavy npx vitest run"],
  ["npm exec jest -- --ci", "~/bin/heavy npm exec jest -- --ci"],
  ["node --test", "~/bin/heavy node --test"],
  ["node --max-old-space-size=600 --test-reporter=dot marked.cjs", "~/bin/heavy node --max-old-space-size=600 --test-reporter=dot marked.cjs"],
  ["node dist/app.test.mjs", "~/bin/heavy node dist/app.test.mjs"],
  ["npx tsc --noEmit -p .", "~/bin/heavy npx tsc --noEmit -p ."],
  ["npm run typecheck", "~/bin/heavy npm run typecheck"],
  ["npm test", "~/bin/heavy npm test"],
  ["npm ci", "~/bin/heavy npm ci"],
  ["npm install left-pad", "~/bin/heavy npm install left-pad"],
  ["pnpm install", "~/bin/heavy pnpm install"],
  ["npx playwright test", "~/bin/heavy npx playwright test"],
  ["npx expo export --platform ios", "~/bin/heavy npx expo export --platform ios"],
  ["npm run ship", "~/bin/heavy npm run ship"],
  ["cd app && npm test", "cd app && ~/bin/heavy npm test", T],
  ["cd app && npm run check", "cd app && ~/bin/heavy npm run check", T], // heavy only by what that folder's script runs
  ["CI=1 NODE_OPTIONS=--max-old-space-size=600 npx vitest run", "CI=1 NODE_OPTIONS=--max-old-space-size=600 ~/bin/heavy npx vitest run"],
  ["(cd app; npx tsc) 2>&1 | tail -20", "(cd app; ~/bin/heavy npx tsc) 2>&1 | tail -20", T],
  ['echo "$(npx vitest run)"', 'echo "$(~/bin/heavy npx vitest run)"'],
  ["bash -c 'cd app && npm test'", "~/bin/heavy bash -c 'cd app && npm test'", T],
  ["test-quiet npx vitest run a.test.ts", "~/bin/heavy test-quiet npx vitest run a.test.ts"],
  ["timeout 600 npm ci && git status", "~/bin/heavy timeout 600 npm ci && git status"],
  ["npm test && npx tsc", "~/bin/heavy npm test && ~/bin/heavy npx tsc"],
];
const LIGHT = [
  "git status", "git commit -m 'run npm test before vitest'", "gh pr checks 12 --watch", "grep -rn vitest src", "cat package.json",
  "node -e 'console.log(1)'", "HEAVY_LIMIT_MB=5120 HEAVY_MAX_SECS=7200 ~/bin/heavy npm run build", "node scripts/seed.mjs", "node tests/test-heavy-guard.mjs", "npm --version", "npx tsc --version",
  "npm run lint", "npm run dev", "npm view vitest version", "npm ls", "npx wrangler tail", "echo \"npm test\"",
  "# npm test", "cat > a.sh <<'EOF'\nnpm test\nEOF", "rg 'tsc|jest' .github", "ci-status seq23/seq-bin 1 --wait", "npx tsc --watch", "npx vitest --watch",
];

for (const [line, want, where] of HEAVY) {
  const cwd = where ?? app;
  const answer = heavyGate(line, { cwd, heavy: good });
  const out = answer?.hookSpecificOutput;
  check(out?.permissionDecision === "deny", `not refused: ${line}`);
  check(out?.permissionDecisionReason?.split("\n\n")[1] === want, `${line}: told to run ${out?.permissionDecisionReason?.split("\n\n")[1]} instead of ${want}`);
  check(heavyGate(want, { cwd, heavy: good }) === null, `the guard refused its own suggestion: ${want}`);
}
for (const line of LIGHT) check(heavyGate(line, { cwd: app, heavy: good }) === null, `a light command was stopped: ${line}`);
for (const line of ["heavy npm test", '"$HOME/bin/heavy" npx vitest run', "~/bin/heavy ~/bin/heavy npm ci", "npm run nosuchscript", "npm run test:watch"])
  check(heavyGate(line, { cwd: app, heavy: good }) === null, `stopped: ${line}`);
check(heavyFix("npm run check", { cwd: app })?.fixed === "~/bin/heavy npm run check", "a script with a typecheck inside it was not seen");
check(heavyGate("npm run check", { cwd: plain, heavy: good }) === null, "a script it cannot read must pass (no package.json here)");

for (const [heavy, why] of [[join(T, "nowhere"), "it is not there"], [brokenOne, "cannot read process memory"]]) {
  const answer = heavyGate("npm test", { cwd: app, heavy });
  check(answer && !answer.hookSpecificOutput.permissionDecision, `a broken heavy still refused the command (${why})`);
  check(answer?.systemMessage?.includes(why) && answer.hookSpecificOutput.additionalContext === answer.systemMessage, `no warning naming why: ${why}`);
}

// The real hook path: command-guard.mjs with the rule beside it, then with the rule file broken or gone.
const hook = (dir, command) => {
  const input = JSON.stringify({ hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: { command }, cwd: app });
  const r = spawnSync("node", [join(dir, "command-guard.mjs")], { input, encoding: "utf8", timeout: 10000 });
  return { out: r.stdout.trim(), err: r.stderr, status: r.status };
};
const install = (name, rule) => {
  const dir = join(T, name); mkdirSync(dir);
  copyFileSync(join(BIN, "command-guard.mjs"), join(dir, "command-guard.mjs"));
  if (rule === "real") copyFileSync(join(BIN, "heavy-guard.mjs"), join(dir, "heavy-guard.mjs"));
  else if (rule) writeFileSync(join(dir, "heavy-guard.mjs"), rule);
  copyFileSync(good, join(dir, "heavy")); chmodSync(join(dir, "heavy"), 0o755);
  return dir;
};
const force = "git push --force origin main";
const whole = install("whole", "real");
let r = hook(whole, "npm test");
check(r.status === 0 && JSON.parse(r.out || "{}").hookSpecificOutput?.permissionDecision === "deny" && r.out.includes("~/bin/heavy npm test"), `the hook did not refuse npm test: ${r.out} ${r.err}`);
r = hook(whole, "git status");
check(r.status === 0 && r.out === "", `the hook spoke about git status: ${r.out}`);
check(hook(whole, force).out.includes('"deny"'), "a force push passed");
for (const [name, rule] of [["gone", null], ["garbled", "this is not ( javascript"], ["throws", "export function heavyGate() { throw new Error('boom'); }\n"]]) {
  const dir = install(name, rule);
  r = hook(dir, "npm test");
  check(r.status === 0 && r.out === "" && r.err.includes("let through"), `rule file ${name}: npm test was not let through with a note (${r.status} ${r.out} ${r.err})`);
  check(hook(dir, force).out.includes('"deny"'), `rule file ${name}: a force push passed`);
}

rmSync(T, { recursive: true, force: true });
console.log(failed ? `${failed} of ${ran} checks failed` : `PASS: heavy guard (${ran} checks)`);
process.exit(failed ? 1 : 0);

// Runner-only experiment: which override set keeps the sweep's tests green and npm audit clean?
import { execSync } from "node:child_process";
import { cpSync, mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

const core = { "css-what": "8.1.0", domutils: "4.1.2", parse5: "8.1.1" };
const css = { ...core, "css-select": "7.0.0", domhandler: "6.0.1", "dom-serializer": "3.2.0" };
const all = { ...css, htmlparser2: "12.0.0", "parse5-htmlparser2-tree-adapter": "8.0.2", "parse5-parser-stream": "8.1.1" };
const sets = {
  "parse5 only": { parse5: "8.1.1" },
  "css-what only": { "css-what": "8.1.0" },
  "domutils only": { domutils: "4.1.2" },
  "three": core,
  "three + css-select 7": { ...core, "css-select": "7.0.0" },
  "three + select + handler + serializer": css,
  "whole parser stack": all,
};
for (const [name, overrides] of Object.entries(sets)) {
  const dir = mkdtempSync(join(tmpdir(), "ov-"));
  cpSync("site-sweep-lib", join(dir, "site-sweep-lib"), { recursive: true, filter: (p) => !p.includes("node_modules") && !p.endsWith("package-lock.json") });
  cpSync("tests", join(dir, "tests"), { recursive: true });
  const pj = join(dir, "site-sweep-lib", "package.json");
  const pkg = JSON.parse(readFileSync(pj, "utf8"));
  pkg.overrides = overrides;
  writeFileSync(pj, JSON.stringify(pkg, null, 2));
  const run = (cmd, cwd) => {
    try { return { ok: true, out: execSync(cmd, { cwd, encoding: "utf8", stdio: "pipe" }) }; }
    catch (e) { return { ok: false, out: `${e.stdout || ""}${e.stderr || ""}` }; }
  };
  const inst = run("npm install --ignore-scripts --no-audit --no-fund", join(dir, "site-sweep-lib"));
  const audit = run("npm audit", join(dir, "site-sweep-lib"));
  const test = run("node --test --test-reporter=tap tests/test-site-sweep.mjs tests/test-own-links.mjs", dir);
  const count = (k) => (test.out.match(new RegExp(`^# ${k} (\\d+)`, "m")) || [])[1];
  const errs = [...new Set(test.out.split("\n").filter((l) => /Error\b|is not|does not provide|Cannot |ERR_|error:/.test(l)).map((l) => l.trim().slice(0, 200)))].slice(0, 6);
  console.log(`RESULT [${name}] install=${inst.ok} audit_clean=${audit.ok} pass=${count("pass")} fail=${count("fail")}`);
  for (const l of errs) console.log(`  ERR [${name}] ${l}`);
}

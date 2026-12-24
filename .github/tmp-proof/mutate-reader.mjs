// Runner-only: break the new page reader in turn; the sweep's own tests must go red each time.
import { execSync } from "node:child_process";
import { readFileSync, writeFileSync } from "node:fs";

const file = "site-sweep-lib/dom.mjs";
const original = readFileSync(file, "utf8");
const mutants = {
  "M1 HTML reader finds nothing": ["return (selector) => selectAll(selector, doc);", "return () => [];"],
  "M2 sitemap reader finds nothing": ["return (selector) => selectAll(selector, doc, { xmlMode: true });", "return () => [];"],
  "M3 sitemap read as HTML": ["parseDocument(xml, { xmlMode: true })", "parse(xml, { treeAdapter: adapter })"],
};
let survived = 0;
for (const [name, [from, to]] of Object.entries(mutants)) {
  if (original.split(from).length !== 2) throw new Error(`${name}: text not found once`);
  writeFileSync(file, original.replace(from, () => to));
  let out = "";
  let red = false;
  try { out = execSync("node --test --test-reporter=tap tests/test-site-sweep.mjs tests/test-own-links.mjs", { encoding: "utf8", stdio: "pipe" }); }
  catch (e) { red = true; out = `${e.stdout || ""}`; }
  const failed = out.split("\n").filter((l) => /^not ok /.test(l)).map((l) => l.replace(/^not ok \d+ - /, ""));
  console.log(`MUTANT [${name}] red=${red} failing=${failed.length} first="${(failed[0] || "").slice(0, 110)}"`);
  if (!red) survived += 1;
}
writeFileSync(file, original);
process.exit(survived ? 1 : 0);

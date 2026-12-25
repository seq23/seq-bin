// One launch guide (B9, 24 Dec 2026). The steps for launching a site lived in five places, so each launch picked
// its own list. This holds three things: every step in the guide has a proof, no other method or template repeats
// the guide's text, and the files that used to carry the steps point at the guide.
// What it cannot catch: a second list rewritten in new words. That is a reader's job, not a word match.
import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync, readdirSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const GUIDE = "methods/launch-anything/SKILL.md";
const HEADING = "## A new site: every step in order";
const RUN = 12; // this many words in a row, identical, is a copy and not a shared phrase
const POINTERS = [
  "methods/ship-ready/SKILL.md",
  "methods/ship-ready/launch.md",
  "methods/ship-ready/search.md",
  "templates/new-site/README.md",
  "templates/new-site/intake.md",
  "templates/new-site/phase2.md",
];

const read = (file) => readFileSync(path.join(ROOT, file), "utf8");
const words = (text) => text.toLowerCase().match(/[a-z0-9]+/g) ?? [];

function section(text) {
  const start = text.indexOf(`\n${HEADING}\n`);
  assert.ok(start >= 0, `${GUIDE}: "${HEADING}" is missing`);
  const rest = text.slice(start + HEADING.length + 2);
  const end = rest.indexOf("\n## ");
  return end < 0 ? rest : rest.slice(0, end);
}

function steps(text) {
  const found = [];
  for (const line of section(text).split("\n")) {
    const head = line.match(/^(\d+)\. /);
    if (head) found.push({ n: Number(head[1]), body: line });
    else if (/^#/.test(line) || /^\S/.test(line)) found.push({ n: null, body: line });
    else if (found.length) found.at(-1).body += `\n${line}`;
  }
  return found.filter((s) => s.n !== null);
}

function copies(guideText, otherText) {
  const source = words(section(guideText));
  const other = ` ${words(otherText).join(" ")} `;
  for (let i = 0; i + RUN <= source.length; i++) {
    const run = source.slice(i, i + RUN).join(" ");
    if (other.includes(` ${run} `)) return run;
  }
  return null;
}

const markdown = (dir) =>
  readdirSync(path.join(ROOT, dir), { recursive: true })
    .filter((f) => f.endsWith(".md"))
    .map((f) => path.join(dir, f));

test("the guide's steps are numbered from 1 with none missing, and each has a Proof", () => {
  const list = steps(read(GUIDE));
  assert.ok(list.length > 0, "the guide has no numbered step");
  assert.deepEqual(list.map((s) => s.n), list.map((_, i) => i + 1), "step numbers skip or repeat");
  assert.deepEqual(list.filter((s) => !/^\s+Proof: \S/m.test(s.body)).map((s) => s.n), [], "steps with no Proof");
});

test("no other method or template repeats the guide", () => {
  const guide = read(GUIDE);
  const others = [...markdown("methods"), ...markdown("templates")].filter((f) => f !== GUIDE);
  for (const file of POINTERS) assert.ok(others.includes(file), `${file} was not among the files read`);
  const repeated = others.map((f) => [f, copies(guide, read(f))]).filter(([, run]) => run);
  assert.deepEqual(repeated, [], `these repeat the launch guide; point at ${GUIDE} instead`);
});

test("the places that held the steps point at the guide", () => {
  assert.deepEqual(POINTERS.filter((f) => !read(f).includes("launch-anything")), [], "no pointer to the guide");
});

test("a pasted step is caught, a one-line pointer is not", () => {
  const guide = read(GUIDE);
  const pasted = `# Another list\n\n${steps(guide).at(-1).body}\n`;
  assert.ok(copies(guide, pasted), "a step pasted into another file was not caught");
  assert.equal(copies(guide, "The whole launch, step by step with its proof, is `launch-anything`."), null);
});

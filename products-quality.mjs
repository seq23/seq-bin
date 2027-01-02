#!/usr/bin/env node
// products-quality — the Products & Quality page (her yes 6 Dec 2026: "yes on products and quality page").
// Two tabs, both generated so the page cannot drift from what runs:
//   What we sell       — every offer in the business map (offers[]): price, buyer, what they compare it to, latest buyer read.
//   How we keep quality — the grid in ~/.claude/skills/ship-ready/SKILL.md between quality-grid:start/end.
// NAMED STOP (exit 2) when a grid row marked `code` has no check at its Proof (file::pattern), when the grid or the map
// cannot be read, or when either has no rows: never a page that claims a check nobody can find.
// Published as the artifact db980610-c96a-4e44-a61d-df1ab646e204 (https://claude.ai/artifact/U7kWtTR5q23s71jZcH1aRH).
// Usage: products-quality.mjs [--out FILE]   (default ~/.boss-os/products-quality/index.html)   | --self-test
import { realpathSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { readFileSync, writeFileSync, mkdirSync, existsSync } from 'node:fs';
import { homedir } from 'node:os';
import { join, dirname } from 'node:path';
import { offers } from './quality-gates.mjs';

const SKILL = () => process.env.PQ_SKILL || join(homedir(), '.claude', 'skills', 'ship-ready', 'SKILL.md');
const tilde = (p) => p.replace(/^~(?=\/)/, homedir());
const esc = (s) => String(s ?? '').replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));

export const grid = (text) => {
  const m = String(text).match(/<!-- quality-grid:start -->([\s\S]*?)<!-- quality-grid:end -->/);
  if (!m) return null;
  return m[1].split('\n').map((l) => l.trim()).filter((l) => l.startsWith('|') && !/^\|\s*-/.test(l) && !/^\|\s*Mechanism\b/.test(l))
    .map((l) => { const c = l.slice(1, -1).split('|').map((x) => x.trim()); return { name: c[0], checks: c[1], enforced: c[2], when: c[3], worth: c[4], proof: c[5] }; });
};
// Problems with each `code` row's proof: [] when every claimed check exists.
export const proofProblems = (rows) => rows.filter((r) => /^code/i.test(r.enforced)).flatMap((r) => {
  const [f, pat] = String(r.proof || '').split('::');
  if (!f || f === '-' || !pat) return [`"${r.name}" says code but names no Proof (file::pattern)`];
  const p = tilde(f);
  if (!existsSync(p)) return [`"${r.name}": ${f} does not exist`];
  return readFileSync(p, 'utf8').includes(pat) ? [] : [`"${r.name}": ${f} has no "${pat}"`];
});

const verdict = (b) => !b || b.verdict === 'never' ? '<span class="v never">Never read</span>'
  : `<span class="v ${b.verdict === 'yes' ? 'yes' : 'no'}">${b.verdict === 'yes' ? 'Worth it' : 'Not worth it'}</span> <span class="muted">${esc(b.date)} · ${esc(b.readers)} readers</span>`;
const mark = (w) => /^yes/i.test(w) ? '<span class="v yes">Yes</span>' : /^partly/i.test(w) ? '<span class="v part">Partly</span>' : '<span class="v never">No</span>';

export const page = (list, rows, asOf) => `<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>Products & Quality</title>
<style>
:root{--bg:#fbfaf7;--fg:#1d1d1b;--muted:#6b6a65;--line:#e6e3dc;--yes:#1f6f43;--no:#a1361f;--part:#8a6a12;--never:#6b6a65}
@media (prefers-color-scheme:dark){:root{--bg:#161614;--fg:#ecebe6;--muted:#9c9a92;--line:#2e2d2a;--yes:#6fc79a;--no:#ef8a72;--part:#e0bf5c;--never:#9c9a92}}
*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--fg);font:16px/1.5 -apple-system,BlinkMacSystemFont,"Segoe UI",sans-serif}
main{max-width:1080px;margin:0 auto;padding:28px 20px 60px}h1{font-size:26px;margin:0 0 4px}p.sub{color:var(--muted);margin:0 0 20px}
.tabs{display:flex;gap:6px;border-bottom:1px solid var(--line);margin-bottom:18px}
.tabs label{padding:10px 14px;cursor:pointer;color:var(--muted);border-bottom:2px solid transparent;font-weight:600}
input[name=t]{position:absolute;opacity:0}#t1:checked~.tabs label[for=t1],#t2:checked~.tabs label[for=t2]{color:var(--fg);border-color:var(--fg)}
section{display:none}#t1:checked~#s1,#t2:checked~#s2{display:block}
.wrap{overflow-x:auto}table{border-collapse:collapse;width:100%;min-width:720px}th,td{text-align:left;vertical-align:top;padding:10px 10px;border-bottom:1px solid var(--line);font-size:14px}
th{font-size:12px;text-transform:uppercase;letter-spacing:.04em;color:var(--muted);font-weight:600}td.name{font-weight:600}
.v{font-weight:600}.v.yes{color:var(--yes)}.v.no{color:var(--no)}.v.part{color:var(--part)}.v.never{color:var(--never)}.muted{color:var(--muted);font-size:13px}
.note{color:var(--muted);font-size:13px;margin-top:14px}
</style></head><body><main>
<h1>Products & Quality</h1><p class="sub">What we sell, what a buyer said about it, and every check that guards quality. Built ${esc(asOf)} from the business map and the ship-ready grid.</p>
<input type="radio" name="t" id="t1" checked><input type="radio" name="t" id="t2">
<div class="tabs"><label for="t1">What we sell (${list.length})</label><label for="t2">How we keep quality (${rows.length})</label></div>
<section id="s1"><div class="wrap"><table><thead><tr><th>Product</th><th>Price</th><th>Who buys it</th><th>Compared to</th><th>Latest buyer read</th></tr></thead><tbody>
${list.map((o) => `<tr><td class="name">${esc(o.name)}</td><td>${esc(o.price)}</td><td>${esc(o.buyer)}</td><td>${o.compareTo ? esc(o.compareTo) : '<span class="muted">Not set yet</span>'}</td><td>${verdict(o.buyerRead)}</td></tr>`).join('\n')}
</tbody></table></div><p class="note">A product is ready to sell when 5 of 5 fresh readers, opening the real output as the paying buyer, say it is worth the price.</p></section>
<section id="s2"><div class="wrap"><table><thead><tr><th>Check</th><th>What it checks</th><th>Enforced</th><th>When</th><th>Catches "not worth the price"?</th></tr></thead><tbody>
${rows.map((r) => `<tr><td class="name">${esc(r.name)}</td><td>${esc(r.checks)}</td><td>${esc(r.enforced)}</td><td>${esc(r.when)}</td><td>${mark(r.worth)}</td></tr>`).join('\n')}
</tbody></table></div><p class="note">Every row marked "code" was checked against its source when this page was built.</p></section>
</main></body></html>
`;

const selfTest = () => {
  let fail = 0; const ok = (c, n) => { if (!c) { fail++; console.log('FAIL ' + n); } };
  const g = grid('x\n<!-- quality-grid:start -->\n| Mechanism | a | b | c | d | e |\n|---|---|---|---|---|---|\n| One | x | code | w | yes | ' + new URL(import.meta.url).pathname + '::proofProblems |\n| Two | x | habit | w | no | - |\n<!-- quality-grid:end -->');
  ok(g && g.length === 2, 'grid rows are read');
  ok(proofProblems(g).length === 0, 'a real proof passes');
  ok(proofProblems([{ ...g[0], proof: g[0].proof.replace('proofProblems', 'zz' + 'NotInThisFile') }]).length === 1, 'a missing pattern stops');
  ok(proofProblems([{ ...g[0], proof: '-' }]).length === 1, 'a code row with no proof stops');
  ok(proofProblems([g[1]]).length === 0, 'a habit row needs no proof');
  ok(grid('no markers') === null, 'no grid is null');
  ok(/Never read/.test(page([{ name: 'X', price: '$9', buyerRead: { verdict: 'never' } }], g, 'today')), 'never-read shows');
  console.log(fail ? `SELF-TEST FAILED (${fail})` : 'SELF-TEST OK'); process.exit(fail ? 1 : 0);
};

// Started through a shortcut folder it is still this file: compared by address alone, the gate ran nothing and said yes.
if ((() => { try { return realpathSync(fileURLToPath(import.meta.url)) === realpathSync(process.argv[1]); } catch { return false; } })()) {
  if (process.argv.includes('--self-test')) selfTest();
  const stop = (w) => { console.error(`NAMED STOP [PRODUCTS_QUALITY] ${w}`); process.exit(2); };
  let text; try { text = readFileSync(SKILL(), 'utf8'); } catch { stop(`${SKILL()} could not be read`); }
  const rows = grid(text); if (!rows || rows.length < 10) stop('the ship-ready quality grid is missing or has under 10 rows');
  const list = offers(); if (!list || !list.length) stop('the business map has no offers, or could not be read');
  const probs = proofProblems(rows); if (probs.length) stop(`a grid row claims a check that is not there: ${probs.join('; ')}`);
  const i = process.argv.indexOf('--out'); const out = i > 0 ? process.argv[i + 1] : join(homedir(), '.boss-os', 'products-quality', 'index.html');
  mkdirSync(dirname(out), { recursive: true });
  writeFileSync(out, page(list, rows, new Date().toLocaleDateString('en-US', { timeZone: 'America/Chicago', day: 'numeric', month: 'short', year: 'numeric' })));
  console.log(`OUTPUT ${out}: ${list.length} products, ${rows.length} checks, ${rows.filter((r) => /^code/i.test(r.enforced)).length} proven in code`);
}

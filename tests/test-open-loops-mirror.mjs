// open-loops-mirror.mjs against a fake Boss OS (27 Nov 2026 "Landed, waiting on proof"; 28 Nov 2026 the two lists).
// Proves: directly under the summary line, before any dated heading and never folded, come "Landed, not yet proven
// (N)" (each row's PR as "repo #n" and its check date) then "Parked, no date (N)" (no date, even when the row holds
// one); a `proving` row is not counted open, overdue or yours, even long past its date, and appears in no dated
// group; counts equal the rows sent; an unreadable list is a NAMED STOP, never an empty page.
// Run: node --test tests/test-open-loops-mirror.mjs
import { test } from "node:test";
import assert from "node:assert/strict";
import http from "node:http";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { spawn } from "node:child_process";
import { fileURLToPath } from "node:url";

const SCRIPT = path.join(path.dirname(fileURLToPath(import.meta.url)), "..", "open-loops-mirror.mjs");
const L = (id, over) => ({ id, title: `TEST ${id}`, status: "open", owner: "claude", business: "spry", next_step: "s", finish_line: "f", ...over });
const LOOPS = [
  L("main_late", { section: "not_finished", next_date: "2020-01-01" }),
  L("main_soon", { section: "not_finished", next_date: "2999-01-01", owner: "sequoia" }),
  L("proof_late", { section: "proving", next_date: "2020-01-01", owner: "sequoia", proof_pr: "seq23/seq-bin#198", title: "TEST form keeps nothing" }),
  L("idea", { section: "parked", next_date: null }),
  L("idea_dated", { section: "parked", next_date: "2026-12-25", title: "TEST parked but holding a date" }),
];

async function mirror(status, loops) {
  const srv = http.createServer((req, res) => {
    if (req.url === "/api/boss/auth/unlock") { res.writeHead(200, { "set-cookie": "boss_session=s; Path=/" }); return res.end("{}"); }
    res.writeHead(status, { "content-type": "application/json" }); res.end(JSON.stringify({ data: { loops } }));
  });
  await new Promise((r) => srv.listen(0, "127.0.0.1", r));
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "olm-"));
  const out = await new Promise((resolve) => {
    const p = spawn(process.execPath, [SCRIPT], { env: { ...process.env, BOSS_ORIGIN: `http://127.0.0.1:${srv.address().port}`, OPEN_LOOPS_MIRROR_DIR: dir, BOSS_PASSCODE: "x" } });
    let o = ""; p.stdout.on("data", (c) => (o += c)); p.on("close", (code) => resolve({ code, o }));
  });
  await new Promise((r) => srv.close(r));
  const file = path.join(dir, "index.html");
  return { ...out, html: fs.existsSync(file) ? fs.readFileSync(file, "utf8") : "" };
}

test("her view: yours (every section) and long builds open, everything else in ONE Agent work fold; counts equal the rows sent", async () => {
  const loops = [...LOOPS, L("yes_row", { section: "not_finished", owner: "sequoia", title: "TEST Decide: keep it", next_date: "2999-01-02" }),
    L("dollar", { section: "proving", next_date: "2020-01-02", proof_pr: "seq23/x#1", title: "TEST check $' and $& stay text" }),
    L("store", { section: "not_finished", next_date: "2999-01-03", long_build: 1, title: "TEST App Store build 1.2" }),
    L("growth_row", { section: "growth", next_date: null, title: "TEST growth idea" })];
  const { code, html } = await mirror(200, loops);
  assert.equal(code, 0);
  // her rows 3 (main_soon, proof_late, yes_row), long builds 1, agent 5 (main_late, idea, idea_dated, dollar, growth_row)
  assert.match(html, /<p class="sum">3 yours \(🟡 1 your yes · 🔴 1 only you\) · 1 long builds · 5 agent work, folded below<\/p>/);
  const at = (s) => html.indexOf(s);
  const [yours, long, agent] = [at('<h2 id="yours">'), at('<h2 id="long">'), at('<details id="agent"')];
  assert.ok(at('<p class="sum">') < yours && yours < long && long < agent, "order: yours, long builds, then the fold");
  const ys = html.slice(yours, long);
  assert.ok(ys.indexOf("🟡 TEST Decide: keep it") > 0 && ys.indexOf("🟡 TEST Decide") < ys.indexOf("🔴 TEST main_soon"), "🟡 rows lead, 🔴 after");
  assert.match(ys, /TEST form keeps nothing<\/span><span class="m">Spry Labs · Wed 1 Jan · landed, waiting on its live check/, "her proving row shows in Yours, unmarked, with its section");
  assert.match(html.slice(long, agent), /TEST App Store build 1.2<\/span><span class="m">Claude · Spry Labs/);
  const fold = html.slice(agent, html.indexOf("</details>", agent));
  for (const t of ["TEST main_late", "TEST idea", "TEST parked but holding a date", "TEST growth idea"]) assert.ok(fold.includes(t), `${t} is in the fold`);
  for (const t of ["TEST main_soon", "TEST Decide", "TEST App Store build", "TEST form keeps nothing"]) assert.ok(!fold.includes(t), `${t} is not repeated in the fold`);
  assert.match(fold, /<summary><h2>Agent work <small>5<\/small><\/h2><\/summary>/);
  assert.match(fold, /<h3 class="late">Overdue <small>1<\/small><\/h3>[\s\S]*TEST main_late/);
  const pk = fold.slice(fold.indexOf('id="parked"'), fold.indexOf('id="proving"'));
  assert.match(pk, /TEST parked but holding a date<\/span><span class="m">Claude · Spry Labs<\/span>/);
  assert.ok(!/\b(Mon|Tue|Wed|Thu|Fri|Sat|Sun) \d{1,2} [A-Z][a-z]{2}\b/.test(pk), "no date in parked");
  const pv = fold.slice(fold.indexOf('id="proving"'));
  assert.match(pv, /Check Thu 2 Jan <small>1<\/small><\/h3><ul><li class="p"><span class="t">TEST check/);
  assert.ok(pv.includes("TEST check $&#39; and $&amp; stay text") || pv.includes("TEST check $' and $&amp; stay text"), "row text with $' is kept as text");
  assert.equal((html.match(/<h1>/g) ?? []).length, 1, "the page is not copied into itself");
  assert.equal((html.match(/<details/g) ?? []).length, 1, "ONE fold, the agents' work");
});

test("empty lists still show their heading with 0 and a plain line, never a missing section", async () => {
  const { code, html } = await mirror(200, LOOPS.filter((l) => l.section === "not_finished" && l.owner !== "sequoia"));
  assert.equal(code, 0);
  assert.match(html, /Yours <small>0<\/small><\/h2>[\s\S]*Nothing waiting on you\./);
  assert.match(html, /Long builds <small>0<\/small><\/h2>[\s\S]*No long build running\./);
  assert.match(html, /Landed, not yet proven <small>0<\/small><\/h3>[\s\S]*Nothing waiting on a live check\./);
  assert.match(html, /Parked, no date <small>0<\/small><\/h3><ul><li class="none">Nothing parked\.<\/li>/);
});

test("an unreadable list is a NAMED STOP and writes no page", async () => {
  const { code, o, html } = await mirror(500, []);
  assert.equal(code, 2);
  assert.match(o, /NAMED STOP \[LOOPS_UNREADABLE\]/);
  assert.equal(html, "");
});

// The weekly Open Loops board (her ask 5 Dec 2026), through open-loops-mirror.mjs against a fake Boss OS.
// Proves: weeks start on Friday in Central time (a clock change and New Year included); every item sits in the week of
// its suggested day, a past day rolls into this week marked "from"; red dot = hers, yellow = Claude's; the four tabs
// count the rows sent; every weekly row carries a link to every month and each link lands on a real anchor; row text
// is escaped and only http(s) links are drawn; an unreadable list or a row with no state is a NAMED STOP and writes
// no page; each run logs one STATES line (the outcome check).
// Run: node --test tests/test-open-loops-mirror.mjs
import { test } from "node:test";
import assert0 from "node:assert/strict";
const assert = Object.assign(Object.create(assert0), assert0, {
  match: (s, re) => assert0.ok(re.test(s), `expected ${re} (got ${String(s).length} chars)`),
  doesNotMatch: (s, re) => assert0.ok(!re.test(s), `did not expect ${re}: ${String(s.match(re)?.[0]).slice(0, 120)}`),
});
import http from "node:http";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { spawn } from "node:child_process";
import { fileURLToPath } from "node:url";
import { weekStart, weekRows, todayIn, weekWords, buildBoard } from "../open-loops-board.mjs";

const SCRIPT = path.join(path.dirname(fileURLToPath(import.meta.url)), "..", "open-loops-mirror.mjs");
const L = (id, over) => ({ id, title: `TEST ${id}`, status: "open", owner: "claude", business: "spry", next_step: null, finish_line: "f", section: "not_finished", state: "open", ...over });
const TODAY = "2026-12-05"; // a Saturday: this week is Fri 4 – Thu 10 Dec
const LOOPS = [
  L("hers_tue", { owner: "sequoia", next_date: "2026-12-08", title: "TEST sign the store papers" }),
  L("mine_thu", { next_date: "2026-12-10" }),
  L("mine_fri", { next_date: "2026-12-11" }),
  L("mine_past", { next_date: "2026-11-20" }),
  L("hers_jan", { owner: "sequoia", next_date: "2027-01-08", due_date: "2027-01-10", link: "https://example.test/a?b=1&c=2" }),
  L("evil", { next_date: "2026-12-09", title: "TEST <script>alert(1)</script>", link: "javascript:alert(1)" }),
  L("idea", { section: "parked", state: "parked", next_date: null }),
  L("grow", { section: "growth", state: "parked", next_date: null }),
  L("proof", { section: "proving", state: "unproven", next_date: "2026-12-06", proof_pr: "seq23/seq-bin#198" }),
  L("undated", { owner: "sequoia", next_date: null, state: "decide", title: "TEST where does this go" }),
  L("gone", { status: "closed", state: "open", next_date: "2026-12-08" }),
];

async function mirror(status, loops, env = {}) {
  const srv = http.createServer((req, res) => {
    if (req.url === "/api/boss/auth/unlock") { res.writeHead(200, { "set-cookie": "boss_session=s; Path=/" }); return res.end("{}"); }
    res.writeHead(status, { "content-type": "application/json" }); res.end(JSON.stringify({ data: { loops } }));
  });
  await new Promise((r) => srv.listen(0, "127.0.0.1", r));
  const dir = env.dir ?? fs.mkdtempSync(path.join(os.tmpdir(), "olm-"));
  const log = path.join(dir, "mirror.log");
  const out = await new Promise((resolve) => {
    const p = spawn(process.execPath, [SCRIPT], { env: { ...process.env, BOSS_ORIGIN: `http://127.0.0.1:${srv.address().port}`, OPEN_LOOPS_MIRROR_DIR: dir, OPEN_LOOPS_LOG: log, OPEN_LOOPS_TODAY: TODAY, BOSS_PASSCODE: "x" } });
    let o = ""; p.stdout.on("data", (c) => (o += c)); p.on("close", (code) => resolve({ code, o }));
  });
  await new Promise((r) => srv.close(r));
  const file = path.join(dir, "index.html");
  return { ...out, dir, log: fs.existsSync(log) ? fs.readFileSync(log, "utf8") : "", html: fs.existsSync(file) ? fs.readFileSync(file, "utf8") : "" };
}
const panel = (html, k) => html.split(`id="p-${k}"`)[1]?.split('<section class="panel"')[0] ?? "";
const weekOf = (html, fri) => html.split(`id="o-w-${fri}"`)[1]?.split('<section class="wk')[0] ?? "";

test("weeks start on Friday: Thu is the old week, Fri the new one, across a clock change and New Year", () => {
  assert.equal(weekStart("2026-12-04"), "2026-12-04"); // Fri
  assert.equal(weekStart("2026-12-05"), "2026-12-04"); // Sat
  assert.equal(weekStart("2026-12-10"), "2026-12-04"); // Thu
  assert.equal(weekStart("2026-12-11"), "2026-12-11"); // Fri
  assert.equal(weekStart("2026-11-01"), "2026-10-30"); // Sun, clocks go back
  assert.equal(weekStart("2027-03-14"), "2027-03-12"); // Sun, clocks go forward
  assert.equal(weekStart("2026-12-31"), "2026-12-25"); // Thu
  assert.equal(weekStart("2027-01-01"), "2027-01-01"); // Fri
  assert.equal(weekWords("2026-11-27"), "Fri 27 Nov – Thu 3 Dec");
  assert.equal(weekWords("2026-12-04"), "Fri 4 – Thu 10 Dec");
});

test("today is the Central day: Thu 23:59 CT is still the old week, Fri 00:00 CT the new one", () => {
  assert.equal(weekStart(todayIn(Date.parse("2026-12-11T05:59:00Z"))), "2026-12-04"); // Thu 23:59 CST
  assert.equal(weekStart(todayIn(Date.parse("2026-12-11T06:00:00Z"))), "2026-12-11"); // Fri 00:00 CST
  assert.equal(todayIn(Date.parse("2027-03-14T05:30:00Z")), "2027-03-13"); // Sat 23:30 CST, the night clocks go forward
});

test("week rows: this week first even when empty; a day before this week rolls in marked 'from'; one row ends empty", () => {
  const w = weekRows([], TODAY);
  assert.deepEqual(w, [{ fri: "2026-12-04", rows: [] }]);
  const r = weekRows([L("a", { next_date: "2026-11-20" }), L("b", { next_date: "2026-12-11" })], TODAY);
  assert.deepEqual(r.map((x) => x.fri), ["2026-12-04", "2026-12-11"]);
  assert.equal(r[0].rows[0].from, "2026-11-20");
  assert.equal(r[0].rows[0].day, null);
});

test("the board: four tabs with true counts, items in their Friday weeks, dots by owner, months one tap away", async () => {
  const { code, o, html, log } = await mirror(200, LOOPS);
  assert.equal(code, 0, o);
  assert.match(o, /^CHANGED /);
  const label = (w) => html.match(new RegExp(`<label for="t-[a-z]+">${w} <span class="n">(\\d+)</span>`))?.[1];
  assert.deepEqual([label("Open"), label("Parked"), label("Not yet proven"), label("Needs decision")], ["6", "2", "1", "1"]);
  // the closed row is nowhere
  assert.doesNotMatch(html, /TEST gone/);
  // line 1 answers "what's on me this week"
  assert.match(html, /<p class="sum">Week of Fri 4 – Thu 10 Dec: 1 yours, 3 Claude's · 1 needs a decision \(1 yours\)<\/p>/);
  // Fri-start weeks: Thu 10 Dec in this week, Fri 11 Dec in the next
  const now = weekOf(html, "2026-12-04"), next = weekOf(html, "2026-12-11");
  assert.match(now, /This week/);
  assert.match(now, /TEST mine_thu/);
  assert.doesNotMatch(now, /TEST mine_fri/);
  assert.match(next, /TEST mine_fri/);
  // a past suggested day rolls into this week, marked, never dropped
  assert.match(now, /TEST mine_past<\/span><span class="mt">Spry Labs · from Fri 20 Nov/);
  // dots by owner: hers red ("Yours"), Claude's yellow
  assert.match(now, /<span class="dot hers" role="img" aria-label="Yours"[^>]*><\/span><span class="dy">Tue<\/span><span class="bd"><span class="tt">TEST sign the store papers/);
  assert.match(now, /<span class="dot mine" role="img" aria-label="Claude's"[^>]*><\/span><span class="dy">Thu<\/span>/);
  // a hard deadline only where the row has one, and its link
  const jan = weekOf(html, "2027-01-08");
  assert.match(jan, /due Sun 10 Jan/);
  assert.match(jan, /href="https:\/\/example\.test\/a\?b=1&amp;c=2"/);
  assert.equal((html.match(/class="due/g) ?? []).length, 1);
  // every weekly row of Open carries every month, and every month link lands on a real anchor
  const openPanel = panel(html, "open");
  const weeks = openPanel.split('<section class="wk').slice(1);
  assert.equal(weeks.length, 3);
  for (const w of weeks) assert.deepEqual([...w.matchAll(/href="#(o-m-[\d-]+)"/g)].map((m) => m[1]), ["o-m-2026-12", "o-m-2027-01"]);
  for (const id of ["o-m-2026-12", "o-m-2027-01"]) assert.match(html, new RegExp(`<span class="anchor" id="${id}">`));
  assert.match(openPanel, /aria-current="true">Jan 2027</);
  assert.match(openPanel, /aria-current="true">Dec</);
  // the other three states
  assert.match(panel(html, "parked"), /TEST idea/);
  assert.match(panel(html, "parked"), /TEST grow<\/span><span class="mt">Spry Labs · growth, until Noelle&#39;s plan/);
  assert.match(panel(html, "unproven"), /TEST proof<\/span><span class="mt">Spry Labs · seq-bin #198/);
  assert.match(panel(html, "decide"), /<span class="dot hers"[^>]*>.*TEST where does this go/);
  // row text is data: escaped, and only http(s) links are drawn
  assert.match(html, /TEST &lt;script&gt;alert\(1\)&lt;\/script&gt;/);
  assert.doesNotMatch(html, /<script|javascript:/);
  // the outcome check's receipt
  assert.match(log, /^STATES open=6 parked=2 unproven=1 decide=1 \d{4}-/m);
});

test("the same list twice is UNCHANGED (the stamp is outside the hash)", async () => {
  const first = await mirror(200, LOOPS);
  const again = await mirror(200, LOOPS, { dir: first.dir });
  assert.match(again.o, /^UNCHANGED 10 open/);
});

test("empty states say so in place; a tab is never missing", () => {
  const { html, counts } = buildBoard([L("p", { section: "parked", state: "parked", next_date: null })], { today: TODAY });
  assert.deepEqual(counts, { open: 0, parked: 1, unproven: 0, decide: 0 });
  assert.match(html, /Nothing planned this week\./);
  assert.match(html, /Nothing waiting on a decision\./);
  assert.match(html, /No live check due this week\./);
  for (const k of ["open", "parked", "unproven", "decide"]) assert.match(html, new RegExp(`id="p-${k}"`));
});

test("an unreadable list is a NAMED STOP and writes no page", async () => {
  const { code, o, html } = await mirror(503, []);
  assert.equal(code, 2);
  assert.match(o, /NAMED STOP \[LOOPS_UNREADABLE\] HTTP 503/);
  assert.equal(html, "");
});

test("a row with no state (an older Boss OS) is a NAMED STOP, never a guessed state", async () => {
  const { code, o, html } = await mirror(200, [L("x", { state: undefined })]);
  assert.equal(code, 2);
  assert.match(o, /NAMED STOP \[LOOPS_NO_STATE\]/);
  assert.equal(html, "");
});

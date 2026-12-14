// The weekly Open Loops board (her ask 5 Dec 2026), through open-loops-mirror.mjs against a fake Boss OS.
// Proves: weeks start on Friday in Central time (a clock change and New Year included); every item sits in the week of
// its suggested day, a past day rolls into this week marked "from"; red dot = hers, yellow = Claude's; the Open tab
// holds only her rows and every other open row (claude, codex, emp_*) is on Claude's list, by business, past-due
// first, then by day; the five tabs count the rows sent; every weekly panel has one month spine down its left with all 12 months from this week's, each landing on its heading (one month, a gap, or no rows included); row text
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
import { weekStart, weekRows, todayIn, weekWords, buildBoard, claudeGroups } from "../open-loops-board.mjs";

const SCRIPT = path.join(path.dirname(fileURLToPath(import.meta.url)), "..", "open-loops-mirror.mjs");
const L = (id, over) => ({ id, title: `TEST ${id}`, status: "open", owner: "claude", business: "spry", next_step: null, finish_line: "f", section: "not_finished", state: "open", ...over });
const TODAY = "2026-12-05"; // a Saturday: this week is Fri 4 – Thu 10 Dec
const LOOPS = [
  L("hers_tue", { owner: "sequoia", next_date: "2026-12-08", title: "TEST sign the store papers" }),
  L("hers_thu", { owner: "sequoia", next_date: "2026-12-10" }),
  L("hers_fri", { owner: "sequoia", next_date: "2026-12-11" }),
  L("hers_past", { owner: "sequoia", next_date: "2026-11-20" }),
  L("mine_thu", { next_date: "2026-12-10" }),
  L("mine_fri", { owner: "codex", next_date: "2026-12-11" }),
  L("mine_past", { next_date: "2026-11-20" }),
  L("emp_soon", { owner: "emp_noelle", business: "porch-and-party", next_date: "2026-12-07" }),
  L("emp_late", { owner: "emp_noelle", business: "porch-and-party", next_date: "2026-12-20", due_date: "2026-12-01" }),
  L("emp_undated", { owner: "emp_noelle", business: "porch-and-party", next_date: null }),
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
const spineLinks = (p) => [...(p.match(/<nav class="spine"[^>]*>(.*?)<\/nav>/)?.[1] ?? "").matchAll(/href="#([^"]+)"/g)].map((m) => m[1]);
const YEAR = ["2026-12", "2027-01", "2027-02", "2027-03", "2027-04", "2027-05", "2027-06", "2027-07", "2027-08", "2027-09", "2027-10", "2027-11"];
const weekOf = (html, fri) => html.split(`id="o-w-${fri}"`)[1]?.split('<details class="wk')[0] ?? "";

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

const claudePanel = (html) => panel(html, "claude");
const titlesIn = (h) => [...h.matchAll(/<span class="tt">TEST ([^<]+)<\/span>/g)].map((m) => m[1]);

test("the board: five tabs with true counts, her items in their Friday weeks, months one tap away", async () => {
  const { code, o, html, log } = await mirror(200, LOOPS);
  assert.equal(code, 0, o);
  assert.match(o, /^CHANGED /);
  const label = (w) => html.match(new RegExp(`<label for="t-[a-z]+">${w} <span class="n">(\\d+)</span>`))?.[1];
  assert.deepEqual([label("Open"), label("Parked"), label("Not yet proven"), label("Needs decision"), label("Claude&#39;s list")], ["5", "2", "1", "1", "7"]);
  // the fifth tab can be shown: its radio, its label and the CSS that opens its panel
  assert.match(html, /<input type="radio" name="tab" id="t-claude" class="tr">/);
  assert.match(html, /#t-claude:checked~\.panels #p-claude\{display:block\}|#t-claude:checked~\.panels #p-claude,|,#t-claude:checked~\.panels #p-claude\{/);
  // the closed row is nowhere
  assert.doesNotMatch(html, /TEST gone/);
  // line 1 answers "what's on me this week"
  assert.match(html, /<p class="sum">Week of Fri 4 – Thu 10 Dec: 3 yours · 7 on Claude's list \(2 past due\) · 1 needs a decision \(1 yours\)<\/p>/);
  // Fri-start weeks: Thu 10 Dec in this week, Fri 11 Dec in the next
  const now = weekOf(html, "2026-12-04"), next = weekOf(html, "2026-12-11");
  assert.match(now, /This week/);
  assert.match(now, /TEST hers_thu/);
  assert.doesNotMatch(now, /TEST hers_fri/);
  assert.match(next, /TEST hers_fri/);
  // a past suggested day rolls into this week, marked, never dropped
  assert.match(now, /TEST hers_past<\/span><span class="mt">Spry Labs · from Fri 20 Nov/);
  // her dot is red ("Yours")
  assert.match(now, /<span class="dot hers" role="img" aria-label="Yours"[^>]*><\/span><span class="dy">Tue<\/span><span class="bd"><span class="tt">TEST sign the store papers/);
  // a hard deadline only where the row has one, and its link
  const jan = weekOf(html, "2027-01-08");
  assert.match(jan, /due Sun 10 Jan/);
  assert.match(jan, /href="https:\/\/example\.test\/a\?b=1&amp;c=2"/);
  // the month spine: all 12 months down the left of Open, each landing on its own heading (see the spine tests below)
  const openPanel = panel(html, "open");
  assert.equal(openPanel.split('<details class="wk').length - 1, 3);
  // Each week folds (her ask, 11 Dec 2026): this week starts open, every later week starts closed, each with a summary to press.
  const folds = openPanel.match(/<details class="wk[^>]*>/g);
  assert.deepEqual(folds.map((t) => / open>$/.test(t)), [true, false, false]);
  assert.equal(openPanel.split('<summary class="lbl">').length - 1, 3);
  assert.deepEqual(spineLinks(openPanel), YEAR.map((k) => `o-m-${k}`));
  // the other three states
  assert.match(panel(html, "parked"), /TEST idea/);
  assert.match(panel(html, "parked"), /TEST grow<\/span><span class="mt">Spry Labs · growth, until Noelle&#39;s plan/);
  assert.match(panel(html, "unproven"), /TEST proof<\/span><span class="mt">Spry Labs · seq-bin #198/);
  assert.match(panel(html, "decide"), /<span class="dot hers"[^>]*>.*TEST where does this go/);
  // row text is data: escaped, and only http(s) links are drawn
  assert.match(html, /TEST &lt;script&gt;alert\(1\)&lt;\/script&gt;/);
  assert.doesNotMatch(html, /<script|javascript:/);
  // the outcome check's receipt
  assert.match(log, /^STATES open=5 parked=2 unproven=1 decide=1 claude=7 spine=12 \d{4}-/m);
});

test("her week holds only her rows: claude, codex and emp_* rows are never on the Open tab", async () => {
  const { html } = await mirror(200, LOOPS);
  const openPanel = panel(html, "open");
  assert.deepEqual(titlesIn(openPanel).sort(), ["hers_fri", "hers_jan", "hers_past", "hers_thu", "sign the store papers"]);
  assert.doesNotMatch(openPanel, /class="dot mine"/);
  assert.match(openPanel, /class="dot hers"/);
});

test("Claude's list: every other open row, by business A to Z, past-due first, then by day, undated last", async () => {
  const { html } = await mirror(200, LOOPS);
  const cp = claudePanel(html);
  const groups = cp.split('<section class="biz">').slice(1);
  assert.deepEqual(groups.map((g) => g.match(/<h2>([^<]+) <span class="ct">([^<]+)<\/span>/).slice(1)), [["Porch &amp; Party", "3 · 1 past due"], ["Spry Labs", "4 · 1 past due"]]);
  // P&P: emp_late is past due by its hard deadline, so it beats emp_soon's earlier day; the undated row is last
  assert.deepEqual(titlesIn(groups[0]), ["emp_late", "emp_soon", "emp_undated"]);
  assert.deepEqual(titlesIn(groups[1]), ["mine_past", "&lt;script&gt;alert(1)&lt;/script&gt;", "mine_thu", "mine_fri"]);
  // each row says its day; a passed day says so
  assert.match(groups[1], /TEST mine_past<\/span><span class="mt"><span class="when late">Fri 20 Nov, past its day<\/span>/);
  assert.match(groups[1], /TEST mine_thu<\/span><span class="mt"><span class="when">Thu 10 Dec<\/span>/);
  assert.match(groups[0], /TEST emp_late<\/span><span class="mt"><span class="when">Sun 20 Dec<\/span> · <span class="due late">due Tue 1 Dec, passed/);
  // no row of hers, and none of the other states
  assert.doesNotMatch(cp, /class="dot hers"|TEST hers_|TEST idea|TEST proof|TEST where does this go/);
});

test("Claude's list groups and orders without the page too (pure)", () => {
  const g = claudeGroups([L("b", { business: "zzz", next_date: "2026-12-09" }), L("a", { next_date: "2026-12-20", due_date: "2026-12-04" }), L("c", { next_date: "2026-12-06" })], TODAY);
  assert.deepEqual(g.map((x) => [x.biz, x.rows.map((l) => l.id)]), [["Spry Labs", ["a", "c"]], ["zzz", ["b"]]]);
  // the last day of a deadline is not past due: due today is still on time
  assert.deepEqual(claudeGroups([L("x", { next_date: "2026-12-06" }), L("y", { next_date: "2026-12-07", due_date: TODAY })], TODAY)[0].rows.map((l) => l.id), ["x", "y"]);
});

test("CHANGED until published: a rebuild alone never makes it UNCHANGED; after --published the same list is UNCHANGED (stamp outside the hash)", async () => {
  const first = await mirror(200, LOOPS);
  const again = await mirror(200, LOOPS, { dir: first.dir });
  assert.match(again.o, /^CHANGED .*not yet published/);
  const pub = await new Promise((resolve) => { const p = spawn(process.execPath, [SCRIPT, "--published"], { env: { ...process.env, OPEN_LOOPS_MIRROR_DIR: first.dir } }); let o = ""; p.stdout.on("data", (c) => (o += c)); p.on("close", (code) => resolve({ code, o })); });
  assert.equal(pub.code, 0); assert.match(pub.o, /^PUBLISHED [0-9a-f]{16}/);
  const third = await mirror(200, LOOPS, { dir: first.dir });
  assert.match(third.o, /^UNCHANGED 16 open/);
  const changed = await mirror(200, [...LOOPS, L("new_row", { next_date: "2026-12-09" })], { dir: first.dir });
  assert.match(changed.o, /^CHANGED /);
});

test("--published with no page built is a NAMED STOP", async () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "olm-"));
  const r = await new Promise((resolve) => { const p = spawn(process.execPath, [SCRIPT, "--published"], { env: { ...process.env, OPEN_LOOPS_MIRROR_DIR: dir } }); let o = ""; p.stdout.on("data", (c) => (o += c)); p.on("close", (code) => resolve({ code, o })); });
  assert.equal(r.code, 2); assert.match(r.o, /NOTHING_BUILT/);
});

test("empty states say so in place; a tab is never missing", () => {
  const { html, counts } = buildBoard([L("p", { section: "parked", state: "parked", next_date: null })], { today: TODAY });
  assert.deepEqual(counts, { open: 0, parked: 1, unproven: 0, decide: 0, claude: 0, spine: 12 });
  assert.match(html, /Nothing of yours planned this week\./);
  assert.match(html, /Nothing open on Claude's list\./);
  assert.match(html, /Nothing waiting on a decision\./);
  assert.match(html, /No live check due this week\./);
  for (const k of ["open", "parked", "unproven", "decide", "claude"]) assert.match(html, new RegExp(`id="p-${k}"`));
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

// Her catch 6 Dec 2026: "the months of the year are not going down the spine to select" (again). The spine was built
// from the months that held a row, so it shrank to "Dec, Apr" once her week lost Claude's rows (#262) and vanished
// entirely when one month was left. Each case below is a shape that broke it: one month, months with a gap, no rows.
for (const [name, rows] of [
  ["one month only", [L("a", { owner: "sequoia", next_date: "2026-12-08" })]],
  ["two months with a gap (Dec, Apr)", [L("a", { owner: "sequoia", next_date: "2026-12-08" }), L("b", { owner: "sequoia", next_date: "2027-04-30" })]],
  ["no rows of hers at all", [L("c", { next_date: "2026-12-08" })]],
]) {
  test(`the month spine: all 12 months down the left, each one lands, with ${name}`, () => {
    const { html } = buildBoard(rows, { today: TODAY });
    for (const [k, pre] of [["open", "o"], ["unproven", "u"]]) {
      const p = panel(html, k);
      assert.equal((p.match(/<nav class="spine"/g) ?? []).length, 1, `${k}: one spine per panel, beside every week`);
      assert.deepEqual(spineLinks(p), YEAR.map((m) => `${pre}-m-${m}`), `${k}: twelve months from this week's`);
      for (const m of YEAR) assert.equal((html.match(new RegExp(`id="${pre}-m-${m}"`, "g")) ?? []).length, 1, `${pre}-m-${m} lands on exactly one heading`);
      assert.match(p, /aria-current="date">Dec</);
      assert.match(p, /<span class="yr">2027<\/span><a href="#[ou]-m-2027-01">Jan</);
    }
    assert.match(panel(html, "open"), /<h2 class="mh" id="o-m-2027-02">February 2027<\/h2><p class="none mnone">Nothing planned in February 2027\.<\/p>/);
  });
}

test("the month spine keeps a later month that holds a row, after the twelve", () => {
  const { html } = buildBoard([L("far", { owner: "sequoia", next_date: "2028-03-10" })], { today: TODAY });
  assert.deepEqual(spineLinks(panel(html, "open")), [...YEAR, "2028-03"].map((m) => `o-m-${m}`));
  assert.match(html, /id="o-m-2028-03">March 2028<\/h2><details class="wk" id="o-w-2028-03-10">/);
});

test("the month spine sits in the page's CSS: sticky down the left, on a phone too", () => {
  const { html } = buildBoard(LOOPS, { today: TODAY });
  assert.match(html, /\.cal\{display:grid;grid-template-columns:4\.2rem minmax\(0,1fr\)/);
  assert.match(html, /\.spine\{position:sticky;[^}]*flex-direction:column/);
  assert.match(html, /@media \(max-width:600px\)\{\.cal\{grid-template-columns:2\.9rem minmax\(0,1fr\)/);
});

test("rows.json is written beside index.html with all open rows, and never written on a failed read", async () => {
  const ok = await mirror(200, LOOPS);
  assert.equal(ok.code, 0, ok.o);
  const rowsPath = path.join(ok.dir, "rows.json");
  assert.ok(fs.existsSync(rowsPath), "rows.json should exist beside index.html");
  const parsed = JSON.parse(fs.readFileSync(rowsPath, "utf8"));
  assert.equal(parsed.today, TODAY);
  assert.equal(parsed.open_count, parsed.loops.length);
  assert.ok(parsed.loops.every((l) => l.status === "open"), "only open rows are mirrored");
  assert.ok(parsed.loops.some((l) => l.id === "hers_tue"), "includes her rows");
  assert.ok(!parsed.loops.some((l) => l.id === "gone"), "excludes closed rows");

  const bad = await mirror(500, []);
  assert.equal(bad.code, 2);
  assert.ok(!fs.existsSync(path.join(bad.dir, "rows.json")), "failed fetch writes no rows.json");
});

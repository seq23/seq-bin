// loop (her one-line Open Loops edits, 5 Dec 2026) against a fake Boss OS.
// Proves: add/move/done/list send exactly the change asked (owner, state, Central day words, hard deadline, link);
// an id tail picks one row and refuses two; Boss OS's refusal, an outage and a missing passcode each end in a NAMED
// STOP with a non-zero exit, never a quiet 0; bad words are refused before anything is sent; --check is sent and read
// back; list and snapshot print the groups Boss OS names on each row, checks by day, every row once (25 Dec 2026).
// Run: node --test tests/test-loop.mjs
import { afterEach, test } from "node:test";
import assert from "node:assert/strict";
import http from "node:http";
import path from "node:path";
import { spawn } from "node:child_process";
import { fileURLToPath } from "node:url";
import { run, parse, resolveDay, Stop } from "../loop.mjs";
import fs from "node:fs";
import os from "node:os";

const SCRIPT = path.join(path.dirname(fileURLToPath(import.meta.url)), "..", "loop.mjs");
const SAT = "2026-12-05";
const ROWS = [
  { id: "olp_aaaa11b2c3", title: "TEST one", status: "open", owner: "claude", state: "open", section: "not_finished", next_date: "2026-12-08" },
  { id: "olp_bbbb22b2c3", title: "TEST two", status: "open", owner: "sequoia", state: "decide", section: "decide", next_date: null },
  { id: "olp_cccc33x9y8", title: "TEST three", status: "open", owner: "sequoia", state: "parked", section: "parked", next_date: null },
];

// Every fake Boss OS is closed when its test ends, passed or failed. A close written after the checks is skipped by
// the first one that fails, and a server left listening keeps the run open until GitHub gives up (26 Dec 2026).
const open = [];
const shut = (srv) => new Promise((r) => { srv.closeAllConnections(); srv.close(r); });
afterEach(() => Promise.all(open.splice(0).map(shut)));

async function fake(handler) {
  const calls = [];
  const srv = http.createServer(async (req, res) => {
    let raw = ""; for await (const c of req) raw += c;
    const body = raw ? JSON.parse(raw) : null;
    calls.push({ method: req.method, url: req.url, body, cookie: req.headers.cookie });
    if (req.url === "/api/boss/auth/unlock") { res.writeHead(200, { "set-cookie": "boss_session=s; Path=/" }); return res.end("{}"); }
    const [status, json] = (handler && handler(req, body)) ?? [200, { ok: true, data: { loops: ROWS } }];
    res.writeHead(status, { "content-type": "application/json" }); res.end(JSON.stringify(json));
  });
  await new Promise((r) => srv.listen(0, "127.0.0.1", r));
  open.push(srv);
  return { origin: `http://127.0.0.1:${srv.address().port}`, calls, close: () => shut(srv) };
}
const saved = (req, body) => {
  if (req.method === "POST" && req.url === "/api/boss/open-loops") return [201, { ok: true, data: { loop: { id: "olp_new000001", ...body, section: "not_finished" } } }];
  if (req.method === "PUT") return [200, { ok: true, data: { loop: { ...ROWS[0], ...body } } }];
  if (req.method === "POST" && req.url.endsWith("/close")) return [200, { ok: true, data: { closed: "x" } }];
  return null;
};
const go = async (srv, argv) => { const out = []; await run(argv, { origin: srv.origin, passcode: "x", today: SAT, out: (l) => out.push(l) }); return out; };
const writes = (srv) => srv.calls.filter((c) => c.method !== "GET" && !c.url.endsWith("/unlock"));

test("day words are Central days: a weekday is the next one, today included", () => {
  assert.equal(resolveDay("sat", SAT), "2026-12-05");
  assert.equal(resolveDay("Fri", SAT), "2026-12-11");
  assert.equal(resolveDay("sunday", SAT), "2026-12-06");
  assert.equal(resolveDay("tomorrow", SAT), "2026-12-06");
  assert.equal(resolveDay("today", SAT), SAT);
  assert.equal(resolveDay("2026-12-20", SAT), "2026-12-20");
  assert.throws(() => resolveDay("2026-02-30", SAT), /not a day/);
  assert.throws(() => resolveDay("someday", SAT), /not a day/);
  assert.throws(() => parse(["add", "x", "--soon"]), /unknown flag --soon/);
  assert.throws(() => parse(["add", "x", "--hers", "--mine"]), /not both/);
  assert.throws(() => parse(["move", "x", "--state", "later"]), /--state is one of/);
  assert.equal(parse(["move", "x", "--state", "needs-decision"]).f.state, "decide");
});

test("add: hers, on Friday, a hard deadline and a link, signed in, in one POST", async () => {
  const srv = await fake(saved);
  const out = await go(srv, ["add", "TEST renew the domain", "--hers", "--on", "fri", "--due", "2026-12-20", "--link", "https://example.test/d", "--biz", "spry"]);
  const [w] = writes(srv);
  assert.equal(writes(srv).length, 1);
  assert.equal(w.cookie, "boss_session=s");
  assert.deepEqual(w.body, { title: "TEST renew the domain", finish_line: "TEST renew the domain", business: "spry", owner: "sequoia", state: "open", next_date: "2026-12-11", due_date: "2026-12-20", link: "https://example.test/d" });
  assert.match(out.at(-1), /^added /);
});

test("add with nothing else is Claude's, open, and leaves the day to Boss OS (today)", async () => {
  const srv = await fake(saved);
  await go(srv, ["add", "TEST tidy the scripts"]);
  assert.deepEqual(writes(srv)[0].body, { title: "TEST tidy the scripts", finish_line: "TEST tidy the scripts", business: "personal", owner: "claude", state: "open" });
});

test("move by an id tail sends only the change; --due none clears the deadline", async () => {
  const srv = await fake(saved);
  await go(srv, ["move", "11b2c3", "--state", "parked"]);
  await go(srv, ["move", "olp_cccc33x9y8", "--due", "none", "--on", "tue", "--state", "open"]);
  const [a, b] = writes(srv);
  assert.equal(a.method, "PUT"); assert.equal(a.url, "/api/boss/open-loops/olp_aaaa11b2c3"); assert.deepEqual(a.body, { state: "parked" });
  assert.equal(b.url, "/api/boss/open-loops/olp_cccc33x9y8"); assert.deepEqual(b.body, { state: "open", next_date: "2026-12-08", due_date: null });
});

test("an id tail that names two rows, or none, is refused before anything is written", async () => {
  const srv = await fake(saved);
  await assert.rejects(go(srv, ["move", "b2c3", "--state", "parked"]), (e) => e instanceof Stop && e.code === "LOOP_AMBIGUOUS");
  await assert.rejects(go(srv, ["done", "zzzzzz"]), (e) => e instanceof Stop && e.code === "LOOP_NOT_FOUND");
  await assert.rejects(go(srv, ["move", "11b2c3"]), /at least one change/);
  assert.equal(writes(srv).length, 0);
});

test("done closes with the words given, or a dated default", async () => {
  const srv = await fake(saved);
  await go(srv, ["done", "11b2c3", "renewed through 2027"]);
  await go(srv, ["done", "x9y8"]);
  const [a, b] = writes(srv);
  assert.equal(a.url, "/api/boss/open-loops/olp_aaaa11b2c3/close"); assert.deepEqual(a.body, { reason: "renewed through 2027" });
  assert.equal(b.url, "/api/boss/open-loops/olp_cccc33x9y8/close"); assert.deepEqual(b.body, { reason: "Done, marked by hand Sat 5 Dec" });
});

test("list filters by state and owner and ends with the count; rows with no group are listed and said so", async () => {
  const srv = await fake();
  const out = await go(srv, ["list", "--hers"]);
  assert.deepEqual(out, ["Open (Boss OS sent no group) (2)", "  33x9y8 · yours · Parked · TEST three", "  22b2c3 · yours · Needs decision · TEST two", "2 open rows"]);
});

// One row of every group and day, handed over out of order. `group` and `bucket` are what Boss OS sends.
const row = (id, title, group, extra = {}) => ({ id: `olp_${id}`, title, status: "open", owner: "claude", state: "open", next_date: null, ...(group ? { group } : {}), ...extra });
const GROUPED = [
  row("g_park01", "TEST parked", "parked", { state: "parked" }),
  row("g_chktom", "TEST tomorrow check", "checks", { bucket: "tomorrow", state: "unproven", next_date: "2026-12-06" }),
  row("g_work01", "TEST work", "work", { next_date: "2026-12-08" }),
  row("g_chktod", "", "checks", { bucket: "today", next_date: SAT }),
  row("g_needs1", "TEST needs", "needs", { owner: "sequoia", state: "decide" }),
  row("g_proj01", "TEST project", "projects", { owner: "sequoia", row_type: "project", next_date: "2026-12-11" }),
  row("g_wait01", "TEST waiting", "waiting", { owner: "sequoia" }),
  row("g_chklat", "TEST late check", "checks", { bucket: "late", state: "unproven", next_date: "2026-12-04" }),
  row("g_broke1", "TEST broken", "broken", { next_date: SAT }),
];
const grouped200 = (req) => (req.method === "GET" ? [200, { ok: true, data: { loops: GROUPED } }] : null);
const at = (lines, text) => lines.findIndex((l) => l.includes(text));

test("list prints the groups in order, checks by day, every row once, and counts work, checks and needs apart", async () => {
  const srv = await fake(grouped200);
  const out = await go(srv, ["list"]);
  assert.deepEqual(out.filter((l) => !l.startsWith(" ")), ["Decide (1)", "Projects (1)", "Checks (3): 1 late, 1 today, 1 tomorrow", "Not working (1)", "Not sorted yet (1)", "Yours, waiting on another step (1)", "Parked (1)", "9 open rows: 1 to decide, 1 projects, 3 checks, 1 not working, 1 not sorted"]);
  assert.ok(at(out, " Late (1)") < at(out, "TEST late check") && at(out, "TEST late check") < at(out, " Today (1)"), "late first");
  assert.ok(at(out, " Today (1)") < at(out, " Tomorrow (1)") && at(out, " Tomorrow (1)") < at(out, "TEST tomorrow check"));
  assert.ok(out[at(out, " Today (1)") + 1].endsWith("(no title)"), "a row with no title is still a row");
  for (const l of GROUPED) assert.equal(out.filter((x) => x.startsWith(`  ${l.id.slice(-6)} `)).length, 1, `${l.id} once`);
});

test("list --checks prints only the checks; with no groups to read it stops instead of saying none", async () => {
  const srv = await fake(grouped200);
  const out = await go(srv, ["list", "--checks"]);
  assert.equal(out[0], "Checks (3): 1 late, 1 today, 1 tomorrow");
  assert.equal(out.at(-1), "3 checks");
  assert.equal(out.filter((l) => l.startsWith("  ")).length, 3);
  assert.doesNotMatch(out.join("\n"), /TEST work|TEST needs|TEST broken/);
  const old = await fake();
  await assert.rejects(go(old, ["list", "--checks"]), (e) => e instanceof Stop && e.code === "LOOP_NO_GROUPS");
});

test("a list Boss OS did not send is \"did not load\", never an empty list", async () => {
  const srv = await fake(() => [200, { ok: true, data: {} }]);
  const got = [];
  await assert.rejects(run(["list"], { origin: srv.origin, passcode: "x", today: SAT, out: (l) => got.push(l) }), (e) => e instanceof Stop && e.code === "LOOP_LIST_UNREAD");
  assert.deepEqual(got, []);
});

test("--check and --no-check are sent as is_check, and a mark that did not stick stops non-zero", async () => {
  const srv = await fake(saved);
  await go(srv, ["add", "TEST look at the page", "--on", "tomorrow", "--check"]);
  await go(srv, ["move", "11b2c3", "--check"]);
  await go(srv, ["move", "11b2c3", "--no-check"]);
  const [a, b, c] = writes(srv);
  assert.equal(a.body.is_check, true);
  assert.deepEqual(b.body, { is_check: true });
  assert.deepEqual(c.body, { is_check: false });
  // A Boss OS that drops the field answers 200 with no mark.
  const drops = await fake((req) => (req.method === "GET" || req.url.endsWith("/unlock") ? null : [req.method === "POST" ? 201 : 200, { ok: true, data: { loop: { ...ROWS[0] } } }]));
  await assert.rejects(go(drops, ["add", "TEST look", "--check"]), (e) => e instanceof Stop && e.code === "LOOP_CHECK_NOT_SAVED");
  await assert.rejects(go(drops, ["move", "11b2c3", "--check"]), (e) => e instanceof Stop && e.code === "LOOP_CHECK_NOT_SAVED");
});

test("check flags in the wrong place are refused before anything is sent", async () => {
  const srv = await fake(saved);
  for (const argv of [["add", "x", "--check", "--no-check"], ["done", "11b2c3", "--check"], ["list", "--no-check"], ["add", "x", "--checks"]]) {
    await assert.rejects(go(srv, argv), (e) => e instanceof Stop && e.code === "LOOP_BAD_ARGS", argv.join(" "));
  }
  assert.equal(srv.calls.length, 0);
});

test("--type is sent as row_type, Decide and Project are hers, and without --type nothing changes (31 Dec 2026)", async () => {
  const srv = await fake(saved);
  await go(srv, ["add", "TEST pick the host", "--type", "decide"]);
  await go(srv, ["add", "TEST grow the list", "--type", "Project"]);
  await go(srv, ["add", "TEST look at it", "--type", "check"]);
  await go(srv, ["add", "TEST plain row"]);
  await go(srv, ["move", "11b2c3", "--type", "project"]);
  await go(srv, ["move", "11b2c3", "--type", "none"]);
  const [decide, project, check, plain, moved, cleared] = writes(srv).map((c) => c.body);
  assert.deepEqual([decide.row_type, decide.owner], ["decide", "sequoia"]);
  assert.deepEqual([project.row_type, project.owner], ["project", "sequoia"]);
  assert.deepEqual([check.row_type, check.owner], ["check", "claude"]);
  assert.equal("row_type" in plain, false, "no --type, no row_type");
  assert.equal(plain.owner, "claude");
  assert.deepEqual(moved, { row_type: "project" });
  assert.deepEqual(cleared, { row_type: null });
  const out = await go(srv, ["move", "11b2c3", "--type", "project"]);
  assert.match(out[0], /11b2c3 · /);
});

test("a type that disagrees with another flag, or is not one, is refused before anything is sent", async () => {
  const srv = await fake(saved);
  for (const argv of [["add", "x", "--type", "chore"], ["add", "x", "--type", "decide", "--mine"], ["add", "x", "--type", "project", "--mine"], ["add", "x", "--type", "check", "--hers"],
    ["add", "x", "--type", "decide", "--check"], ["add", "x", "--type", "check", "--no-check"], ["done", "11b2c3", "--type", "check"], ["add", "x", "--type"]]) {
    await assert.rejects(go(srv, argv), (e) => e instanceof Stop && e.code === "LOOP_BAD_ARGS", argv.join(" "));
  }
  assert.equal(srv.calls.length, 0);
});

test("a type that did not stick stops non-zero, and the row line says the type that did", async () => {
  const drops = await fake((req) => (req.method === "GET" || req.url.endsWith("/unlock") ? null : [req.method === "POST" ? 201 : 200, { ok: true, data: { loop: { ...ROWS[0] } } }]));
  await assert.rejects(go(drops, ["add", "TEST look", "--type", "decide"]), (e) => e instanceof Stop && e.code === "LOOP_TYPE_NOT_SAVED");
  await assert.rejects(go(drops, ["move", "11b2c3", "--type", "project"]), (e) => e instanceof Stop && e.code === "LOOP_TYPE_NOT_SAVED");
  const typed = { ...ROWS[1], row_type: "decide" };
  const keeps = await fake((req) => (req.method === "GET" ? [200, { ok: true, data: { loops: [typed] } }] : req.method === "PUT" ? [200, { ok: true, data: { loop: typed } }] : null));
  assert.match((await go(keeps, ["move", "22b2c3", "--type", "decide"]))[0], /yours · Decide · /);
});

test("list --type keeps only that type; a Boss OS that sends no types stops instead of saying none", async () => {
  const typed = GROUPED.map((l) => ({ row_type: null, ...l }));
  const srv = await fake(() => [200, { ok: true, data: { loops: typed } }]);
  const projects = await go(srv, ["list", "--type", "project"]);
  assert.equal(projects.filter((l) => l.startsWith("  ")).length, 1);
  assert.match(projects.join("\n"), /TEST project/);
  const unsorted = await go(srv, ["list", "--type", "none"]);
  assert.equal(unsorted.filter((l) => l.startsWith("  ")).length, 8);
  assert.doesNotMatch(unsorted.join("\n"), /TEST project/);
  const old = await fake();
  await assert.rejects(go(old, ["list", "--type", "decide"]), (e) => e instanceof Stop && e.code === "LOOP_NO_TYPES");
});

test("list --type check and decide include the rows nobody has typed yet: never 0 while some are there", async () => {
  const typed = { row_type: null };
  const rows = [...GROUPED.filter((l) => l.row_type === undefined).map((l) => ({ ...l, ...typed })), GROUPED.find((l) => l.row_type === "project"), row("g_typchk", "TEST typed check", "checks", { bucket: "today", row_type: "check", next_date: SAT })];
  const srv = await fake((req) => (req.method === "GET" ? [200, { ok: true, data: { loops: rows } }] : null));
  const checks = (await go(srv, ["list", "--type", "check"])).join("\n");
  for (const title of ["TEST typed check", "TEST tomorrow check", "TEST late check", "TEST broken"]) assert.match(checks, new RegExp(title));
  assert.doesNotMatch(checks, /TEST work|TEST needs|TEST project|0 open rows/);
  const decide = await go(srv, ["list", "--type", "decide"]);
  assert.equal(decide.filter((l) => l.startsWith("  ")).length, 1);
  assert.match(decide.join("\n"), /TEST needs/);
  // Types but no groups: which untyped rows are checks is unknown, never none.
  const bare = await fake((req) => (req.method === "GET" ? [200, { ok: true, data: { loops: [row("g_bare01", "TEST bare", null, { row_type: null })] } }] : null));
  await assert.rejects(go(bare, ["list", "--type", "check"]), (e) => e instanceof Stop && e.code === "LOOP_NO_GROUPS");
});

const cli = (origin, args, env = {}) => new Promise((resolve) => {
  const p = spawn(process.execPath, [SCRIPT, ...args], { env: { ...process.env, BOSS_ORIGIN: origin, BOSS_PASSCODE: "x", OPEN_LOOPS_TODAY: SAT, ...env } });
  let o = ""; p.stdout.on("data", (c) => (o += c)); p.stderr.on("data", (c) => (o += c)); p.on("close", (code) => resolve({ code, o }));
});

test("the real script: Boss OS's refusal is a NAMED STOP with its reason and exit 2; success is exit 0", async () => {
  const srv = await fake((req) => (req.method === "POST" && req.url === "/api/boss/open-loops"
    ? [400, { ok: false, error: "That is not an open loop", hint: "link is one http(s) address, up to 500 characters" }] : null));
  const bad = await cli(srv.origin, ["add", "TEST x", "--link", "ftp://x"]);
  const good = await cli(srv.origin, ["list"]);
  assert.equal(bad.code, 2);
  assert.match(bad.o, /NAMED STOP \[LOOP_REFUSED\] Boss OS said 400: That is not an open loop — link is one http\(s\) address/);
  assert.equal(good.code, 0);
  assert.match(good.o, /3 open rows/);
});

test("an outage, a missing passcode and bad words each stop non-zero; nothing is ever a quiet 0", async () => {
  const srv = await fake(); const dead = srv.origin; await srv.close();
  const down = await cli(dead, ["add", "TEST x"]);
  assert.equal(down.code, 2); assert.match(down.o, /NAMED STOP \[LOOP_UNREACHABLE\]/);
  const nopass = await cli(dead, ["list"], { BOSS_PASSCODE: "" });
  assert.equal(nopass.code, 2); assert.match(nopass.o, /NAMED STOP \[LOOP_NO_PASSCODE\]/);
  const words = await cli(dead, ["add", "TEST x", "--on", "someday"]);
  assert.equal(words.code, 64); assert.match(words.o, /NAMED STOP \[LOOP_BAD_ARGS\]/);
  const none = await cli(dead, []);
  assert.equal(none.code, 64); assert.match(none.o, /usage:/);
});

test("snapshot: one page in the list's groups, needs-you first, with the time it was taken; an unread list writes no page (18 Dec 2026)", async () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "loop-snap-"));
  const file = path.join(dir, "snap.html");
  const srv = await fake(grouped200);
  const out = []; await run(["snapshot"], { origin: srv.origin, passcode: "x", today: SAT, out: (l) => out.push(l), snapshotPath: file, takenAt: new Date("2026-12-05T15:40:00Z") });
  const html = fs.readFileSync(file, "utf8");
  assert.match(out[0], /9 open rows/);
  assert.match(html, /Snapshot taken Sat, Dec 5, 9:40/);
  assert.deepEqual([...html.matchAll(/<h2>([^<]*)<\/h2>/g)].map((m) => m[1]), ["Decide (1)", "Projects (1)", "Checks (3): 1 late, 1 today, 1 tomorrow", "Not working (1)", "Not sorted yet (1)", "Yours, waiting on another step (1)", "Parked (1)"]);
  assert.deepEqual([...html.matchAll(/<h3>([^<]*)<\/h3>/g)].map((m) => m[1]), ["Late (1)", "Today (1)", "Tomorrow (1)"]);
  for (const t of ["TEST needs", "TEST broken", "TEST work", "TEST late check", "(no title)", "TEST tomorrow check", "TEST waiting", "TEST parked", "TEST project"]) assert.equal(html.split(t).length, 2, `${t} once`);
  const bad = await fake(() => [200, { ok: true, data: {} }]);
  const f2 = path.join(dir, "none.html");
  await assert.rejects(run(["snapshot"], { origin: bad.origin, passcode: "x", today: SAT, out: () => {}, snapshotPath: f2 }), (e) => e instanceof Stop && e.code === "LOOP_SNAPSHOT_UNREAD");
  assert.equal(fs.existsSync(f2), false, "no page when the list was not read");
});

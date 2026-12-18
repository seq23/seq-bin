// loop (her one-line Open Loops edits, 5 Dec 2026) against a fake Boss OS.
// Proves: add/move/done/list send exactly the change asked (owner, state, Central day words, hard deadline, link);
// an id tail picks one row and refuses two; Boss OS's refusal, an outage and a missing passcode each end in a NAMED
// STOP with a non-zero exit, never a quiet 0; bad words are refused before anything is sent.
// Run: node --test tests/test-loop.mjs
import { test } from "node:test";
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
  return { origin: `http://127.0.0.1:${srv.address().port}`, calls, close: () => new Promise((r) => srv.close(r)) };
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
  await srv.close();
  const [w] = writes(srv);
  assert.equal(writes(srv).length, 1);
  assert.equal(w.cookie, "boss_session=s");
  assert.deepEqual(w.body, { title: "TEST renew the domain", finish_line: "TEST renew the domain", business: "spry", owner: "sequoia", state: "open", next_date: "2026-12-11", due_date: "2026-12-20", link: "https://example.test/d" });
  assert.match(out.at(-1), /^added /);
});

test("add with nothing else is Claude's, open, and leaves the day to Boss OS (today)", async () => {
  const srv = await fake(saved);
  await go(srv, ["add", "TEST tidy the scripts"]);
  await srv.close();
  assert.deepEqual(writes(srv)[0].body, { title: "TEST tidy the scripts", finish_line: "TEST tidy the scripts", business: "personal", owner: "claude", state: "open" });
});

test("move by an id tail sends only the change; --due none clears the deadline", async () => {
  const srv = await fake(saved);
  await go(srv, ["move", "11b2c3", "--state", "parked"]);
  await go(srv, ["move", "olp_cccc33x9y8", "--due", "none", "--on", "tue", "--state", "open"]);
  await srv.close();
  const [a, b] = writes(srv);
  assert.equal(a.method, "PUT"); assert.equal(a.url, "/api/boss/open-loops/olp_aaaa11b2c3"); assert.deepEqual(a.body, { state: "parked" });
  assert.equal(b.url, "/api/boss/open-loops/olp_cccc33x9y8"); assert.deepEqual(b.body, { state: "open", next_date: "2026-12-08", due_date: null });
});

test("an id tail that names two rows, or none, is refused before anything is written", async () => {
  const srv = await fake(saved);
  await assert.rejects(go(srv, ["move", "b2c3", "--state", "parked"]), (e) => e instanceof Stop && e.code === "LOOP_AMBIGUOUS");
  await assert.rejects(go(srv, ["done", "zzzzzz"]), (e) => e instanceof Stop && e.code === "LOOP_NOT_FOUND");
  await assert.rejects(go(srv, ["move", "11b2c3"]), /at least one change/);
  await srv.close();
  assert.equal(writes(srv).length, 0);
});

test("done closes with the words given, or a dated default", async () => {
  const srv = await fake(saved);
  await go(srv, ["done", "11b2c3", "renewed through 2027"]);
  await go(srv, ["done", "x9y8"]);
  await srv.close();
  const [a, b] = writes(srv);
  assert.equal(a.url, "/api/boss/open-loops/olp_aaaa11b2c3/close"); assert.deepEqual(a.body, { reason: "renewed through 2027" });
  assert.equal(b.url, "/api/boss/open-loops/olp_cccc33x9y8/close"); assert.deepEqual(b.body, { reason: "Done, marked by hand Sat 5 Dec" });
});

test("list filters by state and owner and ends with the count", async () => {
  const srv = await fake();
  const out = await go(srv, ["list", "--hers"]);
  await srv.close();
  assert.equal(out.length, 3);
  assert.equal(out[0], "33x9y8 · yours · Parked · TEST three");
  assert.equal(out[1], "22b2c3 · yours · Needs decision · TEST two");
  assert.equal(out[2], "2 open rows");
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
  await srv.close();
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

test("snapshot: one page, hers first, with the time it was taken; an unread list writes no page (18 Dec 2026)", async () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "loop-snap-"));
  const file = path.join(dir, "snap.html");
  const srv = await fake();
  const out = []; await run(["snapshot"], { origin: srv.origin, passcode: "x", today: SAT, out: (l) => out.push(l), snapshotPath: file, takenAt: new Date("2026-12-05T15:40:00Z") });
  await srv.close();
  const html = fs.readFileSync(file, "utf8");
  assert.match(out[0], /3 open rows/);
  assert.match(html, /Snapshot taken Sat, Dec 5, 9:40/);
  assert.ok(html.indexOf("Yours (2)") < html.indexOf("Claude's (1)"), "hers comes first");
  assert.match(html, /TEST one/); assert.match(html, /Needs decision \(1\)/); assert.match(html, /Parked \(1\)/);
  const bad = await fake(() => [200, { ok: true, data: {} }]);
  const f2 = path.join(dir, "none.html");
  await assert.rejects(run(["snapshot"], { origin: bad.origin, passcode: "x", today: SAT, out: () => {}, snapshotPath: f2 }), (e) => e instanceof Stop && e.code === "LOOP_SNAPSHOT_UNREAD");
  await bad.close();
  assert.equal(fs.existsSync(f2), false, "no page when the list was not read");
});

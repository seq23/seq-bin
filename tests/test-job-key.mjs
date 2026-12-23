// Every tool here that signs in to Boss OS sends the jobs' own key (BOSS_JOB_KEY) beside the passcode, and sends
// the passcode alone when no key is set. Each tool is run as the command it is, against a stand-in Boss OS.
import test from "node:test";
import assert from "node:assert/strict";
import http from "node:http";
import os from "node:os";
import path from "node:path";
import { spawn } from "node:child_process";
import { fileURLToPath } from "node:url";

const BIN = path.join(path.dirname(fileURLToPath(import.meta.url)), "..");
const PASS = "TEST-passcode";
const KEY = "TEST-job-key-not-a-real-one-0123456789";

// name → the command's arguments. Each one signs in first, then reads something with the session it got.
const TOOLS = {
  "loop.mjs": ["list"],
  "duty-pause.mjs": ["duty_test", "pause"],
  "live-repair-intake.mjs": ["seq23/seq-bin#1", "0123456789abcdef", "https://github.com/seq23/seq-bin/pull/1#code"],
  "open-loops-proof.mjs": ["--pr", "seq23/seq-bin#1", "--verdict", "PASS", "--seen", "TEST", "--today", "2026-12-23"],
  "status": ["--read-duties"],
};

async function standIn() {
  const calls = [];
  const srv = http.createServer(async (req, res) => {
    let raw = "";
    for await (const c of req) raw += c;
    calls.push({ url: req.url, raw, cookie: req.headers.cookie ?? "" });
    if (req.url === "/api/boss/auth/unlock") {
      res.writeHead(200, { "content-type": "application/json", "set-cookie": "boss_session=s; Path=/" });
      return res.end("{}");
    }
    res.writeHead(200, { "content-type": "application/json" });
    res.end(JSON.stringify({ data: { loops: [], duties: [], runs: [] } }));
  });
  await new Promise((r) => srv.listen(0, "127.0.0.1", r));
  return { calls, origin: `http://127.0.0.1:${srv.address().port}`, close: () => srv.close() };
}

async function signInOf(tool, extra) {
  const srv = await standIn();
  // Only what is named here reaches the tool, so a real passcode or key in the caller's shell never does.
  const env = { PATH: process.env.PATH, HOME: os.tmpdir(), BOSS_ORIGIN: srv.origin, BOSS_OS_ORIGIN: srv.origin, BOSS_PASSCODE: PASS, ...extra };
  const child = spawn(process.execPath, [path.join(BIN, tool), ...TOOLS[tool]], { env, stdio: ["ignore", "pipe", "pipe"], timeout: 30000 });
  let printed = "";
  for (const s of [child.stdout, child.stderr]) s.on("data", (d) => { printed += d; });
  await new Promise((r) => child.on("close", r));
  srv.close();
  const unlock = srv.calls.filter((c) => c.url === "/api/boss/auth/unlock");
  assert.equal(unlock.length, 1, `${tool} signed in ${unlock.length} times: ${printed}`);
  assert.ok(srv.calls.some((c) => c.cookie === "boss_session=s"), `${tool} did nothing with the session: ${printed}`);
  return { body: JSON.parse(unlock[0].raw), printed };
}

test("with a job key, every sign-in sends it beside the passcode and prints neither", async () => {
  for (const tool of Object.keys(TOOLS)) {
    const { body, printed } = await signInOf(tool, { BOSS_JOB_KEY: KEY });
    assert.deepEqual(body, { passcode: PASS, jobKey: KEY }, tool);
    assert.ok(!printed.includes(KEY) && !printed.includes(PASS), `${tool} printed a secret`);
  }
});

test("with no job key, every sign-in is the passcode alone, as before", async () => {
  for (const tool of Object.keys(TOOLS)) {
    const { body } = await signInOf(tool, {});
    assert.deepEqual(body, { passcode: PASS }, tool);
  }
});

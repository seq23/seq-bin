// Self-test of the scroll check's network guard (journeys-lib/guard.mjs): a page that writes to a payment host, or posts or
// moves to another site, WHILE the scroll check looks at it is refused and named. An embed still loads.
// Run: node --test journeys-lib/test/guard.test.mjs
import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import http from "node:http";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { chromium, webkit } from "playwright";
import { scrollRun } from "../scroll-check.mjs";
import { watchPage, open as openFindings } from "../walk-watch.mjs";

const doc = (body) => `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>Guard fixture</title><link rel="icon" href="data:,"></head><body><main style="padding:16px"><h1>Fixture</h1>${body}</main></body></html>`;
const reached = []; // every request that got past the guard to the "outside world" (the other site, or the stand-in payment host)
let own, other, OWN, OTHER, W;
const listen = (handler) => new Promise((r) => { const s = http.createServer(handler); s.listen(0, "127.0.0.1", () => r(s)); });
before(async () => {
  W = fs.mkdtempSync(path.join(os.tmpdir(), "guard-"));
  other = await listen((req, res) => { reached.push(`${req.method} ${req.url}`); res.writeHead(200, { "content-type": "text/html" }); res.end(doc("<p>Another site</p>")); });
  OTHER = `http://127.0.0.1:${other.address().port}`;
  own = await listen((req, res) => {
    const pages = {
      "/pays": `<p>Pays</p><script>fetch("https://api.stripe.com/v1/checkout/sessions?key=sk_in_a_query",{method:"POST",body:"x"}).catch(()=>{});navigator.sendBeacon("https://r.stripe.com/b","x");</script>`,
      "/posts": `<p>Posts</p><form id="f" method="post" action="${OTHER}/collect"><input name="a" value="1"></form><script>setTimeout(()=>document.getElementById("f").submit(),50)</script>`,
      "/moves": `<p>Moves</p><script>setTimeout(()=>{location.href="${OTHER}/elsewhere"},50)</script>`,
      "/embeds": `<p>Embeds</p><iframe title="a map" src="${OTHER}/map" style="width:100%;height:120px;border:0"></iframe>`,
    };
    const body = pages[req.url];
    res.writeHead(body ? 200 : 404, { "content-type": "text/html" }); res.end(body ? doc(body) : "");
  });
  OWN = `http://127.0.0.1:${own.address().port}`;
});
after(() => { own.close(); other.close(); fs.rmSync(W, { recursive: true, force: true }); });

async function scroll(engine, page) {
  const browser = await engine.launch();
  reached.length = 0;
  const sink = [];
  // the payment host is stood in for, so nothing ever leaves this machine. Registered before the guard, so the guard decides first.
  const standIn = { newContext: async (o) => { const c = await browser.newContext(o); await c.route(/stripe\.com/, (r) => { reached.push(`${r.request().method()} ${r.request().url()}`); return r.fulfill({ status: 200, headers: { "access-control-allow-origin": "*" }, body: "ok" }); }); return c; } };
  try {
    const r = await scrollRun({ browser: standIn, browserName: engine.name(), vpName: "phone", url: `${OWN}${page}`, outDir: W, onPage: (p, ctx) => watchPage(p, { allowedHosts: new Set([new URL(OWN).host]), ctx, sink, allow: [] }) });
    return { blocked: r.findings.filter((f) => f.kind === "blocked"), walkErrors: openFindings(sink), reached: [...reached] };
  } finally { await browser.close(); }
}

for (const engine of [chromium, webkit]) {
  const bn = engine.name();
  test(`${bn}: a write to a payment host during the scroll check is refused and named, and is not counted as the page's error`, async () => {
    const r = await scroll(engine, "/pays");
    assert.deepEqual(r.reached, [], "the payment host was reached");
    assert.ok(r.blocked.some((f) => /POST api\.stripe\.com\/v1\/checkout\/sessions/.test(f.message)), JSON.stringify(r.blocked));
    assert.ok(r.blocked.every((f) => f.level === "warn" && !/sk_in_a_query/.test(f.message)), JSON.stringify(r.blocked));
    assert.deepEqual(r.walkErrors, []);
  });
  test(`${bn}: a form posted to another site during the scroll check is refused and named`, async () => {
    const r = await scroll(engine, "/posts");
    assert.deepEqual(r.reached, [], "the other site got the post");
    assert.ok(r.blocked.some((f) => /POST 127\.0\.0\.1:\d+\/collect/.test(f.message)), JSON.stringify(r.blocked));
    assert.deepEqual(r.walkErrors, []);
  });
  test(`${bn}: a page that moves itself to another site is refused and named`, async () => {
    const r = await scroll(engine, "/moves");
    assert.deepEqual(r.reached, []);
    assert.ok(r.blocked.some((f) => /GET 127\.0\.0\.1:\d+\/elsewhere/.test(f.message)), JSON.stringify(r.blocked));
  });
  test(`${bn}: an embed from another site still loads, as it does for a visitor`, async () => {
    const r = await scroll(engine, "/embeds");
    assert.deepEqual(r.reached, ["GET /map"]);
    assert.deepEqual(r.blocked, []);
  });
}

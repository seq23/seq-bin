// Self-test of the SCROLL_JUMP and WALK_ERROR checks: a fixture site with pages that blip, throw, 404 an image and so on
// (each must turn the walk red, with its own finding) and pages that do not (each must stay green).
// Run: npm ci --prefix journeys-lib && npx --prefix journeys-lib playwright install --with-deps chromium webkit
//      node --test journeys-lib/test/selftest.test.mjs
import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import http from "node:http";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { spawn } from "node:child_process";
import { fileURLToPath } from "node:url";
import { judgeCls, LIMITS } from "../scroll-check.mjs";
import { checkAllowList } from "../walk-watch.mjs";

const TOOL = path.join(path.dirname(fileURLToPath(import.meta.url)), "..", "journeys.mjs");
const PNG = Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/q842iQAAAABJRU5ErkJggg==", "base64");
const para = (n) => Array.from({ length: n }, (_, i) => `<p style="margin:0 0 24px;line-height:1.5">Paragraph ${i + 1}. A founder reads this on a phone the night before a pitch and scrolls down to the bottom of the page.</p>`).join("");
const FOOTER = `<footer style="padding:16px"><ul style="list-style:none;margin:0;padding:0"><li><a href="/" style="display:block;padding:12px 0;min-height:48px;box-sizing:border-box">Home</a></li><li><a href="/steady" style="display:block;padding:12px 0;min-height:48px;box-sizing:border-box">Steady</a></li></ul></footer>`;
const doc = ({ title, head = "", body, footer = FOOTER, style = "" }) => `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>${title}</title><style>body{margin:0;font:16px system-ui}${style}</style>${head}</head><body>${body}${footer}</body></html>`;
const steady = (extra = "", opts = {}) => doc({ title: "Steady", body: `<main style="padding:16px"><h1>Pitch</h1><label for="e">Email</label><input id="e" style="display:block;margin-bottom:16px"><img src="/ok.png" width="40" height="40" alt="dot">${para(26)}${extra}</main>`, ...opts });

// A chat bubble always over the page's last button. In a closed fold-out nobody can see that button; in an open one it is really covered.
const fold = (open) => steady(`<aside style="position:fixed;bottom:0;right:0;width:200px;height:120px;background:#333;color:#fff">Chat</aside>`, { footer: `<footer style="padding:16px 16px 140px"><a href="/" style="display:inline-block;min-height:48px">Home</a></footer><details${open} style="margin:0"><summary style="height:20px">By email</summary><button style="display:block;width:100%;height:48px">Send</button></details>` });

// A site with a strict CSP (style-src 'self', no inline styles): its own files are served with these two headers and types.
const STRICT = "default-src 'self'; style-src 'self'; script-src 'self'";
const strict = (head = "") => `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>Strict</title><link rel="stylesheet" href="/fx.css">${head}</head><body><main><h1>Pitch</h1><p>A founder reads this on a phone the night before a pitch.</p></main></body></html>`;
const ASSETS = {
  "/fx.css": ["text/css", "body{margin:0;padding:16px;font:16px system-ui}p{line-height:1.5}"],
  // the page's own refusal, raised DURING a WebKit screenshot: it answers the walker's <style> with one of its own
  "/fx-echo.js": ["application/javascript", "new MutationObserver(function(ms){ms.forEach(function(m){m.addedNodes.forEach(function(n){if(n.nodeName==='STYLE'&&n.textContent==='body {}'){var s=document.createElement('style');s.textContent='p{color:red}';document.head.appendChild(s)}})})}).observe(document.head,{childList:true});"],
};
const routes = {
  "/": () => steady(`<a href="/steady">Next</a>`),
  "/steady": () => steady(),
  // a fixed header and a fixed bottom dock that leave room for the footer are fine (no false alarm)
  // a smooth-scroll library: scrollBy() starts 120 ms late and then glides for 200 ms (a person's wheel or finger is not affected)
  "/slow-scroll": () => steady(`<script>window.scrollBy=function(o){var d=o.top,s=scrollY;setTimeout(function(){var t0=Date.now();(function g(){var p=Math.min(1,(Date.now()-t0)/200);scrollTo(0,s+d*p);if(p<1)requestAnimationFrame(g)})()},120)}</script>`),
  "/steady-fixed": () => steady(`<div style="position:fixed;top:0;left:0;right:0;height:56px;background:#eee">Header</div><div style="position:fixed;bottom:0;left:0;right:0;height:64px;background:#ddd">Dock</div>`, { style: "body{padding-top:56px;padding-bottom:64px}" }),
  // a page that takes over the finger and the wheel and moves the page itself about 500 ms later (one step of the screen, as the tool asks): the tool must wait for it and never add a second scroll
  "/late-gesture": () => steady(`<script>function late(e){e.preventDefault();var d=e.deltaY||Math.round(innerHeight*0.7);setTimeout(function(){scrollBy({top:Math.round(innerHeight*0.7),behavior:'instant'})},500)}addEventListener('wheel',late,{passive:false});addEventListener('touchstart',late,{passive:false})</script>`),
  // the wheel moves the page a bit over half way at once and the rest 600 ms later, as a busy desktop WebKit does
  "/half-gesture": () => steady(`<script>addEventListener('wheel',function(e){e.preventDefault();var a=Math.round(e.deltaY*0.55),b=e.deltaY-a;scrollBy({top:a,behavior:'instant'});setTimeout(function(){scrollBy({top:b,behavior:'instant'})},600)},{passive:false})</script>`),
  // the same, but the rest never comes: the page holds the person short of where the gesture should end
  "/held-short": () => steady(`<script>addEventListener('wheel',function(e){e.preventDefault();scrollBy({top:Math.round(e.deltaY*0.55),behavior:'instant'})},{passive:false})</script>`),
  // the first wheel moves the page a bit over half way, nothing happens for 3 s (a runner's browser that stops drawing
  // mid-scroll), then the scroll finishes: the position reads the same the whole time, so only the target says it is not done
  // a real long page: 40,446 px tall on a phone, the height of the live page a 60-step cap could not finish
  "/tall": () => steady(`<div style="height:39600px">A long list.</div>`),
  // infinite scroll: more is added every time the bottom comes near
  "/endless": () => steady(`<div style="height:3000px">Posts.</div><script>addEventListener('scroll',function(){if(scrollY+innerHeight>document.documentElement.scrollHeight-1500){var d=document.createElement('div');d.style.height='3000px';d.textContent='More posts.';document.querySelector('main').appendChild(d)}})</script>`),
  // the page will not let anyone past 900 px
  "/trap": () => steady(`<div style="height:6000px">Long.</div><script>addEventListener('scroll',function(){if(scrollY>900)scrollTo(0,900)})</script>`),
  "/frozen-gesture": () => steady(`<script>var froze=false;addEventListener('wheel',function(e){if(froze)return;froze=true;e.preventDefault();var a=Math.round(e.deltaY*0.55),b=e.deltaY-a;scrollBy({top:a,behavior:'instant'});setTimeout(function(){scrollBy({top:b,behavior:'instant'})},3000)},{passive:false})</script>`),
  // the first wheel moves most of the way, the page throws the person back to the top, and 3 s later puts them where they asked
  "/thrown-back": () => steady(`<script>var k=0;addEventListener('wheel',function(e){if(k)return;k=1;e.preventDefault();var d=e.deltaY;scrollBy({top:Math.round(d*0.8),behavior:'instant'});setTimeout(function(){scrollTo({top:0,behavior:'instant'})},150);setTimeout(function(){scrollTo({top:d,behavior:'instant'})},3000)},{passive:false})</script>`),
  // EVERY wheel stops a bit over half way and ends where it should 3 s later: a person waits on each scroll
  "/slow-every": () => steady(`<div style="height:2600px">More</div><script>addEventListener('wheel',function(e){e.preventDefault();var m=document.documentElement.scrollHeight-innerHeight,y=scrollY,t=Math.max(0,Math.min(m,y+e.deltaY));if(Math.abs(t-y)<2)return;scrollTo({top:Math.round(y+(t-y)*0.55),behavior:'instant'});setTimeout(function(){scrollTo({top:t,behavior:'instant'})},3000)},{passive:false})</script>`),
  // ---- SCROLL_JUMP defects ----
  // a banner is inserted above the content once the person scrolls: layout shift, a taller page and a moved position
  "/blip": () => steady(`<script>var d=0;addEventListener('scroll',function(){if(!d&&scrollY>200){d=1;var b=document.createElement('div');b.style.cssText='height:400px;background:#fc0';b.textContent='Banner';document.querySelector('main').prepend(b)}})</script>`),
  // content moves 300px with no change to the page height or the scroll position: only the layout-shift check sees it
  "/shift-only": () => steady(`<script>var d=0;addEventListener('scroll',function(){if(!d&&scrollY>200){d=1;var s=document.createElement('style');s.textContent='main p{position:relative;top:300px}';document.head.appendChild(s)}})</script>`, { style: "html{overflow-anchor:none}body{overflow-anchor:none}" }),
  // the page sets its own scroll position back mid-scroll
  "/jump": () => steady(`<script>var d=0;addEventListener('scroll',function(){if(!d&&scrollY>500){d=1;setTimeout(function(){scrollTo(0,0)},50)}})</script>`),
  // the page grows while it is scrolled (lazy content)
  "/grows": () => steady(`<script>var d=0;addEventListener('scroll',function(){if(!d&&scrollY>200){d=1;var b=document.createElement('div');b.style.cssText='height:300px';document.body.appendChild(b)}})</script>`),
  // a fixed bottom dock sits on the footer links at the end of the page
  "/dock-covers": () => steady(`<div style="position:fixed;bottom:0;left:0;right:0;height:120px;background:#333;color:#fff">Dock</div>`),
  // a fixed header that shrinks while scrolling
  "/closed-fold": () => fold(""),
  "/open-fold": () => fold(" open"),
  "/shrink": () => steady(`<div id="h" style="position:fixed;top:0;left:0;right:0;height:96px;background:#eee;pointer-events:none">Header</div><script>addEventListener('scroll',function(){document.getElementById('h').style.height=scrollY>150?'48px':'96px'})</script>`, { style: "body{padding-top:96px}" }),
  // footer links too small to tap on a phone
  "/tiny-footer": () => steady("", { footer: `<footer style="padding:16px"><a href="/" style="font-size:11px;line-height:12px">Home</a> <a href="/steady" style="font-size:11px;line-height:12px">Steady</a></footer>` }),
  // a footer link list taller than any phone screen: its top links sit above the screen at the page end, every link is whole and tappable (no false alarm)
  "/tall-footer": () => steady("", { footer: `<footer style="padding:16px"><ul style="list-style:none;margin:0;padding:0">${Array.from({ length: 40 }, (_, i) => `<li><a href="/steady" style="display:block;padding:12px 0;min-height:48px;box-sizing:border-box">Guide ${i + 1}</a></li>`).join("")}</ul></footer>` }),
  // a footer link pushed off the side of the screen: cut off
  "/cut-footer": () => steady("", { footer: `<footer style="padding:16px;overflow:hidden"><a href="/" style="display:inline-block;min-height:48px;margin-left:900px">Home</a></footer>` }),
  // ---- WALK_ERROR defects ----
  "/err-console": () => steady(`<script>console.error("checkout widget failed to start")</script>`),
  "/err-throw": () => steady(`<script>setTimeout(function(){throw new Error("boom: cart is undefined")},100)</script>`),
  "/err-reject": () => steady(`<script>setTimeout(function(){Promise.reject(new Error("unhandled: pricing fetch"))},100)</script>`),
  "/err-request": () => steady(`<script>fetch("http://127.0.0.1:1/never").catch(function(){})</script>`),
  "/err-404": () => steady(`<script>fetch("/missing.json").catch(function(){})</script>`),
  "/err-img": () => steady(`<img src="/missing.png" width="40" height="40" alt="gone">`),
  "/err-img-lie": () => steady(`<img src="/garbage.png" width="40" height="40" alt="lie">`),
  "/err-on-scroll": () => steady(`<script>var d=0;addEventListener('scroll',function(){if(!d&&scrollY>200){d=1;console.error("lazy section failed")}})</script>`),
  "/csp-strict": () => strict(),
  "/csp-inline": () => strict("<style>p{color:red}</style>"),
  "/csp-echo": () => strict(`<script src="/fx-echo.js"></script>`),
  // a page barely taller than the screen (4 px) where the finger gesture does not move it: the bottom must still be reached
  "/barely-tall": () => doc({ title: "Short", body: `<main><h1>Pitch</h1></main>`, footer: "", style: "html{touch-action:none}body{margin:0}h1{margin:0}main{height:calc(100vh + 4px);overflow:hidden}" }),
  "/third-party": () => steady(`<script>fetch("http://127.0.0.1:1/analytics-tag.js").catch(function(){})</script>`),
};
let server, BASE, W, n = 0;
before(async () => {
  server = http.createServer((req, res) => {
    const u = new URL(req.url, "http://x");
    if (u.pathname === "/ok.png") { res.writeHead(200, { "content-type": "image/png" }); return res.end(PNG); }
    if (u.pathname === "/garbage.png") { res.writeHead(200, { "content-type": "image/png" }); return res.end("not an image"); }
    const asset = ASSETS[u.pathname];
    if (asset) { res.writeHead(200, { "content-type": asset[0], "content-security-policy": STRICT }); return res.end(asset[1]); }
    const r = routes[u.pathname];
    if (!r) { res.writeHead(404, { "content-type": "text/html" }); return res.end("<h1>Not found</h1>"); }
    res.writeHead(200, { "content-type": "text/html; charset=utf-8", ...(u.pathname.startsWith("/csp-") ? { "content-security-policy": STRICT } : {}) }); res.end(r());
  });
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  BASE = `http://127.0.0.1:${server.address().port}`;
  W = fs.mkdtempSync(path.join(os.tmpdir(), "journeys-scroll-"));
});
after(() => { server.close(); fs.rmSync(W, { recursive: true, force: true }); });

// Walks one fixture page (a journey that opens it and sees the word "Pitch" or the 404 text).
async function walkPage(pagePath, { extra = ["--browsers", "chromium"], spec = {} } = {}) {
  const dir = path.join(W, String(++n)); fs.mkdirSync(dir);
  const file = path.join(dir, "journeys.json");
  fs.writeFileSync(file, JSON.stringify({ sites: { fx: "https://prod.example.test" }, buy_paths: [], journeys: [{ id: "j", site: "fx", who: "a founder on a phone the night before a pitch", must: true, steps: [{ go: pagePath }, { see: "Pitch" }] }], ...spec }));
  const p = spawn("node", [TOOL, "--file", file, "--base", `fx=${BASE}`, "--out", path.join(dir, "out"), ...extra], { cwd: dir });
  let out = ""; p.stdout.on("data", (d) => (out += d)); p.stderr.on("data", (d) => (out += d));
  const code = await new Promise((r) => p.on("close", r));
  return { code, out, dir: path.join(dir, "out") };
}
const scrollLines = (o) => o.out.split("\n").filter((l) => /SCROLL_JUMP/.test(l) && /^\s+FAIL/.test(l));
const walkLines = (o) => o.out.split("\n").filter((l) => /^\s+FAIL WALK_ERROR/.test(l));

// ---- the thresholds (no browser needed) ----
test("CLS: 0.05 to 0.1 warns, above 0.1 fails, below 0.05 passes", () => {
  assert.equal(judgeCls(0), "pass");
  assert.equal(judgeCls(0.049), "pass");
  assert.equal(judgeCls(0.05), "warn");
  assert.equal(judgeCls(0.1), "warn");
  assert.equal(judgeCls(0.101), "fail");
  assert.equal(judgeCls(NaN), "unknown");
  assert.equal(judgeCls(undefined), "unknown");
  assert.deepEqual([LIMITS.jumpPx, LIMITS.heightPx, LIMITS.tapPx], [24, 8, 44]);
});
test("allow_errors: only a name with a reason; never a blanket or the site itself", () => {
  assert.deepEqual(checkAllowList([{ name: "googletagmanager.com", reason: "analytics blocked by the browser" }], ["https://example.com"]), []);
  assert.match(checkAllowList([{ name: "googletagmanager.com" }], ["https://example.com"])[0], /reason/);
  assert.match(checkAllowList([{ name: "*", reason: "everything is noise here" }], ["https://example.com"])[0], /name/);
  assert.match(checkAllowList([{ name: "http://", reason: "everything is noise here" }], ["https://example.com"])[0], /blanket|name/);
  assert.match(checkAllowList([{ name: "example.com", reason: "it is our own site, oops" }], ["https://example.com"])[0], /site itself/);
  assert.match(checkAllowList([{ name: "ab", reason: "long enough reason here" }], [])[0], /at least 4 characters/);
  assert.match(checkAllowList([{ name: "googletagmanager.com", reason: "too short" }], [])[0], /at least 10 characters/);
  assert.match(checkAllowList([{ name: ".....", reason: "everything is noise here" }], [])[0], /blanket/);
  assert.match(checkAllowList({ name: "x" }, [])[0], /list/);
});

// ---- green: pages that do not blip must pass, in every viewport ----
for (const p of ["/steady", "/steady-fixed", "/tall-footer"]) {
  test(`green: ${p} scrolls clean at phone, tablet, desktop and 320 px, with a filmstrip and a video`, async () => {
    const o = await walkPage(p);
    assert.equal(o.code, 0, o.out);
    assert.match(o.out, /OK all journeys pass/);
    assert.match(o.out, /scroll: 1 page\(s\) x 4 viewports x chromium = 4 runs/);
    const film = fs.readdirSync(path.join(o.dir, "filmstrip"));
    const slug = p.slice(1);
    for (const vp of ["phone", "tablet", "desktop", "small"]) assert.ok(film.some((f) => f.startsWith(`${slug}-${vp}-chromium-`) && f.endsWith(".png")), `filmstrip frame for ${vp}: ${film.join(" ")}`);
    assert.ok(film.some((f) => f === `${slug}-phone-chromium.webm`), `video: ${film.join(" ")}`);
    assert.ok(film.filter((f) => f.startsWith(`${slug}-phone-chromium-`) && f.endsWith(".png")).length >= 4, "one frame per scroll step");
  });
}

test("green: a button inside a closed fold-out is not reported as covered (WebKit and Chromium)", async () => {
  const o = await walkPage("/closed-fold", { extra: [] });
  assert.ok(!/is covered by/.test(o.out), o.out);
  assert.match(o.out, /webkit/);
});

// ---- red: each defect has its own finding ----
const RED = [
  ["/shift-only", "cls", /layout shift/],
  ["/blip", "jump", /should be at/],
  ["/blip", "height", /page height moved/],
  ["/grows", "height", /page height moved/],
  ["/jump", "jump", /should be at/],
  ["/dock-covers", "footer", /footer link .* covered by/],
  ["/dock-covers", "cover", /is covered by .* at every scroll position/],
  ["/open-fold", "cover", /button "Send" is covered by .* at every scroll position/],
  ["/shrink", "fixed-height", /changed height/],
  ["/tiny-footer", "footer", /px tall/],
  ["/cut-footer", "footer", /footer link .* is cut off/],
];
for (const [p, kind, re] of RED) {
  test(`red: ${p} fails SCROLL_JUMP with a ${kind} finding`, async () => {
    const o = await walkPage(p);
    assert.equal(o.code, 1, o.out);
    assert.match(o.out, /NAMED STOP \[SCROLL_JUMP\]/);
    const hit = scrollLines(o).filter((l) => l.includes(` ${kind}: `) && re.test(l));
    assert.ok(hit.length, `a ${kind} finding matching ${re} in:\n${scrollLines(o).join("\n") || o.out}`);
  });
}
test("a scroll_skip needs a written reason; with one the page is reported as skipped, not silently passed", async () => {
  const bad = await walkPage("/blip", { spec: { scroll_skip: [{ page: "/blip" }] } });
  assert.equal(bad.code, 2, bad.out); assert.match(bad.out, /JOURNEYS_FILE_INVALID.*reason/);
  const ok = await walkPage("/blip", { spec: { scroll_skip: [{ page: "/blip", reason: "an ad slot loads here on purpose" }] }, extra: ["--browsers", "chromium"] });
  assert.match(ok.out, /SKIP \/blip: an ad slot loads here on purpose/);
});

// ---- WALK_ERROR: each kind of error has its own fixture ----
const ERR = [
  ["/err-console", "console", /checkout widget failed to start/],
  ["/err-throw", "pageerror", /boom: cart is undefined/],
  ["/err-reject", "pageerror", /unhandled: pricing fetch/],
  ["/err-request", "request", /127\.0\.0\.1:1\/never/],
  ["/err-404", "http", /missing\.json answered 404/],
  ["/err-img", "http", /missing\.png answered 404/],
  ["/err-img", "image", /image did not load: .*\/missing\.png/],
  ["/err-img-lie", "image", /image did not load: .*\/garbage\.png/],
];
for (const [p, kind, re] of ERR) {
  test(`WALK_ERROR red: ${p} fails with a ${kind} finding that names the URL, the step and the message`, async () => {
    const o = await walkPage(p, { extra: ["--no-scroll"] });
    assert.equal(o.code, 1, o.out);
    assert.match(o.out, /NAMED STOP \[WALK_ERROR\]/);
    const hit = walkLines(o).filter((l) => l.includes(`WALK_ERROR ${kind} on ${BASE}${p}`) && l.includes("(j step 1: go") && re.test(l));
    assert.ok(hit.length, `a ${kind} finding in:\n${walkLines(o).join("\n") || o.out}`);
  });
}
test("WALK_ERROR red: an error that only appears while scrolling is caught in the scroll phase", async () => {
  const o = await walkPage("/err-on-scroll");
  assert.equal(o.code, 1, o.out);
  assert.ok(walkLines(o).some((l) => /console on .*\/err-on-scroll \(scroll check, \w+, chromium\): lazy section failed/.test(l)), o.out);
});
test("WALK_ERROR green: a clean page has zero walk errors; third-party noise passes only when named with a reason", async () => {
  const clean = await walkPage("/steady", { extra: ["--no-scroll"] });
  assert.equal(clean.code, 0, clean.out); assert.match(clean.out, /walk errors: 0 open, 0 allow-listed/);
  const noisy = await walkPage("/third-party", { extra: ["--no-scroll"] });
  assert.equal(noisy.code, 1, noisy.out); assert.match(noisy.out, /analytics-tag\.js/);
  const named = await walkPage("/third-party", { extra: ["--no-scroll"], spec: { allow_errors: [{ name: "analytics-tag.js", reason: "an analytics tag the browser blocks, no effect on the page" }] } });
  assert.equal(named.code, 0, named.out);
  assert.match(named.out, /ALLOWED request on .*analytics-tag\.js.*allow_errors "analytics-tag\.js": an analytics tag the browser blocks/);
  const blanket = await walkPage("/third-party", { extra: ["--no-scroll"], spec: { allow_errors: [{ name: "prod.example.test", reason: "silence everything on this site" }] } });
  assert.equal(blanket.code, 2, blanket.out); assert.match(blanket.out, /JOURNEYS_FILE_INVALID.*site itself/);
  const noReason = await walkPage("/third-party", { extra: ["--no-scroll"], spec: { allow_errors: [{ name: "analytics-tag.js" }] } });
  assert.equal(noReason.code, 2, noReason.out);
});
test("an allow-listed name does not excuse a different error on the same page", async () => {
  const o = await walkPage("/err-console", { extra: ["--no-scroll"], spec: { allow_errors: [{ name: "analytics-tag.js", reason: "an analytics tag the browser blocks" }] } });
  assert.equal(o.code, 1, o.out);
});

test("green: a smooth-scroll library that starts late is waited for, never scrolled twice (WebKit and Chromium)", async () => {
  const o = await walkPage("/slow-scroll", { extra: [] });
  assert.equal(o.code, 0, o.out);
  assert.match(o.out, /x chromium\+webkit = 8 runs/);
  assert.ok(!/FAIL SCROLL_JUMP/.test(o.out), o.out);
});

test("green: a page that moves the scroll 500 ms after the gesture is waited for, never scrolled twice (WebKit and Chromium)", async () => {
  const o = await walkPage("/late-gesture", { extra: [] });
  assert.equal(o.code, 0, o.out);
  assert.ok(!/FAIL SCROLL_JUMP|should be at/.test(o.out), o.out);
});

test("green: a wheel that stops half way and finishes 600 ms later is waited for", async () => {
  const o = await walkPage("/half-gesture", { extra: [] });
  assert.equal(o.code, 0, o.out);
  assert.ok(!/FAIL SCROLL_JUMP|should be at/.test(o.out), o.out);
});

test("red: a page that holds the wheel half way is still a jump", async () => {
  const o = await walkPage("/held-short", { extra: [] });
  assert.equal(o.code, 1, o.out);
  assert.match(o.out, /FAIL SCROLL_JUMP[^\n]*should be at/);
});

test("green: a wheel scroll that freezes part way for 3 s and then finishes is waited for", async () => {
  const o = await walkPage("/frozen-gesture", { extra: [] });
  assert.equal(o.code, 0, o.out);
  assert.ok(!/FAIL SCROLL_JUMP|should be at/.test(o.out), o.out);
  assert.match(o.out, /NOTE [^\n]*\/frozen-gesture: scroll 01 took [\d.]+ s to reach its target/);
});

// the longer wait must not hide a bad page: one that goes back before it arrives, or one that is late on every scroll
test("red: a page that throws the person back and then arrives fails (WebKit and Chromium)", async () => {
  const o = await walkPage("/thrown-back", { extra: [] });
  assert.equal(o.code, 1, o.out);
  assert.match(o.out, /FAIL SCROLL_JUMP[^\n]*went back \d+ px before the scroll arrived/);
});

test("red: a page that is slow on every scroll fails, only the first gets the long wait", async () => {
  const o = await walkPage("/slow-every");
  assert.equal(o.code, 1, o.out);
  assert.match(o.out, /FAIL SCROLL_JUMP[^\n]*should be at/);
});

// the longer wait must not hide a real blip: in WebKit too, a page that throws the person back or shoves the content down fails
for (const p of ["/jump", "/blip"]) {
  test(`red: ${p} still fails in WebKit`, async () => {
    const o = await walkPage(p, { extra: ["--browsers", "webkit"] });
    assert.equal(o.code, 1, o.out);
    assert.match(o.out, /FAIL SCROLL_JUMP[^\n]*should be at/);
  });
}

// ---- the walker's own traces are not the site's bugs ----
test("green: a strict-CSP page stays green in WebKit, where each screenshot adds a <style> the page refuses", async () => {
  const o = await walkPage("/csp-strict", { extra: [] });
  assert.equal(o.code, 0, o.out);
  assert.match(o.out, /x chromium\+webkit = 8 runs/);
  assert.match(o.out, /walk errors: 0 open, 0 allow-listed/);
});

for (const [p, what] of [["/csp-inline", "an inline style the page itself carries"], ["/csp-echo", "a style the page adds while a screenshot is being taken"]]) {
  test(`red: ${p}, ${what}, is still a WALK_ERROR`, async () => {
    const o = await walkPage(p, { extra: [] });
    assert.equal(o.code, 1, o.out);
    assert.ok(walkLines(o).some((l) => l.includes(`WALK_ERROR console on ${BASE}${p}`) && /Refused to apply/.test(l)), o.out);
  });
}

test("green: a page 4 px taller than the screen reaches its bottom even when the finger gesture does not move it", async () => {
  const o = await walkPage("/barely-tall", { extra: [] });
  assert.equal(o.code, 0, o.out);
  assert.ok(!/unfinished/.test(o.out), o.out);
  assert.match(o.out, /gesture did not scroll the page; used scrollBy/);
});

// ---- a long page is walked to its end; one that cannot be finished fails by name ----
const phoneOnly = ["--browsers", "chromium", "--viewports", "phone"];

test("green: a 40,446 px page is walked to its bottom and back, past 60 steps", async () => {
  const o = await walkPage("/tall", { extra: phoneOnly });
  assert.equal(o.code, 0, o.out);
  assert.ok(!/unfinished|FAIL SCROLL_JUMP/.test(o.out), o.out); // a WARN line (the gesture fallback) is allowed
  const frames = fs.readdirSync(path.join(o.dir, "filmstrip")).filter((f) => /^tall-phone-chromium-\d+\.png$/.test(f));
  assert.ok(frames.length > 60, `${frames.length} frames on the way down`);
});

test("red: a page that never ends fails by name", async () => {
  const o = await walkPage("/endless", { extra: phoneOnly });
  assert.equal(o.code, 1, o.out);
  assert.match(o.out, /FAIL SCROLL_JUMP[^\n]*the page never ends: it kept growing/);
});

test("red: a page that will not be scrolled past a point fails by name", async () => {
  const o = await walkPage("/trap", { extra: phoneOnly });
  assert.equal(o.code, 1, o.out);
  assert.match(o.out, /FAIL SCROLL_JUMP[^\n]*never reached the bottom: 10 scrolls in a row got no further than 900 px/);
});

test("red: a walk that runs out of its time fails by name and says how far it got", async () => {
  const o = await walkPage("/tall", { extra: [...phoneOnly, "--scroll-timeout", "5"] });
  assert.equal(o.code, 1, o.out);
  assert.match(o.out, /FAIL SCROLL_JUMP[^\n]*never reached the bottom: its 5 s ran out at \d+ px \(the page is \d+ px tall\)/);
});

// ---- splitting a walk between CI jobs ----
test("--viewports scrolls only the named screens and says so; an unknown name is refused", async () => {
  const o = await walkPage("/steady", { extra: ["--browsers", "chromium", "--viewports", "tablet,desktop"] });
  assert.equal(o.code, 0, o.out);
  assert.match(o.out, /x 2 viewports \(tablet, desktop only\) x chromium = 2 runs/);
  const bad = await walkPage("/steady", { extra: ["--viewports", "watch"] });
  assert.equal(bad.code, 2, bad.out);
});
test("--shard: the parts of the dead-end crawl add up to the whole; a bad shard is refused", async () => {
  const count = async (extra) => {
    const o = await walkPage("/steady", { extra: ["--no-scroll", "--dead-ends", ...extra] });
    assert.equal(o.code, 0, o.out);
    return Number(/dead ends: (\d+) pages crawled/.exec(o.out)[1]);
  };
  const whole = await count([]);
  assert.equal(whole, 2, "the fixture's home page and the journey's page");
  assert.equal((await count(["--shard", "1/2"])) + (await count(["--shard", "2/2"])), whole);
  for (const extra of [["--dead-ends", "--shard", "3/2"], ["--shard", "1/2"]]) {
    const bad = await walkPage("/steady", { extra: ["--no-scroll", ...extra] });
    assert.equal(bad.code, 2, bad.out);
  }
});

// ---- both browsers: WebKit runs too, and says it cannot measure layout shift ----
test("chromium and webkit both scroll the page; webkit says layout shift is measured by position, height and covering only", async () => {
  const green = await walkPage("/steady", { extra: [] });
  assert.equal(green.code, 0, green.out);
  assert.match(green.out, /x chromium\+webkit = 8 runs/);
  assert.match(green.out, /NOTE webkit reports no layout-shift entries/);
  assert.ok(fs.readdirSync(path.join(green.dir, "filmstrip")).some((f) => f.startsWith("steady-phone-webkit-")));
  const red = await walkPage("/jump", { extra: [] });
  assert.equal(red.code, 1, red.out);
  assert.ok(scrollLines(red).some((l) => /\[[^\]]*webkit/.test(l) && /jump:/.test(l)), `webkit sees the jump too:\n${red.out.split("\n").filter((l) => /jump|webkit|WARN|scroll/i.test(l)).slice(0, 40).join("\n")}`);
});
test("a page left out with a written reason is listed as skipped and is not scrolled", async () => {
  const o = await walkPage("/steady", { extra: ["--browsers", "chromium"], spec: { scroll_skip: [{ page: "/steady", reason: "skipping this one on purpose, as a test" }] } });
  // the only page is skipped on purpose (with a reason): reported as SKIP, no scroll run is made, and the walk passes
  assert.equal(o.code, 0, o.out); assert.match(o.out, /SKIP \/steady/); assert.match(o.out, /scroll: 0 page\(s\)/);
});

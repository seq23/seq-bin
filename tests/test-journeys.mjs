// journeys + journeys --dead-ends against a tiny local fixture site (19 Dec 2026, the card-designs miss).
// Needs the tool's deps: npm ci --prefix journeys-lib && npx --prefix journeys-lib playwright install chromium.
// Run: node --test tests/test-journeys.mjs
import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import http from "node:http";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { execFileSync, spawn } from "node:child_process";
import { fileURLToPath } from "node:url";

const TOOL = path.join(path.dirname(fileURLToPath(import.meta.url)), "..", "journeys-lib", "journeys.mjs");
const svg = '<svg xmlns="http://www.w3.org/2000/svg" width="120" height="120"><rect width="120" height="120" fill="#c9a"/></svg>';
const card = (n, linked) => (linked ? `<a class="card" href="/start?design=${n}"><img src="/i.svg" width="120" height="120" alt="Design ${n}"><p>Design ${n}</p></a>` : `<div class="card"><img src="/i.svg" width="120" height="120" alt="Design ${n}"><p>Design ${n}</p></div>`);
const grid = (linked) => `<div class="grid">${[1, 2, 3, 4, 5].map((n) => card(n, linked)).join("")}</div>`;
const page = (title, body) => `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width"><title>${title}</title></head><body><nav><a href="/">Home</a> <a href="/shop">Shop</a></nav>${body}</body></html>`;
let posts = 0, broken = false, hits = [];
const routes = {
  "/": () => page("Home", `<h1>Cards for every moment</h1><a href="/card-designs">Card designs</a> <a href="/es">Español</a>`),
  "/shop": () => page("Shop", `<h1>Shop</h1><p>Prices</p>`),
  "/pays-on-load": () => page("Pays", `<h1>Pays on load</h1><a href="/shop">Shop</a><script>fetch("https://api.stripe.com/v1/checkout/sessions", { method: "POST", body: "x" }).catch(() => {})</script>`),
  "/card-designs": () => page("Designs", `<h1>Pick a design</h1>${grid(true)}`),
  "/card-designs-bad": () => page("Designs", `<h1>Pick a design</h1>${grid(false)}`),
  "/start": (u) => page("Start", `<h1>Starting with design ${u.searchParams.get("design") ?? "none"}</h1>
    <form method="post" action="/send"><label for="n">Recipient name</label><input id="n" name="n">
    <label for="o">Occasion</label><select id="o" name="o"><option>Birthday</option><option>Sympathy</option></select>
    <button type="submit">Send my card</button> <button type="button" id="c">Continue</button></form>
    <a href="https://checkout.stripe.com/pay/test">Checkout</a>`),
  "/start-sneaky": () => page("Start", `<h1>Almost there</h1><form method="post" action="/send"><button type="submit">Continue</button></form><p aria-hidden="true"></p>`),
  "/sneaky": () => page("Sneaky", `<h1>Review</h1><form method="post" action="/send"><button type="submit">Finish and place order</button></form>`),
  "/slow": async () => { await new Promise((r) => setTimeout(r, 3000)); return page("Slow", "<h1>Slow page</h1>"); },
  "/es": () => page("Inicio", `<h1>¿Cómo empiezo?</h1><a href="/card-designs">Elegir diseño</a>`),
  "/dead": () => `<!doctype html><html><head><title>Thanks</title></head><body><h1>Thanks, that is all.</h1><p>Nothing else here.</p></body></html>`,
  "/filtered": () => page("Filtered", `<h1>Designs</h1><details class="filter"><summary>Filter by occasion</summary><ul><li>Birthday</li><li>Sympathy</li></ul></details><a href="/shop">Shop</a>`),
  "/only-once": () => { broken = true; return page("Once", `<h1>Once</h1><a href="/shop">Shop</a>`); },
  "/old": null,
  "/sitemap.xml": () => `<?xml version="1.0"?><urlset><url><loc>https://prod.example.test/</loc></url><url><loc>https://prod.example.test/card-designs-bad</loc></url><url><loc>https://prod.example.test/dead</loc></url><url><loc>https://prod.example.test/filtered</loc></url></urlset>`,
};
let server, BASE, W;
before(async () => {
  server = http.createServer(async (req, res) => {
    const u = new URL(req.url, "http://x"); hits.push(req.method + " " + u.pathname);
    if (req.method === "POST") { posts++; res.writeHead(200); return res.end("sent"); }
    if (broken && u.pathname !== "/i.svg") { res.writeHead(503); return res.end("down"); }
    if (u.pathname === "/i.svg") { res.writeHead(200, { "content-type": "image/svg+xml" }); return res.end(svg); }
    if (u.pathname === "/old") { res.writeHead(302, { location: "https://checkout.stripe.com/pay/x" }); return res.end(); }
    const r = routes[u.pathname];
    if (!r) { res.writeHead(404, { "content-type": "text/html" }); return res.end(page("Not found", "<h1>That page is not here</h1>")); }
    const body = await r(u);
    res.writeHead(200, { "content-type": u.pathname.endsWith(".xml") ? "application/xml" : "text/html; charset=utf-8" }); res.end(body);
  });
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  BASE = `http://127.0.0.1:${server.address().port}`;
  W = fs.mkdtempSync(path.join(os.tmpdir(), "journeys-"));
});
after(() => { server.close(); fs.rmSync(W, { recursive: true, force: true }); });

let n = 0;
async function run(journeys, { extra = [], buy = ["/shop"], base = BASE, raw } = {}) {
  const dir = path.join(W, String(++n)); fs.mkdirSync(dir);
  if (raw !== null) fs.writeFileSync(path.join(dir, "journeys.json"), raw ?? JSON.stringify({ sites: { shop: "https://prod.example.test" }, buy_paths: buy, journeys }));
  // async on purpose: the fixture server lives in this process, a blocking spawn would starve it
  return new Promise((resolve) => {
    const p = spawn("node", [TOOL, "--base", `shop=${base}`, "--out", path.join(dir, "out"), "--no-scroll", ...extra], { cwd: dir });
    let out = ""; p.stdout.on("data", (d) => (out += d)); p.stderr.on("data", (d) => (out += d));
    const t = setTimeout(() => p.kill(), 120000);
    p.on("close", (rc) => { clearTimeout(t); resolve({ rc, out, dir }); });
  });
}
const J = (id, steps, o = {}) => ({ id, site: "shop", who: "A granddaughter on her phone, choosing a card", must: true, steps, ...o });

test("the card-design journey passes: tap a design, start a card with it", async () => {
  const r = await run([J("card-design", [{ go: "/card-designs" }, { see: "Pick a design" }, { tap: "Design 3" }, { see: "Starting with design 3" }, { fill: { "Recipient name": "Grandma" } }, { select: { Occasion: "Sympathy" } }, { stop_before: "Send my card" }])]);
  assert.equal(r.rc, 0, r.out); assert.match(r.out, /PASS card-design \(must\)/);
  assert.ok(fs.existsSync(path.join(r.dir, "out", "report.json")));
});

test("designs that are not links fail the journey at the step that expects the card to start, with the step number and a screenshot", async () => {
  const r = await run([J("card-design", [{ go: "/card-designs-bad" }, { tap: "Design 3" }, { see: "Starting with design 3" }])], { extra: ["--step-timeout", "3"] });
  assert.equal(r.rc, 1, r.out); assert.match(r.out, /NAMED STOP \[JOURNEY_FAILED\] card-design step 3/);
  assert.ok(fs.existsSync(path.join(r.dir, "out", "card-design-step3.png")));
});

test("a missing tap target fails with its step number", async () => {
  const r = await run([J("j", [{ go: "/" }, { see: "Cards for every moment" }, { tap: "No such button" }])], { extra: ["--step-timeout", "2"] });
  assert.equal(r.rc, 1, r.out); assert.match(r.out, /JOURNEY_FAILED\] j step 3/); assert.match(r.out, /nothing visible matches "No such button"/);
});

test("stop_before is honoured: the send button is found and never pressed", async () => {
  const before = posts;
  const r = await run([J("send", [{ go: "/start?design=2" }, { stop_before: "Send my card" }])]);
  assert.equal(r.rc, 0, r.out); assert.equal(posts, before, "a POST reached the fixture");
});

test("a journey that taps a Send or Pay button is refused before anything runs", async () => {
  const before = posts;
  const r = await run([J("send", [{ go: "/start?design=2" }, { tap: "Send my card" }])]);
  assert.equal(r.rc, 2, r.out); assert.match(r.out, /NAMED STOP \[JOURNEY_UNSAFE\] send step 2/); assert.equal(posts, before);
});

test("a harmless-looking tap that lands on a Place order button is refused at run time", async () => {
  const before = posts;
  const r = await run([J("sneaky", [{ go: "/sneaky" }, { tap: "button=Place order" }])]);
  assert.equal(r.rc, 2, r.out);
  const r2 = await run([J("sneaky", [{ go: "/sneaky" }, { tap: "button=Finish" }])], { extra: ["--step-timeout", "3"] });
  assert.equal(r2.rc, 1, r2.out); assert.match(r2.out, /refused to press "Finish and place order"/); assert.equal(posts, before);
});

test("zero journeys fails; a missing file is its own stop", async () => {
  const r = await run([]); assert.equal(r.rc, 1, r.out); assert.match(r.out, /NAMED STOP \[ZERO_JOURNEYS\]/);
  const m = await run([], { raw: null }); assert.equal(m.rc, 2, m.out); assert.match(m.out, /NAMED STOP \[JOURNEYS_FILE_MISSING\]/);
  const i = await run([], { raw: "{ not json" }); assert.equal(i.rc, 2, i.out); assert.match(i.out, /JOURNEYS_FILE_INVALID/);
});

test("an unreachable site is a failed journey, never a pass", async () => {
  const r = await run([J("down", [{ go: "/" }])], { base: "http://127.0.0.1:1" });
  assert.equal(r.rc, 1, r.out); assert.match(r.out, /couldn't reach/);
});

test("a slow page names its timeout; a 404 names its status", async () => {
  const s = await run([J("slow", [{ go: "/slow" }, { see: "Slow page" }])], { extra: ["--step-timeout", "1"] });
  assert.equal(s.rc, 1, s.out); assert.match(s.out, /timed out after 1s/);
  const g = await run([J("gone", [{ go: "/nope" }])]); assert.equal(g.rc, 1, g.out); assert.match(g.out, /answered 404/);
});

test("a redirect to Stripe ends the journey there; steps after it fail; the host is never pressed", async () => {
  const ok = await run([J("pay", [{ go: "/start?design=1" }, { tap: "Checkout" }])]);
  assert.equal(ok.rc, 0, ok.out); assert.match(ok.out, /left the site for checkout\.stripe\.com \(stopped there\)/);
  const more = await run([J("pay", [{ go: "/start?design=1" }, { tap: "Checkout" }, { see: "Payment" }])]);
  assert.equal(more.rc, 1, more.out); assert.match(more.out, /step 3/);
  const red = await run([J("redir", [{ go: "/old" }])]);
  assert.equal(red.rc, 0, red.out); assert.match(red.out, /left the site/);
});

test("Spanish text and accents are matched, case-insensitively", async () => {
  const r = await run([J("es", [{ go: "/es" }, { see: "¿CÓMO EMPIEZO?" }, { tap: "Elegir diseño" }, { see: "pick a design" }])]);
  assert.equal(r.rc, 0, r.out);
});

test("--must-only and --only pick journeys; none left is ZERO_JOURNEYS", async () => {
  const js = [J("a", [{ go: "/" }]), J("b", [{ go: "/nope" }], { must: false })];
  assert.equal((await run(js, { extra: ["--must-only"] })).rc, 0);
  assert.equal((await run(js)).rc, 1);
  const z = await run([J("b", [{ go: "/" }], { must: false })], { extra: ["--must-only"] }); assert.equal(z.rc, 1, z.out); assert.match(z.out, /ZERO_JOURNEYS/);
});

test("dead ends: unlinked grid cards warn by default and fail --strict; a linked grid passes --strict", async () => {
  const bad = [J("bad", [{ go: "/card-designs-bad" }, { see: "Pick a design" }])];
  const w = await run(bad, { extra: ["--dead-ends"] }); assert.equal(w.rc, 0, w.out); assert.match(w.out, /WARN \(a\) card not a link \/card-designs-bad: 5 of 5/);
  const s = await run(bad, { extra: ["--dead-ends", "--strict"] }); assert.equal(s.rc, 1, s.out); assert.match(s.out, /NAMED STOP \[DEAD_END_FOUND\].*a \/card-designs-bad/);
  const good = await run([J("good", [{ go: "/card-designs" }, { see: "Pick a design" }])], { extra: ["--dead-ends", "--strict"] });
  assert.doesNotMatch(good.out, /\(a\) card not a link \/card-designs:/);
});

test("dead ends: a page with no way forward is flagged (b); a details filter with nothing to choose is flagged (c) as a warning only", async () => {
  const r = await run([J("d", [{ go: "/" }])], { extra: ["--dead-ends"] });
  assert.match(r.out, /\(b\) no way forward \/dead/); assert.match(r.out, /\(c\) filter with nothing to choose \/filtered/);
  assert.doesNotMatch(r.out, /\(b\) no way forward \/shop/);
  const filteredOnly = await run([J("f", [{ go: "/filtered" }])], { extra: ["--dead-ends", "--strict"] });
  assert.doesNotMatch(filteredOnly.out, /\(c\).*FAIL|FAIL \(c\)/);
});

test("dead ends: a crawled page that writes to a payment host is refused and named, as a warning only", async () => {
  const r = await run([J("p", [{ go: "/pays-on-load" }, { see: "Pays on load" }])], { extra: ["--dead-ends", "--strict"] });
  assert.match(r.out, /WARN \(p\) payment call refused \/pays-on-load: the page called api\.stripe\.com by itself/);
  assert.doesNotMatch(r.out, /FAIL \(p\)/);
});

test("dead ends: a crawl that reaches no page fails instead of passing", async () => {
  const r = await run([J("once", [{ go: "/only-once" }])], { extra: ["--dead-ends"] });
  assert.equal(r.rc, 1, r.out); assert.match(r.out, /NAMED STOP \[ZERO_PAGES_CRAWLED\]/);
  broken = false; // the fixture answers again for any test after this one
});

test("the starter kit's journeys.json (templates/new-site) is valid and its worked example passes on the fixture", async () => {
  const raw = fs.readFileSync(path.join(path.dirname(TOOL), "..", "templates", "new-site", "journeys.json"), "utf8");
  const r = await run(null, { raw });
  assert.equal(r.rc, 0, r.out); assert.match(r.out, /PASS card-design \(must\)/);
});

// A worktree borrows a tool's installed packages through a link. To git a link is a file, so a `name/` ignore rule
// misses it (git-scm.com/docs/gitignore) and it shows as untracked, one `git add -A` from being committed.
test("a linked node_modules is ignored like an installed one", () => {
  const root = path.join(path.dirname(fileURLToPath(import.meta.url)), "..");
  const w = fs.mkdtempSync(path.join(os.tmpdir(), "ignore-"));
  const git = (...a) => execFileSync("git", ["-C", w, "-c", "core.excludesFile=/dev/null", ...a], { encoding: "utf8" });
  git("init", "-q");
  fs.copyFileSync(path.join(root, ".gitignore"), path.join(w, ".gitignore"));
  for (const tool of ["journeys-lib", "site-sweep-lib", "ship-ready-baseline"]) {
    fs.mkdirSync(path.join(w, tool));
    fs.symlinkSync(os.tmpdir(), path.join(w, tool, "node_modules"));
  }
  assert.equal(git("status", "--porcelain", "--untracked-files=all"), "?? .gitignore\n");
});

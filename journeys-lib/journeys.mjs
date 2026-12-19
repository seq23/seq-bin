#!/usr/bin/env node
// journeys: walks the customer journeys in a repo's journeys.json in a real browser, and (with --dead-ends)
// looks for pages a customer cannot get out of. Docs: journeys-lib/README.md.
//
// WHY (19 Dec 2026, the card-designs miss): a 100-design library went live and the designs were not links;
// nothing stated what a customer must be able to do end to end, so nothing walked it. A journey is the
// customer's taps, written down once; this walks them on every PR.
//
// RULE 0: zero journeys, zero pages crawled, an unreachable site, a missing step target are all FAILS, never
// "nothing to check". The walker NEVER presses a pay or send button: a journey ends at `stop_before`.
//
// Exit 0 all pass | 1 a journey failed, zero journeys, a strict dead end, zero pages crawled | 2 file missing,
// invalid or unsafe, bad usage.
import { chromium } from "playwright";
import fs from "node:fs";
import path from "node:path";

const STOP = (code, msg, rc) => { console.log(`NAMED STOP [${code}] ${msg}`); process.exit(rc); };

// ---- arguments ---------------------------------------------------------------------------------
const args = process.argv.slice(2);
const opt = { file: "journeys.json", out: "journeys-out", bases: {}, only: [], deadEnds: false, strict: false, mustOnly: false, stepSecs: 15, journeySecs: 120, cap: 200 };
for (let i = 0; i < args.length; i++) {
  const a = args[i], next = () => args[++i];
  if (a === "--file") opt.file = next();
  else if (a === "--out") opt.out = next();
  else if (a === "--base") { const v = next() || ""; const k = v.indexOf("="); if (k < 1) STOP("USAGE", "--base needs <site>=<url>", 2); opt.bases[v.slice(0, k)] = v.slice(k + 1); }
  else if (a === "--only") opt.only.push(next());
  else if (a === "--dead-ends") opt.deadEnds = true;
  else if (a === "--strict") opt.strict = true;
  else if (a === "--must-only") opt.mustOnly = true;
  else if (a === "--step-timeout") opt.stepSecs = Number(next());
  else if (a === "--journey-timeout") opt.journeySecs = Number(next());
  else if (a === "--cap") opt.cap = Number(next());
  else if (a === "-h" || a === "--help") { console.log("journeys [--file journeys.json] [--base <site>=<url>]... [--only <id>]... [--must-only] [--dead-ends [--strict]] [--out dir] [--step-timeout s] [--journey-timeout s] [--cap n]"); process.exit(0); }
  else STOP("USAGE", `unknown option ${a}`, 2);
}
for (const [k, v] of [["step-timeout", opt.stepSecs], ["journey-timeout", opt.journeySecs], ["cap", opt.cap]]) if (!(v > 0)) STOP("USAGE", `--${k} must be a number above 0`, 2);

// ---- the file ---------------------------------------------------------------------------------
// What a pay or send button says. A SAFETY stop, not a reading of meaning: it only ever refuses to press.
const PAY_RE = /\b(pay|pay now|place (?:your |my )?order|order now|buy now|purchase|send|submit (?:order|payment)|confirm (?:order|payment)|complete (?:order|purchase)|donate|subscribe|pagar|enviar|comprar|suscribir(?:se)?|realizar pedido)\b/i;
const ROLES = ["button", "link", "tab", "menuitem", "checkbox", "radio", "heading", "option", "switch"];
const STEP_KEYS = ["go", "tap", "see", "fill", "select", "stop_before"];

if (!fs.existsSync(opt.file)) STOP("JOURNEYS_FILE_MISSING", `${opt.file} not found in ${process.cwd()}. Start from templates/new-site/journeys.json in seq-bin.`, 2);
let spec;
try { spec = JSON.parse(fs.readFileSync(opt.file, "utf8")); } catch (e) { STOP("JOURNEYS_FILE_INVALID", `${opt.file} is not JSON: ${e.message}`, 2); }
const bad = (m) => STOP("JOURNEYS_FILE_INVALID", `${opt.file}: ${m}`, 2);
if (!spec || typeof spec !== "object" || Array.isArray(spec)) bad("the top level must be an object");
if (!spec.sites || typeof spec.sites !== "object" || !Object.keys(spec.sites).length) bad('"sites" must name at least one site and its base url');
if (!Array.isArray(spec.journeys)) bad('"journeys" must be a list');
if (spec.journeys.length === 0) STOP("ZERO_JOURNEYS", `${opt.file} lists no journeys. A site with no customer journeys is a site nobody has said what a customer must be able to do on.`, 1);
const buyPaths = spec.buy_paths ?? [];
if (!Array.isArray(buyPaths) || buyPaths.some((p) => typeof p !== "string" || !p.startsWith("/"))) bad('"buy_paths" must be a list of paths starting with /');
const seen = new Set();
spec.journeys.forEach((j, n) => {
  const at = `journey #${n + 1}${j && j.id ? ` (${j.id})` : ""}`;
  if (!j || typeof j.id !== "string" || !j.id) bad(`${at}: "id" is required`);
  if (seen.has(j.id)) bad(`${at}: duplicate id`); seen.add(j.id);
  if (!(j.site in spec.sites)) bad(`${at}: site "${j.site}" is not in "sites"`);
  if (typeof j.who !== "string" || !j.who.trim()) bad(`${at}: "who" must say which customer, in which moment`);
  if (typeof j.must !== "boolean") bad(`${at}: "must" must be true or false`);
  if (!Array.isArray(j.steps) || !j.steps.length) bad(`${at}: "steps" must be a non-empty list`);
  j.steps.forEach((s, i) => {
    const keys = s && typeof s === "object" ? Object.keys(s) : [];
    if (keys.length !== 1 || !STEP_KEYS.includes(keys[0])) bad(`${at} step ${i + 1}: one of ${STEP_KEYS.join(", ")} per step`);
    const k = keys[0], v = s[k];
    if (["fill", "select"].includes(k)) { if (!v || typeof v !== "object" || !Object.keys(v).length) bad(`${at} step ${i + 1}: "${k}" needs {"<label>": "<value>"}`); }
    else if (typeof v !== "string" || !v) bad(`${at} step ${i + 1}: "${k}" needs text`);
    if (k === "stop_before" && i !== j.steps.length - 1) bad(`${at} step ${i + 1}: stop_before must be the last step`);
    if (k === "tap" && PAY_RE.test(v)) STOP("JOURNEY_UNSAFE", `${j.id} step ${i + 1}: tap "${v}" would pay or send. The walker never presses it: end the journey with {"stop_before": "${v}"}.`, 2);
  });
});

// ---- bases -------------------------------------------------------------------------------------
const baseOf = {};
for (const [name, def] of Object.entries(spec.sites)) baseOf[name] = (opt.bases[name] || def).replace(/\/+$/, "");
for (const name of Object.keys(opt.bases)) if (!(name in spec.sites)) STOP("USAGE", `--base ${name}=… names a site that is not in ${opt.file}`, 2);
for (const [n, u] of Object.entries(baseOf)) { try { new URL(u); } catch { bad(`site "${n}": "${u}" is not a url`); } }
const hostOf = (u) => new URL(u).host;
const allowedHosts = new Set(Object.values(baseOf).map(hostOf));
const PAYMENT_HOSTS = /(^|\.)(stripe\.com|paypal\.com|squareup\.com|braintreegateway\.com|checkout\.com|gumroad\.com)$/i;

// ---- helpers -----------------------------------------------------------------------------------
const norm = (s) => String(s).normalize("NFC").replace(/\s+/g, " ").trim().toLocaleLowerCase();
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const slug = (s) => s.replace(/[^a-z0-9]+/gi, "-").replace(/^-|-$/g, "").slice(0, 60);
class StepFail extends Error {}
fs.mkdirSync(opt.out, { recursive: true });

async function settle(page, ms) { await page.waitForLoadState("load", { timeout: ms }).catch(() => {}); await page.waitForLoadState("networkidle", { timeout: 1500 }).catch(() => {}); }

// Poll for the first visible match among `tries` (each a function returning a locator), earlier tries win.
async function findVisible(tries, ms, label) {
  const t0 = Date.now();
  while (Date.now() - t0 < ms) {
    for (let k = 0; k < tries.length; k++) {
      if (k > 0 && Date.now() - t0 < 1200) continue; // give the interactive match a head start over the plain-text match
      const l = tries[k]().filter({ visible: true });
      if ((await l.count().catch(() => 0)) > 0) return l.first();
    }
    await sleep(150);
  }
  throw new StepFail(`timed out after ${ms / 1000}s: nothing visible matches ${label}`);
}

async function runStep(page, ctx, step, ms) {
  const [kind] = Object.keys(step), v = step[kind];
  if (kind === "go") {
    const url = ctx.base + (v.startsWith("/") ? v : "/" + v);
    ctx.navStatus = 0;
    let resp;
    try { resp = await page.goto(url, { waitUntil: "load", timeout: ms }); }
    catch (e) {
      if (ctx.leftSite) return;
      throw new StepFail(/Timeout/.test(e.message) ? `timed out after ${ms / 1000}s loading ${url}` : `couldn't reach ${url}: ${e.message.split("\n")[0]}`);
    }
    if (!resp) throw new StepFail(`couldn't reach ${url}: no response`);
    if (resp.status() >= 400) throw new StepFail(`${url} answered ${resp.status()}`);
  } else if (kind === "tap") {
    const m = /^([a-z]+)=(.+)$/.exec(v);
    let loc;
    if (m && ROLES.includes(m[1])) loc = await findVisible([() => page.getByRole(m[1], { name: m[2] })], ms, `${m[1]} "${m[2]}"`);
    else loc = await findVisible([
      () => page.getByRole("link", { name: v }).or(page.getByRole("button", { name: v })).or(page.getByRole("tab", { name: v })).or(page.getByRole("radio", { name: v })).or(page.getByRole("checkbox", { name: v })),
      () => page.getByText(v),
    ], ms, `"${v}"`);
    const label = await loc.evaluate((el) => [el.innerText, el.value, el.getAttribute("aria-label"), el.getAttribute("title")].filter(Boolean).join(" | ").trim());
    if (PAY_RE.test(label)) throw new StepFail(`refused to press "${label}": it pays or sends. End the journey with stop_before.`);
    ctx.navStatus = 0;
    try { await loc.click({ timeout: ms }); } catch (e) { if (!ctx.leftSite) throw new StepFail(`couldn't press "${v}": ${e.message.split("\n")[0]}`); }
    if (!ctx.leftSite) await settle(page, ms);
    if (ctx.navStatus >= 400) throw new StepFail(`pressing "${v}" led to a page that answered ${ctx.navStatus}`);
  } else if (kind === "see") {
    const want = norm(v);
    try { await page.waitForFunction((w) => document.body && document.body.innerText.normalize("NFC").replace(/\s+/g, " ").toLocaleLowerCase().includes(w), want, { timeout: ms }); }
    catch { throw new StepFail(`timed out after ${ms / 1000}s: the page never showed "${v}" (on ${ctx.leftSite ? ctx.leftSite : new URL(page.url()).pathname})`); }
  } else if (kind === "fill") {
    for (const [label, value] of Object.entries(v)) {
      const loc = await findVisible([() => page.getByLabel(label), () => page.getByPlaceholder(label), () => page.getByRole("textbox", { name: label })], ms, `a field labelled "${label}"`);
      await loc.fill(String(value), { timeout: ms }).catch((e) => { throw new StepFail(`couldn't fill "${label}": ${e.message.split("\n")[0]}`); });
    }
  } else if (kind === "select") {
    for (const [label, option] of Object.entries(v)) {
      const loc = await findVisible([() => page.getByLabel(label)], ms, `a choice labelled "${label}"`);
      await loc.selectOption({ label: String(option) }, { timeout: ms }).catch(() => loc.selectOption(String(option), { timeout: ms })).catch((e) => { throw new StepFail(`couldn't choose "${option}" in "${label}": ${e.message.split("\n")[0]}`); });
    }
  } else if (kind === "stop_before") {
    const loc = await findVisible([
      () => page.getByRole("button", { name: v }).or(page.getByRole("link", { name: v })).or(page.locator(`input[type=submit][value*="${v.replace(/"/g, '\\"')}" i]`)),
      () => page.getByText(v),
    ], ms, `the button "${v}"`);
    if (await loc.isDisabled().catch(() => false)) throw new StepFail(`the button "${v}" is there but disabled: a customer could not press it`);
    // not pressed, on purpose
  }
}

async function walk(browser, journey) {
  const base = baseOf[journey.site];
  const desktop = journey.viewport === "desktop";
  const context = await browser.newContext({ viewport: desktop ? { width: 1280, height: 800 } : { width: 390, height: 844 }, isMobile: !desktop, hasTouch: !desktop, ignoreHTTPSErrors: false });
  const ctx = { base, leftSite: null, navStatus: 0, visited: [], endUrl: null };
  await context.route("**/*", (route) => {
    const req = route.request();
    let u; try { u = new URL(req.url()); } catch { return route.continue(); }
    if (req.method() !== "GET" && req.method() !== "HEAD" && PAYMENT_HOSTS.test(u.hostname)) return route.abort(); // belt and braces: never a payment call
    if (req.isNavigationRequest() && !allowedHosts.has(u.host) && u.protocol.startsWith("http")) { ctx.leftSite = u.host; return route.abort(); } // stop at Stripe or any other host: no page of it is loaded or pressed
    return route.continue();
  });
  const page = await context.newPage();
  page.on("response", (r) => { try { if (r.request().isNavigationRequest() && r.request().frame() === page.mainFrame()) ctx.navStatus = r.status(); } catch {} });
  const ms = opt.stepSecs * 1000, t0 = Date.now();
  const result = { id: journey.id, site: journey.site, who: journey.who, must: journey.must, steps: journey.steps.length, status: "pass" };
  for (let i = 0; i < journey.steps.length; i++) {
    const step = journey.steps[i], [kind] = Object.keys(step);
    try {
      if (Date.now() - t0 > opt.journeySecs * 1000) throw new StepFail(`the journey ran past ${opt.journeySecs}s in total`);
      if (ctx.leftSite && kind !== "stop_before") throw new StepFail(`the journey left the site for ${ctx.leftSite} before this step; end it there (the walker stops at another host)`);
      await runStep(page, ctx, step, ms);
      if (!ctx.leftSite) {
        const u = page.url();
        if (u.startsWith("http") && !allowedHosts.has(new URL(u).host)) { ctx.leftSite = new URL(u).host; await page.goto("about:blank").catch(() => {}); } // a server redirect the route did not see
        else if (u.startsWith("http")) ctx.visited.push(u);
      }
    } catch (e) {
      const shot = path.join(opt.out, `${slug(journey.id)}-step${i + 1}.png`);
      await page.screenshot({ path: shot }).catch(() => {});
      Object.assign(result, { status: "fail", failedStep: i + 1, step: `${kind} ${JSON.stringify(step[kind])}`, error: e instanceof StepFail ? e.message : `unexpected: ${e.message.split("\n")[0]}`, screenshot: shot });
      break;
    }
  }
  if (result.status === "pass") { result.end = ctx.leftSite ? `left the site for ${ctx.leftSite} (stopped there)` : new URL(page.url()).pathname; ctx.endUrl = ctx.leftSite ? null : page.url(); }
  await context.close();
  return { result, visited: ctx.visited, endUrl: ctx.endUrl };
}

// ---- dead ends ---------------------------------------------------------------------------------
async function sitemapUrls(name) {
  const base = baseOf[name], out = [], seenMaps = new Set();
  const take = async (u, depth) => {
    if (seenMaps.has(u) || seenMaps.size > 12) return; seenMaps.add(u);
    let xml; try { const r = await fetch(u, { signal: AbortSignal.timeout(10000) }); if (!r.ok) return; xml = await r.text(); } catch { return; }
    const locs = [...xml.matchAll(/<loc>\s*([^<\s]+)\s*<\/loc>/g)].map((m) => m[1].replace(/&amp;/g, "&"));
    for (const loc of locs) {
      if (/<sitemap[\s>]/.test(xml) && depth < 1 && /\.xml(\?|$)/.test(loc)) { await take(rewrite(loc), depth + 1); continue; }
      out.push(rewrite(loc));
    }
  };
  const defHost = hostOf(spec.sites[name]);
  function rewrite(loc) { try { const u = new URL(loc); if (u.host === defHost || u.host === hostOf(base)) return base + u.pathname + u.search; return loc; } catch { return loc; } }
  await take(base + "/sitemap.xml", 0);
  return out.filter((u) => { try { return hostOf(u) === hostOf(base); } catch { return false; } });
}

const inPage = () => {
  const ok = (el) => { const r = el.getBoundingClientRect(), cs = getComputedStyle(el); return r.width > 0 && r.height > 0 && cs.visibility !== "hidden" && cs.display !== "none"; };
  const ACT = 'a[href],button,[role=link],[role=button],[onclick],input,select,label[for]';
  const actionable = (el) => !!(el.closest(ACT) || el.querySelector(ACT));
  const bigVisual = (el) => [...(el.matches("img,picture,svg,canvas,video") ? [el] : []), ...el.querySelectorAll("img,svg,canvas,video")].some((v) => { const r = v.getBoundingClientRect(); return r.width >= 60 && r.height >= 60; });
  const grids = [], flagged = [];
  for (const p of document.querySelectorAll("body *")) {
    if (p.closest("[data-journeys-ignore]") || flagged.some((f) => f.contains(p)) || p.children.length < 4 || !ok(p)) continue;
    const groups = new Map();
    for (const c of p.children) { const sig = c.tagName + "." + [...c.classList].sort().join("."); (groups.get(sig) || groups.set(sig, []).get(sig)).push(c); }
    for (const items of groups.values()) {
      const cards = items.filter((c) => ok(c) && bigVisual(c));
      if (cards.length < 4) continue;
      const dead = cards.filter((c) => !actionable(c));
      if (dead.length / cards.length >= 0.5) {
        flagged.push(p);
        grids.push({ cards: cards.length, dead: dead.length, sample: dead.slice(0, 3).map((c) => (c.innerText || c.querySelector("img")?.alt || c.tagName).trim().replace(/\s+/g, " ").slice(0, 50)) });
        break;
      }
    }
  }
  const links = [...document.querySelectorAll("a[href]")].map((a) => a.href);
  const action = [...document.querySelectorAll('button,input[type=submit],[role=button]')].some((b) => !b.disabled && ok(b));
  const FILTER = /filter|sort|refine|categor|occasion|style|theme|type|filtrar|ordenar/i;
  const filters = [...document.querySelectorAll("details")].filter((d) => {
    const s = d.querySelector("summary"); if (!s || !ok(d)) return false;
    const words = s.innerText + " " + d.id + " " + d.className;
    if (!FILTER.test(words)) return false;
    return !d.querySelector("input,select,textarea,button,a[href],[role=checkbox],[role=radio],[role=option],[role=button],[role=link]") && (d.textContent || "").trim().length > s.textContent.trim().length;
  }).map((d) => d.querySelector("summary").innerText.trim().slice(0, 40));
  return { grids, links, action, filters };
};

async function crawl(browser, journeyVisits, ends) {
  const urls = []; const add = (u) => { try { const x = new URL(u); x.hash = ""; const k = x.toString(); if (!urls.includes(k) && allowedHosts.has(x.host)) urls.push(k); } catch {} };
  for (const name of Object.keys(baseOf)) add(baseOf[name] + "/");
  journeyVisits.forEach(add);
  for (const name of Object.keys(baseOf)) (await sitemapUrls(name)).forEach(add);
  const list = urls.slice(0, opt.cap), over = urls.length - list.length;
  const targets = new Set([...buyPaths, ...spec.journeys.flatMap((j) => j.steps.filter((s) => s.go).map((s) => (s.go.startsWith("/") ? s.go : "/" + s.go).split(/[?#]/)[0]))].map((p) => p.replace(/\/+$/, "") || "/"));
  const endPaths = new Set(ends.map((u) => new URL(u).pathname.replace(/\/+$/, "") || "/"));
  const pathOf = (u) => new URL(u).pathname.replace(/\/+$/, "") || "/";
  const isBuy = (p) => buyPaths.some((b) => p === b.replace(/\/+$/, "") || p.startsWith(b.replace(/\/+$/, "") + "/"));
  const context = await browser.newContext({ viewport: { width: 390, height: 844 }, isMobile: true, hasTouch: true });
  await context.route("**/*", (route) => { const r = route.request(); try { if (r.isNavigationRequest() && !allowedHosts.has(new URL(r.url()).host)) return route.abort(); } catch {} return route.continue(); });
  const findings = [], unreachable = []; let crawled = 0;
  for (const url of list) {
    const page = await context.newPage();
    try {
      const resp = await page.goto(url, { waitUntil: "load", timeout: opt.stepSecs * 1000 });
      if (!resp || resp.status() >= 400) { unreachable.push(`${pathOf(url)} (${resp ? resp.status() : "no answer"})`); continue; }
      await page.waitForLoadState("networkidle", { timeout: 1500 }).catch(() => {});
      await page.evaluate(async () => { for (let y = 0, n = 0; y < document.body.scrollHeight && n < 60; y += innerHeight, n++) { scrollTo(0, y); await new Promise((r) => setTimeout(r, 60)); } scrollTo(0, 0); });
      await sleep(200);
      const f = await page.evaluate(inPage); crawled++;
      const p = pathOf(url);
      for (const g of f.grids) findings.push({ kind: "a", page: p, text: `${g.dead} of ${g.cards} item cards are not inside a link or button (e.g. ${g.sample.map((s) => `"${s}"`).join(", ")})` });
      const toTarget = f.links.some((l) => { try { const u = new URL(l); if (!allowedHosts.has(u.host)) return false; const lp = pathOf(l); return lp !== p && [...targets].some((t) => t !== "/" && (lp === t || lp.startsWith(t + "/"))); } catch { return false; } });
      if (!toTarget && !f.action && !isBuy(p) && !endPaths.has(p) && !targets.has(p)) findings.push({ kind: "b", page: p, text: "no link or button toward a buy path or a journey's next page" });
      for (const s of f.filters) findings.push({ kind: "c", page: p, text: `the filter "${s}" is a details/summary holding text only, with no checkbox, select or link to choose with` });
    } catch (e) { unreachable.push(`${pathOf(url)} (${/Timeout/.test(e.message) ? "timed out" : "unreachable"})`); }
    finally { await page.close().catch(() => {}); }
  }
  await context.close();
  return { findings, unreachable, crawled, listed: list.length, over };
}

// ---- run ---------------------------------------------------------------------------------------
let chosen = spec.journeys;
if (opt.mustOnly) chosen = chosen.filter((j) => j.must);
if (opt.only.length) { const miss = opt.only.filter((id) => !spec.journeys.some((j) => j.id === id)); if (miss.length) STOP("USAGE", `--only names a journey that is not in ${opt.file}: ${miss.join(", ")}`, 2); chosen = chosen.filter((j) => opt.only.includes(j.id)); }
if (!chosen.length) STOP("ZERO_JOURNEYS", `no journey left to walk after --must-only / --only; ${opt.file} holds ${spec.journeys.length}.`, 1);

const browser = await chromium.launch();
const results = [], visited = [], ends = [];
try {
  for (const j of chosen) { const r = await walk(browser, j); results.push(r.result); visited.push(...r.visited); if (r.endUrl) ends.push(r.endUrl); }
  let dead = null;
  if (opt.deadEnds) dead = await crawl(browser, visited, ends);

  const failed = results.filter((r) => r.status === "fail");
  const lines = [`journeys: ${results.length - failed.length} passed, ${failed.length} failed of ${results.length} (${results.filter((r) => r.must).length} must-have)`];
  for (const r of results) lines.push(r.status === "pass" ? `  PASS ${r.id}${r.must ? " (must)" : ""}: ends ${r.end}` : `  FAIL ${r.id}${r.must ? " (must)" : ""} step ${r.failedStep} ${r.step}: ${r.error} [shot ${r.screenshot}]`);
  const strictFails = dead ? dead.findings.filter((f) => f.kind === "a" || f.kind === "b") : [];
  if (dead) {
    lines.push(`dead ends: ${dead.crawled} pages crawled${dead.over > 0 ? ` (cap ${opt.cap}, ${dead.over} not crawled)` : ""}, ${dead.findings.length} finding(s)${opt.strict ? " (strict: a and b fail)" : " (warnings; --strict fails a and b)"}`);
    const label = { a: "(a) card not a link", b: "(b) no way forward", c: "(c) filter with nothing to choose" };
    for (const f of dead.findings) lines.push(`  ${opt.strict && f.kind !== "c" ? "FAIL" : "WARN"} ${label[f.kind]} ${f.page}: ${f.text}`);
    for (const u of dead.unreachable) lines.push(`  WARN page did not load: ${u}`);
  }
  fs.writeFileSync(path.join(opt.out, "report.json"), JSON.stringify({ at: new Date().toISOString(), bases: baseOf, results, dead }, null, 2));
  fs.writeFileSync(path.join(opt.out, "report.md"), lines.join("\n") + "\n");
  console.log(lines.join("\n"));

  if (failed.length) STOP("JOURNEY_FAILED", failed.map((r) => `${r.id} step ${r.failedStep}`).join("; ") + ` (report ${path.join(opt.out, "report.md")})`, 1);
  if (dead && dead.crawled === 0) STOP("ZERO_PAGES_CRAWLED", `the dead-end check reached no page (${dead.unreachable.join(", ") || "none listed"}). A check that looked at nothing is not a pass.`, 1);
  if (dead && opt.strict && strictFails.length) STOP("DEAD_END_FOUND", `${strictFails.length} dead end(s): ${strictFails.map((f) => `${f.kind} ${f.page}`).join("; ")}`, 1);
  console.log("OK all journeys pass");
} finally { await browser.close(); }

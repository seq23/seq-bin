// scroll-check: the SCROLL_JUMP check, run on every page a journey reaches (her words 23 Dec 2026: "make the scroll check a
// rule for every walk"). Born from the pitch.joinwestpeek.com blip: a founder on an iPhone scrolled and the page jumped, and
// a walk that never scrolled had passed it. Spec: ~/Work/tasks/walk-scroll-standard.md.
//
// One run = one page, one browser, one viewport: load, wait for fonts and network idle, scroll down in steps of ~70% of the
// viewport height with a 250 ms pause, then back up once, with a screenshot per step and a video. FAIL on: layout shift
// above 0.1 (0.05-0.1 warns), a scroll position that is not where the step should have put it, a page height that moves,
// a fixed/sticky element that covers an input, primary button or footer link at EVERY scroll position or changes height,
// a footer that is cut off, covered or too small to tap. WebKit has no layout-shift entries: its layout check is the
// position, height and covering checks, and the report says so.
import fs from "node:fs";
import path from "node:path";
import { guardContext } from "./guard.mjs";
import { screenshot } from "./walk-watch.mjs";

export const LIMITS = { clsFail: 0.1, clsWarn: 0.05, jumpPx: 24, heightPx: 8, pageHeightPx: 24, tapPx: 44, tapWarnPx: 33, stepFraction: 0.7, pauseMs: 250, lateMs: 1000, settleMs: 8000, walkMs: 300000, stuckSteps: 10 };
export const VIEWPORTS = {
  phone: { width: 390, height: 844, touch: true, full: true },
  tablet: { width: 820, height: 1180, touch: true, full: true },
  desktop: { width: 1440, height: 900, touch: false, full: true },
  small: { width: 320, height: 640, touch: true, full: false }, // first screen only
};

// 0.05 to 0.1 only warns (the 25% margin rule); above 0.1 fails.
export function judgeCls(sum) {
  if (!(sum >= 0)) return "unknown";
  if (sum > LIMITS.clsFail) return "fail";
  if (sum >= LIMITS.clsWarn) return "warn";
  return "pass";
}
export const pageSlug = (u) => { try { const p = new URL(u).pathname.replace(/^\/+|\/+$/g, ""); return (p || "home").replace(/[^a-z0-9]+/gi, "-").replace(/^-|-$/g, "").slice(0, 50) || "home"; } catch { return "page"; } };

export const CLS_INIT = () => {
  window.__cls = { sum: 0, ok: false };
  // the furthest the page was ever scrolled (each way) since the last reset: a page that bounces back is still proof the gesture worked
  window.__reach = { hi: 0, lo: 0, down: 0, up: 0 };
  addEventListener("scroll", () => { const y = scrollY, r = window.__reach; if (y > r.hi) r.hi = y; if (y < r.lo) r.lo = y; r.down = Math.max(r.down, r.hi - y); r.up = Math.max(r.up, y - r.lo); }, { passive: true, capture: true });
  try {
    if (PerformanceObserver.supportedEntryTypes?.includes("layout-shift")) {
      window.__cls.ok = true;
      new PerformanceObserver((l) => { for (const e of l.getEntries()) if (!e.hadRecentInput) window.__cls.sum += e.value; }).observe({ type: "layout-shift", buffered: true });
    }
  } catch {}
};

// Runs in the page. Returns where we are, how tall the page is, and every fixed / pinned-sticky element's box.
const PROBE = () => {
  const vw = innerWidth, vh = innerHeight, y = scrollY;
  const root = document.documentElement;
  const maxY = Math.max(0, Math.max(root.scrollHeight, document.body ? document.body.scrollHeight : 0) - vh);
  const vis = (el, r, cs) => r.width > 0 && r.height > 0 && cs.display !== "none" && cs.visibility !== "hidden" && Number(cs.opacity) > 0;
  const pins = [];
  let n = 0;
  for (const el of document.querySelectorAll("body *")) {
    const cs = getComputedStyle(el);
    if (cs.position !== "fixed" && cs.position !== "sticky") continue;
    const r = el.getBoundingClientRect();
    if (!vis(el, r, cs)) continue;
    if (r.bottom <= 0 || r.top >= vh || r.right <= 0 || r.left >= vw) continue;
    if (cs.position === "sticky") { // only while it is stuck (pinned to its edge), otherwise it is just part of the page
      const t = parseFloat(cs.top), b = parseFloat(cs.bottom);
      const stuck = (!isNaN(t) && Math.abs(r.top - t) <= 1 && y > 0) || (!isNaN(b) && Math.abs(vh - r.bottom - b) <= 1 && y < maxY);
      if (!stuck) continue;
    }
    if (!el.dataset.jrId) el.dataset.jrId = "jr" + Math.random().toString(36).slice(2, 8);
    const name = (el.tagName.toLowerCase() + (el.id ? "#" + el.id : "") + (typeof el.className === "string" && el.className ? "." + el.className.trim().split(/\s+/)[0] : "")).slice(0, 50);
    pins.push({ id: el.dataset.jrId, name, kind: cs.position, l: r.left, t: r.top, r: r.right, b: r.bottom, h: r.height });
    if (++n > 20) break;
  }
  return { y, maxY, vw, vh, pageH: root.scrollHeight, pins, cls: window.__cls || { sum: 0, ok: false } };
};

// Runs in the page, given the pins seen during the scroll. Targets: inputs, buttons, footer links.
const TARGETS = ({ pins, phoneLike, footerOnly, firstScreen }) => {
  const vw = innerWidth, vh = innerHeight, y0 = scrollY;
  const root = document.documentElement;
  const maxY = Math.max(0, Math.max(root.scrollHeight, document.body ? document.body.scrollHeight : 0) - vh);
  const inPinned = (el) => { for (let e = el; e && e !== document.body; e = e.parentElement) { const p = getComputedStyle(e).position; if (p === "fixed" || p === "sticky") return true; } return false; };
  // A closed <details> still gives its contents a box in WebKit, so checkVisibility is asked too: nobody can see or press them.
  const visible = (el) => { const r = el.getBoundingClientRect(), cs = getComputedStyle(el); return (!el.checkVisibility || el.checkVisibility()) && r.width > 0 && r.height > 0 && cs.display !== "none" && cs.visibility !== "hidden" && Number(cs.opacity) > 0 && !el.closest("[hidden],[inert],[aria-hidden=true]"); };
  const label = (el) => ((el.innerText || el.value || el.getAttribute("aria-label") || el.placeholder || el.name || el.tagName) + "").trim().replace(/\s+/g, " ").slice(0, 40);
  const footers = [...document.querySelectorAll("footer,[role=contentinfo]")];
  const footerLinks = footers.flatMap((f) => [...f.querySelectorAll("a[href]")]).filter(visible);
  const others = footerOnly ? [] : [...document.querySelectorAll('input:not([type=hidden]),select,textarea,button,input[type=submit],[role=button]')].filter((el) => visible(el) && !inPinned(el) && !el.disabled);
  const overlap = (a, b) => Math.min(a.r, b.r) - Math.max(a.l, b.l) > 2 && Math.min(a.b, b.b) - Math.max(a.t, b.t) > 2;
  const out = { covered: [], footer: [], footerCount: footerLinks.length };
  const seen = new Set();
  for (const el of [...others, ...footerLinks.filter((l) => !inPinned(l))]) {
    if (seen.has(el)) continue; seen.add(el);
    const r = el.getBoundingClientRect();
    if (r.height > vh * 0.9) continue;
    const doc = { l: r.left, r: r.right, t: r.top + y0, b: r.bottom + y0 };
    let clear = false;
    if (firstScreen) { if (doc.t >= vh || r.bottom < 0) continue; clear = !pins.some((p) => overlap({ l: doc.l, r: doc.r, t: doc.t - y0, b: doc.b - y0 }, p)); }
    for (let y = 0; !firstScreen && y <= maxY + 4 && !clear; y += 4) {
      const yy = Math.min(y, maxY), box = { l: doc.l, r: doc.r, t: doc.t - yy, b: doc.b - yy };
      if (box.t < 0 || box.b > vh) continue;
      if (!pins.some((p) => overlap(box, p))) clear = true;
    }
    if (!clear) {
      const by = pins.filter((p) => { const box = { l: doc.l, r: doc.r, t: doc.t - maxY, b: doc.b - maxY }; return overlap(box, p) || overlap({ ...box, t: doc.t, b: doc.b }, p); }).map((p) => p.name)[0] || pins.find((p) => overlap({ l: doc.l, r: doc.r, t: doc.t - y0, b: doc.b - y0 }, p))?.name || "a fixed element";
      out.covered.push({ what: `${el.tagName.toLowerCase()} "${label(el)}"`, by });
    }
  }
  // The footer at the bottom of the page (the caller has scrolled there): reachable and tappable.
  for (const a of footerLinks) {
    const r = a.getBoundingClientRect();
    const li = a.closest("li"); const lr = li && li.querySelectorAll("a[href]").length === 1 ? li.getBoundingClientRect() : null;
    const tapH = Math.max(r.height, lr ? lr.height : 0);
    // A footer taller than the screen (a long link list on a phone) always has its top links above the screen when the
    // page is at its end: they are reached by scrolling up, and the walk above already checked them for covering at
    // every scroll position. Only a link below the screen's end or off to a side is cut off.
    const tall = (() => { const f = a.closest("footer,[role=contentinfo]"); return !!f && f.getBoundingClientRect().height > vh; })();
    const above = tall && r.bottom <= vh + 1 && r.top < -1;
    const cut = r.left < -1 || r.right > vw + 1 || r.bottom > vh + 1 || (!tall && r.top < -1);
    let coveredBy = null;
    if (!cut && !above) {
      const e = document.elementFromPoint(r.left + r.width / 2, r.top + r.height / 2);
      if (e && !(a.contains(e) || e.contains(a))) { const pe = e.closest("*"); coveredBy = (pe.tagName.toLowerCase() + (pe.id ? "#" + pe.id : "")).slice(0, 50); }
      else if (!e) coveredBy = "nothing (outside the screen)";
    }
    out.footer.push({ what: `footer link "${label(a)}"`, cut, coveredBy, tapH: Math.round(tapH), w: Math.round(r.width) });
  }
  out.phoneLike = phoneLike;
  return out;
};

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
async function stableY(page, maxMs = 1500) {
  let last = await page.evaluate(() => scrollY), t0 = Date.now();
  while (Date.now() - t0 < maxMs) { await sleep(60); const y = await page.evaluate(() => scrollY); if (Math.abs(y - last) < 1 && Date.now() - t0 >= 180) return y; last = y; }
  return last;
}

// One run. `browserName` is "chromium" or "webkit"; `browser` is launched by the caller. `watch` is called with each new page
// so the WALK_ERROR check listens during the scroll too. Returns { findings, notes, cls, steps, video }.
export async function scrollRun({ browser, browserName, vpName, url, allowedHosts, outDir, onPage, onStep, walkMs = LIMITS.walkMs }) {
  const vp = VIEWPORTS[vpName];
  const slug = pageSlug(url), base = `${slug}-${vpName}-${browserName}`;
  fs.mkdirSync(outDir, { recursive: true });
  const videoDir = fs.mkdtempSync(path.join(outDir, ".video-"));
  const context = await browser.newContext({
    viewport: { width: vp.width, height: vp.height }, isMobile: vp.touch, hasTouch: vp.touch,
    recordVideo: { dir: videoDir, size: { width: vp.width, height: vp.height } },
  });
  await context.addInitScript(CLS_INIT);
  const findings = [], notes = [];
  const fail = (kind, message) => findings.push({ level: "fail", kind, message });
  const warn = (kind, message) => findings.push({ level: "warn", kind, message });
  let page, video = null, clsDelta = null, steps = 0;
  try {
    page = await context.newPage();
    video = page.video();
    const ctx = { step: "scroll check", aborted: new Set() };
    // the same guard as the journey walk: scrolling a page never pays and never leaves or posts off the site
    const named = new Set();
    await guardContext(context, { allowedHosts: allowedHosts ?? new Set([new URL(url).host]), ctx, measuring: true, onBlocked: (b) => {
      const what = `${b.method} ${b.url.host}${b.url.pathname}`; // no query string: it can carry a token
      if (!named.has(what)) { named.add(what); warn("blocked", `the walker refused ${what} during the scroll check (${b.kind === "payment" ? "a walk never calls a payment host to write" : "a walk never opens or posts to another site"})`); }
    } });
    const w = onPage ? onPage(page, ctx) : null;
    const resp = await page.goto(url, { waitUntil: "load", timeout: 20000 }).catch((e) => { fail("load", `couldn't open ${url}: ${e.message.split("\n")[0]}`); return null; });
    if (!resp) return { findings, notes, cls: null, steps: 0 };
    if (resp.status() >= 400) { fail("load", `${url} answered ${resp.status()}`); return { findings, notes, cls: null, steps: 0 }; }
    await page.evaluate(() => document.fonts && document.fonts.ready).catch(() => {});
    await page.waitForLoadState("networkidle", { timeout: 4000 }).catch(() => {});
    await sleep(400);
    const shot = async (name) => { steps++; await screenshot(page, { path: path.join(outDir, `${base}-${name}.png`) }).catch(() => {}); onStep && onStep(); };
    const clsReady = (await page.evaluate(PROBE)).cls.ok;
    const base0 = await page.evaluate(PROBE);
    const pinsSeen = new Map(), heights = new Map();
    const takePins = (p) => { for (const q of p.pins) { pinsSeen.set(q.id, { ...q, t: q.t + p.y, b: q.b + p.y, _viewport: q }); const hs = heights.get(q.id) || { name: q.name, min: q.h, max: q.h }; hs.min = Math.min(hs.min, q.h); hs.max = Math.max(hs.max, q.h); heights.set(q.id, hs); } };
    takePins(base0);
    const pinBoxes = () => [...pinsSeen.values()].map((q) => q._viewport).map((q) => ({ id: q.id, name: q.name, l: q.l, r: q.r, t: q.t, b: q.b }));

    await shot("00");
    if (!vp.full) { // 320 px: the first screen only
      const t = await page.evaluate(TARGETS, { pins: pinBoxes(), phoneLike: true, footerOnly: false, firstScreen: true });
      const first = t.covered;
      for (const c of first) fail("cover", `${c.what} is covered by ${c.by} on the first screen (320 px wide)`);
      if (w) await w.checkImages();
      return { findings, notes, cls: null, steps, w };
    }

    // ---- scroll down in ~70% steps, then back up ----
    const step = Math.round(vp.height * LIMITS.stepFraction);
    // mobile WebKit supports neither a touch gesture nor mouse.wheel in Playwright: scrollBy there, said in a NOTE
    let method = vp.touch && browserName === "chromium" ? "touch" : vp.touch ? "scrollBy" : "wheel";
    if (method === "scrollBy") notes.push(`${browserName} ${vpName}: no real touch or wheel gesture exists in mobile WebKit; the page is scrolled with scrollBy`);
    let cdp = null;
    if (method === "touch") { try { cdp = await context.newCDPSession(page); } catch { method = "wheel"; } }
    await page.mouse.move(vp.width / 2, vp.height / 2);
    const scrollBy = async (dy) => {
      if (method === "touch") {
        try { await cdp.send("Input.synthesizeScrollGesture", { x: vp.width / 2, y: vp.height / 2, yDistance: -dy, speed: 1400, gestureSourceType: "touch", preventFling: true }); return; } catch { method = "wheel"; }
      }
      if (method === "wheel") {
        try { await page.mouse.wheel(0, dy); return; } catch { method = "scrollBy"; warn("method", `the ${vpName} wheel is not supported in ${browserName}; used scrollBy`); }
      }
      await page.evaluate((d) => window.scrollBy({ top: d, left: 0, behavior: "instant" }), dy);
    };
    const pageHeights = [base0.pageH];
    let prev = base0, wheelFallback = false, held = false;
    const move = async (dir, label) => {
      const before = await page.evaluate(PROBE);
      await page.evaluate((y) => { window.__reach = { hi: y, lo: y, down: 0, up: 0 }; }, before.y);
      const want = dir > 0 ? Math.min(before.y + step, before.maxY) : Math.max(before.y - step, 0);
      await scrollBy(dir * step);
      await stableY(page);
      let now = await page.evaluate(PROBE);
      const moved = async () => { const r = await page.evaluate(() => window.__reach); return Math.max(Math.abs((dir > 0 ? r.hi : r.lo) - before.y), Math.abs((await page.evaluate(() => scrollY)) - before.y)); };
      // over 1 px, not over jumpPx: a page only a few px taller than the screen still has a bottom the walk must reach
      const stalled = async () => Math.abs(want - before.y) > 1 && (await moved()) < Math.abs(want - before.y) * 0.5;
      // A gesture can start late or stop part way and finish late: a browser on a runner can stop drawing for a while, mid-scroll,
      // and the position reads the same the whole time, so "it has not changed" does not mean it is done. Short of the target:
      // keep looking until it arrives, up to settleMs, before judging it (or scrolling it again, which the walk would then report
      // as a jump nobody saw). A page that holds the person is still short then, and fails. A frozen browser holds still, it never
      // goes backwards: a scroll that was waited for and went back more than jumpPx on the way fails even if it then arrives.
      // One step per page gets the long wait: once any step has needed it, later steps get lateMs, so a page that is slow on
      // every scroll fails.
      const short = async () => (await moved()) < Math.abs(want - before.y) - LIMITS.jumpPx;
      const wasShort = await short(), wait = held ? LIMITS.lateMs : LIMITS.settleMs;
      const t0 = Date.now();
      while ((await short()) && Date.now() - t0 < wait) await sleep(100);
      const waited = Date.now() - t0, stillShort = await short();
      held = held || waited > LIMITS.lateMs;
      const back = wasShort ? await page.evaluate((d) => (d > 0 ? window.__reach.down : window.__reach.up), dir) : 0;
      if (back > LIMITS.jumpPx) fail("jump", `scroll ${label}: the page went back ${Math.round(back)} px before the scroll arrived (limit ${LIMITS.jumpPx})`);
      // a scroll that needed the long wait is said, so a browser that keeps freezing is seen even while the walk passes
      if (!stillShort && waited > LIMITS.lateMs) notes.push(`${browserName} ${vpName} ${new URL(url).pathname}: scroll ${label} took ${(waited / 1000).toFixed(1)} s to reach its target`);
      await stableY(page);
      if (!wheelFallback && await stalled()) {
        // the gesture did not move the page at all: try the other way once and say so
        wheelFallback = true; method = "scrollBy";
        await scrollBy(dir * step); await stableY(page); now = await page.evaluate(PROBE);
        warn("method", `the ${vpName} gesture did not scroll the page; used scrollBy for the rest of the run`);
      }
      await sleep(LIMITS.pauseMs);
      now = await page.evaluate(PROBE);
      takePins(now); pageHeights.push(now.pageH);
      const atEnd = want >= now.maxY - LIMITS.jumpPx || want <= LIMITS.jumpPx;
      const expected = dir > 0 ? Math.min(before.y + step, now.maxY) : Math.max(before.y - step, 0);
      if (!(dir > 0 ? want >= now.maxY - 1 : want <= 1) && Math.abs(now.y - expected) > LIMITS.jumpPx && !atEnd) fail("jump", `scroll ${label}: the page should be at ${Math.round(expected)} px and is at ${Math.round(now.y)} px (off by ${Math.round(Math.abs(now.y - expected))}, limit ${LIMITS.jumpPx})`);
      prev = now;
      await shot(label);
      return now;
    };
    // A tall page is walked to its real end, however many steps that takes. What stops a walk that cannot finish, each said by
    // name: the page keeps growing ahead of the walk, the scroll stops getting anywhere, or the page's time (walkMs, down and
    // back up together) is used up.
    const deadline = Date.now() + walkMs;
    let outOfTime = false;
    const travel = async (dir) => {
      const end = dir > 0 ? "bottom" : "top";
      let n = 0, best = prev.y, idle = 0, grew = 0, lastH = prev.pageH;
      for (;;) {
        n++;
        const r = await move(dir, `${dir > 0 ? "" : "up"}${String(n).padStart(2, "0")}`);
        if (dir > 0 ? r.y >= r.maxY - 1 : r.y <= 1) return;
        if (dir * (r.y - best) > 1) { best = r.y; idle = 0; } else idle++;
        if (r.pageH > lastH + LIMITS.pageHeightPx) grew++;
        lastH = r.pageH;
        if (dir > 0 && grew >= 3 && r.pageH - base0.pageH > Math.max(base0.pageH, 10 * vp.height)) return fail("unfinished", `the page never ends: it kept growing as it was scrolled (${base0.pageH} px to ${r.pageH} px), so the walk never reached its bottom`);
        if (idle >= LIMITS.stuckSteps) return fail("unfinished", `the walk never reached the ${end}: ${idle} scrolls in a row got no further than ${Math.round(best)} px`);
        if (Date.now() > deadline) { outOfTime = true; return fail("unfinished", `the walk never reached the ${end}: its ${Math.round(walkMs / 1000)} s ran out at ${Math.round(r.y)} px (the page is ${r.pageH} px tall)`); }
      }
    };
    await travel(1);
    // at the bottom: footer + covering
    await sleep(300);
    const bottom = await page.evaluate(PROBE); takePins(bottom);
    const t = await page.evaluate(TARGETS, { pins: pinBoxes(), phoneLike: vp.touch, footerOnly: false });
    const seenCover = new Set();
    for (const c of t.covered) { const k = c.what + c.by; if (seenCover.has(k)) continue; seenCover.add(k); fail("cover", `${c.what} is covered by ${c.by} at every scroll position`); }
    for (const f of t.footer) {
      if (f.cut) fail("footer", `${f.what} is cut off at the bottom of the page`);
      else if (f.coveredBy) fail("footer", `${f.what} is covered by ${f.coveredBy} at the bottom of the page`);
      else if (vp.touch && f.tapH < LIMITS.tapWarnPx) fail("footer", `${f.what} is ${f.tapH} px tall (a finger needs ${LIMITS.tapPx})`);
      else if (vp.touch && f.tapH < LIMITS.tapPx) warn("footer", `${f.what} is ${f.tapH} px tall (a finger needs ${LIMITS.tapPx}; inside the 25% margin)`);
    }
    // back up once (not when the time is already used up: that is one finding, not two)
    if (!outOfTime) await travel(-1);
    await page.evaluate(() => scrollTo(0, 0)); await sleep(150);
    // page height and fixed-element height
    const hMin = Math.min(...pageHeights), hMax = Math.max(...pageHeights);
    if (hMax - hMin > LIMITS.pageHeightPx) fail("height", `the page height moved from ${hMin} px to ${hMax} px during the scroll (limit ${LIMITS.pageHeightPx})`);
    for (const h of heights.values()) if (h.max - h.min > LIMITS.heightPx) fail("fixed-height", `${h.name} (fixed or sticky) changed height from ${Math.round(h.min)} px to ${Math.round(h.max)} px during the scroll (limit ${LIMITS.heightPx})`);
    // layout shift
    const end = await page.evaluate(PROBE);
    if (clsReady && end.cls.ok) {
      clsDelta = end.cls.sum - base0.cls.sum;
      const j = judgeCls(clsDelta);
      if (j === "fail") fail("cls", `layout shift ${clsDelta.toFixed(3)} during the scroll (limit ${LIMITS.clsFail})`);
      else if (j === "warn") warn("cls", `layout shift ${clsDelta.toFixed(3)} during the scroll (warns from ${LIMITS.clsWarn}, fails above ${LIMITS.clsFail})`);
    } else if (browserName === "chromium") fail("cls", "this browser reports no layout-shift entries, so the layout-shift check was blind");
    else notes.push(`${browserName} reports no layout-shift entries: layout checked by scroll position, page height and covering only`);
    if (w) await w.checkImages();
    return { findings, notes, cls: clsDelta, steps, w };
  } finally {
    const vpath = video ? await video.path().catch(() => null) : null;
    await context.close().catch(() => {});
    if (vpath && fs.existsSync(vpath)) { try { fs.renameSync(vpath, path.join(outDir, `${base}.webm`)); } catch {} }
    fs.rmSync(videoDir, { recursive: true, force: true });
  }
}

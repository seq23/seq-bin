// walk-watch: the WALK_ERROR check. A walk passes only with zero findings (her words 23 Dec 2026: "i need the walk thru to
// be a confirmation that EVERYTHING WORKS AS INTENDED AND HAS NO BUGS NOR ERRORS"). It listens to a page for:
//   console  a console.error                     pageerror  an uncaught exception or unhandled rejection
//   request  a requestfailed event               http       a same-site subresource answered 400 or higher
//   image    a broken <img> (complete, naturalWidth 0, has a source)
// A same-site PAGE (navigation) that answers 400+ is already a failed step in journeys.mjs (runStep go/tap), so it is
// not counted twice here. Third-party noise can be allow-listed only BY NAME with the reason beside it, in the site's
// journeys.json ("allow_errors": [{"name": "googletagmanager.com", "reason": "..."}]); there is no blanket ignore.

export const MIN_ALLOW_NAME = 4;

// Returns a list of problems with the allow-list (empty = fine). `baseUrls` are the sites the walk is on: a name that
// matches one of them would silence the whole site, so it is refused.
export function checkAllowList(list, baseUrls = []) {
  if (list === undefined) return [];
  if (!Array.isArray(list)) return ['"allow_errors" must be a list of {"name": ..., "reason": ...}'];
  const out = [];
  list.forEach((a, i) => {
    const at = `allow_errors #${i + 1}`;
    if (!a || typeof a !== "object" || Array.isArray(a)) return out.push(`${at}: must be {"name": ..., "reason": ...}`);
    if (typeof a.name !== "string" || a.name.trim().length < MIN_ALLOW_NAME) return out.push(`${at}: "name" must name the script, host or message (at least ${MIN_ALLOW_NAME} characters), never a blanket`);
    if (typeof a.reason !== "string" || a.reason.trim().length < 10) return out.push(`${at} (${a.name}): "reason" must say why this noise is harmless (at least 10 characters)`);
    if (/^[\s*./:\\-]*$/.test(a.name) || /^https?:?\/*$/i.test(a.name.trim())) return out.push(`${at}: "${a.name}" is a blanket, not a name`);
    for (const b of baseUrls) if (b.toLowerCase().includes(a.name.trim().toLowerCase())) return out.push(`${at}: "${a.name}" appears in the site's own url ${b}, so it would silence the site itself`);
  });
  return out;
}

export function isAllowed(allow, f) {
  const hay = `${f.requestUrl || ""} ${f.message || ""}`.toLowerCase();
  return (allow || []).find((a) => hay.includes(a.name.trim().toLowerCase())) || null;
}

// The walk's own screenshot. In WebKit, Playwright adds an inline <style>body {}</style> to every frame before each
// screenshot; a site whose CSP allows no inline style refuses it, and the browser reports that as the page's console
// error (https://github.com/microsoft/playwright/blob/v1.62.1/packages/playwright-core/src/server/screenshotter.ts).
// Only that one message, only while the screenshot is being taken, at most once per frame: any other refusal is the site's.
const OWN_SHOT_REFUSAL = /^Refused to apply a stylesheet because its hash, its nonce, or 'unsafe-inline' does not appear in the style-src directive/i;
const shots = new WeakMap(); // page -> how many such refusals the screenshot now being taken may still cause
export async function screenshot(page, opts) {
  shots.set(page, page.frames().length);
  try { return await page.screenshot(opts); } finally { shots.delete(page); }
}

// Attach to a page. `sink` is the shared list; `ctx.step` (a string) and `ctx.aborted` (urls the walker itself refused)
// are read at the moment of each event. Returns { checkImages }.
export function watchPage(page, { allowedHosts, ctx, sink, allow }) {
  const add = (kind, message, requestUrl) => {
    let at = ""; try { at = page.url(); } catch {}
    // a page on another host (the walk stopped at a checkout, a login, a partner) is that host's page, not ours: its own errors are not this site's bugs
    try { const u = new URL(at); if (/^https?:$/.test(u.protocol) && !allowedHosts.has(u.host)) return; } catch {}
    const f = { kind, page: at, step: ctx.step || "load", message: String(message).replace(/\s+/g, " ").slice(0, 300), requestUrl: requestUrl || "" };
    const hit = isAllowed(allow, f);
    if (hit) f.allowedBy = hit.name;
    sink.push(f);
  };
  const sameSite = (u) => { try { return allowedHosts.has(new URL(u).host); } catch { return false; } };
  page.on("console", (m) => {
    if (m.type() !== "error") return;
    const left = shots.get(page);
    if (left > 0 && OWN_SHOT_REFUSAL.test(m.text())) { shots.set(page, left - 1); return; }
    const loc = m.location()?.url || "";
    // the browser reporting the walker's own refusal: Chromium by the url it failed to load, WebKit by naming the url as "Blocked by Web Inspector"
    if (/^Failed to load resource/i.test(m.text()) && ctx.aborted?.has(loc)) return;
    if (/Blocked by Web Inspector/i.test(m.text()) && [...(ctx.aborted ?? [])].some((u) => m.text().includes(u))) return;
    // "Failed to load resource: ... 404" repeats a response / requestfailed finding for the same url: keep the one with the status.
    if (/^Failed to load resource/i.test(m.text()) && sink.some((f) => (f.kind === "http" || f.kind === "request") && loc && f.requestUrl === loc)) return;
    add("console", m.text(), loc);
  });
  page.on("pageerror", (e) => add("pageerror", e?.message || String(e)));
  page.on("requestfailed", (r) => {
    const err = r.failure()?.errorText || "failed";
    if (ctx.aborted?.has(r.url())) return;                 // a request the walker itself refused (a payment host, another site)
    if (/ERR_ABORTED|cancelled|NS_BINDING_ABORTED/i.test(err)) return; // the browser or the page cancelled it (navigated away, media range): not a failure
    add("request", `${r.method()} ${r.url()} failed: ${err}`, r.url());
  });
  page.on("response", (r) => {
    try {
      if (r.status() < 400 || r.request().isNavigationRequest() || !sameSite(r.url())) return;
      add("http", `${r.request().method()} ${r.url()} answered ${r.status()}`, r.url());
    } catch {}
  });
  async function checkImages() {
    const broken = await page.evaluate(() => [...document.images].filter((i) => i.complete && i.naturalWidth === 0 && (i.currentSrc || i.getAttribute("src"))).map((i) => i.currentSrc || i.getAttribute("src"))).catch(() => []);
    for (const src of new Set(broken)) add("image", `image did not load: ${src.slice(0, 200)}`, src);
  }
  return { checkImages };
}

// Distinct findings (same kind, page and message are one), and the ones the allow-list did not excuse.
export function distinct(findings) {
  const seen = new Map();
  for (const f of findings) { const k = `${f.kind}|${f.page}|${f.message}`; if (!seen.has(k)) seen.set(k, f); }
  return [...seen.values()];
}
export const open = (findings) => distinct(findings).filter((f) => !f.allowedBy);
export const line = (f) => `WALK_ERROR ${f.kind} on ${f.page} (${f.step}): ${f.message}`;

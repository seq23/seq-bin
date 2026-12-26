#!/usr/bin/env node
// site-sweep: crawl every live site and write ONE table (her ask 23 Dec 2026: a sweep of every live site for broken
// links, slow pages and missing search listings). Read-only: plain GETs to our own sites, at most 2 requests a second
// per host, a plain User-Agent, never past a CAPTCHA, never a form.
//
//   node site-sweep.mjs --sites <sites.json path or url> [--policy policy.json] [--only id,id] [--max-pages 80]
//                       [--audited <boss-os searchReadiness/sites.json path or url>] [--out DIR] [--lighthouse] [--rps 2]
//
// Hosts the Search Readiness audit already checks (--audited) get no second verdict on what it covers (AUDIT_COVERS).
// A site it could not read is NOT_READ (named), never "clean". Reading zero sites exits 3 NAMED STOP [SWEEP_NOTHING_READ].
import { readHtml, readXml, textContent } from './dom.mjs';
import robotsParser from 'robots-parser';
import { spawn } from 'node:child_process';
import { mkdirSync, readFileSync, writeFileSync, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

export const UA = 'site-sweep/1.0 (health check of our own sites)';

// 25% margin rule: Google's "good" bars are TTFB 800 ms, LCP 2.5 s, CLS 0.1; a page is flagged only past bar x 1.25.
export const DEFAULTS = {
  rps: 2, maxPages: 80, maxInternal: 300, maxOutbound: 60, timeoutMs: 20000, siteConcurrency: 6,
  ttfbMs: 1000, lcpMs: 3125, cls: 0.125, htmlBytes: 1_500_000, httpCheck: true, sitemapCap: 5000,
};

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
export const bareHost = (h) => h.toLowerCase().replace(/^www\./, '');

// ---- polite fetching -------------------------------------------------------------------------------------------
export function makeCtx(opts = {}) {
  const o = { ...DEFAULTS, ...opts };
  const next = new Map(); // host -> the next time a request to it may start
  const gap = 1000 / o.rps;
  const cache = new Map();
  const ctx = {
    ...o,
    fetch: opts.fetch || fetch,
    cache,
    async slot(host) { // reserved synchronously, so concurrent callers queue behind each other
      const now = Date.now();
      const at = Math.max(now, next.get(host) || 0);
      next.set(host, at + gap);
      if (at > now) await sleep(at - now);
    },
  };
  return ctx;
}

function errName(e) {
  if (e?.name === 'TimeoutError' || e?.name === 'AbortError') return 'TIMEOUT';
  return e?.cause?.code || e?.code || 'FETCH_FAILED';
}

async function readCapped(res, max) {
  const reader = res.body?.getReader();
  if (!reader) return { text: '', bytes: 0 };
  const chunks = []; let n = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    n += value.length; chunks.push(value);
    if (n > max) { await reader.cancel(); break; }
  }
  return { text: Buffer.concat(chunks).toString('utf8'), bytes: n, truncated: n > max };
}

// Follows redirects by hand so every hop is seen. Never throws: an outage is {error}, never a pass.
export async function fetchChain(url, ctx, { method = 'GET', body = true } = {}) {
  const key = `${method} ${body ? 'b' : 'n'} ${url}`;
  if (ctx.cache.has(key)) return ctx.cache.get(key);
  const p = (async () => {
    const chain = []; let cur = url;
    for (let hop = 0; hop <= 8; hop++) {
      let u; try { u = new URL(cur); } catch { return { url, chain, error: 'BAD_URL' }; }
      await ctx.slot(u.host);
      const t0 = performance.now();
      let res;
      try {
        res = await ctx.fetch(cur, { method, redirect: 'manual', signal: AbortSignal.timeout(ctx.timeoutMs),
          headers: { 'user-agent': UA, accept: 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.5' } });
      } catch (e) { return { url, chain, error: errName(e) }; }
      const ttfb = performance.now() - t0;
      const loc = res.headers.get('location');
      if (res.status >= 300 && res.status < 400 && loc) {
        chain.push({ url: cur, status: res.status });
        try { await res.body?.cancel(); } catch { /* already closed */ }
        try { cur = new URL(loc, cur).href; } catch { return { url, chain, error: 'BAD_REDIRECT' }; }
        continue;
      }
      const type = res.headers.get('content-type') || '';
      let text = '', bytes = 0, truncated = false;
      if (body && method === 'GET' && res.status < 400 && /html|xml|text\/plain/i.test(type)) {
        try { ({ text, bytes, truncated } = await readCapped(res, 3_000_000)); } catch (e) { return { url, chain, error: errName(e) }; }
      } else { try { await res.body?.cancel(); } catch { /* already closed */ } }
      return { url, final: cur, status: res.status, headers: res.headers, type, text, bytes, truncated, ttfb, chain };
    }
    return { url, chain, error: 'REDIRECT_LOOP' };
  })();
  ctx.cache.set(key, p);
  return p;
}

// ---- parsing ---------------------------------------------------------------------------------------------------
export function canon(u) { // for comparing two urls that mean the same page
  try {
    const x = new URL(u); x.hash = '';
    let p = x.pathname; if (p.length > 1 && p.endsWith('/')) p = p.slice(0, -1);
    return `${x.protocol}//${bareHost(x.host)}${p}${x.search}`;
  } catch { return u; }
}

export function tokens(v) { return String(v || '').toLowerCase().split(/[,\s]+/).filter(Boolean); }

export function noindexReason(headers, find) {
  const hdr = headers?.get?.('x-robots-tag');
  if (hdr) { // "googlebot: noindex" or "noindex, nofollow"
    for (const part of String(hdr).split(/,(?=\s*[a-z-]+\s*:)/i)) {
      const m = part.match(/^\s*([a-z0-9-]+)\s*:(.*)$/i);
      const agent = m ? m[1].toLowerCase() : '*'; const rest = m ? m[2] : part;
      if (['*', 'googlebot', 'bingbot'].includes(agent) && tokens(rest).some((t) => t === 'noindex' || t === 'none')) return 'X-Robots-Tag header';
    }
  }
  let found = '';
  for (const el of find('meta[name]')) {
    const n = String(el.attribs.name).toLowerCase();
    if (['robots', 'googlebot', 'bingbot'].includes(n) && tokens(el.attribs.content).some((t) => t === 'noindex' || t === 'none')) found = `meta ${n}`;
  }
  return found;
}

export function analysePage(res, pageUrl) {
  const find = readHtml(res.text || '');
  const text = (selector) => { const [el] = find(selector); return el ? textContent(el).trim() : ''; };
  const canonEl = find('link[rel~="canonical"]')[0]?.attribs.href;
  let canonical = '';
  if (canonEl) { try { canonical = new URL(canonEl, pageUrl).href; } catch { canonical = canonEl; } }
  const links = [];
  for (const el of find('a[href]')) {
    const h = String(el.attribs.href).trim();
    if (!h || /^(mailto:|tel:|javascript:|sms:|data:|#)/i.test(h)) continue;
    try { const x = new URL(h, res.final || pageUrl); if (/^https?:$/.test(x.protocol)) { x.hash = ''; links.push(x.href); } } catch { /* unparsable href: skipped */ }
  }
  return {
    title: text('head > title') || text('title'),
    description: (find('meta[name="description"]')[0]?.attribs.content || '').trim(),
    canonical, noindex: noindexReason(res.headers, find), links: [...new Set(links)],
    h1s: find('h1').length,
  };
}

export function parseSitemap(xml) {
  const find = readXml(xml);
  const kind = find('sitemapindex').length ? 'index' : find('urlset').length ? 'urlset' : 'unknown';
  const locs = (sel) => find(sel).map((el) => textContent(el).trim()).filter(Boolean);
  return { kind, sitemaps: locs('sitemap > loc'), urls: locs('url > loc') };
}

// a spread of at most n items, always keeping the first
export function spread(list, n) {
  if (list.length <= n) return list;
  const out = []; const step = list.length / n;
  for (let i = 0; i < n; i++) out.push(list[Math.floor(i * step)]);
  return [...new Set(out)];
}

// ---- one site --------------------------------------------------------------------------------------------------
export const GROUPS = {
  broken: ['BROKEN_INTERNAL_LINK', 'BROKEN_OUTBOUND_LINK', 'SITEMAP_URL_BROKEN'],
  slow: ['SLOW_TTFB', 'HEAVY_HTML', 'SLOW_LCP', 'LAYOUT_SHIFT'],
  redirects: ['REDIRECT_CHAIN', 'SITEMAP_URL_REDIRECTS'],
  index: ['SITEMAP_MISSING', 'SITEMAP_EMPTY', 'SITEMAP_UNREADABLE', 'SITEMAP_URL_NOINDEX', 'SITEMAP_URL_BLOCKED',
    'SITEMAP_OFF_HOST', 'NOINDEX_PAGE', 'CANONICAL_MISSING', 'CANONICAL_MISMATCH', 'ROBOTS_MISSING', 'ROBOTS_BLOCKS_HOME', 'SOFT_404',
    'HTTP_NOT_HTTPS', 'TITLE_MISSING', 'NOT_IN_SITEMAP'],
};
export const groupOf = (code) => Object.keys(GROUPS).find((g) => GROUPS[g].includes(code)) || 'other';

// What boss-os scripts/ops/search-readiness-audit.mjs already decides for its hosts (checklist a1-a5, a9, a10, b1).
// The sweep gives no second verdict on these there; it still finds dead pages and links, chains and slow pages.
export const AUDIT_COVERS = new Set(['HTTP_NOT_HTTPS', 'ROBOTS_MISSING', 'ROBOTS_BLOCKS_HOME', 'SITEMAP_MISSING', 'SITEMAP_EMPTY',
  'SITEMAP_UNREADABLE', 'SITEMAP_OFF_HOST', 'SITEMAP_URL_REDIRECTS', 'SITEMAP_URL_NOINDEX', 'SITEMAP_URL_BLOCKED', 'NOINDEX_PAGE',
  'CANONICAL_MISSING', 'CANONICAL_MISMATCH', 'TITLE_MISSING', 'SOFT_404', 'SLOW_LCP', 'LAYOUT_SHIFT']);

export async function sweepSite(site, optsIn = {}) {
  const ctx = optsIn.ctx || makeCtx(optsIn);
  const origin = new URL(site.url).origin;
  const host = new URL(site.url).host;
  const aliases = new Set([bareHost(host), ...(site.aliases || []).map(bareHost)]);
  const res = { id: site.id, url: site.url, repo: site.repo, owner: site.owner || 'fix', status: 'read', findings: [],
    audited: !!site.audited, sitemapUrls: 0, crawled: 0, links: { internal: 0, outbound: 0, unverified: 0 }, speed: {} };
  const seen = new Set();
  const add = (code, level, url, detail = '', from = '') => {
    if (site.audited && AUDIT_COVERS.has(code)) return;
    const k = `${code} ${url}`; if (seen.has(k)) return; seen.add(k);
    res.findings.push({ code, level, url, detail, from });
  };
  const isOurs = (u) => { try { return aliases.has(bareHost(new URL(u).host)); } catch { return false; } };

  // 1. the home page. If we cannot read it, the site is NOT_READ, never clean.
  const home = await fetchChain(site.url, ctx);
  if (home.error || !home.status || home.status === 429 || home.status >= 500) {
    return { ...res, status: 'NOT_READ', why: home.error || `home answered ${home.status}` };
  }
  // a sign-in app that answers 401/403 at the front door is its gate working, not a broken page
  const gate = site.noCrawl && [401, 403].includes(home.status);
  if (home.status >= 400 && !gate) add('SITEMAP_URL_BROKEN', 'error', site.url, `home answered ${home.status}`);
  if (site.noCrawl) { // sign-in apps and APIs: the front door only
    res.crawled = 1; res.note = site.noCrawl;
    return res;
  }

  // 2. http -> https
  if (ctx.httpCheck && origin.startsWith('https://')) {
    const h = await fetchChain(`http://${host}/`, { ...ctx, cache: new Map(), fetch: ctx.fetch }, { body: false });
    const first = h.chain?.[0];
    const toHttps = (first && /^https:/.test(h.final || '')) || h.final?.startsWith('https:');
    if (!h.error && !toHttps) add('HTTP_NOT_HTTPS', 'warn', `http://${host}/`, `http:// answered ${h.status} and did not go to https`);
  }

  // 3. robots.txt
  let robots = null;
  const rb = await fetchChain(`${origin}/robots.txt`, ctx);
  if (rb.error) add('ROBOTS_MISSING', 'warn', `${origin}/robots.txt`, `not read: ${rb.error}`);
  else if (rb.status !== 200 || /html/i.test(rb.type)) add('ROBOTS_MISSING', 'warn', `${origin}/robots.txt`, `answered ${rb.status}${/html/i.test(rb.type) ? ' with a web page' : ''}`);
  else {
    robots = robotsParser(`${origin}/robots.txt`, rb.text);
    if (robots.isAllowed(`${origin}/`, 'Googlebot') === false) add('ROBOTS_BLOCKS_HOME', 'error', `${origin}/`, 'robots.txt blocks Googlebot from the home page');
  }

  // 4. sitemaps (declared in robots.txt, else /sitemap.xml), following an index two levels down
  const declared = robots ? robots.getSitemaps() : [];
  const queue = [...new Set(declared.length ? declared : [`${origin}/sitemap.xml`])];
  const urls = []; let readOne = false; let visited = 0; let skipped = 0;
  while (queue.length && visited < 25 && urls.length < ctx.sitemapCap) {
    const sm = queue.shift(); visited++;
    const r = await fetchChain(sm, ctx);
    if (r.error || r.status !== 200) { skipped++; add('SITEMAP_UNREADABLE', 'error', sm, r.error || `answered ${r.status}`); continue; }
    if (/\.gz($|\?)/i.test(sm)) { skipped++; add('SITEMAP_UNREADABLE', 'info', sm, 'gzip sitemap not read by the sweep'); continue; }
    if (r.truncated) { skipped++; add('SITEMAP_UNREADABLE', 'info', sm, 'sitemap exceeds the sweep read limit'); continue; }
    const p = parseSitemap(r.text);
    if (p.kind === 'unknown') { skipped++; add('SITEMAP_UNREADABLE', 'error', sm, 'not a sitemap (no urlset or sitemapindex)'); continue; }
    readOne = true;
    queue.push(...p.sitemaps.filter((x) => !queue.includes(x)));
    urls.push(...p.urls);
  }
  // A sitemap we only could not open (gzip, info level) is there: never call it missing. Nor empty while part is unread.
  if (!readOne && res.findings.some((f) => f.code === 'SITEMAP_UNREADABLE' && f.level === 'error')) add('SITEMAP_MISSING', 'error', `${origin}/sitemap.xml`, 'no readable sitemap');
  else if (readOne && urls.length === 0 && !skipped) add('SITEMAP_EMPTY', 'error', `${origin}/sitemap.xml`, 'the sitemap lists no pages');
  if (!readOne) res.sampleNote = 'no readable sitemap: only the home page and the links on it were checked';
  // "not in the sitemap" is only known when every sitemap file was read; a failed or capped one is unknown
  const wholeSitemap = readOne && !skipped && !queue.length;
  if (readOne && !wholeSitemap) res.sampleNote = 'part of the sitemap was not read: pages missing from it were not looked for';
  const uniq = [...new Set(urls)];
  res.sitemapUrls = uniq.length;
  const inSitemap = new Set(uniq.map(canon));
  for (const u of uniq.slice(0, 2000)) if (!isOurs(u)) add('SITEMAP_OFF_HOST', 'error', u, 'the sitemap lists a page on another host');

  // 5. the sample: the home page and a spread of sitemap pages
  let sample = [site.url, ...spread(uniq.filter(isOurs), ctx.maxPages - 1)];
  sample = [...new Map(sample.map((u) => [canon(u), u])).values()];
  const pages = [];
  const work = [...sample];
  const runPool = async (n, fn) => { await Promise.all(Array.from({ length: n }, async () => { for (;;) { const x = work.shift(); if (!x) return; await fn(x); } })); };
  await runPool(4, async (u) => {
    const r = await fetchChain(u, ctx);
    const listed = inSitemap.has(canon(u));
    // 429 is us asking too fast: not proof the page is dead, and not read either
    if (r.status === 429) { res.links.unverified++; return; }
    if (r.error || r.status >= 400) {
      add(listed ? 'SITEMAP_URL_BROKEN' : 'BROKEN_INTERNAL_LINK', 'error', u, r.error || `answered ${r.status}`);
      return;
    }
    res.crawled++;
    const a = analysePage(r, u);
    pages.push({ u, r, a, listed });
    if (r.chain.length >= 2) add('REDIRECT_CHAIN', 'warn', u, `${r.chain.length} redirects: ${r.chain.map((c) => c.status).join('>')} to ${r.final}`);
    else if (r.chain.length === 1 && listed) add('SITEMAP_URL_REDIRECTS', 'warn', u, `redirects ${r.chain[0].status} to ${r.final}`);
    if (listed || u === site.url) {
      if (a.noindex) add(u === site.url && !listed ? 'NOINDEX_PAGE' : 'SITEMAP_URL_NOINDEX', 'error', u, `noindex by ${a.noindex}`);
      if (robots && robots.isAllowed(u, 'Googlebot') === false) add('SITEMAP_URL_BLOCKED', 'error', u, 'listed in the sitemap but robots.txt blocks it');
    }
    if (/html/i.test(r.type)) {
      if (!a.canonical) add('CANONICAL_MISSING', 'warn', u, 'no <link rel=canonical>');
      else if (canon(a.canonical) !== canon(r.final || u)) add('CANONICAL_MISMATCH', 'warn', u, `canonical is ${a.canonical}`);
      else if (listed && a.canonical.replace(/#.*/, '') !== (r.final || u) && !uniq.includes(a.canonical)) add('CANONICAL_MISMATCH', 'info', u, `canonical ${a.canonical} differs from the sitemap url only in form`);
      if (!a.title) add('TITLE_MISSING', 'warn', u, 'no <title>');
      if (r.bytes > ctx.htmlBytes) add('HEAVY_HTML', 'warn', u, `${Math.round(r.bytes / 1024)} KB of HTML`);
    }
    if (r.ttfb > ctx.ttfbMs) { // confirm once: one slow answer is not a slow page
      const again = await fetchChain(u, { ...ctx, cache: new Map() }, { body: false });
      if (again.ttfb > ctx.ttfbMs) add('SLOW_TTFB', 'warn', u, `first byte after ${Math.round(Math.min(r.ttfb, again.ttfb))} ms (bar ${ctx.ttfbMs} ms)`);
    }
  });
  res.speed.ttfbMedianMs = median(pages.map((p) => p.r.ttfb));

  // 6. links on the sampled pages
  const internal = new Map(); const outbound = new Map();
  for (const p of pages) for (const l of p.a.links) {
    // /cdn-cgi/ is Cloudflare's own: its email-address link is rewritten by script in a browser and 404s here
    if (isOurs(l) && new URL(l).pathname.startsWith('/cdn-cgi/')) continue;
    const m = isOurs(l) ? internal : outbound;
    if (!m.has(l)) m.set(l, p.u);
  }
  const intList = [...internal.keys()].slice(0, ctx.maxInternal);
  res.links.internal = intList.length;
  const intWork = [...intList];
  await Promise.all(Array.from({ length: 4 }, async () => { for (;;) {
    const l = intWork.shift(); if (!l) return;
    const r = await fetchChain(l, ctx);
    const from = internal.get(l);
    if (r.error) add('BROKEN_INTERNAL_LINK', 'error', l, r.error, from);
    else if (r.status === 429) res.links.unverified++;
    else if (r.status >= 400) add('BROKEN_INTERNAL_LINK', 'error', l, `answered ${r.status}`, from);
    // a chain is ours to fix only when two of its hops are on this site: a go or share link that
    // leaves it (the store or Facebook then redirects again) is doing its job
    else if (r.chain.filter((c) => isOurs(c.url)).length >= 2) add('REDIRECT_CHAIN', 'warn', l, `${r.chain.length} redirects to ${r.final}`, from);
    else if (r.chain.length) { if (isOurs(r.final)) add('LINK_REDIRECTS', 'info', l, `redirects ${r.chain[0].status} to ${r.final}`, from); }
    else if (wholeSitemap && uniq.length && /html/i.test(r.type) && !new URL(l).search && bareHost(new URL(l).host) === bareHost(host) && !inSitemap.has(canon(l))) {
      // a live, indexable page (its own canonical) that the sitemap leaves out
      const a = analysePage(r, l);
      const blocked = robots && robots.isAllowed(l, 'Googlebot') === false;
      if (!a.noindex && !blocked && (!a.canonical || canon(a.canonical) === canon(l))) add('NOT_IN_SITEMAP', 'warn', l, 'a live page the sitemap does not list', from);
    }
  } }));
  const outList = [...outbound.keys()].slice(0, ctx.maxOutbound);
  res.links.outbound = outList.length;
  const outWork = [...outList];
  await Promise.all(Array.from({ length: 4 }, async () => { for (;;) {
    const l = outWork.shift(); if (!l) return;
    let r = await fetchChain(l, ctx, { method: 'HEAD' });
    if (r.error || r.status >= 400) r = await fetchChain(l, ctx, { body: false }); // many hosts refuse HEAD
    const from = outbound.get(l);
    if (r.error) { if (['ENOTFOUND', 'ECONNREFUSED', 'ERR_SSL_WRONG_VERSION_NUMBER'].includes(r.error) || /^(CERT|ERR_TLS|DEPTH)/.test(r.error)) add('BROKEN_OUTBOUND_LINK', 'warn', l, r.error, from); else res.links.unverified++; }
    else if (r.status === 404 || r.status === 410 || (r.status >= 500 && r.status < 600)) add('BROKEN_OUTBOUND_LINK', 'warn', l, `answered ${r.status}`, from);
    else if (r.status >= 400) res.links.unverified++; // 401/403/429/999: a host that refuses robots, not proof the link is dead
  } }));

  // 7. a made-up path must answer 404, not 200 and not a redirect home
  const junk = `${origin}/zz-sweep-no-such-page-${Math.random().toString(36).slice(2, 8)}`;
  const j = await fetchChain(junk, ctx, { body: false });
  if (!j.error && (j.status === 200 || j.chain.length)) add('SOFT_404', 'warn', junk, j.chain.length ? `a missing page redirects (${j.chain[0].status}) instead of answering 404` : 'a missing page answers 200');
  return res;
}

const median = (a) => { if (!a.length) return null; const s = [...a].sort((x, y) => x - y); return Math.round(s[Math.floor(s.length / 2)]); };

// ---- speed: Lighthouse, mobile, home page ----------------------------------------------------------------------
// (Keyless PageSpeed Insights answered 429 "Queries per day" on 23 Dec 2026, so the lab run is Lighthouse itself.)
export function lighthouseVerdict(lhr, ctx = DEFAULTS) {
  const num = (id) => lhr?.audits?.[id]?.numericValue;
  const lcp = num('largest-contentful-paint'); const cls = num('cumulative-layout-shift');
  if (typeof lcp !== 'number' || typeof cls !== 'number') return { notRead: 'Lighthouse gave no LCP or CLS' };
  const f = [];
  if (lcp > ctx.lcpMs) f.push({ code: 'SLOW_LCP', level: 'error', detail: `LCP ${(lcp / 1000).toFixed(1)} s on mobile (bar 2.5 s, flagged past ${(ctx.lcpMs / 1000).toFixed(2)} s)` });
  if (cls > ctx.cls) f.push({ code: 'LAYOUT_SHIFT', level: 'error', detail: `CLS ${cls.toFixed(3)} on mobile (bar 0.1, flagged past ${ctx.cls})` });
  return { lcpMs: Math.round(lcp), cls: +cls.toFixed(3), perf: lhr?.categories?.performance?.score ?? null, seo: lhr?.categories?.seo?.score ?? null, findings: f };
}

export function runLighthouse(url, { bin, chrome, timeoutMs = 180000 } = {}) {
  return new Promise((resolve) => {
    const dir = mkdtempSync(path.join(tmpdir(), 'lh-'));
    const out = path.join(dir, 'lh.json');
    const args = [url, '--form-factor=mobile', '--only-categories=performance,seo', '--output=json', `--output-path=${out}`, '--quiet',
      '--chrome-flags=--headless=new --no-sandbox --disable-gpu'];
    const p = spawn(bin, args, { env: { ...process.env, ...(chrome ? { CHROME_PATH: chrome } : {}) }, stdio: 'ignore' });
    const t = setTimeout(() => p.kill('SIGKILL'), timeoutMs);
    p.on('error', () => { clearTimeout(t); resolve({ notRead: 'Lighthouse did not start' }); });
    p.on('close', () => {
      clearTimeout(t);
      try { resolve({ lhr: JSON.parse(readFileSync(out, 'utf8')) }); } catch { resolve({ notRead: 'Lighthouse wrote no result' }); }
      try { rmSync(dir, { recursive: true, force: true }); } catch { /* temp dir */ }
    });
  });
}

// ---- the sites list --------------------------------------------------------------------------------------------
export function pickSites(map, policy, only = [], audited = new Set()) {
  const rows = map.rows || [];
  const sites = []; const left = [];
  const seenOrigin = new Set();
  for (const r of rows) {
    if (only.length && !only.includes(r.id)) continue;
    if (r.status !== 'live') { left.push({ id: r.id, why: `status ${r.status}` }); continue; }
    if (policy.skip_ids?.[r.id]) { left.push({ id: r.id, why: policy.skip_ids[r.id] }); continue; }
    const url = policy.url_overrides?.[r.id] || r.url;
    const origin = new URL(url).origin;
    if (seenOrigin.has(origin)) continue; seenOrigin.add(origin);
    const report = policy.report_only_repos?.includes(r.repo) || policy.report_only_hosts?.includes(r.host);
    sites.push({ id: r.id, url, repo: r.repo, host: r.host, aliases: [...(r.aliases || []), new URL(r.url).host], owner: report ? 'report' : 'fix', noCrawl: policy.no_crawl_ids?.[r.id] || '', audited: audited.has(bareHost(new URL(url).host)) });
  }
  return { sites, left };
}

// ---- the table -------------------------------------------------------------------------------------------------
export function summarise(r) {
  const c = { broken: 0, redirects: 0, slow: 0, index: 0, other: 0 };
  for (const f of r.findings) if (f.level !== 'info') c[groupOf(f.code)]++;
  return c;
}

export function renderTable(results) {
  const rows = ['| site | repo | owner | sitemap URLs | crawled | broken | redirects | slow | index problems | LCP s | CLS |', '|---|---|---|---|---|---|---|---|---|---|---|'];
  for (const r of results) {
    if (r.status === 'NOT_READ') { rows.push(`| ${r.id} | ${r.repo} | ${r.owner} | NOT READ: ${r.why} | | | | | | | |`); continue; }
    const c = summarise(r);
    // an audited host's empty cell must not read as clean: it says where that answer lives
    const lcp = r.audited ? 'see audit' : r.speed.lcpMs ? (r.speed.lcpMs / 1000).toFixed(1) : r.speed.lcpNote ? 'not read' : '-';
    rows.push(`| ${r.id} | ${r.repo} | ${r.owner} | ${r.sitemapUrls} | ${r.crawled} | ${c.broken} | ${c.redirects} | ${c.slow} | ${c.index + c.other}${r.audited ? ' + audit' : ''} | ${lcp} | ${r.audited ? 'see audit' : r.speed.cls ?? '-'} |`);
  }
  return rows.join('\n');
}

export function renderFindings(results, per = 6) {
  const out = [];
  for (const r of results) {
    const fs = r.findings.filter((f) => f.level !== 'info');
    if (!fs.length && r.status !== 'NOT_READ' && !r.sampleNote) continue;
    out.push(`## ${r.id} (${r.url}) - repo ${r.repo}, ${r.owner}`);
    if (r.status === 'NOT_READ') out.push(`- NOT READ: ${r.why}`);
    if (r.sampleNote) out.push(`- ${r.sampleNote}`);
    const byCode = {};
    for (const f of fs) (byCode[f.code] ||= []).push(f);
    for (const [code, list] of Object.entries(byCode)) {
      out.push(`- **${code}** x${list.length}`);
      for (const f of list.slice(0, per)) out.push(`  - ${f.url}${f.detail ? ` : ${f.detail}` : ''}${f.from ? ` (linked from ${f.from})` : ''}`);
      if (list.length > per) out.push(`  - ... and ${list.length - per} more (results.json)`);
    }
    if (r.links?.unverified) out.push(`- ${r.links.unverified} link(s) or page(s) could not be verified (host refused, rate-limited or timed out); not counted as broken`);
  }
  return out.join('\n');
}

// ---- main ------------------------------------------------------------------------------------------------------
async function readJson(src) {
  if (/^https?:/.test(src)) { const r = await fetch(src, { headers: { 'user-agent': UA } }); if (!r.ok) throw new Error(`${src} answered ${r.status}`); return r.json(); }
  return JSON.parse(readFileSync(src, 'utf8'));
}

function arg(argv, name, d) { const i = argv.indexOf(name); return i >= 0 ? argv[i + 1] : d; }

export async function main(argv) {
  const here = path.dirname(fileURLToPath(import.meta.url));
  const sitesSrc = arg(argv, '--sites');
  if (!sitesSrc) { console.error('usage: site-sweep.mjs --sites <sites.json path or url> [--only id,id] [--max-pages N] [--out DIR] [--lighthouse]'); return 2; }
  const policy = await readJson(arg(argv, '--policy', path.join(here, 'policy.json')));
  const only = (arg(argv, '--only', '') || '').split(',').filter(Boolean);
  // The audit's host list. Unreadable or empty means unknown: every check then runs everywhere, and the table says so.
  let audited = new Set(); let auditNote = 'No Search Readiness audit list given: every check ran on every site.';
  const auditSrc = arg(argv, '--audited');
  if (auditSrc) {
    try {
      const list = (await readJson(auditSrc)).grid_repos;
      if (!Array.isArray(list) || !list.length) throw new Error('no grid_repos in it');
      audited = new Set(list.map((g) => bareHost(g.domain)));
    } catch (e) { auditNote = `Search Readiness audit list not read (${e.message}): every check ran on every site.`; console.error(auditNote); }
  }
  const { sites, left } = pickSites(await readJson(sitesSrc), policy, only, audited);
  if (audited.size) auditNote = `${sites.filter((s) => s.audited).length} site(s) are also checked by the Search Readiness audit: index, title, 404, HTTPS and mobile speed are left to it ("see audit"; it samples 12 pages a site).`;
  const out = arg(argv, '--out', 'sweep-out');
  mkdirSync(out, { recursive: true });
  const ctx = makeCtx({ rps: +arg(argv, '--rps', DEFAULTS.rps), maxPages: +arg(argv, '--max-pages', DEFAULTS.maxPages) });
  const results = [];
  const queue = [...sites];
  await Promise.all(Array.from({ length: ctx.siteConcurrency }, async () => { for (;;) {
    const s = queue.shift(); if (!s) return;
    let r;
    try { r = await sweepSite(s, { ctx }); } catch (e) { r = { id: s.id, url: s.url, repo: s.repo, owner: s.owner, status: 'NOT_READ', why: `sweep crashed: ${e.message}`, findings: [], speed: {} }; }
    results.push(r);
    console.log(`site-sweep ${r.id}: ${r.status === 'NOT_READ' ? `NOT READ (${r.why})` : `${r.sitemapUrls} in sitemap, ${r.crawled} crawled, ${r.findings.filter((f) => f.level !== 'info').length} findings`}`);
  } }));
  if (argv.includes('--lighthouse')) {
    const bin = arg(argv, '--lighthouse-bin', 'lighthouse');
    const todo = results.filter((r) => r.status === 'read' && !r.note && !r.audited);
    for (let i = 0; i < todo.length; i += 2) await Promise.all(todo.slice(i, i + 2).map(async (r) => {
      const run = await runLighthouse(r.url, { bin, chrome: process.env.CHROME_PATH });
      if (run.notRead) { r.speed.lcpNote = run.notRead; console.log(`site-sweep ${r.id}: lighthouse NOT READ (${run.notRead})`); return; }
      const v = lighthouseVerdict(run.lhr, ctx);
      if (v.notRead) { r.speed.lcpNote = v.notRead; return; }
      Object.assign(r.speed, { lcpMs: v.lcpMs, cls: v.cls, perf: v.perf, seo: v.seo });
      for (const f of v.findings) r.findings.push({ ...f, url: r.url, from: '' });
      console.log(`site-sweep ${r.id}: lighthouse LCP ${v.lcpMs} ms CLS ${v.cls}`);
    }));
  }
  results.sort((a, b) => a.id.localeCompare(b.id));
  const read = results.filter((r) => r.status === 'read').length;
  const table = renderTable(results);
  const md = `# Site sweep ${new Date().toISOString().slice(0, 10)}\n\n${table}\n\n${auditNote}\n\nSites read:${read} of ${results.length}. Left out: ${left.map((l) => `${l.id} (${l.why})`).join(', ') || 'none'}.\n\n${renderFindings(results)}\n`;
  writeFileSync(path.join(out, 'table.md'), md);
  writeFileSync(path.join(out, 'results.json'), JSON.stringify({ at: new Date().toISOString(), left, results }, null, 1));
  console.log(table);
  if (read === 0) { console.error('NAMED STOP [SWEEP_NOTHING_READ] no site could be read, so nothing was swept'); return 3; }
  return 0;
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  main(process.argv.slice(2)).then((c) => process.exit(c), (e) => { console.error(`NAMED STOP [SWEEP_CRASHED] ${e.message}`); process.exit(3); });
}

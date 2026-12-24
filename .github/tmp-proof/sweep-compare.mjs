// Before/after proof for the site-sweep dependency override. Not part of any repo.
//   node sweep-compare.mjs record <libDir> <pagesDir> [count]   crawl real live sites with that install, keep every response
//   node sweep-compare.mjs replay <libDir> <pagesDir> <outFile> run the crawler and every parser on the kept responses
import { readFileSync, writeFileSync, existsSync } from 'node:fs';
import path from 'node:path';

const [mode, libDir, pagesDir, extra] = process.argv.slice(2);
const sweep = await import(path.join(libDir, 'site-sweep.mjs'));
const own = await import(path.join(libDir, 'own-links.mjs'));
const store = path.join(pagesDir, 'responses.json');
const RAW = 'https://raw.githubusercontent.com/seq23/boss-os/main/src/shared/boss/maps/';

if (mode === 'record') {
  if (existsSync(store)) { console.error('pages already recorded'); process.exit(2); }
  const map = await (await fetch(`${RAW}sites.json`)).json();
  const policy = JSON.parse(readFileSync(path.join(libDir, 'policy.json'), 'utf8'));
  const sites = sweep.pickSites(map, policy).sites.filter((s) => !s.noCrawl).slice(0, Number(extra || 6));
  const kept = {};
  const recording = async (url, init) => {
    const key = `${init.method} ${url}`;
    try {
      const res = await fetch(url, init);
      const body = Buffer.from(await res.arrayBuffer());
      kept[key] = { status: res.status, headers: [...res.headers], body: body.toString('base64') };
      return new Response(body.length && ![204, 205, 304].includes(res.status) ? body : null, { status: res.status, headers: res.headers });
    } catch (e) { kept[key] = { error: e?.cause?.code || e?.code || e?.name || 'FETCH_FAILED', name: e?.name }; throw e; }
  };
  const ctx = sweep.makeCtx({ maxPages: 15, fetch: recording });
  for (const s of sites) { const r = await sweep.sweepSite(s, { ctx }); console.log(`${r.id}: ${r.status}, ${r.crawled} crawled`); }
  writeFileSync(store, JSON.stringify({ sites, kept }));
  console.log(`kept ${Object.keys(kept).length} real responses`);
} else {
  const { sites, kept } = JSON.parse(readFileSync(store, 'utf8'));
  const missed = [];
  const replaying = async (url, init) => {
    const k = kept[`${init.method} ${url}`];
    if (!k) { missed.push(`${init.method} ${url}`); throw Object.assign(new Error('not kept'), { code: 'NOT_KEPT' }); }
    if (k.error) throw Object.assign(new Error(k.error), { code: k.error, name: k.name });
    const body = Buffer.from(k.body, 'base64');
    return new Response(body.length && ![204, 205, 304].includes(k.status) ? body : null, { status: k.status, headers: k.headers });
  };
  const ctx = sweep.makeCtx({ maxPages: 15, rps: 100000, fetch: replaying });
  const crawl = [];
  for (const s of sites) { const r = await sweep.sweepSite(s, { ctx }); delete r.speed; r.findings = r.findings.filter((f) => !/SLOW|TTFB/.test(f.code)); crawl.push(r); }
  const owned = new Set(sites.map((s) => own.registered(new URL(s.url).hostname)));
  const pages = []; const maps = [];
  for (const [key, k] of Object.entries(kept)) {
    if (!key.startsWith('GET ') || k.error || k.status >= 300) continue;
    const url = key.slice(4);
    const type = (k.headers.find(([n]) => n === 'content-type') || [])[1] || '';
    const text = Buffer.from(k.body, 'base64').toString('utf8');
    if (/html/i.test(type)) {
      const res = { text, final: url, headers: new Headers(k.headers) };
      pages.push({ url, page: sweep.analysePage(res, url), own: (({ cross, all }) => ({ cross, all: all.map(String) }))(own.ownLinks(text, url, owned)) });
    } else if (/xml/i.test(type)) maps.push({ url, ...sweep.parseSitemap(text) });
  }
  writeFileSync(extra, JSON.stringify({ crawl, pages, maps }, null, 1));
  const sum = (a, f) => a.reduce((n, x) => n + f(x), 0);
  console.log(`sites ${crawl.length} (read ${crawl.filter((r) => r.status === 'read').length}), pages parsed ${pages.length}, titles ${pages.filter((p) => p.page.title).length}, ` +
    `descriptions ${pages.filter((p) => p.page.description).length}, canonicals ${pages.filter((p) => p.page.canonical).length}, links ${sum(pages, (p) => p.page.links.length)}, ` +
    `sitemaps parsed ${maps.length}, sitemap urls ${sum(maps, (m) => m.urls.length)}, crawl findings ${sum(crawl, (r) => r.findings.length)}, not-kept requests ${missed.length}`);
}

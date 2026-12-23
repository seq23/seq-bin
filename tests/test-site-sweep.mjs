// site-sweep: each check must catch the exact fault it claims to, and a clean site must come back clean (never an
// empty pass). Runs against a tiny local site; no network beyond localhost.
//   node --test tests/test-site-sweep.mjs     (needs: npm ci --prefix site-sweep-lib)
import { test } from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import { mkdtempSync, writeFileSync, readFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { sweepSite, makeCtx, main, pickSites, lighthouseVerdict, canon, spread, noindexReason, DEFAULTS } from '../site-sweep-lib/site-sweep.mjs';
import { load } from '../site-sweep-lib/node_modules/cheerio/dist/esm/index.js';

const page = (body, { canonical, head = '', title = 'A page' } = {}) =>
  `<!doctype html><html><head><title>${title}</title>${canonical ? `<link rel="canonical" href="${canonical}">` : ''}${head}</head><body><h1>x</h1>${body}</body></html>`;

function serve(handler) {
  return new Promise((res) => {
    const s = http.createServer(handler);
    s.listen(0, '127.0.0.1', () => res({ s, port: s.address().port, close: () => new Promise((r) => { s.closeAllConnections?.(); s.close(r); }) }));
  });
}

// `faulty` turns every fault on; the clean site turns none on.
function site(faulty, other) {
  let base = '';
  const h = (req, res) => {
    const u = req.url.split('?')[0];
    const send = (code, body, type = 'text/html', extra = {}) => { res.writeHead(code, { 'content-type': type, ...extra }); res.end(body); };
    const own = (p) => `${base}${p}`;
    if (u === '/robots.txt') return send(200, `User-agent: *\n${faulty ? 'Disallow: /private\n' : ''}Sitemap: ${own('/sitemap.xml')}\n`, 'text/plain');
    if (u === '/sitemap.xml') {
      const list = faulty ? ['/', '/ok', '/gone', '/noindex', '/private', '/canon-else', '/redir1', '/nocanon', '/slow', '/hdr-noindex']
        : ['/', '/ok', '/other'];
      const extra = faulty ? '<url><loc>http://elsewhere.invalid/x</loc></url>' : '';
      return send(200, `<?xml version="1.0"?><urlset>${list.map((p) => `<url><loc>${own(p)}</loc></url>`).join('')}${extra}</urlset>`, 'application/xml');
    }
    if (u === '/') return send(200, page(`<a href="/ok">ok</a><a href="/other">other</a>${faulty ? `<a href="/dead">dead</a><a href="/redir1">r</a><a href="/chain">c</a><a href="${other}/gone">out</a><a href="${other}/fine">fine</a>` : ''}`, { canonical: own('/') }));
    if (u === '/ok' || u === '/other' || u === '/private') return send(200, page('<p>fine</p>', { canonical: own(u) }));
    if (u === '/noindex') return send(200, page('<p>x</p>', { canonical: own(u), head: '<meta name="robots" content="noindex, follow">' }));
    if (u === '/hdr-noindex') return send(200, page('<p>x</p>', { canonical: own(u) }), 'text/html', { 'x-robots-tag': 'noindex' });
    if (u === '/canon-else') return send(200, page('<p>x</p>', { canonical: own('/ok') }));
    if (u === '/nocanon') return send(200, page('<p>x</p>'));
    if (u === '/slow') return setTimeout(() => send(200, page('<p>slow</p>', { canonical: own(u) })), 400);
    if (u === '/redir1') return send(301, '', 'text/plain', { location: '/ok' });
    if (u === '/chain') return send(301, '', 'text/plain', { location: '/chain2' });
    if (u === '/chain2') return send(301, '', 'text/plain', { location: '/ok' });
    if (faulty === 'soft') return send(200, page('<p>nothing here</p>', { canonical: own('/') }));
    return send(404, 'not found', 'text/plain');
  };
  return serve(h).then((srv) => { base = `http://localhost:${srv.port}`; srv.base = base; return srv; });
}

const fast = { rps: 200, httpCheck: false, ttfbMs: 100, maxPages: 40 };
const codes = (r) => r.findings.filter((f) => f.level !== 'info').map((f) => f.code);
const has = (r, code, urlPart) => r.findings.some((f) => f.code === code && (!urlPart || f.url.includes(urlPart)));

test('a clean site comes back clean, and was really crawled', async () => {
  const s = await site(false, 'http://127.0.0.1:1');
  try {
    const r = await sweepSite({ id: 'clean', url: s.base + '/', repo: 'x' }, fast);
    assert.equal(r.status, 'read');
    assert.equal(r.sitemapUrls, 3);
    assert.ok(r.crawled >= 3, `crawled ${r.crawled}`);
    assert.deepEqual(codes(r), []);
  } finally { await s.close(); }
});

test('a faulty site: every fault is named on the right page', async () => {
  const other = await serve((q, s) => { s.writeHead(q.url === '/fine' ? 200 : 404, { 'content-type': 'text/html' }); s.end('x'); });
  const s = await site(true, `http://127.0.0.1:${other.port}`);
  try {
    const r = await sweepSite({ id: 'bad', url: s.base + '/', repo: 'x' }, fast);
    assert.ok(has(r, 'SITEMAP_URL_BROKEN', '/gone'), 'a sitemap page that 404s');
    assert.ok(has(r, 'SITEMAP_URL_NOINDEX', '/noindex'), 'a sitemap page with meta noindex');
    assert.ok(has(r, 'SITEMAP_URL_NOINDEX', '/hdr-noindex'), 'a sitemap page with an X-Robots-Tag noindex');
    assert.ok(has(r, 'SITEMAP_URL_BLOCKED', '/private'), 'a sitemap page robots.txt blocks');
    assert.ok(has(r, 'CANONICAL_MISMATCH', '/canon-else'), 'canonical points at another page');
    assert.ok(has(r, 'CANONICAL_MISSING', '/nocanon'), 'no canonical');
    assert.ok(has(r, 'SITEMAP_URL_REDIRECTS', '/redir1'), 'a sitemap page that redirects');
    assert.ok(has(r, 'REDIRECT_CHAIN', '/chain'), 'two redirects in a row');
    assert.ok(has(r, 'BROKEN_INTERNAL_LINK', '/dead'), 'a dead internal link');
    assert.ok(has(r, 'BROKEN_OUTBOUND_LINK', '/gone'), 'a dead outbound link');
    assert.ok(!has(r, 'BROKEN_OUTBOUND_LINK', '/fine'), 'a live outbound link is not flagged');
    assert.ok(has(r, 'SITEMAP_OFF_HOST', 'elsewhere.invalid'), 'a sitemap page on another host');
    assert.ok(has(r, 'SLOW_TTFB', '/slow'), 'a slow page');
    assert.ok(!has(r, 'SLOW_TTFB', '/ok'), 'a fast page is not slow');
    assert.ok(!codes(r).includes('SOFT_404'), 'a real 404 is not a soft 404');
  } finally { await s.close(); await other.close(); }
});

test('a missing page that answers 200 is a soft 404', async () => {
  const s = await site('soft', 'http://127.0.0.1:1');
  try { const r = await sweepSite({ id: 'soft', url: s.base + '/', repo: 'x' }, fast); assert.ok(has(r, 'SOFT_404')); } finally { await s.close(); }
});

test('no sitemap and no robots.txt are named', async () => {
  const s = await serve((q, r) => { if (q.url === '/') { r.writeHead(200, { 'content-type': 'text/html' }); r.end(page('<p>hi</p>', { canonical: 'x' })); } else { r.writeHead(404); r.end('no'); } });
  try {
    const r = await sweepSite({ id: 'bare', url: `http://localhost:${s.port}/`, repo: 'x' }, fast);
    assert.ok(codes(r).includes('SITEMAP_MISSING'));
    assert.ok(codes(r).includes('ROBOTS_MISSING'));
  } finally { await s.close(); }
});

test('robots.txt that blocks the home page is an error; a noindex home page is too', async () => {
  const s = await serve((q, r) => {
    r.writeHead(200, { 'content-type': q.url === '/robots.txt' ? 'text/plain' : 'text/html' });
    r.end(q.url === '/robots.txt' ? 'User-agent: *\nDisallow: /\n' : page('<p>x</p>', { canonical: 'x', head: '<meta name="robots" content="noindex">' }));
  });
  try {
    const r = await sweepSite({ id: 'shut', url: `http://localhost:${s.port}/`, repo: 'x' }, fast);
    assert.ok(codes(r).includes('ROBOTS_BLOCKS_HOME'));
    assert.ok(codes(r).includes('NOINDEX_PAGE'), codes(r).join());
  } finally { await s.close(); }
});

test('a site that cannot be reached is NOT_READ, never clean; reading none exits 3', async () => {
  const closed = await serve(() => {}); const port = closed.port; await closed.close();
  const r = await sweepSite({ id: 'down', url: `http://localhost:${port}/`, repo: 'x' }, fast);
  assert.equal(r.status, 'NOT_READ');
  const dir = mkdtempSync(path.join(tmpdir(), 'sweep-'));
  const sites = path.join(dir, 'sites.json');
  writeFileSync(sites, JSON.stringify({ rows: [{ id: 'down', url: `http://localhost:${port}/`, repo: 'x', status: 'live', host: 'h' }] }));
  const policy = path.join(dir, 'policy.json'); writeFileSync(policy, '{}');
  assert.equal(await main(['--sites', sites, '--policy', policy, '--out', path.join(dir, 'o'), '--rps', '200']), 3);
  const table = readFileSync(path.join(dir, 'o', 'table.md'), 'utf8');
  assert.match(table, /NOT READ/);
});

test('a sign-in app (no_crawl) is checked at the front door only', async () => {
  const s = await serve((q, r) => { r.writeHead(200, { 'content-type': 'text/html' }); r.end('<a href="/dead">x</a>'); });
  try {
    const r = await sweepSite({ id: 'app', url: `http://localhost:${s.port}/`, repo: 'x', noCrawl: 'sign-in' }, fast);
    assert.equal(r.status, 'read'); assert.equal(r.crawled, 1); assert.deepEqual(codes(r), []);
  } finally { await s.close(); }
});

test('politeness: no host is asked more than rps times a second', async () => {
  const times = [];
  const s = await serve((q, r) => { times.push(Date.now()); r.writeHead(200, { 'content-type': 'text/html' }); r.end(page('<p>x</p>', { canonical: 'x' })); });
  try {
    const ctx = makeCtx({ rps: 10, httpCheck: false });
    const { fetchChain } = await import('../site-sweep-lib/site-sweep.mjs');
    await Promise.all(Array.from({ length: 8 }, (_, i) => fetchChain(`http://localhost:${s.port}/p${i}`, ctx)));
    times.sort((a, b) => a - b);
    for (let i = 1; i < times.length; i++) assert.ok(times[i] - times[i - 1] >= 80, `gap ${times[i] - times[i - 1]} ms between requests ${i - 1} and ${i}`);
    assert.equal(times.length, 8);
  } finally { await s.close(); }
});

test('pickSites: live only, skips cancelled and parked, report-only repos marked, one entry per origin', () => {
  const map = { rows: [
    { id: 'a', url: 'https://a.com', repo: 'mine', status: 'live', host: 'cloudflare-pages' },
    { id: 'b', url: 'https://b.com', repo: 'p-n-p', status: 'live', host: 'cloudflare-pages' },
    { id: 'c', url: 'https://c.com', repo: 'spry-vc', status: 'live', host: 'cloudflare-pages' },
    { id: 'd', url: 'https://d.com', repo: 'x', status: 'parked', host: 'cloudflare-pages' },
    { id: 'e', url: 'https://a.com/', repo: 'mine', status: 'live', host: 'cloudflare-pages' },
    { id: 'f', url: 'https://f.wordpress.com', repo: 'mine', status: 'live', host: 'wordpress-com' },
  ] };
  const policy = { skip_ids: { c: 'cancelled' }, report_only_repos: ['p-n-p'], report_only_hosts: ['wordpress-com'] };
  const { sites, left } = pickSites(map, policy);
  assert.deepEqual(sites.map((s) => `${s.id}:${s.owner}`), ['a:fix', 'b:report', 'f:report']);
  assert.deepEqual(left.map((l) => l.id).sort(), ['c', 'd']);
});

test('lighthouseVerdict: flags past the bar plus 25%, not before, and never passes a missing number', () => {
  const lhr = (lcp, cls) => ({ audits: { 'largest-contentful-paint': { numericValue: lcp }, 'cumulative-layout-shift': { numericValue: cls } }, categories: {} });
  assert.deepEqual(lighthouseVerdict(lhr(3000, 0.12)).findings, []);
  assert.deepEqual(lighthouseVerdict(lhr(3300, 0.05)).findings.map((f) => f.code), ['SLOW_LCP']);
  assert.deepEqual(lighthouseVerdict(lhr(2000, 0.2)).findings.map((f) => f.code), ['LAYOUT_SHIFT']);
  assert.ok(lighthouseVerdict({ audits: {} }).notRead);
});

test('helpers: canon, spread, noindex tokens', () => {
  assert.equal(canon('https://www.a.com/x/#top'), canon('https://a.com/x'));
  assert.notEqual(canon('https://a.com/x'), canon('https://a.com/y'));
  assert.deepEqual(spread([1, 2, 3], 5), [1, 2, 3]);
  assert.equal(spread(Array.from({ length: 100 }, (_, i) => i), 10)[0], 0);
  assert.equal(spread(Array.from({ length: 100 }, (_, i) => i), 10).length, 10);
  const $ = load('<meta name="robots" content="index, nofollow"><meta name="googlebot" content="noindex">');
  assert.equal(noindexReason(new Headers(), $), 'meta googlebot');
  assert.equal(noindexReason(new Headers({ 'x-robots-tag': 'otherbot: noindex' }), load('')), '');
  assert.equal(noindexReason(new Headers({ 'x-robots-tag': 'googlebot: noindex' }), load('')), 'X-Robots-Tag header');
  assert.equal(DEFAULTS.rps, 2);
});

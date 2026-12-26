// site-sweep: each check must catch the exact fault it claims to, and a clean site must come back clean (never an
// empty pass). Runs against a tiny local site; no network beyond localhost.
//   node --test tests/test-site-sweep.mjs     (needs: npm ci --prefix site-sweep-lib)
import { test } from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import { mkdtempSync, writeFileSync, readFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { sweepSite, fetchChain, makeCtx, main, pickSites, lighthouseVerdict, canon, spread, noindexReason, parseSitemap, DEFAULTS } from '../site-sweep-lib/site-sweep.mjs';
import { readHtml } from '../site-sweep-lib/dom.mjs';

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
  const find = readHtml('<meta name="robots" content="index, nofollow"><meta name="googlebot" content="noindex">');
  assert.equal(noindexReason(new Headers(), find), 'meta googlebot');
  assert.equal(noindexReason(new Headers({ 'x-robots-tag': 'otherbot: noindex' }), readHtml('')), '');
  assert.equal(noindexReason(new Headers({ 'x-robots-tag': 'googlebot: noindex' }), readHtml('')), 'X-Robots-Tag header');
  assert.equal(DEFAULTS.rps, 2);
});

test('a site the Search Readiness audit covers: its checks are left to it, the crawl\'s own stay', async () => {
  const other = await serve((q, s) => { s.writeHead(q.url === '/fine' ? 200 : 404, { 'content-type': 'text/html' }); s.end('x'); });
  const s = await site(true, `http://127.0.0.1:${other.port}`);
  try {
    const r = await sweepSite({ id: 'aud', url: s.base + '/', repo: 'x', audited: true }, fast);
    assert.equal(r.audited, true);
    for (const covered of ['SITEMAP_URL_NOINDEX', 'SITEMAP_URL_BLOCKED', 'CANONICAL_MISMATCH', 'CANONICAL_MISSING', 'SITEMAP_URL_REDIRECTS', 'SITEMAP_OFF_HOST']) assert.ok(!has(r, covered), `${covered} belongs to the audit`);
    for (const own of ['SITEMAP_URL_BROKEN', 'BROKEN_INTERNAL_LINK', 'BROKEN_OUTBOUND_LINK', 'REDIRECT_CHAIN', 'SLOW_TTFB']) assert.ok(has(r, own), `${own} is the sweep's`);
  } finally { await s.close(); await other.close(); }
});

test('pickSites marks the hosts the audit covers, with or without www', () => {
  const map = { rows: [
    { id: 'a', url: 'https://www.a.com', repo: 'x', status: 'live', host: 'h' },
    { id: 'b', url: 'https://b.com', repo: 'x', status: 'live', host: 'h' },
  ] };
  assert.deepEqual(pickSites(map, {}, [], new Set(['a.com'])).sites.map((s) => s.audited), [true, false]);
});

test('main: an audited site says "see audit"; an unreadable audit list runs every check and says so', async () => {
  const srv = await serve((q, r) => { r.writeHead(q.url === '/' ? 200 : 404, { 'content-type': 'text/html' }); r.end(page('<a href="/dead">d</a>')); });
  const dir = mkdtempSync(path.join(tmpdir(), 'sweep-'));
  const put = (name, v) => { const f = path.join(dir, name); writeFileSync(f, JSON.stringify(v)); return f; };
  const sites = put('sites.json', { rows: [{ id: 'one', url: `http://localhost:${srv.port}/`, repo: 'x', status: 'live', host: 'h' }] });
  const run = async (audited, out) => {
    assert.equal(await main(['--sites', sites, '--policy', put('policy.json', {}), '--audited', audited, '--out', path.join(dir, out), '--rps', '200']), 0);
    return { table: readFileSync(path.join(dir, out, 'table.md'), 'utf8'), r: JSON.parse(readFileSync(path.join(dir, out, 'results.json'), 'utf8')).results[0] };
  };
  try {
    const yes = await run(put('audit.json', { grid_repos: [{ domain: `localhost:${srv.port}`, repo: 'x' }] }), 'a');
    assert.match(yes.table, /\| see audit \| see audit \|/);
    assert.ok(!has(yes.r, 'CANONICAL_MISSING'));
    const no = await run(path.join(dir, 'not-there.json'), 'b');
    assert.match(no.table, /audit list not read/);
    assert.ok(has(no.r, 'CANONICAL_MISSING'), 'unknown audit list: the check runs');
    assert.doesNotMatch(no.table, /see audit \|/);
    const empty = await run(put('empty.json', { grid_repos: [] }), 'c');
    assert.match(empty.table, /audit list not read/);
  } finally { await srv.close(); }
});

// A sitemap of / and /ok (or an index whose second file 404s), and a home page linking to pages it leaves out.
async function gaps(broken, oversized = false) {
  let base = '';
  const srv = await serve((q, r) => {
    const u = q.url.split('?')[0];
    const send = (code, body, type = 'text/html') => { r.writeHead(code, { 'content-type': type }); r.end(body); };
    const set = `<urlset><url><loc>${base}/</loc></url><url><loc>${base}/ok</loc></url></urlset>`;
    if (u === '/robots.txt') return send(200, `User-agent: *\nDisallow: /blocked\nSitemap: ${base}/sitemap.xml\n`, 'text/plain');
    if (u === '/sitemap.xml') return send(200, broken ? `<sitemapindex><sitemap><loc>${base}/s1.xml</loc></sitemap><sitemap><loc>${base}/s2.xml</loc></sitemap></sitemapindex>` : set, 'application/xml');
    if (u === '/s1.xml') return send(200, set, 'application/xml');
    if (u === '/s2.xml') {
      if (oversized) return send(200, `<urlset><!--${' '.repeat(3_200_000)}--><url><loc>${base}/unlisted</loc></url></urlset>`, 'application/xml');
      return send(404, 'no', 'text/plain');
    }
    const links = ['/ok', '/unlisted', '/unlisted-noindex', '/unlisted?q=1', '/unlisted-canon', '/blocked', '/unlisted.pdf'].map((l) => `<a href="${l}">l</a>`).join('');
    if (u === '/') return send(200, page(links, { canonical: `${base}/` }));
    if (u === '/unlisted-noindex') return send(200, page('x', { canonical: `${base}${u}`, head: '<meta name="robots" content="noindex">' }));
    if (u === '/unlisted-canon') return send(200, page('x', { canonical: `${base}/ok` }));
    if (u === '/unlisted.pdf') return send(200, '%PDF', 'application/pdf');
    if (['/ok', '/unlisted', '/blocked'].includes(u)) return send(200, page('x', { canonical: `${base}${u}` }));
    return send(404, 'no', 'text/plain');
  });
  base = `http://localhost:${srv.port}`;
  return { ...srv, base };
}

test('a live page the sitemap leaves out is named; noindex, query, other-canonical, blocked and non-HTML are not', async () => {
  const s = await gaps(false);
  try {
    const r = await sweepSite({ id: 'gap', url: s.base + '/', repo: 'x' }, fast);
    assert.deepEqual(r.findings.filter((f) => f.code === 'NOT_IN_SITEMAP').map((f) => f.url), [`${s.base}/unlisted`]);
  } finally { await s.close(); }
});

test('with part of the sitemap unread, "not in the sitemap" is unknown, and the report says so', async () => {
  const s = await gaps(true);
  try {
    const r = await sweepSite({ id: 'gap', url: s.base + '/', repo: 'x' }, fast);
    assert.ok(has(r, 'SITEMAP_UNREADABLE', '/s2.xml'));
    assert.ok(!has(r, 'NOT_IN_SITEMAP'), 'a partial sitemap cannot prove a page is missing');
    assert.match(r.sampleNote, /part of the sitemap was not read/);
  } finally { await s.close(); }
});

test('a capped sitemap cannot prove that a linked page is missing', async () => {
  const s = await gaps(true, true);
  try {
    const r = await sweepSite({ id: 'gap', url: s.base + '/', repo: 'x' }, fast);
    assert.ok(!has(r, 'NOT_IN_SITEMAP'), 'the linked page is listed beyond the read cap');
    assert.ok(has(r, 'SITEMAP_UNREADABLE', '/s2.xml'));
    assert.match(r.sampleNote, /part of the sitemap was not read/);
  } finally { await s.close(); }
});

// A made-up https site served from memory, so http:// handling and big pages can be tested with no TLS.
const faked = (routes) => ({ rps: 500, fetch: async (url) => {
  const hit = routes[String(url)];
  const [status, body, headers] = hit || [404, 'no'];
  return new Response(status >= 300 && status < 400 ? null : body, { status, headers: { 'content-type': 'text/html', ...headers } });
} });

test('http that stays http, an empty sitemap, no title, a heavy page and a redirecting link are each named', async () => {
  const home = `<link rel="canonical" href="https://s.test/"><a href="/moved">m</a>${'x'.repeat(1_600_000)}`;
  const routes = {
    'https://s.test/': [200, home],
    'http://s.test/': [200, 'plain'],
    'https://s.test/robots.txt': [200, 'User-agent: *\n', { 'content-type': 'text/plain' }],
    'https://s.test/sitemap.xml': [200, '<urlset></urlset>', { 'content-type': 'application/xml' }],
    'https://s.test/moved': [301, '', { location: 'https://s.test/' }],
  };
  const r = await sweepSite({ id: 's', url: 'https://s.test/', repo: 'x' }, faked(routes));
  for (const c of ['HTTP_NOT_HTTPS', 'SITEMAP_EMPTY', 'TITLE_MISSING', 'HEAVY_HTML', 'LINK_REDIRECTS']) assert.ok(has(r, c), `${c}: ${r.findings.map((f) => f.code).join()}`);
  const ok = await sweepSite({ id: 's', url: 'https://s.test/', repo: 'x' }, faked({ ...routes, 'http://s.test/': [301, '', { location: 'https://s.test/' }] }));
  assert.ok(!has(ok, 'HTTP_NOT_HTTPS'), 'a redirect to https is right');
});

test('not faults: a Cloudflare email link, a go link that leaves the site, a certificate chain this runtime cannot complete', async () => {
  const chain = Object.assign(new TypeError('fetch failed'), { cause: { code: 'UNABLE_TO_VERIFY_LEAF_SIGNATURE' } });
  const f = faked({
    'https://s.test/': [200, '<title>t</title><link rel="canonical" href="https://s.test/"><a href="/cdn-cgi/l/email-protection">mail</a><a href="/go">app</a><a href="/old">old</a><a href="https://far.test/x">far</a>'],
    'https://s.test/go': [302, '', { location: 'https://store.test/app' }],
    'https://store.test/app': [301, '', { location: 'https://store.test/app/us' }],
    'https://store.test/app/us': [200, 'store'],
    'https://s.test/old': [301, '', { location: 'https://s.test/' }],
  });
  const r = await sweepSite({ id: 's', url: 'https://s.test/', repo: 'x' }, { rps: 500, fetch: async (u, o) => { if (String(u) === 'https://far.test/x') throw chain; return f.fetch(u, o); } });
  assert.ok(!has(r, 'BROKEN_INTERNAL_LINK'), 'the cdn-cgi path is Cloudflare\'s');
  assert.ok(!has(r, 'LINK_REDIRECTS', '/go'), 'a go link is by design');
  assert.ok(!has(r, 'REDIRECT_CHAIN', '/go'), 'the hops after it leaves are the store\'s, not ours');
  assert.ok(has(r, 'LINK_REDIRECTS', '/old'), 'an old address on the site is still named');
  assert.ok(!has(r, 'BROKEN_OUTBOUND_LINK'), 'browsers complete the chain');
  assert.equal(r.links.unverified, 1);
});

test('a 429 is us asking too fast: never broken and never clean, on a link, a listed page or the front door', async () => {
  const r = await sweepSite({ id: 's', url: 'https://s.test/', repo: 'x' }, faked({
    'https://s.test/': [200, '<title>t</title><link rel="canonical" href="https://s.test/"><a href="/go?x=1">app</a>'],
    'https://s.test/sitemap.xml': [200, '<urlset><url><loc>https://s.test/busy</loc></url></urlset>', { 'content-type': 'application/xml' }],
    'https://s.test/busy': [429, 'slow down'],
    'https://s.test/go?x=1': [429, 'slow down'],
  }));
  assert.ok(!has(r, 'BROKEN_INTERNAL_LINK'), codes(r).join());
  assert.ok(!has(r, 'SITEMAP_URL_BROKEN'), codes(r).join());
  assert.equal(r.links.unverified, 2, 'the listed page and the link are both counted as not verified');
  const door = await sweepSite({ id: 'd', url: 'https://d.test/', repo: 'x' }, faked({ 'https://d.test/': [429, 'slow down'] }));
  assert.equal(door.status, 'NOT_READ');
});

test('a sign-in gate answering 401 at the front door is not broken', async () => {
  const r = await sweepSite({ id: 'app', url: 'https://app.test/', repo: 'x', noCrawl: 'sign-in' }, faked({ 'https://app.test/': [401, 'who'] }));
  assert.equal(r.status, 'read');
  assert.ok(!has(r, 'SITEMAP_URL_BROKEN'), codes(r).join());
});

test('pickSites: a site is read at the address it names as its own, the map\'s host still counts as it', () => {
  const map = { rows: [{ id: 'v', url: 'https://old.test', repo: 'x', status: 'live', aliases: ['other.test'] }] };
  const [s] = pickSites(map, { url_overrides: { v: 'https://main.test' } }, [], new Set(['main.test'])).sites;
  assert.equal(s.url, 'https://main.test');
  assert.deepEqual(s.aliases, ['other.test', 'old.test']);
  assert.equal(s.audited, true);
});

test('a front door that answers 404 is broken, a sign-in app included', async () => {
  const s = await serve((q, r) => { r.writeHead(404, { 'content-type': 'text/html' }); r.end('gone'); });
  try {
    const r = await sweepSite({ id: 'app', url: `http://localhost:${s.port}/`, repo: 'x', noCrawl: 'sign-in' }, fast);
    assert.ok(has(r, 'SITEMAP_URL_BROKEN'), codes(r).join());
  } finally { await s.close(); }
});

test('one slow answer is not a slow page: it has to be slow twice', async () => {
  let hits = 0;
  const s = await serve((q, r) => {
    const send = () => { r.writeHead(200, { 'content-type': q.url === '/sitemap.xml' ? 'application/xml' : 'text/html' }); r.end(q.url === '/sitemap.xml' ? `<urlset><url><loc>http://localhost:${s.port}/</loc></url><url><loc>http://localhost:${s.port}/once</loc></url></urlset>` : page('<p>hi</p>', { canonical: `http://localhost:${s.port}${q.url}` })); };
    if (q.url === '/once' && hits++ === 0) setTimeout(send, 250); else send();
  });
  try {
    const r = await sweepSite({ id: 'once', url: `http://localhost:${s.port}/`, repo: 'x' }, fast);
    assert.ok(hits >= 2, 'the slow page was asked a second time');
    assert.ok(!has(r, 'SLOW_TTFB'), codes(r).join());
  } finally { await s.close(); }
});

test('a gzip sitemap is not called missing, and an index with an unread child is not called empty', async () => {
  for (const child of ['/child.xml.gz', '/child-gone.xml']) {
    const s = await serve((q, r) => {
      const own = (p) => `http://localhost:${s.port}${p}`;
      if (q.url === '/robots.txt') { r.writeHead(200, { 'content-type': 'text/plain' }); return r.end(`Sitemap: ${own(child.endsWith('.gz') ? child : '/index.xml')}\n`); }
      if (q.url === '/index.xml') { r.writeHead(200, { 'content-type': 'application/xml' }); return r.end(`<sitemapindex><sitemap><loc>${own(child)}</loc></sitemap></sitemapindex>`); }
      if (q.url === '/child.xml.gz') { r.writeHead(200, { 'content-type': 'application/gzip' }); return r.end('x'); }
      if (q.url === '/') { r.writeHead(200, { 'content-type': 'text/html' }); return r.end(page('<p>hi</p>', { canonical: own('/') })); }
      r.writeHead(404); r.end('no');
    });
    try {
      const r = await sweepSite({ id: 'sm', url: `http://localhost:${s.port}/`, repo: 'x' }, fast);
      assert.ok(has(r, 'SITEMAP_UNREADABLE'), child);
      assert.ok(!has(r, 'SITEMAP_EMPTY'), `${child}: ${codes(r).join()}`);
      if (child.endsWith('.gz')) assert.ok(!has(r, 'SITEMAP_MISSING'), codes(r).join());
    } finally { await s.close(); }
  }
});

test('a sitemap is read as XML: an address wrapped in CDATA is kept', () => {
  const got = parseSitemap('<?xml version="1.0"?><urlset><url><loc><![CDATA[https://a.example/p?x=1&y=2]]></loc></url></urlset>');
  assert.deepEqual(got, { kind: 'urlset', sitemaps: [], urls: ['https://a.example/p?x=1&y=2'] });
});

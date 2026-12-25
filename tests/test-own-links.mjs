// own-links: each fault goes red, each allowed link stays green, and a check that read nothing never passes.
// A fake fetch stands in for the web; no network.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, writeFileSync, mkdirSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { main, ownDomains, ownLinks, liveSites } from '../site-sweep-lib/own-links.mjs';

const row = (domain, business, extra = {}) => ({ domain, business, repo: domain.split('.')[0], site: 'x', tier: 'keep', ...extra });
const MAP = { rows: [
  row('one.com', 'spry'), row('two.com', 'time-2-read'), row('spryexecutiveos.com', 'spry'),
  row('billionairehighperformancecoach.com', 'spry'), row('client.com', 'friends'), row('clientish.com', 'spry', { tier: 'her-call' }),
  row('family.com', 'porch-and-party'), row('fund.com', 'west-peek'), row('partner.com', 'personal', { repo: 'hey-scooter-taylor' }),
  row('parked.com', 'personal', { repo: 'charm-nest' }), row('oldpage.com', 'personal', { repo: 'old-page' }),
] };
const SITES = { excluded: [{ repo: 'charm-nest', why: 'Parked until she says' }], grid_repos: [{ domain: 'app.two.com' }, { domain: 'client.com' }] };
const REPOS = { rows: [{ repo: 'old-page', category: 'parked' }, { repo: 'one', category: 'mine' }] };
const OWN = ownDomains(MAP);

const files = mkdtempSync(path.join(tmpdir(), 'own-links-'));
const domainsFile = path.join(files, 'domains.json'); writeFileSync(domainsFile, JSON.stringify(MAP));
const sitesFile = path.join(files, 'sites.json'); writeFileSync(sitesFile, JSON.stringify(SITES));
const reposFile = path.join(files, 'repos.json'); writeFileSync(reposFile, JSON.stringify(REPOS));
const dirWith = (body) => {
  const d = mkdtempSync(path.join(tmpdir(), 'own-links-site-'));
  mkdirSync(path.join(d, 'deep'));
  writeFileSync(path.join(d, 'deep', 'page.html'), `<html><body>${body}</body></html>`);
  return d;
};
const run = async (argv, fetchFn) => {
  const lines = [];
  const code = await main(['--domains', domainsFile, ...argv], { fetchFn, log: (l) => lines.push(l) });
  return { code, out: lines.join('\n') };
};

test('our list leaves out clients, family, the fund and other people, and keeps a parked domain', () => {
  assert.deepEqual([...OWN].sort(), ['billionairehighperformancecoach.com', 'oldpage.com', 'one.com', 'parked.com', 'spryexecutiveos.com', 'two.com']);
  assert.deepEqual(liveSites(MAP, SITES, REPOS).sort(), ['app.two.com', 'billionairehighperformancecoach.com', 'one.com', 'spryexecutiveos.com', 'two.com']);
});

test('a link to another of our domains without nofollow is red, with it is green', async () => {
  const bad = await run(['--dir', dirWith('<a href="https://two.com/x" rel="noopener author">t</a>'), '--host', 'one.com']);
  assert.equal(bad.code, 1);
  assert.match(bad.out, /FOLLOWED https:\/\/one\.com\/deep\/page\.html -> https:\/\/two\.com\/x rel="noopener author"/);
  const good = await run(['--dir', dirWith('<a href="https://two.com/x" rel="noopener NOFOLLOW author">t</a>'), '--host', 'one.com']);
  assert.equal(good.code, 0);
  assert.match(good.out, /one\.com: 1 pages read, 1 links to our other domains, 0 followed/);
});

test('subdomains, relative links, other people and the named pair are left alone', () => {
  const html = `<a href="/a">a</a><a href="https://levels.two.com/">b</a><a href="https://www.two.com/">c</a>
    <a href="https://client.com/">d</a><a href="https://apps.apple.com/x">e</a><a href="mailto:hi@one.com">f</a>`;
  assert.equal(ownLinks(html, 'https://two.com/', OWN).cross.length, 0);
  assert.equal(ownLinks('<a href="https://spryexecutiveos.com/">x</a>', 'https://billionairehighperformancecoach.com/', OWN).cross.length, 0);
  assert.equal(ownLinks('<a href="https://one.com/">x</a>', 'https://spryexecutiveos.com/', OWN).cross.length, 1);
  assert.equal(ownLinks('<base href="https://one.com/"><a href="p">x</a>', 'https://two.com/', OWN).cross.length, 1);
  assert.equal(ownLinks('<a href="//ONE.com/">x</a>', 'https://two.com/', OWN).cross.length, 1);
});

test('nothing read is never a pass', async () => {
  const empty = await run(['--dir', mkdtempSync(path.join(tmpdir(), 'own-links-empty-')), '--host', 'one.com']);
  assert.equal(empty.code, 2);
  assert.match(empty.out, /NAMED STOP \[OWN_LINKS_UNREAD\]/);
  const noList = await main(['--domains', path.join(files, 'missing.json')], { log: () => {} });
  assert.equal(noList, 2);
});

const web = (pages, { down = [], redirects = {} } = {}) => async (url) => {
  if (down.some((d) => url.startsWith(d))) throw Object.assign(new Error('down'), { code: 'ECONNREFUSED' });
  if (redirects[url]) return new Response(null, { status: 301, headers: { location: redirects[url] } });
  const u = new URL(url);
  if (u.pathname === '/robots.txt') return new Response('', { status: 404 });
  if (u.pathname === '/sitemap.xml') return new Response(`<urlset><url><loc>https://${u.host}/from-sitemap</loc></url></urlset>`, { headers: { 'content-type': 'application/xml' } });
  return new Response(pages[url] ?? '<html></html>', { headers: { 'content-type': 'text/html' } });
};
const LIVE = ['--sites', sitesFile, '--rps', '1000'];

test('live: a followed link on a sitemap-only page or a linked page is found', async () => {
  const r = await run([...LIVE, '--only', 'one.com'], web({
    'https://one.com/': '<a href="/linked">l</a>',
    'https://one.com/linked': '<a href="https://two.com/">x</a>',
    'https://one.com/from-sitemap': '<a href="https://parked.com/">y</a>',
  }));
  assert.equal(r.code, 1);
  assert.match(r.out, /one\.com: 3 pages read, 2 links to our other domains, 2 followed/);
});

test('live: a site that cannot be read is UNREAD, and the pages read are counted', async () => {
  const r = await run([...LIVE, '--only', 'one.com'], web({}, { down: ['https://one.com/'] }));
  assert.equal(r.code, 2);
  assert.match(r.out, /one\.com: 0 pages read/);
  assert.match(r.out, /NAMED STOP \[OWN_LINKS_UNREAD\]/);
  const capped = await run([...LIVE, '--only', 'one.com', '--cap', '1'], web({ 'https://one.com/': '<a href="/b">b</a>' }));
  assert.equal(capped.code, 2);
  assert.match(capped.out, /stopped at the 1-page cap/);
});

test('live: the named pair holds while the old address serves a page, and ends when it serves none', async () => {
  const pages = { 'https://billionairehighperformancecoach.com/': '<a href="https://spryexecutiveos.com/x">x</a>' };
  const args = [...LIVE, '--only', 'billionairehighperformancecoach.com'];
  const front = { 'https://spryexecutiveos.com/': 'https://billionairehighperformancecoach.com/' };
  const now = await run(args, web(pages, { redirects: front }));
  assert.equal(now.code, 0, 'a redirecting front page alone does not end it');
  const later = await run(args, web(pages, { redirects: { ...front,
    'https://spryexecutiveos.com/from-sitemap': 'https://billionairehighperformancecoach.com/from-sitemap' } }));
  assert.equal(later.code, 1);
  assert.match(later.out, /alias ended: spryexecutiveos\.com/);
  const blind = await run(args, web(pages, { down: ['https://spryexecutiveos.com/'] }));
  assert.equal(blind.code, 2);
  assert.match(blind.out, /could not tell whether spryexecutiveos\.com still serves pages/);
});

test('live: a parked repo is named and not read; an unread registry is never a pass', async () => {
  const r = await run([...LIVE, '--repos', reposFile, '--only', 'one.com'], web({}));
  assert.equal(r.code, 0);
  assert.match(r.out, /not read, parked: oldpage\.com/);
  const lost = await run([...LIVE, '--repos', path.join(files, 'missing.json'), '--only', 'one.com'], web({}));
  assert.equal(lost.code, 2);
  assert.match(lost.out, /NAMED STOP \[OWN_LIST_UNREAD\]/);
});

test('the three publications may link to our sites normally; a link back to them, or from any other site, may not', () => {
  const own = new Set([...OWN, 'founderoperatorlibrary.com', 'memphisvendorlibrary.com', 'professionalresourcelibrary.com']);
  const followed = (from, to) => ownLinks(`<a href="https://${to}/">x</a>`, `https://${from}/`, own).cross.map((c) => c.followed);
  for (const p of ['founderoperatorlibrary.com', 'memphisvendorlibrary.com', 'professionalresourcelibrary.com']) {
    assert.deepEqual(followed(p, 'one.com'), [false]);
    assert.deepEqual(followed('one.com', p), [true]);
  }
  assert.deepEqual(followed('one.com', 'two.com'), [true]);
});

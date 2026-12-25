// own-links (decision of 24 Dec 2026): every link from one of our sites to a DIFFERENT registered domain of ours
// carries rel="nofollow", so search engines do not read our own sites as passing credit to each other. The list of
// our domains is Boss OS's domains map, read at run time, never typed here. Links inside one registered domain stay
// followed. A page that cannot be read is UNREAD, never clean.
//
//   node own-links.mjs --domains domains.json --sites sites.json [--repos repos.json] [--only a.com,b.com]
//                      [--cap N] [--rps N]                                                       live
//   node own-links.mjs --domains domains.json --dir <built html folder> --host <its domain>                  offline
//
// Exit 0 clean, 1 a followed link to another of our domains, 2 something was not read (or nothing was).
// Not read by this: links a script writes into the page after it loads.
import { readHtml } from './dom.mjs';
import { readdirSync, readFileSync, statSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { bareHost, makeCtx, fetchChain, parseSitemap, tokens } from './site-sweep.mjs';

const OUR_BUSINESSES = new Set(['spry', 'time-2-read', 'brokerage', 'personal']);
// The map files these under "personal" but they are other people's sites.
const NOT_OURS = new Set(['hey-scooter-taylor', 'william-hurley']);
// Named pairs that are one site. Each ends by itself once the old address serves none of its own pages.
export const ALIASES = [{
  old: 'spryexecutiveos.com', now: 'billionairehighperformancecoach.com',
  why: 'one site, one deployment; the old address is being retired into the new one and still holds 50 canonical pages reached from the header menu (24 Dec 2026)',
}];
// Owner's decision of 25 Dec 2026 ("TAKE THIS OFF"): the three library publications link to our sites with normal
// links. Only links FROM these addresses are excused; every other site of ours still carries nofollow.
export const FOLLOWED_FROM = new Set(['founderoperatorlibrary.com', 'memphisvendorlibrary.com', 'professionalresourcelibrary.com']);
const SKIP_EXT = /\.(png|jpe?g|gif|webp|avif|svg|ico|css|js|mjs|json|xml|txt|pdf|zip|gz|mp4|mp3|woff2?|ttf|webmanifest|csv|ics|xlsx?|docx?)$/i;

export const registered = (host) => bareHost(String(host)).replace(/\.$/, '').split('.').slice(-2).join('.');

export function ownDomains(map) {
  const rows = new Map(map.rows.map((r) => [r.domain, r]));
  return new Set(map.rows.filter((r) => OUR_BUSINESSES.has(r.business) && r.tier !== 'her-call' && !NOT_OURS.has(r.repo)
    && (!r.redirects_to || OUR_BUSINESSES.has(rows.get(registered(r.redirects_to))?.business)))
    .map((r) => registered(r.domain)));
}

// The hosts to read live: our domains that serve pages, plus our subdomain sites from the sites map.
// Domains whose repo is parked in either registry are not read (nobody works on them); main() names them.
export function liveSites(map, sites, repos = { rows: [] }) {
  const own = ownDomains(map);
  const parked = new Set([...sites.excluded.filter((x) => x.why.startsWith('Parked')),
    ...repos.rows.filter((x) => x.category === 'parked')].map((x) => x.repo));
  const skip = new Set(map.rows.filter((r) => parked.has(r.repo) || r.moved_to).map((r) => r.domain));
  const hosts = map.rows.filter((r) => own.has(registered(r.domain)) && r.site && !r.redirects_to && r.tier !== 'retire' && !skip.has(r.domain))
    .map((r) => r.domain);
  for (const g of sites.grid_repos) if (own.has(registered(g.domain)) && !skip.has(g.domain)) hosts.push(bareHost(g.domain));
  return [...new Set(hosts)];
}

const aliased = (a, b, aliases) => aliases.some((x) => (x.old === a && x.now === b) || (x.old === b && x.now === a));

const unreadable = (res) => Boolean(res.error) || res.status >= 500 || res.status === 403 || res.status === 429;

// Does the old address of a named pair still serve a page of its own? Its front page may redirect long before its
// pages do, so this asks the pages its sitemap lists. null means it could not be read.
export async function oldStillServes(old, ctx) {
  const onOld = (url) => { try { return bareHost(new URL(url).hostname) === old; } catch { return false; } };
  const maps = [`https://${old}/sitemap.xml`]; const pages = [];
  for (let i = 0; i < maps.length && i < 10; i++) {
    const res = await fetchChain(maps[i], ctx);
    if (unreadable(res)) return null;
    if (res.status !== 200) continue;
    const sm = parseSitemap(res.text);
    maps.push(...sm.sitemaps.filter((s) => onOld(s) && !maps.includes(s)));
    pages.push(...sm.urls.filter(onOld));
  }
  for (const url of (pages.length ? pages : [`https://${old}/`]).slice(0, 60)) {
    const res = await fetchChain(url, ctx);
    if (unreadable(res)) return null;
    if (res.status === 200 && onOld(res.final)) return true;
  }
  return false;
}

// Every link on one page that goes to another registered domain of ours, and whether it says nofollow.
export function ownLinks(html, pageUrl, own, aliases = ALIASES) {
  const find = readHtml(html);
  let base = pageUrl;
  try { base = new URL(find('base[href]')[0]?.attribs.href || pageUrl, pageUrl).href; } catch { /* a broken <base> is ignored by browsers too */ }
  const here = registered(new URL(pageUrl).hostname);
  const cross = []; const all = [];
  for (const el of find('a[href], area[href]')) {
    let u; try { u = new URL(el.attribs.href.trim(), base); } catch { continue; }
    if (!/^https?:$/.test(u.protocol)) continue;
    all.push(u);
    const there = registered(u.hostname);
    if (!own.has(there) || there === here || aliased(here, there, aliases)) continue;
    const rel = el.attribs.rel || '';
    cross.push({ page: pageUrl, target: u.href, rel, followed: !FOLLOWED_FROM.has(here) && !tokens(rel).includes('nofollow') });
  }
  return { cross, all };
}

const htmlFiles = (dir) => readdirSync(dir).flatMap((n) => {
  if (n === 'node_modules' || n.startsWith('.')) return [];
  const f = path.join(dir, n);
  return statSync(f).isDirectory() ? htmlFiles(f) : /\.html?$/i.test(n) ? [f] : [];
});

export function readDir(dir, host, own, aliases = ALIASES) {
  const r = { site: host, pages: 0, cross: [], unread: [] };
  for (const f of htmlFiles(dir)) {
    const rel = path.relative(dir, f).split(path.sep).join('/');
    r.cross.push(...ownLinks(readFileSync(f, 'utf8'), `https://${host}/${rel}`, own, aliases).cross);
    r.pages++;
  }
  if (!r.pages) r.unread.push(`${dir}: no .html file`);
  return r;
}

export async function readSite(host, own, ctx, { cap = 6000, aliases = ALIASES, hosts = [] } = {}) {
  const r = { site: host, pages: 0, cross: [], unread: [], gone: 0 };
  const queue = []; const seen = new Set(); const done = new Set();
  const listed = new Set(hosts);
  const mine = (h) => bareHost(h) === host || (registered(h) === registered(host) && !listed.has(bareHost(h)));
  const push = (raw) => {
    let u; try { u = new URL(raw); } catch { return; }
    if (!/^https?:$/.test(u.protocol) || !mine(u.hostname) || u.search || SKIP_EXT.test(u.pathname) || u.pathname.includes('/cdn-cgi/')) return;
    const clean = `https://${u.host}${u.pathname}`;
    if (!seen.has(clean)) { seen.add(clean); queue.push(clean); }
  };
  const get = async (url) => { const res = await fetchChain(url, ctx); ctx.cache.clear(); return res; };
  push(`https://${host}/`);
  const robots = await get(`https://${host}/robots.txt`);
  const maps = [...new Set([`https://${host}/sitemap.xml`, ...[...(robots.text || '').matchAll(/^\s*sitemap:\s*(\S+)/gim)].map((m) => m[1])])];
  for (let i = 0; i < maps.length && i < 200; i++) {
    const res = await get(maps[i]);
    if (res.error || res.status >= 500 || res.status === 403 || res.status === 429) { r.unread.push(`${maps[i]}: ${res.error || res.status}`); continue; }
    if (res.status !== 200) continue;
    const sm = parseSitemap(res.text);
    maps.push(...sm.sitemaps.filter((s) => !maps.includes(s)));
    sm.urls.forEach(push);
  }
  let refused = 0;
  for (let i = 0; i < queue.length; i++) {
    if (r.pages >= cap) { r.unread.push(`stopped at the ${cap}-page cap with ${queue.length - i} addresses left`); break; }
    const res = await get(queue[i]);
    if (res.error || res.status >= 500 || res.status === 403 || res.status === 429) {
      r.unread.push(`${queue[i]}: ${res.error || res.status}`);
      if ((res.status === 403 || res.status === 429) && ++refused >= 3) { r.unread.push(`${host} refused three times; stopped reading it`); break; }
      continue;
    }
    if (res.status !== 200) { r.gone++; continue; }
    if (!/html/i.test(res.type) || !mine(new URL(res.final).hostname)) continue;
    const key = res.final.split(/[?#]/)[0];
    if (done.has(key)) continue;
    done.add(key); r.pages++;
    const page = ownLinks(res.text, res.final, own, aliases);
    r.cross.push(...page.cross);
    page.all.forEach((u) => push(u.href));
  }
  if (!r.pages) r.unread.push(`${host}: no page read`);
  return r;
}

export function report(results, log = console.log) {
  let pages = 0, cross = 0, followed = 0, unread = 0;
  for (const r of results) {
    const bad = r.cross.filter((c) => c.followed);
    pages += r.pages; cross += r.cross.length; followed += bad.length; unread += r.unread.length;
    log(`${r.site}: ${r.pages} pages read, ${r.cross.length} links to our other domains, ${bad.length} followed${r.gone ? `, ${r.gone} addresses not found` : ''}`);
    for (const c of bad.slice(0, 10)) log(`  FOLLOWED ${c.page} -> ${c.target} rel="${c.rel}"`);
    if (bad.length > 10) log(`  ... and ${bad.length - 10} more`);
    for (const u of r.unread.slice(0, 10)) log(`  UNREAD ${u}`);
    if (r.unread.length > 10) log(`  ... and ${r.unread.length - 10} more unread`);
  }
  log(`OUTPUT ${pages} pages read (${results.length} sites, ${cross} links between our domains, ${followed} followed, ${unread} unread)`);
  if (followed) { log(`NAMED STOP [OWN_LINK_FOLLOWED] ${followed} links between our domains lack rel="nofollow"`); return 1; }
  if (unread || !pages) { log(`NAMED STOP [OWN_LINKS_UNREAD] ${unread} reads failed, ${pages} pages read`); return 2; }
  return 0;
}

export async function main(argv, { fetchFn, log = console.log } = {}) {
  const arg = (n) => { const i = argv.indexOf(`--${n}`); return i === -1 ? '' : argv[i + 1]; };
  const json = (n) => JSON.parse(readFileSync(arg(n), 'utf8'));
  let map, own;
  try { map = json('domains'); own = ownDomains(map); } catch (e) { log(`NAMED STOP [OWN_LIST_UNREAD] --domains: ${e.message}`); return 2; }
  if (own.size < 2) { log(`NAMED STOP [OWN_LIST_UNREAD] ${own.size} domains of ours in the map`); return 2; }
  if (arg('dir')) {
    const host = bareHost(arg('host') || '');
    if (!host) { log('NAMED STOP [OWN_LINKS_UNREAD] --dir needs --host'); return 2; }
    return report([readDir(arg('dir'), host, own)], log);
  }
  let hosts;
  try {
    const sites = json('sites');
    hosts = liveSites(map, sites, arg('repos') ? json('repos') : undefined);
    const parked = liveSites(map, sites).filter((h) => !hosts.includes(h));
    if (parked.length) log(`not read, parked: ${parked.join(', ')}`);
  } catch (e) { log(`NAMED STOP [OWN_LIST_UNREAD] --sites or --repos: ${e.message}`); return 2; }
  const ctx = makeCtx({ rps: Number(arg('rps')) || 4, ...(fetchFn ? { fetch: fetchFn } : {}) });
  const only = arg('only') ? arg('only').split(',') : [];
  const aliases = []; const results = [];
  for (const a of ALIASES) {
    const serves = await oldStillServes(a.old, ctx);
    if (serves === false) { log(`alias ended: ${a.old} no longer serves a page of its own`); continue; }
    aliases.push(a); log(`alias: ${a.old} and ${a.now} are read as one site (${a.why})`);
    if (serves === null) results.push({ site: `${a.old} (named pair)`, pages: 0, cross: [], unread: [`could not tell whether ${a.old} still serves pages`] });
  }
  ctx.cache.clear();
  for (const host of hosts) {
    if (only.length && !only.includes(host)) continue;
    const r = await readSite(host, own, ctx, { cap: Number(arg('cap')) || 6000, aliases, hosts });
    results.push(r);
    log(`read ${host}: ${r.pages} pages`);
  }
  return report(results, log);
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) process.exitCode = await main(process.argv.slice(2));

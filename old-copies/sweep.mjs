#!/usr/bin/env node
// Old copies of a Cloudflare Pages site redirect to the live one (her ask 29 Dec 2026).
// A branch preview address (<branch>.<project>.pages.dev) keeps serving after its pull request is
// merged, with no production secrets: a visitor's form there is lost. This publishes a redirect-only
// preview deployment over every such address: 308, same path and query, to the live domain.
// Nothing is deleted. Pushing the branch again rebuilds the preview over the redirect.
// A branch that a custom domain points at by CNAME is a site someone uses: it is kept.
//
//   node sweep.mjs                    read only: what it would do
//   node sweep.mjs --apply            publish the redirects
//   node sweep.mjs --apply --only=<project>/<branch>
// Needs CLOUDFLARE_ACCOUNT_ID, CLOUDFLARE_API_TOKEN (Pages edit, DNS read) and a signed-in `gh`.
// Anything it cannot read is "unknown": left serving, named, and the run exits 1.
import { execFile, execFileSync } from 'node:child_process';
import { promises as dns } from 'node:dns';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { homedir, tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { promisify } from 'node:util';

export const MARK = 'old-copy-redirect';
// A branch GitHub has never seen (a hand-made preview someone is testing) is left serving this long.
export const UNPUSHED_DAYS = 3;

export function workerSource(host) {
  return `export default { fetch(request) {
  const url = new URL(request.url);
  return new Response(null, { status: 308, headers: { location: 'https://${host}' + url.pathname + url.search, 'cache-control': 'no-store' } });
} };
`;
}

/** The one live host: the configured one, else the only custom domain, else the project's own pages.dev. */
export function targetHost(project, config) {
  const set = config.targets?.[project.name];
  if (set) return set;
  const custom = (project.domains || []).filter((d) => !d.endsWith('.pages.dev'));
  if (custom.length === 1) return custom[0];
  return custom.length === 0 ? project.subdomain : null;
}

export function repoOf(project, config) {
  const c = project.source?.config;
  if (c?.owner && c?.repo_name) return `${c.owner}/${c.repo_name}`;
  return config.repos?.[project.name] || null;
}

export const aliasSlug = (branch) => branch.toLowerCase().replace(/[^a-z0-9]/g, '-').slice(0, 28).replace(/^-+|-+$/g, '');

/** Preview deployments, newest first, grouped by the branch address they serve. */
export function aliasGroups(deployments) {
  const groups = new Map();
  const sorted = [...deployments].sort((a, b) => String(b.created_on).localeCompare(String(a.created_on)));
  for (const d of sorted) {
    if (d.environment !== 'preview' || !d.aliases?.length) continue;
    const branch = d.deployment_trigger?.metadata?.branch || '';
    const key = [...d.aliases].sort().join(' ');
    if (!groups.has(key)) {
      const message = d.deployment_trigger?.metadata?.commit_message || '';
      groups.set(key, { aliases: d.aliases, branch, at: d.created_on, done: message.startsWith(MARK), branches: new Set() });
    }
    if (branch) groups.get(key).branches.add(branch);
  }
  return [...groups.values()];
}

/** Every page of a GitHub list; null when the repo answers 404. */
function readAll(gh, path) {
  const out = [];
  for (let page = 1; ; page += 1) {
    const got = gh(`${path}${path.includes('?') ? '&' : '?'}per_page=100&page=${page}`);
    if (got === null) return null;
    out.push(...got);
    if (got.length < 100) return out;
  }
}

/** All pull requests and branch heads of one repo, in a few calls (the GitHub budget is shared). Throws when unread. */
export function repoState(gh, repo) {
  const prs = readAll(gh, `repos/${repo}/pulls?state=all`);
  const branches = readAll(gh, `repos/${repo}/branches`);
  // A repo we cannot see answers 404 (or nothing), which would read as "every branch deleted".
  if (prs === null || !branches?.length) throw new Error('repo not readable');
  return { owner: repo.split('/')[0], prs, heads: new Map(branches.map((b) => [b.name, b.commit.sha])) };
}

/**
 * Asked only about branches no open pull request names (plan() keeps those first).
 * 'open'  = work still in progress: a branch with commits no pull request holds.
 * 'stale' = the branch is gone, or every commit on it went through a PR that is now closed.
 * 'gone'  = no such branch and no pull request ever named it: deleted, or never pushed.
 */
export function branchState(state, branch) {
  const mine = state.prs.filter((p) => p.head?.label === `${state.owner}:${branch}`);
  const head = state.heads.get(branch);
  if (!head) return mine.length ? 'stale' : 'gone';
  return mine.some((p) => p.head.sha === head) ? 'stale' : 'open';
}

/** What to do with every branch address of one project. Pure but for `gh`. */
export function plan(project, deployments, config, gh, now = Date.now(), seen = new Map(), pins = new Set()) {
  const rows = [];
  const row = (action, extra) => rows.push({ project: project.name, action, ...extra });
  if (config.skip?.[project.name]) return row('skip', { why: config.skip[project.name] }), rows;
  const groups = aliasGroups(deployments);
  if (!groups.length) return rows;
  const host = targetHost(project, config);
  const repo = repoOf(project, config);
  if (!host) return row('unknown', { why: 'several custom domains: name the live one in config.targets' }), rows;
  if (!repo) return row('unknown', { why: 'source repo not known: name it in config.repos' }), rows;
  if (!project.canonical_deployment) return row('skip', { why: 'no production deployment to send people to' }), rows;
  let state;
  try {
    if (!seen.has(repo)) seen.set(repo, repoState(gh, repo));
    state = seen.get(repo);
  } catch (e) {
    return row('unknown', { why: e.message }), rows;
  }
  const openHeads = new Set(state.prs.filter((p) => p.state === 'open').map((p) => aliasSlug(p.head.ref)));
  for (const g of groups) {
    const url = g.aliases[0];
    const at = { url, branch: g.branch, host };
    const names = [...g.branches];
    if (g.done) row('done', at);
    else if (!g.branch) row('unknown', { ...at, why: 'deployment carries no branch' });
    else if ([project.production_branch, 'main', 'master', 'production'].includes(g.branch)) row('keep', { ...at, why: 'production branch name' });
    else if (g.aliases.some((a) => !new URL(a).hostname.endsWith('.pages.dev') || pins.has(new URL(a).hostname))) row('keep', { ...at, why: 'a custom domain points here' });
    else if (names.some((b) => openHeads.has(aliasSlug(b)))) row('keep', { ...at, why: 'open pull request' });
    else {
      const states = names.map((b) => branchState(state, b));
      if (states.includes('open')) row('keep', { ...at, why: 'unmerged work on the branch' });
      else if (states.includes('gone') && !(now - Date.parse(g.at) >= UNPUSHED_DAYS * 86400000)) row('keep', { ...at, why: 'branch not on GitHub, built in the last days' });
      else row('redirect', at);
    }
  }
  return rows;
}

export function ghApi(path) {
  try {
    return JSON.parse(execFileSync('gh', ['api', path], { encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'], maxBuffer: 64 * 1024 * 1024 }));
  } catch (e) {
    if (/HTTP 404/.test(String(e.stderr))) return null;
    throw new Error(`GitHub read failed: ${String(e.stderr || e.message).trim().slice(0, 120)}`);
  }
}

async function cf(path, root = `/accounts/${process.env.CLOUDFLARE_ACCOUNT_ID}`) {
  const res = await fetch(`https://api.cloudflare.com/client/v4${root}${path}`, {
    headers: { Authorization: `Bearer ${process.env.CLOUDFLARE_API_TOKEN}` },
    signal: AbortSignal.timeout(30000),
  });
  const body = await res.json();
  if (!body.success) throw new Error(`Cloudflare read failed (${res.status} ${body.errors?.[0]?.message || ''})`);
  return body;
}

/**
 * Every row of a paged Cloudflare list, each once. Pages can shift between two reads (one row repeats and
 * another is never listed), so the rows are counted against Cloudflare's total and read again when they differ.
 * A list still not whole after three reads, or one with no total, throws: part of a list is not the list.
 */
export async function all(path, perPage, root, read = cf) {
  let short;
  for (let attempt = 0; attempt < 3; attempt += 1) {
    const rows = new Map();
    let info;
    for (let page = 1; ; page += 1) {
      const body = await read(`${path}${path.includes('?') ? '&' : '?'}page=${page}&per_page=${perPage}`, root);
      for (const r of body.result) rows.set(r.id, r);
      info = body.result_info || {};
      if (page >= info.total_pages || !body.result.length) break;
    }
    if (rows.size === info.total_count) return [...rows.values()];
    short = `${rows.size} of ${info.total_count ?? 'an unknown total'}`;
  }
  throw new Error(`Cloudflare list is not whole (${short}): ${path}`);
}

/**
 * The CNAME targets of a custom domain. The record in its zone is the truth (a proxied record is invisible
 * to public DNS); a zone this token cannot see is read from public DNS. Throws when neither can say.
 */
export function cnameReader({ read = all, resolveCname = dns.resolveCname, resolve4 = dns.resolve4 } = {}) {
  let zones;
  const none = (e) => {
    if (e.code === 'ENODATA' || e.code === 'ENOTFOUND') return [];
    throw e;
  };
  return async (domain) => {
    zones ||= (await read('/zones', 50, '')).filter((z) => z.status === 'active').sort((a, b) => b.name.length - a.name.length);
    const zone = zones.find((z) => domain === z.name || domain.endsWith(`.${z.name}`));
    if (zone) return (await read(`/zones/${zone.id}/dns_records?type=CNAME&name=${domain}`, 100, '')).map((r) => r.content);
    const targets = await resolveCname(domain).catch(none);
    if (targets.length) return targets;
    if ((await resolve4(domain).catch(none)).length) throw new Error(`cannot see what ${domain} points at`);
    return [];
  };
}

async function publish(row) {
  const dir = mkdtempSync(join(tmpdir(), 'old-copy-'));
  writeFileSync(join(dir, '_worker.js'), workerSource(row.host));
  await promisify(execFile)('npx', ['--yes', 'wrangler@4', 'pages', 'deploy', dir, `--project-name=${row.project}`, `--branch=${row.branch}`,
    '--commit-dirty=true', `--commit-message=${MARK} to ${row.host}`], { cwd: dir, timeout: 180000, maxBuffer: 16 * 1024 * 1024 });
}

// Cloudflare deletes a deployment older than 30 days unless it is among the project's 100 most recent
// (production and preview together) or is the live one. Each redirect is a new deployment and takes one
// of those 100 places. That only costs something when a place holds a deployment already past 30 days:
// it survives because of its place. A younger one keeps its own 30 days either way. So copies are held
// only on such a project, with SPARE places left for the site's own deploys (her go, 29 Dec 2026).
export const KEPT = 100;
export const SPARE = 10;
export const KEEP_DAYS = 30;

/** How many redirects this project can take before one costs it a deployment Cloudflare would have kept. */
export function room(deployments, now) {
  const newest = deployments.map((d) => Date.parse(d.created_on)).sort((x, y) => y - x).slice(0, KEPT);
  if (newest.some(Number.isNaN)) throw new Error('a deployment has no readable date');
  const saved = newest.some((at) => now - at > KEEP_DAYS * 864e5);
  return saved ? Math.max(0, KEPT - SPARE - deployments.length) : Infinity;
}

const alive = (pid) => {
  try { process.kill(pid, 0); return true; } catch (e) { return e.code === 'EPERM'; }
};

// One publishing run at a time: two would each count the same free slots and fill them twice.
export function takeLock(path) {
  try { writeFileSync(path, String(process.pid), { flag: 'wx' }); } catch (e) {
    if (e.code !== 'EEXIST') throw e;
    const owner = Number(readFileSync(path, 'utf8'));
    if (owner > 0 && alive(owner)) throw Object.assign(new Error(`another run (process ${owner}) is publishing; nothing was read or published (lock: ${path})`), { stop: 'OLD_COPIES_ALREADY_RUNNING' });
    writeFileSync(path, String(process.pid)); // left by a run that died
  }
  return () => rmSync(path, { force: true });
}

export async function run(argv, { lock = join(homedir(), '.old-copies.lock'), ...opts }) {
  const release = argv.includes('--apply') ? takeLock(lock) : () => {};
  try { return await sweep(argv, opts); } finally { release(); }
}

async function sweep(argv, { list = all, gh = ghApi, deploy = publish, cnames = cnameReader(), config, log = console.log, now = Date.now(), clock = Date.now }) {
  const apply = argv.includes('--apply');
  // A night publishes for this long, then stops cleanly; what is left is counted and taken next run.
  const minutes = Number(argv.find((a) => a.startsWith('--minutes='))?.slice(10) ?? Infinity);
  if (!(minutes > 0)) throw new Error('--minutes needs a number above 0');
  const until = clock() + minutes * 60000;
  const only = argv.find((a) => a.startsWith('--only='))?.slice(7);
  const first = config.first || [];
  const rank = (p) => (first.includes(p.name) ? first.indexOf(p.name) : first.length);
  // Sites that take sign-ups or money go first (config.first).
  const projects = (await list('/pages/projects', 10)).sort((x, y) => rank(x) - rank(y));
  if (!projects.length) throw new Error('no Pages projects read');
  const counts = { redirect: 0, redirected: 0, held: 0, later: 0, done: 0, keep: 0, skip: 0, unknown: 0, failed: 0 };
  const seen = new Map();
  const tally = (r) => {
    counts[r.action] += 1;
    if (r.action !== 'done' && r.action !== 'keep') log([r.action, r.project, r.url || '', r.why || (r.host ? `-> ${r.host}` : '')].join(' '));
  };
  for (const project of projects) {
    if (only && !only.startsWith(`${project.name}/`)) continue;
    let rows;
    let deployments = [];
    try {
      const skipped = config.skip?.[project.name];
      // Production and preview together: both count towards the 100 Cloudflare keeps.
      deployments = skipped ? [] : await list(`/pages/projects/${project.name}/deployments`, 25);
      const pins = new Set();
      for (const d of skipped ? [] : project.domains || []) {
        if (d.endsWith('.pages.dev')) continue;
        for (const target of await cnames(d)) pins.add(target.toLowerCase().replace(/\.$/, ''));
      }
      rows = plan(project, deployments, config, gh, now, seen, pins);
    } catch (e) {
      rows = [{ project: project.name, action: 'unknown', why: e.message }];
    }
    const todo = [];
    for (const r of rows) {
      if (only && r.action !== 'unknown' && `${r.project}/${r.branch}` !== only) continue;
      if (r.action === 'redirect') todo.push(r);
      else tally(r);
    }
    let fits = 0;
    if (todo.length) {
      try { fits = room(deployments, now); } catch (e) { todo.length = 0; tally({ project: project.name, action: 'unknown', why: e.message }); }
    }
    const held = todo.splice(fits);
    if (held.length) {
      counts.held += held.length;
      log(`held ${project.name} ${held.length} old copies: publishing would push out deployments older than ${KEEP_DAYS} days that Cloudflare still keeps (${deployments.length} there, ${KEPT} kept, ${SPARE} left free)`);
    }
    if (!apply) todo.splice(0).forEach(tally);
    // Planned and published one project at a time, so a plan is never hours old when it is acted on.
    // One publish at a time: five at once, Cloudflare refused 23 of 57 and then 11 of 19 (nearly all
    // "Failed to publish your Function ... Unknown internal error", 29 Dec 2026), and a refused
    // publish still takes one of the free deployment slots counted above.
    for (const [i, r] of todo.entries()) {
      if (clock() >= until) {
        counts.later += todo.length - i;
        log(`later ${project.name} ${todo.length - i} old copies: the time for this run is up`);
        break;
      }
      try {
        await deploy(r);
        r.action = 'redirected';
      } catch (e) {
        r.action = 'failed';
        r.why = String(e.stderr || e.message).trim().split('\n').slice(-3).join(' ').slice(0, 200);
      }
      tally(r);
    }
  }
  log(`${projects.length} projects; ${Object.entries(counts).map(([k, v]) => `${k}=${v}`).join(' ')}${apply ? '' : ' (read only)'}`);
  // Floor 0: a day with no newly closed branch has nothing to redirect; anything unread exits 1.
  if (apply) log(`HELD ${counts.held} old copies left serving, so no older deployment is lost`);
  if (apply) log(`LATER ${counts.later} old copies left for the next run`);
  if (apply) log(`NEEDED ${counts.unknown ? 'unknown' : counts.redirected + counts.failed} old copies needing a redirect`);
  if (apply) log(`OUTPUT ${counts.redirected} old copies redirected`);
  return counts.unknown || counts.failed ? 1 : 0;
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const config = JSON.parse(readFileSync(new URL('./config.json', import.meta.url), 'utf8'));
  run(process.argv.slice(2), { config }).then((code) => process.stdout.write('', () => process.exit(code)), (e) => { console.error(`NAMED STOP [${e.stop ?? 'OLD_COPIES_UNREAD'}] ${e.message}`); process.exit(1); });
}

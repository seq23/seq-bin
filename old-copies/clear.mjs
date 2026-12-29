#!/usr/bin/env node
// Deletes old frozen copies of a Cloudflare Pages site (her words 29 Dec 2026: "delete them").
// Every build keeps its own address (<hash>.<project>.pages.dev) and nothing can redirect it: a visitor's
// form there is lost. Kept: the live build, the newest build, the ROLLBACKS live builds before it, everything
// for open work, any build named in config.keep or not held in GitHub, any build a branch address still serves (sweep.mjs turns those into redirects), and any
// preview younger than GRACE_DAYS. Parked and retired sites, and any project not fully read, lose nothing.
// Never uses Cloudflare's `force`. Each deletion is written to a record with its commit, so it can be rebuilt.
//
//   node clear.mjs                                   read only: how many each site would lose
//   node clear.mjs --apply [--only=<project>] [--minutes=N]
import { appendFileSync, readFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { all, aliasSlug, branchState, cnameReader, ghApi, plan, repoOf, repoState, takeLock } from './sweep.mjs';

export const ROLLBACKS = 10;
export const GRACE_DAYS = 3;
const PER_SECOND = 3; // Cloudflare allows 1,200 calls in 5 minutes for everything this account runs
const DAY = 864e5;

// A copy may go only when GitHub holds what built it. Uploaded with no commit: kept. Uploaded with unsaved changes: kept,
// unless its label is one only our own workflows write.
const BY_WORKFLOW = /^(deploy [0-9a-f]{7}|preview \S+$|STAGING_[A-Z]+:|Merge [0-9a-f]{40} into )/;
const inGit = ({ commit_hash: hash, commit_dirty: dirty, commit_message: message = '' } = {}) => Boolean(hash) && (!dirty || BY_WORKFLOW.test(message));

const branchOf = (d) => d.deployment_trigger?.metadata?.branch || '';

/** The deployments of one project that may go. Throws when anything about it is not known. */
export function clearable(project, deployments, config, gh, now, pins = new Set()) {
  if (config.skip?.[project.name]) return [];
  const live = project.canonical_deployment?.id;
  if (!live) return [];
  if (!deployments.some((d) => d.id === live)) throw new Error('the live deployment is not in the list');
  if (deployments.some((d) => !d.id || Number.isNaN(Date.parse(d.created_on)))) throw new Error('a deployment has no id or date');
  const seen = new Map();
  const rows = plan(project, deployments, config, gh, now, seen, pins);
  const unread = rows.find((r) => r.action === 'unknown');
  if (unread) throw new Error(unread.why);
  const repo = repoOf(project, config);
  if (!repo) throw new Error('source repo not known: name it in config.repos');
  const state = seen.get(repo) || repoState(gh, repo);
  const kept = new Set([project.production_branch, 'main', 'master', 'production'].filter(Boolean).map(aliasSlug));
  for (const p of state.prs) if (p.state === 'open') kept.add(aliasSlug(p.head.ref));
  for (const r of rows) if (r.action === 'keep') kept.add(aliasSlug(r.branch));
  const newest = [...deployments].sort((a, b) => Date.parse(b.created_on) - Date.parse(a.created_on));
  const named = config.keep?.[project.name] || {};
  let rollbacks = 0;
  return newest.filter((d) => {
    if (d.id === live || d.id === project.latest_deployment?.id) return false;
    if (d.latest_stage?.name !== 'deploy' || d.latest_stage?.status !== 'success') return false; // serves nothing
    const mayGo = inGit(d.deployment_trigger?.metadata) && !Object.keys(named).some((id) => d.id.startsWith(id));
    if (d.environment === 'production') return ++rollbacks > ROLLBACKS && mayGo;
    if (!mayGo) return false;
    if (d.environment !== 'preview' || d.aliases?.length) return false;
    const branch = branchOf(d);
    if (!branch || kept.has(aliasSlug(branch))) return false;
    return now - Date.parse(d.created_on) >= GRACE_DAYS * DAY && branchState(state, branch) !== 'open';
  });
}

const sleep = (ms) => new Promise((ok) => setTimeout(ok, ms));

export async function removeOne(project, id, { ask = fetch, wait = sleep } = {}) {
  for (let attempt = 0; ; attempt += 1) {
    const res = await ask(`https://api.cloudflare.com/client/v4/accounts/${process.env.CLOUDFLARE_ACCOUNT_ID}/pages/projects/${project}/deployments/${id}`, {
      method: 'DELETE', headers: { Authorization: `Bearer ${process.env.CLOUDFLARE_API_TOKEN}` }, signal: AbortSignal.timeout(30000),
    });
    if (res.ok || res.status === 404) return;
    if (attempt < 5 && (res.status === 429 || res.status >= 500)) { await wait(res.status === 429 ? 60000 : 5000); continue; }
    const body = await res.json().catch(() => ({}));
    throw new Error(`${res.status} ${body.errors?.[0]?.message || ''}`.trim());
  }
}

export async function run(argv, { list = all, gh = ghApi, cnames = cnameReader(), remove = removeOne, config, log = console.log,
  record = (row) => appendFileSync(join(homedir(), 'Library/Logs/old-copies-cleared.jsonl'), `${JSON.stringify(row)}\n`),
  clock = Date.now, pace = 1000 / PER_SECOND, lock = join(homedir(), '.old-copies-clear.lock') }) {
  const apply = argv.includes('--apply');
  const only = argv.find((a) => a.startsWith('--only='))?.slice(7);
  const minutes = Number(argv.find((a) => a.startsWith('--minutes='))?.slice(10) ?? Infinity);
  if (!(minutes > 0)) throw new Error('--minutes needs a number above 0');
  const release = apply ? takeLock(lock) : () => {};
  try {
    const until = clock() + minutes * 60000;
    const first = config.first || [];
    const rank = (n) => (first.includes(n) ? first.indexOf(n) : first.length);
    const names = (await list('/pages/projects', 10)).map((p) => p.name).filter((n) => !only || n === only).sort((x, y) => rank(x) - rank(y));
    if (!names.length) throw new Error('no Pages projects read');
    const n = { deleted: 0, failed: 0, unread: 0, later: 0, would: 0 };
    let straight = 0;
    for (const name of names) {
      let gone;
      let total;
      try {
        // Read again for each project: the live build may have changed since the run began.
        const project = (await list('/pages/projects', 10)).find((p) => p.name === name);
        if (!project) continue;
        const deployments = config.skip?.[name] ? [] : await list(`/pages/projects/${name}/deployments`, 25);
        const pins = new Set();
        for (const d of config.skip?.[name] ? [] : project.domains || []) {
          if (!d.endsWith('.pages.dev')) for (const t of await cnames(d)) pins.add(t.toLowerCase().replace(/\.$/, ''));
        }
        gone = clearable(project, deployments, config, gh, clock(), pins);
        total = deployments.length;
      } catch (e) {
        n.unread += 1;
        log(`unread ${name}: ${e.message}; nothing deleted`);
        continue;
      }
      if (gone.length) log(`${apply ? 'deleting' : 'would delete'} ${name} ${gone.length} of ${total}`);
      if (!apply) { n.would += gone.length; continue; }
      for (const [i, d] of gone.entries()) {
        if (clock() >= until || straight >= 20) { n.later += gone.length - i; break; }
        const began = Date.now();
        try {
          await remove(name, d.id);
          record({ at: new Date(clock()).toISOString(), project: name, id: d.id, environment: d.environment, branch: branchOf(d), commit: d.deployment_trigger?.metadata?.commit_hash || '', built: d.created_on });
          n.deleted += 1;
          straight = 0;
        } catch (e) {
          n.failed += 1;
          straight += 1;
          log(`failed ${name} ${d.id}: ${String(e.message).slice(0, 160)}`);
        }
        await sleep(Math.max(0, pace - (Date.now() - began)));
      }
    }
    log(apply ? `CLEARED ${n.deleted} old frozen copies deleted; failed=${n.failed} unread=${n.unread} left for the next run=${n.later}` : `WOULD CLEAR ${n.would} old frozen copies; unread=${n.unread} (read only)`);
    return n.failed || n.unread ? 1 : 0;
  } finally { release(); }
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const config = JSON.parse(readFileSync(new URL('./config.json', import.meta.url), 'utf8'));
  run(process.argv.slice(2), { config }).then((code) => process.stdout.write('', () => process.exit(code)), (e) => { console.error(`NAMED STOP [${e.stop ?? 'OLD_COPIES_CLEAR_UNREAD'}] ${e.message}`); process.exit(1); });
}

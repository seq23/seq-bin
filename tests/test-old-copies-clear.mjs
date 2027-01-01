// Old frozen copies are deleted; the live build, rollbacks, open work and anything unread are not (old-copies/clear.mjs).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, readFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { clearable, removeOne, run, ROLLBACKS } from '../old-copies/clear.mjs';
import { plan } from '../old-copies/sweep.mjs';

const NOW = Date.parse('2026-12-29T00:00:00Z');
const day = (n) => new Date(NOW - n * 864e5).toISOString();
const build = (id, branch, age, extra = {}) => ({
  id, environment: 'preview', created_on: day(age), aliases: null, latest_stage: { name: 'deploy', status: 'success' },
  deployment_trigger: { metadata: { branch, commit_hash: `c-${id}`, commit_message: 'work' } }, ...extra,
});
const live = (id, age, extra) => build(id, 'main', age, { environment: 'production', ...extra });
const project = {
  name: 'site', subdomain: 'site.pages.dev', production_branch: 'main', domains: ['site.pages.dev', 'example.org'],
  canonical_deployment: { id: 'live' }, latest_deployment: { id: 'live' }, source: { config: { owner: 'o', repo_name: 'r' } },
};
const gh = ({ prs = [], branches = {} } = {}) => (path) => (path.includes('/pulls')
  ? prs.map((p) => ({ state: p.state, head: { ref: p.ref, sha: p.sha, label: `o:${p.ref}` } }))
  : Object.entries({ main: 'm', ...branches }).map(([name, sha]) => ({ name, commit: { sha } })));
const merged = [{ ref: 'done', sha: 'd', state: 'closed' }];
const ids = (deployments, { p = project, config = {}, api = gh({ prs: merged }), pins } = {}) => clearable(p, deployments, config, api, NOW, pins).map((d) => d.id);

test('the live build, the newest build and the ten live builds before it are kept', () => {
  const builds = Array.from({ length: 14 }, (_, i) => live(`p${i}`, i + 1));
  // The live build is old here (someone rolled back): it is kept wherever it sits.
  assert.deepEqual(ids([...builds, live('live', 90)]), ['p10', 'p11', 'p12', 'p13']);
  assert.equal(ROLLBACKS, 10);
  const failed = live('bad', 0.5, { latest_stage: { name: 'build', status: 'failure' } });
  assert.deepEqual(ids([failed, ...builds, live('live', 90)]), ['p10', 'p11', 'p12', 'p13'], 'a failed build never takes a rollback place');
  assert.deepEqual(ids([...builds, live('live', 90)], { p: { ...project, latest_deployment: { id: 'p13' } } }), ['p10', 'p11', 'p12']);
});

test('finished work goes; open work, fresh builds and a build a branch address serves stay', () => {
  const api = gh({ prs: [...merged, { ref: 'feat/open', sha: 'o', state: 'open' }, { ref: 'more', sha: 'old', state: 'closed' }], branches: { more: 'new', bare: 'b' } });
  assert.deepEqual(ids([
    live('live', 1), build('finished', 'done', 5), build('deleted-branch', 'nobody-knows', 9),
    build('fresh', 'done', 2), build('served', 'done', 6, { aliases: ['https://done.site.pages.dev'] }),
    build('pr', 'feat/open', 20), build('same-address', 'feat-open', 20), build('new-commits', 'more', 20), build('no-pr', 'bare', 20),
    build('main-preview', 'main', 20), build('no-branch', '', 20), build('building', 'done', 20, { latest_stage: { name: 'build', status: 'active' } }),
  ], { api }), ['finished', 'deleted-branch']);
  // A branch a custom domain points at is a site someone uses.
  const used = [live('live', 1), build('older', 'done', 8), build('now', 'done', 7, { aliases: ['https://done.site.pages.dev'] })];
  assert.deepEqual(ids(used), ['older']);
  assert.deepEqual(ids(used, { pins: new Set(['done.site.pages.dev']) }), []);
});

test('a site that is parked, has nothing live, or cannot be read loses nothing', () => {
  const all = [live('live', 1), build('finished', 'done', 5)];
  assert.deepEqual(ids(all, { config: { skip: { site: 'parked repo' } } }), []);
  assert.deepEqual(ids(all, { p: { ...project, canonical_deployment: null } }), []);
  assert.throws(() => ids([build('finished', 'done', 5)]), /live deployment is not in the list/);
  assert.throws(() => ids(all, { api: () => null }), /not readable/);
  assert.throws(() => ids(all, { p: { ...project, source: null } }), /repo not known/);
  assert.throws(() => ids(all, { api: () => { throw new Error('HTTP 502'); } }), /502/);
});

test('a copy GitHub does not hold, or one named to keep, is never deleted', () => {
  const meta = (m) => ({ deployment_trigger: { metadata: { branch: 'done', commit_hash: 'c', commit_message: 'work', ...m } } });
  const all = [live('live', 1), build('by-hand', 'done', 9, meta({ commit_hash: '' })), build('unsaved', 'done', 9, meta({ commit_dirty: true })),
    build('workflow', 'done', 9, meta({ commit_dirty: true, commit_message: 'deploy 6678bf8' })), build('abcd1234-x', 'done', 9)];
  assert.deepEqual(ids(all), ['workflow', 'abcd1234-x']);
  assert.deepEqual(ids(all, { config: { keep: { site: { abcd1234: 'the approved design' } } } }), ['workflow']);
});

const go = async (argv, over = {}) => {
  const lines = []; const records = []; const removed = [];
  const deployments = [live('live', 1), build('a', 'done', 5), build('b', 'done', 6), build('c', 'done', 7)];
  const code = await run(argv, { list: async (p) => (p === '/pages/projects' ? [project] : deployments), gh: gh({ prs: merged }), cnames: async () => [], config: {},
    log: (l) => lines.push(l), record: (r) => records.push(r), remove: async (_p, id) => removed.push(id), clock: () => NOW, pace: 0,
    lock: join(mkdtempSync(join(tmpdir(), 'clear-')), 'lock'), ...over });
  return { code, lines, records, removed };
};

test('nothing is deleted without --apply; with it each deletion is recorded with its commit', async () => {
  const read = await go([]);
  assert.deepEqual([read.code, read.removed, read.lines.at(-1)], [0, [], 'WOULD CLEAR 3 old frozen copies; unread=0 (read only)']);
  const did = await go(['--apply']);
  assert.deepEqual([did.code, did.removed], [0, ['a', 'b', 'c']]);
  assert.deepEqual(did.records.map((r) => [r.id, r.commit, r.branch]), [['a', 'c-a', 'done'], ['b', 'c-b', 'done'], ['c', 'c-c', 'done']]);
});

test('a refusal is counted and not recorded, and a run stops when its time is up', async () => {
  const bad = await go(['--apply'], { remove: async (_p, id) => { if (id === 'b') throw new Error('409 active alias'); } });
  assert.equal(bad.code, 1);
  assert.deepEqual(bad.records.map((r) => r.id), ['a', 'c']);
  assert.match(bad.lines.at(-1), /CLEARED 2 .*failed=1/);
  let t = NOW;
  const timed = await go(['--apply', '--minutes=1'], { clock: () => t, remove: async () => { t += 40000; } });
  assert.match(timed.lines.at(-1), /CLEARED 2 .*left for the next run=1/);
});

test('a deletion never asks Cloudflare to force, waits when told to slow down, and takes "already gone" as done', async () => {
  const asked = []; const waits = [];
  const answers = [429, 404];
  await removeOne('site', 'x', { ask: async (url, o) => { asked.push([url, o.method]); return new Response('{}', { status: answers.shift() }); }, wait: async (ms) => waits.push(ms) });
  assert.deepEqual(waits, [60000]);
  assert.ok(asked.length === 2 && asked.every(([url, m]) => m === 'DELETE' && !/force/.test(url)));
  await assert.rejects(removeOne('site', 'x', { ask: async () => new Response('{"errors":[{"message":"live"}]}', { status: 400 }) }), /400 live/);
});

// The 1 Jan night run ended 1 on four projects nothing could read: none is built from git alone, so each is named in the real config.
test('the real config reads every project that ended a night run unread', () => {
  const config = JSON.parse(readFileSync(new URL('../old-copies/config.json', import.meta.url), 'utf8'));
  const bare = (name, over = {}) => ({ ...project, name, subdomain: `${name}.pages.dev`, domains: [`${name}.pages.dev`], source: undefined, ...over });
  const one = [live('live', 1)];
  const readable = (path) => { assert.ok(!path.includes('local-guides-portfolio'), 'a repository that is gone was asked for'); return gh()(path); };
  const redwood = bare('redwoodreserveholdings', { domains: ['redwoodreserveholdings.pages.dev', 'redwoodreserveholdings.com', 'www.redwoodreserveholdings.com'] });
  const gone = bare('local-guides-portfolio', { source: { config: { owner: 'seq23', repo_name: 'local-guides-portfolio' } } });
  for (const p of [bare('tmm-blueprint'), bare('porchandparty-docs'), redwood, gone]) assert.deepEqual(ids(one, { p, config, api: readable }), [], p.name);
  // Two custom domains: the sweep needs the live one named before it can redirect a branch copy.
  const copy = build('b', 'done', 5, { aliases: ['https://done.redwoodreserveholdings.pages.dev'] });
  const [row] = plan(redwood, [...one, copy], config, gh({ prs: merged }), NOW);
  assert.deepEqual([row.action, row.host], ['redirect', 'redwoodreserveholdings.com']);
});

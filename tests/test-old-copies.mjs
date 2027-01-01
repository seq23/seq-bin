// Old Pages branch copies redirect to the live site; open work keeps serving (old-copies/sweep.mjs).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { chmodSync, copyFileSync, existsSync, mkdirSync, mkdtempSync, readFileSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { plan, run, targetHost, workerSource, repoState, cnameReader, all, room, MARK } from '../old-copies/sweep.mjs';

const cnames = async () => [];
const LOCK = join(mkdtempSync(join(tmpdir(), 'old-copies-lock-')), 'lock');
const project = {
  name: 'site', subdomain: 'site.pages.dev', production_branch: 'main',
  domains: ['site.pages.dev', 'example.org'], canonical_deployment: { id: 'p' },
  source: { config: { owner: 'o', repo_name: 'r' } },
};
const dep = (branch, extra = {}) => ({
  environment: 'preview', created_on: extra.at || '2026-12-01T00:00:00Z',
  aliases: extra.aliases || [`https://${branch.toLowerCase().replace(/[^a-z0-9]/g, '-')}.site.pages.dev`],
  deployment_trigger: { metadata: { branch, commit_message: extra.message || 'work' } },
});

/** GitHub double: prs = [{ref, sha, state}], branches = {name: sha}. Lists answer 100 a page. */
function fakeGh({ prs = [], branches = {}, repo = true, fail = '' } = {}) {
  return (path) => {
    if (fail && path.includes(fail)) throw new Error('GitHub read failed: HTTP 502');
    if (!repo) return null;
    const page = Number(/&page=(\d+)|\?per_page=100&page=(\d+)/.exec(path)?.slice(1).find(Boolean));
    const cut = (all) => all.slice((page - 1) * 100, page * 100);
    if (path.startsWith('repos/o/r/pulls?state=all')) return cut(prs.map((p) => ({ state: p.state, head: { ref: p.ref, sha: p.sha, label: `${p.from || 'o'}:${p.ref}` } })));
    assert.ok(path.startsWith('repos/o/r/branches?'), path);
    return cut(Object.entries({ main: 'm', ...branches }).map(([name, sha]) => ({ name, commit: { sha } })));
  };
}
const NOW = Date.parse('2026-12-29T00:00:00Z');
const actions = (deployments, gh, p = project, config = {}) => plan(p, deployments, config, gh, NOW).map((r) => r.action);

test('a merged branch, deleted or not, is redirected to the live domain', () => {
  const merged = [{ ref: 'feat/x', sha: 'a', state: 'closed' }];
  assert.deepEqual(plan(project, [dep('feat/x')], {}, fakeGh({ prs: merged }), NOW),
    [{ project: 'site', action: 'redirect', url: 'https://feat-x.site.pages.dev', branch: 'feat/x', host: 'example.org' }]);
  assert.deepEqual(actions([dep('feat/x')], fakeGh({ prs: merged, branches: { 'feat/x': 'a' } })), ['redirect']);
});

test('open work keeps serving: open PR, new commits after a merge, or a branch with no PR', () => {
  assert.deepEqual(actions([dep('feat/x')], fakeGh({ prs: [{ ref: 'feat/x', sha: 'a', state: 'open' }] })), ['keep']);
  assert.deepEqual(actions([dep('feat/x')], fakeGh({ prs: [{ ref: 'feat/x', sha: 'a', state: 'closed' }], branches: { 'feat/x': 'b' } })), ['keep']);
  assert.deepEqual(actions([dep('spike')], fakeGh({ branches: { spike: 'c' } })), ['keep']);
  // A fork's closed pull request with the same branch name says nothing about our branch.
  assert.deepEqual(actions([dep('spike')], fakeGh({ prs: [{ ref: 'spike', sha: 'c', state: 'closed', from: 'fork' }], branches: { spike: 'c' } })), ['keep']);
});

test('a preview of a branch GitHub never saw is left alone for three days', () => {
  const hand = (at) => actions([dep('try-it', { at })], fakeGh());
  assert.deepEqual(hand('2026-12-28T00:00:00Z'), ['keep']);
  assert.deepEqual(hand('2026-12-26T00:00:01Z'), ['keep']);
  assert.deepEqual(hand('2026-12-26T00:00:00Z'), ['redirect']);
  assert.deepEqual(actions([dep('feat/x', { at: '2026-12-28T00:00:00Z' })], fakeGh({ prs: [{ ref: 'feat/x', sha: 'a', state: 'closed' }] })), ['redirect']);
});

test('two branches that share one address: the open one protects it', () => {
  const shared = { aliases: ['https://feat-x.site.pages.dev'] };
  const gh = fakeGh({ prs: [{ ref: 'feat/x', sha: 'a', state: 'open' }] });
  assert.deepEqual(actions([dep('feat-x', shared)], gh), ['keep']);
  assert.deepEqual(actions([dep('gone', { ...shared, at: '2026-12-02' }), dep('wip', { ...shared, at: '2026-12-01' })],
    fakeGh({ branches: { wip: 'c' } })), ['keep']);
});

test('production, custom-domain branches and unbuilt projects are never touched', () => {
  const gone = fakeGh();
  for (const b of ['main', 'master', 'production']) assert.deepEqual(actions([dep(b)], gone), ['keep'], b);
  assert.deepEqual(actions([dep('live')], gone, { ...project, production_branch: 'live' }), ['keep']);
  assert.deepEqual(actions([dep('staging', { aliases: ['https://staging.example.org'] })], gone), ['keep']);
  assert.deepEqual(actions([dep('old')], gone, { ...project, canonical_deployment: null }), ['skip']);
  assert.deepEqual(actions([{ ...dep('old'), environment: 'production' }], gone), []);
});

test('nothing GitHub cannot answer is redirected', () => {
  assert.deepEqual(actions([dep('old')], fakeGh({ repo: false })), ['unknown']);
  assert.deepEqual(actions([dep('old')], fakeGh({ fail: '/pulls?' })), ['unknown']);
  assert.deepEqual(actions([dep('old')], fakeGh({ fail: '/branches?' })), ['unknown']);
  assert.deepEqual(actions([dep('')], fakeGh()), ['unknown']);
  assert.throws(() => repoState(() => [], 'o/r'), /repo not readable/);
});

test('an open pull request on the second page still protects, and a repo is read once', () => {
  const prs = Array.from({ length: 100 }, (_, i) => ({ ref: `n${i}`, sha: 'z', state: 'closed' }));
  prs.push({ ref: 'feat/x', sha: 'a', state: 'open' });
  assert.deepEqual(actions([dep('feat/x')], fakeGh({ prs, branches: { 'feat/x': 'a' } })), ['keep']);
  assert.throws(() => repoState(fakeGh({ prs, fail: 'state=all&per_page=100&page=2' }), 'o/r'), /502/);
  const calls = [];
  const inner = fakeGh();
  const gh = (path) => (calls.push(path), inner(path));
  const seen = new Map();
  plan(project, [dep('a'), dep('b'), dep('c')], {}, gh, NOW, seen);
  plan({ ...project, name: 'other' }, [dep('d')], {}, gh, NOW, seen);
  assert.equal(calls.length, 2);
});

test('a project whose live host or repo is not known is named, not guessed', () => {
  const two = { ...project, domains: ['a.org', 'b.org', 'site.pages.dev'] };
  assert.deepEqual(actions([dep('old')], fakeGh(), two), ['unknown']);
  assert.equal(targetHost(two, { targets: { site: 'b.org' } }), 'b.org');
  assert.equal(targetHost({ ...project, domains: ['site.pages.dev'] }, {}), 'site.pages.dev');
  assert.deepEqual(actions([dep('old')], fakeGh(), { ...project, source: null }), ['unknown']);
  assert.deepEqual(actions([dep('old')], fakeGh(), project, { skip: { site: 'parked' } }), ['skip']);
});

test('an address already redirecting is left alone until the branch is built again', () => {
  const marked = dep('old', { message: `${MARK} to example.org`, at: '2026-12-05' });
  assert.deepEqual(actions([dep('old'), marked], fakeGh()), ['done']);
  assert.deepEqual(actions([marked, dep('old', { at: '2026-12-06' })], fakeGh()), ['redirect']);
});

test('the published worker answers 308 to the same path and query', async () => {
  const worker = (await import(`data:text/javascript,${encodeURIComponent(workerSource('example.org'))}`)).default;
  const res = worker.fetch(new Request('https://old.site.pages.dev/nye/?a=1&b=2', { method: 'POST' }));
  assert.equal(res.status, 308);
  assert.equal(res.headers.get('location'), 'https://example.org/nye/?a=1&b=2');
});

const list = async (path) => (path === '/pages/projects' ? [project] : [dep('old')]);

test('a run changes nothing without --apply, publishes with it, and fails on anything unread or unpublished', async () => {
  const sent = [];
  const base = { lock: LOCK, list, cnames, gh: fakeGh(), deploy: (r) => sent.push(r.branch), config: {}, log: () => {}, now: NOW };
  assert.equal(await run([], base), 0);
  assert.deepEqual(sent, []);
  assert.equal(await run(['--apply', '--only=site/other'], base), 0);
  assert.deepEqual(sent, []);
  assert.equal(await run(['--apply'], base), 0);
  assert.deepEqual(sent, ['old']);
  assert.equal(await run(['--apply'], { ...base, deploy: () => { throw new Error('boom'); } }), 1);
  const blind = [];
  assert.equal(await run(['--apply'], { ...base, gh: fakeGh({ repo: false }), log: (l) => blind.push(l) }), 1);
  assert.equal(blind.at(-2), 'NEEDED unknown old copies needing a redirect');
  assert.equal(await run([], { ...base, gh: fakeGh({ repo: false }) }), 1);
  assert.equal(await run([], { ...base, list: async (p) => { if (p === '/pages/projects') return [project]; throw new Error('403'); } }), 1);
  await assert.rejects(run([], { ...base, list: async () => [] }));
});

test('a branch a custom domain points at is kept, and DNS that cannot be read redirects nothing', async () => {
  const sent = [];
  const base = { lock: LOCK, list, gh: fakeGh(), deploy: (r) => sent.push(r.branch), config: {}, log: () => {}, now: NOW };
  assert.equal(await run(['--apply'], { ...base, cnames: async () => ['Old.site.pages.dev.'] }), 0);
  assert.deepEqual(sent, []);
  assert.equal(await run(['--apply'], { ...base, cnames: async () => { throw new Error('403'); } }), 1);
  assert.deepEqual(sent, []);
  assert.equal(await run(['--apply'], { ...base, cnames: async () => ['site.pages.dev'] }), 0);
  assert.deepEqual(sent, ['old']);
});

test('the DNS reader takes the zone record, else public DNS, and refuses to guess', async () => {
  const read = async (path) => (path === '/zones' ? [{ id: 'z', name: 'example.org', status: 'active' }] : [{ content: 'old.site.pages.dev' }]);
  const fail = (code) => async () => { throw Object.assign(new Error(code), { code }); };
  assert.deepEqual(await cnameReader({ read })('staging.example.org'), ['old.site.pages.dev']);
  assert.deepEqual(await cnameReader({ read, resolveCname: async () => ['x.pages.dev'] })('a.other.test'), ['x.pages.dev']);
  assert.deepEqual(await cnameReader({ read, resolveCname: fail('ENOTFOUND'), resolve4: fail('ENOTFOUND') })('a.other.test'), []);
  await assert.rejects(cnameReader({ read, resolveCname: fail('ENODATA'), resolve4: async () => ['192.0.2.1'] })('a.other.test'), /cannot see/);
  await assert.rejects(cnameReader({ read, resolveCname: fail('ESERVFAIL') })('a.other.test'), /ESERVFAIL/);
});

test('a list whose pages shift is read again, and part of a list is never taken for the list', async () => {
  // one [rows per page, total] for each read in turn; the last repeats
  const pages = (...reads) => {
    let read = -1;
    return async (path) => {
      const page = Number(/&?page=(\d+)/.exec(path)[1]);
      if (page === 1) read += 1;
      const [rows, total] = reads[Math.min(read, reads.length - 1)];
      return { result: rows[page - 1] || [], result_info: { total_pages: rows.length, total_count: total } };
    };
  };
  const [a, b, c] = [{ id: 'a' }, { id: 'b' }, { id: 'c' }];
  const shifted = [[[a, b], [b]], 3];
  const whole = [[[a, b], [c]], 3];
  await assert.rejects(all('/x', 2, '', pages(shifted)), /not whole \(2 of 3\)/);
  assert.deepEqual(await all('/x', 2, '', pages(shifted, whole)), [a, b, c]);
  await assert.rejects(all('/x', 2, '', async (path) => ({ result: path.includes('page=1') ? [a] : [] })), /unknown total/);
  assert.deepEqual(await all('/x', 2, '', async () => ({ result: [], result_info: { total_pages: 0, total_count: 0 } })), []);
});

test('publishing goes one at a time, as Cloudflare refuses publishes that overlap, and waits for every one', async () => {
  const branches = Array.from({ length: 11 }, (_, i) => `old${i}`);
  const many = async (path) => (path === '/pages/projects' ? [project] : branches.map((b) => dep(b)));
  let running = 0;
  let most = 0;
  const done = [];
  const lines = [];
  const code = await run(['--apply'], { lock: LOCK, list: many, cnames, gh: fakeGh(), config: {}, log: (l) => lines.push(l), now: NOW,
    deploy: async (r) => {
      most = Math.max(most, ++running);
      await new Promise((ok) => setTimeout(ok, 5));
      running -= 1;
      done.push(r.branch);
    } });
  assert.equal(code, 0);
  assert.equal(most, 1);
  assert.deepEqual(done.sort(), [...branches].sort());
  assert.equal(lines.at(-2), `NEEDED ${branches.length} old copies needing a redirect`);
  assert.equal(lines.at(-1), `OUTPUT ${branches.length} old copies redirected`);
});

test('a publish that fails later is counted, not lost', async () => {
  const lines = [];
  const code = await run(['--apply'], { lock: LOCK, list, cnames, gh: fakeGh(), config: {}, log: (l) => lines.push(l), now: NOW,
    deploy: async () => { await new Promise((ok) => setTimeout(ok, 1)); throw new Error('wrangler 1\nrate limited'); } });
  assert.equal(code, 1);
  assert.ok(lines.some((l) => l.startsWith('failed site') && l.endsWith('rate limited')), lines.join('\n'));
  const unpublished = lines.filter((l) => l.startsWith('failed ')).length;
  assert.ok(unpublished > 0);
  assert.equal(lines.at(-2), `NEEDED ${unpublished} old copies needing a redirect`);
  assert.equal(lines.at(-1), 'OUTPUT 0 old copies redirected');
});

test('copies are held only where a redirect would cost a deployment past 30 days that Cloudflare still keeps', async () => {
  const live = (i, at) => ({ ...dep(`live${i}`, { at }), environment: 'production', aliases: [] });
  const night = async (argv, total, oldest) => {
    const every = [dep('old1'), dep('old2'), dep('old3'), ...Array.from({ length: total - 3 }, (_, i) => live(i, i >= total - 3 - oldest.count ? oldest.at : undefined))];
    const list = async (path) => (path === '/pages/projects' ? [project] : every);
    const sent = [];
    const lines = [];
    assert.equal(await run(argv, { lock: LOCK, list, cnames, gh: fakeGh(), config: {}, log: (l) => lines.push(l), now: NOW, deploy: (r) => sent.push(r.branch) }), 0);
    return { sent: sent.length, lines };
  };
  const past = (count) => ({ count, at: '2026-10-01T00:00:00Z' });
  // One old deployment inside the 100: only as many redirects as leave its place alone.
  for (const [total, fits] of [[87, 3], [88, 2], [89, 1], [90, 0], [100, 0]]) {
    const out = await night(['--apply'], total, past(1));
    assert.equal(out.sent, fits, `${total} deployments`);
    assert.ok(out.lines.includes(`HELD ${3 - fits} old copies left serving, so no older deployment is lost`), out.lines.join('\n'));
    assert.equal(out.lines.at(-2), `NEEDED ${fits} old copies needing a redirect`);
  }
  // Nothing old inside the 100 (a busy site): every copy is redirected, also when older ones wait outside it.
  for (const [total, old] of [[90, 0], [478, 0], [478, 378]]) assert.equal((await night(['--apply'], total, past(old))).sent, 3, `${total}/${old}`);
  assert.equal((await night(['--apply'], 478, past(379))).sent, 0, 'the 100th newest is itself old');
  const read = await night([], 89, past(1));
  assert.equal(read.sent, 0);
  assert.ok(read.lines.some((l) => l.includes('redirect=1 ') && l.includes('held=2 ')), read.lines.join('\n'));
  assert.throws(() => room([{ created_on: 'x' }], NOW), /no readable date/);
});

test('a run stops when its time is up, counts what is left, and starts with the sites named first', async () => {
  const site = (name) => ({ ...project, name, subdomain: `${name}.pages.dev`, domains: [`${name}.pages.dev`, `${name}.org`] });
  const list = async (path) => (path === '/pages/projects' ? [site('quiet'), site('shop')]
    : ['a', 'b'].map((x) => dep(x, { aliases: [`https://${x}.${path.split('/')[3]}.pages.dev`] })));
  const sent = [];
  const lines = [];
  let t = 0;
  const base = { lock: LOCK, list, cnames, gh: fakeGh(), config: { first: ['shop'] }, log: (l) => lines.push(l), now: NOW, clock: () => t };
  const code = await run(['--apply', '--minutes=2'], { ...base, deploy: (r) => { sent.push(`${r.project}/${r.branch}`); t += 50000; } });
  assert.equal(code, 0);
  assert.deepEqual(sent, ['shop/a', 'shop/b', 'quiet/a']);
  assert.ok(lines.includes('LATER 1 old copies left for the next run'), lines.join('\n'));
  assert.equal(lines.at(-1), 'OUTPUT 3 old copies redirected');
  await assert.rejects(run(['--apply', '--minutes=x'], { ...base, deploy: () => {} }), /--minutes/);
});

/** The nightly wrapper against stubs: a sweep that exits `rc`, a vault that runs its command, a poster that records. */
function night(rc, env = {}, said = 'NEEDED 2 old copies needing a redirect') {
  const dir = mkdtempSync(join(tmpdir(), 'old-copies-sh-'));
  const put = (rel, text) => { mkdirSync(join(dir, rel, '..'), { recursive: true }); writeFileSync(join(dir, rel), text); };
  const record = (file) => `import { appendFileSync } from 'node:fs';\nappendFileSync(${JSON.stringify(join(dir, file))}, JSON.stringify(process.argv.slice(2)) + '\\n');\n`;
  copyFileSync(fileURLToPath(new URL('../old-copies.sh', import.meta.url)), join(dir, 'old-copies.sh'));
  put('old-copies/sweep.mjs', `${record('sweep.log')}console.log(${JSON.stringify(said)});\nprocess.exit(${rc});\n`);
  put('old-copies/clear.mjs', `${record('clear.log')}console.log(process.env.CLEAR_SAID || '');\nprocess.exit(Number(process.env.CLEAR_RC || 0));\n`);
  put('open-loops.mjs', record('posts.log'));
  put('repo/package.json', '{"scripts":{"vault:run":"node scripts/vault/vault.mjs"}}');
  put('repo/scripts/vault/vault.mjs', "import { spawnSync } from 'node:child_process';\nconst [c, ...a] = process.argv.slice(2);\nprocess.exit(spawnSync(c, a, { stdio: 'inherit' }).status);\n");
  put('path/npx', '#!/bin/sh\nexit 0\n');
  chmodSync(join(dir, 'path/npx'), 0o755);
  const run = spawnSync('bash', [join(dir, 'old-copies.sh')], { encoding: 'utf8',
    env: { ...process.env, BOSS_OS_REPO: join(dir, 'repo'), ...env, PATH: `${join(dir, 'path')}:${process.env.PATH}` } });
  const read = (f) => (existsSync(join(dir, f)) ? readFileSync(join(dir, f), 'utf8').trim().split('\n').map((l) => JSON.parse(l)) : []);
  return { code: run.status, err: run.stderr, out: run.stdout.split('\n').filter((l) => /OWED|NEEDED/.test(l)), sweeps: read('sweep.log'), clears: read('clear.log'), posts: read('posts.log').map((a) => JSON.parse(a[0])) };
}

test('the nightly wrapper puts a failed run on Open Loops, closes it after a clean one, and a dry run does neither', () => {
  const bad = night(1);
  assert.equal(bad.code, 1);
  assert.match(bad.err, /NAMED STOP \[OLD_COPIES_INCOMPLETE\]/);
  assert.deepEqual(bad.sweeps, [['--apply', '--minutes=100']]);
  assert.equal(bad.posts.length, 1);
  assert.equal(bad.posts[0].stop, 'OLD_COPIES_INCOMPLETE');
  assert.ok(bad.posts[0].title && !bad.posts[0].cleared);
  // The row says what could not be read, so nobody takes a finished run for one that stopped half way.
  const unread = night(0, { CLEAR_RC: '1', CLEAR_SAID: 'unread docs-site: source repo not known: name it in config.repos; nothing deleted' }, 'unknown shop  several custom domains\nNEEDED unknown old copies needing a redirect');
  assert.equal(unread.posts[0].title, "Old site copies: last night's run could not read docs-site, shop");
  assert.equal(bad.posts[0].title, "Old site copies: last night's redirect run did not finish");
  const good = night(0);
  assert.equal(good.code, 0);
  assert.deepEqual(good.posts.map((r) => [r.stop, r.cleared]), [['OLD_COPIES_INCOMPLETE', true]]);
  assert.deepEqual(good.clears, [['--apply', '--minutes=40']]);
  const unclear = night(0, { CLEAR_RC: '1' });
  assert.deepEqual([unclear.code, unclear.posts[0].cleared], [1, undefined], 'a delete that failed is a failed night');
  const dry = night(0, { OLD_COPIES_DRY_RUN: '1' });
  assert.deepEqual(dry.clears, []);
  assert.equal(dry.code, 0);
  assert.deepEqual([dry.sweeps, dry.posts], [[[]], []]);
  // What Boss OS reads as the night's owed work: a sweep that did not say is unknown, never 0.
  assert.deepEqual(good.out.filter((l) => /OWED/.test(l)), ['OWED 2 old copies needing a redirect']);
  assert.deepEqual(night(0, {}, 'NEEDED 0 old copies needing a redirect').out.filter((l) => /OWED/.test(l)), ['OWED 0 old copies needing a redirect', 'NOTHING OWED because no closed branch had a copy left to redirect']);
  assert.deepEqual(night(0, {}, 'HELD 7 old copies left serving\nNEEDED 0 old copies needing a redirect').out.filter((l) => /OWED/.test(l)).at(-1),
    'NOTHING OWED because the 7 old copies left are held: publishing over them would push out older deployments Cloudflare still keeps');
  for (const said of ['NEEDED unknown old copies needing a redirect', 'the sweep died first']) {
    assert.deepEqual(night(1, {}, said).out.filter((l) => /OWED/.test(l)), ['OWED unknown old copies needing a redirect']);
  }
  assert.deepEqual(dry.out.filter((l) => /OWED/.test(l)), []);
  const blind = night(0, { BOSS_OS_REPO: '/nonexistent', HOME: '/nonexistent' });
  assert.equal(blind.code, 3);
  assert.match(blind.err, /NAMED STOP \[NO_VAULT_RUNNER\]/);
  assert.deepEqual([blind.sweeps, blind.posts], [[], []]);
});

test('two publishing runs never overlap: a live owner refuses, a dead one is taken over', async () => {
  const sent = [];
  const opts = { lock: LOCK, list, cnames, gh: fakeGh(), config: {}, log: () => {}, now: NOW, deploy: (r) => sent.push(r.branch) };
  writeFileSync(LOCK, String(process.pid));
  await assert.rejects(run(['--apply'], opts), { stop: 'OLD_COPIES_ALREADY_RUNNING' });
  assert.equal(sent.length, 0);
  assert.equal(await run([], opts), 0); // reading publishes nothing, so it needs no lock
  assert.equal(readFileSync(LOCK, 'utf8'), String(process.pid));
  writeFileSync(LOCK, ''); // an empty lock names no owner, so it must not refuse every night
  assert.equal(await run(['--apply'], opts), 0);
  sent.length = 0;
  writeFileSync(LOCK, String(spawnSync(process.execPath, ['--version']).pid));
  assert.equal(await run(['--apply'], opts), 0);
  assert.equal(sent.length, 1);
  assert.equal(existsSync(LOCK), false);
});

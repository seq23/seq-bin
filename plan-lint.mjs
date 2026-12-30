// plan-lint: the mechanical half of a plan review (her ask 30 Dec 2026: "how can we avoid 6 rounds of reveiws"). A script
// catches the missing field, the stale status and the reference that does not exist, so a reviewer only sees design.
// It reads step lines in the night-shift shape, anywhere in the plan's .md files (a ``` fence included):
//   - [todo|doing|done|parked] <id> | waits: none|her|outside:<what> | text | owner: | reviewer: | after: a,b|none | proof:
// Owner and reviewer may instead come from a table in the same file (columns Steps, Owner, Reviewer).
// Exit: 0 clean (warnings allowed) · 1 stops · 2 nothing parsed or unreadable · 75 something could not be read.
// Read-only: it writes nothing to the plan, the task sheets or a repo (the CLI fetches origin/main unless --no-fetch).
import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, realpathSync, rmSync, statSync, writeFileSync, chmodSync } from 'node:fs';
import { homedir, tmpdir } from 'node:os';
import { basename, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const STEP = /^- \[(todo|doing|done|parked)\] (\S+)(?: \| (.*))?$/; // night-shift's STEP_RE: what it cannot read never runs
const STATUSES = ['todo', 'doing', 'done', 'parked'];
const EXT = 'mjs|cjs|js|jsx|ts|tsx|py|sh|json|jsonc|md|yml|yaml|toml|sql|txt|html|css|swift|kt|plist|csv';
const PATH = String.raw`(?:[A-Za-z0-9_.-]+:)?(?:~\/|\/)?[A-Za-z0-9_.@\/-]*[A-Za-z0-9_-]\.(?:${EXT})`;
const LINES = String.raw`:(~)?(\d+(?:[-–]\d+)?(?:,\d+(?:[-–]\d+)?)*)(?![\dA-Za-z])`;
// "path:12", "path ~:12", and "path symbol :12" (a named function between the path and its line).
const CITE = new RegExp(String.raw`(${PATH})\`?(?:[ \t]*|[ \t]+\`?[A-Za-z_][A-Za-z0-9_.]*(?:\(\))?\`?[ \t]+)(~)?[ \t]*${LINES}`, 'g');
const ALIAS = { BOS: 'boss-os', WPOS: 'west-peek-os' };

const short = (s, n = 90) => (s.length > n ? s.slice(0, n - 1) + '…' : s);
const lineCount = (s) => { const a = s.split('\n'); if (a.at(-1) === '') a.pop(); return a.length; };
const rx = (s) => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');

/** The plan's files: the one .md named, or every .md directly in the folder (panel/ holds reviews, not the plan). */
function planMd(target) {
  if (!statSync(target).isDirectory()) return [target];
  return readdirSync(target).filter((n) => n.endsWith('.md') && !n.startsWith('.')).sort().map((n) => join(target, n)).filter((p) => statSync(p).isFile());
}

function parseStep(raw) {
  const m = raw.match(STEP);
  if (!m) return null;
  const st = { status: m[1], id: m[2], text: '', fields: {} };
  (m[3] || '').split(' | ').forEach((seg, i) => {
    const k = seg.match(/^(waits|after|proof|why|by|owner|reviewer|landed by|proven by):(.*)$/);
    if (k && (k[1] !== 'waits' || i === 0)) st.fields[k[1]] = k[2].trim();
    else if (!st.text) st.text = seg.trim();
  });
  return st;
}

/** Owner and reviewer given once in a table (a Steps column of ids, an Owner and a Reviewer column), by step id. */
function tableFields(text) {
  const out = new Map();
  let cols = null;
  for (const line of text.split('\n')) {
    if (!line.trimStart().startsWith('|')) { cols = null; continue; }
    const cells = line.trim().replace(/^\||\|$/g, '').split(/(?<!\\)\|/).map((c) => c.replace(/[`*]/g, '').trim());
    if (!cols) {
      const at = (re) => cells.findIndex((c) => re.test(c));
      cols = { id: at(/^(steps?|ids?)$/i), owner: at(/^owner\b/i), reviewer: at(/^reviewer\b/i) };
      continue;
    }
    for (const id of (cells[cols.id] || '').split(',').map((x) => x.trim()).filter(Boolean)) {
      const f = out.get(id) || {};
      f.owner ||= cells[cols.owner];
      f.reviewer ||= cells[cols.reviewer];
      out.set(id, f);
    }
  }
  return out;
}

/** Words of a step, for "is this the same step written twice": ids, paths and prose, lowercased. */
const words = (s) => new Set((s.toLowerCase().match(/[a-z0-9]{3,}/g) || []));
function alike(a, b) {
  if (a.size < 5 || b.size < 5) return false;
  let both = 0;
  for (const w of a) if (b.has(w)) both++;
  return both / (a.size + b.size - both) >= 0.8;
}
/** night-shift numbers unnamed steps s1, s2…: the same short id in two sheets says nothing. */
const distinctive = (id) => id.length >= 6 && !/^s\d+$/.test(id);

export function lintPlan(target, o = {}) {
  const reposRoot = o.repos || process.env.PLAN_LINT_REPOS || join(homedir(), 'GitHub');
  const tasksDir = o.tasks || process.env.PLAN_LINT_TASKS || join(homedir(), 'Work', 'tasks');
  const gh = o.gh || process.env.PLAN_LINT_GH || 'gh';
  const deadline = o.deadline || Infinity;
  const stops = [], warns = [], census = { files: 0, steps: 0, refs: 0, refsUnchecked: 0, prSteps: 0, sheets: 0 };
  let unread = 0;
  const add = (list, code, file, line, step, msg) => list.push({ code, file, line, step: step || null, msg });
  const cannot = (code, file, line, step, msg) => { unread++; add(warns, code, file, line, step, msg); };
  const run = (cmd, args, ms = 20000) => {
    const left = deadline - Date.now();
    if (left < 100) throw new Error('out of time');
    return execFileSync(cmd, args, { encoding: 'utf8', timeout: Math.min(ms, left), maxBuffer: 64 << 20, stdio: ['ignore', 'pipe', 'pipe'] });
  };
  const why = (e) => short(String(e?.stderr || e?.message || e).trim().split('\n')[0], 120);

  // ---- repos ----
  let repoNames = [];
  try { repoNames = readdirSync(reposRoot).filter((n) => !n.startsWith('.') && existsSync(join(reposRoot, n, '.git'))); } catch { /* every cite then says its repo is unknown */ }
  const repoCache = new Map();
  /** { files: [...] } or { error }: the repo's origin/main, read once. */
  function repo(name) {
    if (repoCache.has(name)) return repoCache.get(name);
    const dir = join(reposRoot, name);
    let r;
    try {
      let stale = null;
      if (o.fetch) { try { run('git', ['-C', dir, 'fetch', '-q', 'origin', 'main'], 15000); } catch (e) { stale = why(e); } }
      r = { dir, stale, files: run('git', ['-C', dir, 'ls-tree', '-r', '--name-only', 'origin/main']).split('\n').filter(Boolean), len: new Map() };
      if (stale) add(warns, 'REF_STALE', name, 0, null, `origin/main of ${name} could not be fetched (${stale}); it is read as last fetched`);
    } catch (e) { r = { dir, error: why(e) }; }
    repoCache.set(name, r);
    return r;
  }
  const length = (r, f) => {
    if (!r.len.has(f)) r.len.set(f, lineCount(run('git', ['-C', r.dir, 'show', `origin/main:${f}`])));
    return r.len.get(f);
  };
  const known = (n) => ALIAS[n] || (repoNames.includes(n) ? n : null);
  // A repo named in running text. A one-word repo name would match ordinary prose, so those need "name:" or "repo: name".
  const mention = new RegExp(String.raw`(?<![A-Za-z0-9_\/.-])(${[...Object.keys(ALIAS), ...repoNames.filter((n) => n.includes('-'))].map(rx).join('|')})(?![A-Za-z0-9_\/-])`, 'g');
  function lineRepo(line, at, fileRepo) {
    const named = [...line.matchAll(mention)].map((m) => ({ at: m.index, name: ALIAS[m[1]] || m[1] }));
    const before = named.filter((n) => n.at < at).at(-1);
    if (before) return before.name;
    const all = new Set(named.map((n) => n.name));
    return all.size === 1 ? [...all][0] : fileRepo;
  }

  // ---- one cited path:line ----
  function checkRef(file, no, line, m, fileRepo, earlier) {
    let [whole, path, tilde1, tilde2, list] = m;
    if (whole.includes('//') || /:\/\/\S*$/.test(line.slice(0, m.index))) return; // a web address, not a file
    let named = null;
    const pre = path.match(/^([A-Za-z0-9_.-]+):(.+)$/);
    if (pre) { named = known(pre[1]); path = pre[2]; }
    // A bare file name is short for the full path this plan file already cited ("~/Brains/x.md:1 … x.md:9").
    if (path.includes('/')) earlier.set(basename(path), { path, named: named || (/^(~\/|\/)/.test(path) ? null : lineRepo(line, m.index, fileRepo)) });
    else if (!named && earlier.has(path)) ({ path, named } = earlier.get(path));
    const slack = tilde1 || tilde2 ? 25 : 0;
    const wanted = list.split(',').map((x) => x.split(/[-–]/).map(Number));
    const fits = (n) => wanted.every((w) => w.every((v) => v >= 1 && v <= n + slack));
    const cite = `${path}${slack ? ' ~' : ''}:${list}`;
    const miss = (msg) => add(stops, 'REF_MISSING', file, no, null, `${cite} ${msg}. Re-read the file and correct the cite.`);
    let p = path.replace(/^\.\//, '');
    const gh1 = p.match(new RegExp(`^(?:~|${rx(homedir())})/GitHub/([^/.][^/]*)/(.+)$`));
    if (gh1 && repoNames.includes(gh1[1])) { named = gh1[1]; p = gh1[2]; }
    else if (/^(~\/|\/)/.test(p)) { // outside every repo: the file on this machine
      const disk = p.replace(/^~/, homedir());
      census.refs++;
      if (!existsSync(disk)) return miss('does not exist on this machine');
      try { const n = lineCount(readFileSync(disk, 'utf8')); return fits(n) ? undefined : miss(`is past the end of that file (${n} lines)`); }
      catch (e) { return cannot('REF_UNREAD', file, no, null, `${cite}: not read: ${why(e)}`); }
    }
    const find = (r) => (r.files.includes(p) ? [p] : r.files.filter((f) => f.endsWith('/' + p)));
    const want = named || lineRepo(line, m.index, fileRepo);
    let hits;
    if (want) {
      const r = repo(want);
      census.refs++;
      if (r.error) return cannot('REF_UNREAD', file, no, null, `${cite}: not read: ${want} origin/main (${r.error})`);
      hits = find(r).map((f) => [want, r, f]);
      if (!hits.length) return miss(`names no file on ${want} origin/main`);
    } else {
      hits = repoNames.flatMap((n) => { const r = repo(n); return r.error ? [] : find(r).map((f) => [n, r, f]); });
      if (new Set(hits.map((h) => h[0])).size !== 1) {
        census.refsUnchecked++;
        return add(warns, 'REF_REPO_UNKNOWN', file, no, null, `${cite}: ${hits.length ? 'several repos have that file' : 'no repo here has that file'}, so it is not checked. Prefix it: <repo>:${path}`);
      }
      census.refs++;
    }
    try {
      const sizes = hits.map(([, r, f]) => length(r, f));
      if (!sizes.some(fits)) miss(`is past the end of ${hits[0][0]}:${hits[0][2]} on origin/main (${Math.max(...sizes)} lines)`);
    } catch (e) { cannot('REF_UNREAD', file, no, null, `${cite}: not read: ${why(e)}`); }
  }

  // ---- PR state, once per PR per run ----
  const prCache = new Map();
  function prState(name, n) {
    const key = `${name}#${n}`;
    if (prCache.has(key)) return prCache.get(key);
    let r;
    try {
      const url = run('git', ['-C', join(reposRoot, name), 'remote', 'get-url', 'origin']).trim();
      const slug = url.match(/github\.com[:/]([^/]+\/[^/]+?)(?:\.git)?\/?$/)?.[1];
      if (!slug) throw new Error(`origin of ${name} is not a GitHub address`);
      const state = JSON.parse(run(gh, ['pr', 'view', String(n), '-R', slug, '--json', 'state'])).state;
      if (!['OPEN', 'MERGED', 'CLOSED'].includes(state)) throw new Error('gh gave no state');
      r = { state };
    } catch (e) { r = { error: why(e) }; }
    prCache.set(key, r);
    return r;
  }
  function checkStatus(s, fileRepo) {
    if (s.status === 'parked') return;
    let read = false;
    const seen = new Set();
    for (const m of s.raw.matchAll(/(?<![&\w/.-])(?:([A-Za-z0-9_.-]*[A-Za-z_-][A-Za-z0-9_.-]*))?#(\d{1,5})(?![\w-])/g)) {
      const [, pre, n] = m;
      const name = pre && !/^PR$/i.test(pre) ? known(pre) : lineRepo(s.raw, m.index, fileRepo);
      if (!name) {
        if (!seen.has(`#${n}`)) add(warns, 'PR_REPO_UNKNOWN', s.file, s.line, s.id, `${m[0]}: no repo is named, so its state is not checked. Write it as <repo>#${n}`);
        seen.add(`#${n}`);
        continue;
      }
      if (seen.has(`${name}#${n}`)) continue;
      // "repo#7" or "PR #7" says it is a PR. A bare "#7" may be a decision or item number, so it never stops.
      const sure = Boolean(pre) || /\bPRs?[ \t]*$/i.test(s.raw.slice(0, m.index));
      const list = sure ? stops : warns;
      const hint = sure ? '' : ` (a bare #${n}: if it is that PR, write ${name}#${n}; if it is not a PR number, nothing to do)`;
      const r = prState(name, n);
      if (r.error) {
        if (!sure && /Could not resolve to a PullRequest/i.test(r.error)) continue;
        cannot('PR_UNREAD', s.file, s.line, s.id, `${name}#${n}: not read: ${r.error}`);
        continue;
      }
      read = true;
      if (r.state === 'MERGED' && s.status !== 'done') add(list, 'STATUS_STALE', s.file, s.line, s.id, `marked ${s.status} but ${name}#${n} is MERGED. Mark it done with its proof, or say what of it is left.${hint}`);
      if (r.state === 'OPEN' && s.status === 'done') add(list, 'STATUS_FALSE', s.file, s.line, s.id, `marked done but ${name}#${n} is still open. Land it or set the step back to doing.${hint}`);
    }
    if (read) census.prSteps++;
  }

  // ---- read the plan ----
  const steps = [];
  let files = [];
  try { files = planMd(target); } catch (e) { add(stops, 'PLAN_UNREAD', target, 0, null, `not read: ${why(e)}`); }
  for (const file of files) {
    let text;
    try { text = readFileSync(file, 'utf8'); } catch (e) { add(stops, 'PLAN_UNREAD', file, 0, null, `not read: ${why(e)}`); continue; }
    census.files++;
    let fileRepo = null;
    const earlier = new Map();
    text.split('\n').forEach((raw0, i) => {
      const line = raw0.replace(/\r$/, ''), no = i + 1;
      const def = line.match(/^\s*repo:\s*`?([A-Za-z0-9_.-]+)`?\s*$/i);
      if (def) fileRepo = known(def[1]) || fileRepo;
      for (const m of line.matchAll(CITE)) checkRef(file, no, line, m, fileRepo, earlier);
      const box = line.match(/^\s*[-*+]\s+\[([^\]]*)\]\s*(.*)$/);
      if (!box) return;
      const [, status, rest] = box;
      if (status.includes('|') || /^<[^>]*>/.test(rest)) return; // the format being described, not a step
      if (!STATUSES.includes(status.trim().toLowerCase()) && !/\|\s*(waits|owner|reviewer|proof|after)\s*:/i.test(rest)) return;
      const st = parseStep(line);
      if (!st) return add(stops, 'STEP_UNPARSED', file, no, null, `"${short(line.trim())}" is not "- [todo|doing|done|parked] <id> | waits: … | …" from the first column, so night-shift never runs it.`);
      steps.push({ ...st, file, line: no, raw: line, fileRepo });
    });
    const tabled = tableFields(text);
    for (const s of steps.filter((x) => x.file === file)) {
      for (const k of ['owner', 'reviewer']) if (!s.fields[k] && tabled.get(s.id)?.[k]) s.fields[k] = tabled.get(s.id)[k];
    }
  }
  census.steps = steps.length;

  // ---- fields, ids, order ----
  const byId = new Map();
  for (const s of steps) {
    const miss = [];
    if (!s.fields.waits) miss.push('waits (the first field after the id)');
    if (!s.text) miss.push('text');
    for (const k of ['owner', 'reviewer', 'after', 'proof']) if (!s.fields[k]) miss.push(k === 'after' ? 'after (or "after: none")' : k);
    if (miss.length) add(stops, 'STEP_FIELD_MISSING', s.file, s.line, s.id, `lacks ${miss.join(', ')}.`);
    if (s.fields.waits && !/^(none|her|outside:\s*\S.*)$/.test(s.fields.waits)) add(stops, 'STEP_FIELD_BAD', s.file, s.line, s.id, `waits: "${short(s.fields.waits, 50)}" is not none, her or outside:<what>.`);
    const first = byId.get(s.id);
    if (first) add(stops, 'ID_DUPLICATE', s.file, s.line, s.id, `this id is already on ${basename(first.file)}:${first.line}.`);
    else byId.set(s.id, s);
    s.after = (s.fields.after || '').split(',').map((x) => x.trim()).filter((x) => x && x !== 'none');
  }
  for (const s of steps) for (const a of s.after) if (!byId.has(a)) add(stops, 'AFTER_UNKNOWN', s.file, s.line, s.id, `after: "${short(a, 50)}" names no step id in this plan.`);
  const mark = new Map(), cycled = new Set();
  const walk = (id, trail) => {
    if (mark.get(id) === 2) return;
    if (mark.get(id) === 1) {
      const loop = trail.slice(trail.indexOf(id));
      if (!loop.some((x) => cycled.has(x))) { const s = byId.get(id); add(stops, 'AFTER_CYCLE', s.file, s.line, id, `after: goes round: ${[...loop, id].join(' → ')}, so none of them can start.`); }
      loop.forEach((x) => cycled.add(x));
      return;
    }
    mark.set(id, 1);
    for (const a of byId.get(id).after) if (byId.has(a)) walk(a, [...trail, id]);
    mark.set(id, 2);
  };
  for (const id of byId.keys()) walk(id, []);

  for (const s of steps) checkStatus(s, s.fileRepo);

  // ---- the same step open in a task sheet ----
  if (steps.length) {
    let sheets = [];
    try { sheets = readdirSync(tasksDir).filter((n) => n.endsWith('.md')); }
    catch (e) { cannot('SHEETS_UNREAD', tasksDir, 0, null, `not read: ${why(e)}, so duplicates are unknown`); }
    const mine = new Set(files.map((f) => { try { return realpathSync(f); } catch { return f; } }));
    const rows = [];
    for (const n of sheets) {
      const p = join(tasksDir, n);
      try {
        if (mine.has(realpathSync(p))) continue;
        readFileSync(p, 'utf8').split('\n').forEach((line, i) => {
          const m = line.match(/^- \[(?:todo|doing|parked)\] (\S+)(?: \| (.*))?$/) || line.match(/^\s*- \[ \] ()(.+)$/);
          if (!m) return;
          const text = (m[2] || '').split(' | ').find((seg) => !/^(waits|after|proof|why|by|owner|reviewer|landed by|proven by):/.test(seg)) || '';
          rows.push({ id: m[1], words: words(text), at: `${p}:${i + 1}` });
        });
        census.sheets++;
      } catch (e) { cannot('SHEETS_UNREAD', p, 0, null, `not read: ${why(e)}`); }
    }
    for (const s of steps) {
      const w = words(s.text);
      const same = rows.filter((r) => (r.id === s.id && distinctive(s.id)) || alike(w, r.words));
      if (same.length) add(warns, 'DUPLICATE_STEP', s.file, s.line, s.id, `also open at ${same.slice(0, 3).map((r) => r.at).join(', ')}${same.length > 3 ? ` and ${same.length - 3} more` : ''}. One owner: close one.`);
    }
  }

  if (!steps.length) add(stops, 'NOTHING_PARSED', target, 0, null, `no step line found in ${census.files} file(s), so nothing about steps was checked. Write the steps as "- [todo] <id> | waits: none | text | owner: | reviewer: | after: none | proof:".`);
  const exit = stops.some((x) => !['NOTHING_PARSED', 'PLAN_UNREAD'].includes(x.code)) ? 1 : stops.length ? 2 : unread ? 75 : 0;
  census.line = `plan-lint: ${census.steps} steps in ${census.files} file(s); ${census.refs} path:line cites checked, ${census.refsUnchecked} not; PR state read for ${census.prSteps} of ${census.steps} steps; ${census.sheets} task sheets compared; ${stops.length} stops, ${warns.length} warnings`;
  return { exit, stops, warns, census };
}

export const sayFinding = (f) => `[${f.code}] ${f.file}${f.line ? ':' + f.line : ''}${f.step ? ` step ${f.step}` : ''}: ${f.msg}`;

// ---- self-test: one broken plan per code, and one clean plan that must pass ----
function selfTest() {
  const root = mkdtempSync(join(tmpdir(), 'plan-lint-'));
  try {
    const repos = join(root, 'repos'), tasks = join(root, 'tasks'), app = join(repos, 'demo-app');
    mkdirSync(join(app, 'src'), { recursive: true });
    mkdirSync(tasks);
    const git = (...a) => execFileSync('git', ['-C', app, '-c', 'user.name=t', '-c', 'user.email=t@example.invalid', '-c', 'commit.gpgsign=false', ...a], { stdio: 'ignore' });
    writeFileSync(join(app, 'src', 'a.mjs'), 'x\n'.repeat(40));
    git('init', '-q'); git('add', '.'); git('commit', '-qm', 'one');
    git('update-ref', 'refs/remotes/origin/main', 'HEAD');
    git('remote', 'add', 'origin', 'https://github.com/example/demo-app.git');
    const fakeGh = join(root, 'gh');
    writeFileSync(fakeGh, '#!/bin/sh\ncase "$3" in 1) echo \'{"state":"MERGED"}\';; 2) echo \'{"state":"OPEN"}\';; 4) echo "GraphQL: Could not resolve to a PullRequest with the number of 4." >&2; exit 1;; *) echo "gh: down" >&2; exit 1;; esac\n');
    chmodSync(fakeGh, 0o755);
    writeFileSync(join(tasks, 'other.md'), 'STATUS: building\n- [todo] shared-step | waits: none | something else entirely\n- [doing] s1 | waits: none | rotate every signing secret before the friday launch window\n');
    const step = (id, over = {}) => {
      const f = { status: 'todo', waits: 'none', text: `build the ${id} thing`, owner: 'builder A', reviewer: 'fresh helper', after: 'none', proof: 'a test goes red', ...over };
      return `- [${f.status}] ${id} | waits: ${f.waits} | ${f.text}${f.owner ? ` | owner: ${f.owner}` : ''}${f.reviewer ? ` | reviewer: ${f.reviewer}` : ''}${f.after ? ` | after: ${f.after}` : ''}${f.proof ? ` | proof: ${f.proof}` : ''}`;
    };
    let n = 0;
    const lint = (body, o = {}) => {
      const dir = join(root, `plan${n++}`);
      mkdirSync(dir);
      writeFileSync(join(dir, 'PLAN.md'), body);
      return lintPlan(o.target || dir, { repos, tasks, gh: fakeGh, ...o });
    };
    const notes = join(root, 'notes.md');
    writeFileSync(notes, 'x\n'.repeat(9));
    const clean = ['# Plan', 'demo-app:src/a.mjs:40 and `demo-app` `src/a.mjs ~:60`, and src/a.mjs thing :12', `${notes}:2 says it, and notes.md:9 says it again`, '```', step('decided-step', { text: 'per demo-app decision #4' }), step('first-step'), step('next-step', { after: 'first-step' }), step('landed-step', { status: 'done', text: 'landed in demo-app#1' }), step('open-step', { status: 'doing', text: 'in demo-app#2' }), '```', 'Format: - [todo|doing|done|parked] <id> | waits: none', '- [ ] a plain checklist box'].join('\n');
    const ok = lint(clean);
    if (ok.exit !== 0 || ok.stops.length || ok.warns.length || ok.census.steps !== 5 || ok.census.refs !== 5 || ok.census.prSteps !== 2)
      return [`the clean plan did not pass: exit ${ok.exit}, ${[...ok.stops, ...ok.warns].map(sayFinding).join('; ')} ${ok.census.line}`];
    const BROKEN = [
      ['a status night-shift cannot read', 'STEP_UNPARSED', 1, '- [TODO] a-step | waits: none | x'],
      ['an indented step', 'STEP_UNPARSED', 1, '  ' + step('a-step')],
      ['no owner', 'STEP_FIELD_MISSING', 1, step('a-step', { owner: '' })],
      ['no reviewer', 'STEP_FIELD_MISSING', 1, step('a-step', { reviewer: '' })],
      ['no after', 'STEP_FIELD_MISSING', 1, step('a-step', { after: '' })],
      ['no proof', 'STEP_FIELD_MISSING', 1, step('a-step', { proof: '' })],
      ['no waits', 'STEP_FIELD_MISSING', 1, '- [todo] a-step | text | owner: a | reviewer: b | after: none | proof: c'],
      ['a waits that is none of the three', 'STEP_FIELD_BAD', 1, step('a-step', { waits: 'somebody' })],
      ['one id twice', 'ID_DUPLICATE', 1, `${step('a-step')}\n${step('a-step')}`],
      ['after a step that is not there', 'AFTER_UNKNOWN', 1, step('a-step', { after: 'ghost' })],
      ['two steps waiting on each other', 'AFTER_CYCLE', 1, `${step('a-step', { after: 'b-step' })}\n${step('b-step', { after: 'a-step' })}`],
      ['a step after itself', 'AFTER_CYCLE', 1, step('a-step', { after: 'a-step' })],
      ['a line past the end', 'REF_MISSING', 1, `demo-app:src/a.mjs:41\n${step('a-step')}`],
      ['a ~ line past the slack', 'REF_MISSING', 1, `demo-app:src/a.mjs ~:66\n${step('a-step')}`],
      ['the end of a range past the file', 'REF_MISSING', 1, `demo-app:src/a.mjs:3-90\n${step('a-step')}`],
      ['a file that is not there', 'REF_MISSING', 1, `demo-app:src/gone.mjs:1\n${step('a-step')}`],
      ['a file in no repo and no repo named', 'REF_REPO_UNKNOWN', 0, `src/gone.mjs:1\n${step('a-step')}`],
      ['a repo with no origin/main', 'REF_UNREAD', 75, `no-main:src/a.mjs:1\n${step('a-step')}`, () => { mkdirSync(join(repos, 'no-main')); execFileSync('git', ['-C', join(repos, 'no-main'), 'init', '-q']); }],
      ['todo over a merged PR', 'STATUS_STALE', 1, step('a-step', { text: 'ship demo-app#1' })],
      ['done over an open PR', 'STATUS_FALSE', 1, step('a-step', { status: 'done', text: 'shipped demo-app#2' })],
      ['"PR #1" is a PR, so it stops', 'STATUS_STALE', 1, `repo: demo-app\n${step('a-step', { text: 'ship PR #1' })}`],
      ['a bare # over a merged PR only warns', 'STATUS_STALE', 0, `repo: demo-app\n${step('a-step', { text: 'per decision #1' })}`],
      ['a bare file name past the end of the path cited earlier', 'REF_MISSING', 1, `${notes}:1 then notes.md:10\n${step('a-step')}`],
      ['gh failing', 'PR_UNREAD', 75, step('a-step', { text: 'ship demo-app#3' })],
      ['a PR with no repo', 'PR_REPO_UNKNOWN', 0, step('a-step', { text: 'ship #1' })],
      ['an id open in a task sheet', 'DUPLICATE_STEP', 0, step('shared-step')],
      ['the same words open in a task sheet', 'DUPLICATE_STEP', 0, step('a-step', { text: 'rotate every signing secret before the Friday launch window.' })],
      ['a plan with no steps', 'NOTHING_PARSED', 2, '# prose only\nsee the plan'],
    ];
    const missed = [];
    for (const [name, code, exit, body, before] of BROKEN) {
      before?.();
      const r = lint(body);
      if (![...r.stops, ...r.warns].some((f) => f.code === code) || r.exit !== exit) missed.push(`${name} (${code}: exit ${r.exit} want ${exit}; got ${[...r.stops, ...r.warns].map((f) => f.code).join(',') || 'nothing'})`);
    }
    const table = (row, head = '| Steps | Owner (one seat each) | Reviewer |') => `\n\n${head}\n|---|---|---|\n${row}`;
    const bare = (id) => step(id, { owner: '', reviewer: '' });
    const tabled = lint(`${bare('a-step')}\n${bare('b-step')}${table('| `a-step`, b-step | builder A | fresh helper |')}`);
    if (tabled.exit !== 0 || tabled.stops.length) missed.push(`owner and reviewer from the plan's table (${tabled.stops.map(sayFinding).join('; ')})`);
    for (const [name, rows] of [
      ['a step its table does not list', table('| other-step | builder A | fresh helper |')],
      ['an empty reviewer cell', table('| a-step | builder A | |')],
      ['a table with no Steps column', table('| a-step | builder A | fresh helper |', '| Area | Owner | Reviewer |')],
    ]) {
      const r = lint(bare('a-step') + rows);
      if (r.exit !== 1 || !r.stops.some((f) => f.code === 'STEP_FIELD_MISSING')) missed.push(`${name} (STEP_FIELD_MISSING)`);
    }
    const twice = lint(step('a-step', { text: 'ship #1, and #1 again' }));
    if (twice.warns.filter((f) => f.code === 'PR_REPO_UNKNOWN').length !== 1) missed.push('one PR cited twice on a step warns once');
    const gone = lint('', { target: join(root, 'no-such-plan') });
    if (gone.exit !== 2 || !gone.stops.some((f) => f.code === 'PLAN_UNREAD')) missed.push('a plan path that is not there (PLAN_UNREAD)');
    const late = lint(step('a-step', { text: 'ship demo-app#2' }), { deadline: Date.now() - 1 });
    if (late.exit !== 75 || !late.warns.some((f) => f.code === 'PR_UNREAD')) missed.push('out of time reads as unknown, never a pass');
    if (!missed.length) console.log(`SELF-TEST OK — ${BROKEN.length + 5} broken shapes caught, the clean plan passes`);
    return missed;
  } finally { rmSync(root, { recursive: true, force: true }); }
}

const isMain = (() => { try { return realpathSync(process.argv[1]) === realpathSync(fileURLToPath(import.meta.url)); } catch { return false; } })();
if (isMain) {
  const args = process.argv.slice(2);
  if (args.includes('--self-test')) {
    const missed = selfTest();
    if (missed.length) { console.error(`NAMED STOP [SELF_TEST_BLIND] not caught: ${missed.join('; ')}`); process.exit(1); }
    process.exit(0);
  }
  const paths = args.filter((a) => !a.startsWith('--'));
  const bad = args.filter((a) => a.startsWith('--') && !['--json', '--no-fetch'].includes(a));
  if (paths.length !== 1 || bad.length) { console.error('NAMED STOP [USAGE] plan-lint <plan-dir|plan.md> [--json] [--no-fetch] | plan-lint --self-test'); process.exit(2); }
  const r = lintPlan(resolve(paths[0]), { fetch: !args.includes('--no-fetch') });
  if (args.includes('--json')) console.log(JSON.stringify(r, null, 2));
  else {
    for (const f of r.stops) console.error(`NAMED STOP ${sayFinding(f)}`);
    for (const f of r.warns) console.error(`warning ${sayFinding(f)}`);
    console.log(r.census.line);
  }
  process.exitCode = r.exit;
}

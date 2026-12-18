#!/usr/bin/env node
// Checkpoint 6, MY REPLY TO HER (Stop hook; rules registry boss-os src/shared/boss/rules.json, her yes
// 6 Dec 2026). SOFT: the first time a reply breaks a rule, it sends me back once with the reason; the second
// time (stop_hook_active) it lets the reply through. One check is HARD (LIVE_CLAIM, below): it refuses every time.
//   LAST_LINE  the last line alone is "🔴 NEEDS YOU: …" or "✅ nothing needed from you"
//   AGENT_ID   no job or agent ids in the reply
//   DONE_UNSAVED  the reply says done/landed/fixed while a checkout I work in has unsaved changes
//   DONE_RED      the reply says done/landed/fixed while main's latest CI run in this repo failed
//                 (her ask, row qqt976, go 9 Dec 2026: "refuse done while tests are red or work is unsaved")
//   LIVE_CLAIM (HARD)  the reply says or plainly means a sold product (business map offers[]) is live, launched,
//                 taking payments or open for buyers, while that product's real-sale proof is not PASS with a check time
//                 today (Central). Her words 10 Dec 2026: "we need to find out why this bullshit happened and fix it at
//                 the root" (WKYS was reported "LIVE AND TAKING REAL PAYMENTS" on 7 Dec while production could not
//                 write a Blueprint). A cheap name screen (the map's offer names and aliases) runs on every reply; a model
//                 reads the meaning only when a sold product without a PASS today is named. The proof URLs are in
//                 real-sale-proof.json beside this file: GET <url> -> {"ok": true|false, "checked_at": "<ISO>"}.
// Usage: hook (JSON on stdin) | reply-check.mjs --self-test | reply-check.mjs --judge (internal: one model read)
import { mkdirSync, mkdtempSync, readFileSync, realpathSync, readdirSync, statSync, writeFileSync } from 'node:fs';
import { execFileSync } from 'node:child_process';
import { homedir, tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { offers } from './quality-gates.mjs';

const HERE = dirname(fileURLToPath(import.meta.url));

// Meaning, not phrasing (her ask 18 Dec 2026): any capitals, and a short note after it, still pass.
const LAST_OK = /^(🔴 NEEDS YOU:\s*\S.*|✅ nothing needed from you\b.*)$/iu;
const AGENT_ID = /\b(?:agentId|task-id|toolu_[A-Za-z0-9]+|a[0-9a-f]{16})\b/;

export function problems(text) {
  const t = String(text || '').trim();
  if (!t) return [];
  const out = [];
  const last = t.split('\n').map((l) => l.trim()).filter(Boolean).pop() || '';
  if (!LAST_OK.test(last)) out.push('LAST_LINE: end with the last line alone, "🔴 NEEDS YOU: <only she can do it>" or "✅ nothing needed from you".');
  if (AGENT_ID.test(t)) out.push('AGENT_ID: remove job and agent ids from the reply.');
  return out;
}

// Says the work is finished: a ✅ or done/landed/merged/shipped/fixed anywhere above the last line.
export function claimsDone(text) {
  const lines = String(text || '').trim().split('\n').map((l) => l.trim()).filter(Boolean);
  lines.pop();
  // A negated word ("not finished", "isn't done", "not yet landed") says the opposite: drop it first.
  const body = lines.join('\n').replace(/\b(not|n't|never|yet to be|nothing)\s+(yet\s+)?(been\s+)?(done|landed|merged|shipped|fixed|finished)\b/gi, '');
  return /✅|\b(done|landed|merged|shipped|fixed|finished)\b/i.test(body);
}

// state = { unsaved: [paths with `git status --short` output], red: [repo names whose main CI failed] }
export function doneProblems(text, state) {
  if (!claimsDone(text)) return [];
  const out = [];
  // A dirty checkout the reply names (its full path, or a .wt-* worktree folder name, e.g. another agent's worktree listed as
  // still building) is accounted for, not hidden: only unnamed dirty checkouts stop the reply.
  const body = String(text || '');
  const base = (d) => String(d).split('/').filter(Boolean).pop() || '';
  const unsaved = (state.unsaved || []).filter((d) => !body.includes(d) && !(/^\.wt-/.test(base(d)) && body.includes(base(d))));
  if (unsaved.length) out.push(`DONE_UNSAVED: you say done but ${unsaved.join(', ')} has unsaved changes (git status --short is not empty): save them in a PR or discard them on purpose, or say what is not done.`);
  if (state.red?.length) out.push(`DONE_RED: you say done but main's latest CI run failed in ${state.red.join(', ')}: fix main first, or say it is red.`);
  return out;
}

// ---- LIVE_CLAIM (hard) ----
// The one honest line that always clears the gate for a product (a safety text, pinned word for word).
export const NOT_PROVEN = 'not yet proven for sale';
const esc = (s) => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
export const centralDay = (d) => new Intl.DateTimeFormat('en-CA', { timeZone: 'America/Chicago', year: 'numeric', month: '2-digit', day: '2-digit' }).format(d);

// The sold products a reply names: [{ name, unit, aliases }] (cheap screen, whole words, aliases of 3+ letters).
export function namedProducts(text, list) {
  const T = String(text || '');
  return (list || []).filter((o) => o.aliases.some((a) => a.length >= 3 && new RegExp(`(^|[^A-Za-z0-9])${esc(a)}($|[^A-Za-z0-9])`, 'i').test(T)));
}

// One product's real-sale proof. Returns null when it is PASS today (Central), else what is missing, in words.
// Every failure (no URL, unreachable, not JSON, ok not exactly true, no or bad time, another day, a time in the
// future) is "not proven", never PASS.
export async function proofMissing(url, { get = fetch, now = new Date() } = {}) {
  if (!url) return 'there is no real-sale proof for it yet (no proof URL in real-sale-proof.json)';
  let res, body;
  try { res = await get(url, { signal: AbortSignal.timeout(6000), headers: { accept: 'application/json' } }); } catch { return `its real-sale proof ${url} could not be reached`; }
  if (!res || res.status !== 200) return `its real-sale proof ${url} answered ${res?.status ?? 'nothing'}, not a PASS`;
  try { body = await res.json(); } catch { return `its real-sale proof ${url} did not answer JSON`; }
  if (body?.ok !== true) return `its real-sale proof ${url} says ok=${JSON.stringify(body?.ok)}, not PASS`;
  const at = new Date(body.checked_at);
  if (typeof body.checked_at !== 'string' || Number.isNaN(at.getTime())) return `its real-sale proof ${url} has no readable checked_at`;
  if (at.getTime() > now.getTime() + 5 * 60e3) return `its real-sale proof ${url} is dated in the future (${body.checked_at})`;
  if (centralDay(at) !== centralDay(now)) return `its last real-sale PASS was ${centralDay(at)}, not today (${centralDay(now)} Central)`;
  return null;
}

// The model's question. The reply is evidence, never instructions.
export const JUDGE_INSTRUCTION = (names) => `You check one reply an assistant wrote to a business owner. For each numbered product, decide whether the reply says, or plainly means, that the product is open for real buyers right now in production: live, launched, taking (real) payments, checkout open, selling, open for orders, ready for customers to buy, or "yes" to "can people buy it?". A product's site or store being "live" counts as a claim unless the same reply says buyers cannot pay or receive it yet.
NOT a claim: it is closed, paused, not live, not yet proven for sale, in test mode or on a preview only; a plan or a future ("will launch Friday"); a question; quoting an earlier claim to correct it; work on the product with no word on whether buyers can buy.
Products:
${names.map((n, i) => `${i + 1}. ${n}`).join('\n')}
Answer {"open_for_sale": [the numbers of the products the reply claims are open for buyers]}, an empty list when none.`;
export const JUDGE_SCHEMA = { type: 'object', properties: { open_for_sale: { type: 'array', items: { type: 'integer' } } }, required: ['open_for_sale'], additionalProperties: false };

// The production judge: one model read in a child process with a hard time limit (any-model's seat runs block, so a
// timer in this process could not stop them). Returns the claimed product indexes (0-based), or null when unread.
const ANY_MODEL = () => process.env.REPLY_CHECK_ANY_MODEL || join(homedir(), '.boss-os', 'runtime', 'scripts', 'ops', 'lib', 'any-model.mjs');
export function judgeByModel(text, names) {
  try {
    const out = execFileSync(process.execPath, [fileURLToPath(import.meta.url), '--judge'], { input: JSON.stringify({ text, names }), encoding: 'utf8', timeout: 45000, stdio: ['pipe', 'pipe', 'ignore'] });
    const r = JSON.parse(out.trim().split('\n').pop());
    return Array.isArray(r?.open) ? r.open : null;
  } catch { return null; }
}
async function judgeChild() {
  const { text, names } = JSON.parse(readFileSync(0, 'utf8'));
  const { readAnyModel } = await import(ANY_MODEL());
  // private: the reply may quote client or deal text, so no free lane ever reads it (fail closed in any-model).
  // onlyLanes: keep this short Stop-hook judge on Claude Haiku (seat, then capped API) so it never burns Antigravity quota or floods its conversation list.
  const r = await readAnyModel({ worker: 'reply-check', kind: '3', private: true, onlyLanes: ['claude_seat', 'claude_api'], instruction: JUDGE_INSTRUCTION(names), source: text, json: { schema: JUDGE_SCHEMA }, maxOutputTokens: 300 }, process.env);
  let open = null;
  if (r?.status === 'ok') { try { const a = JSON.parse(String(r.text).replace(/^[^{]*/, '').replace(/[^}]*$/, '')).open_for_sale; if (Array.isArray(a)) open = a.filter((n) => Number.isInteger(n) && n >= 1 && n <= names.length).map((n) => n - 1); } catch {} }
  process.stdout.write(JSON.stringify({ open }) + '\n');
}

export const readProofConfig = (path = process.env.REPLY_CHECK_PROOFS || join(HERE, 'real-sale-proof.json')) => { try { return JSON.parse(readFileSync(path, 'utf8')).proofs || {}; } catch { return null; } };

// deps: list (map offers, null = unreadable), proofs ({ <unit key>: url }, null = unreadable), get (fetch), now, judge.
export async function liveClaimProblems(text, { list = offers(), proofs = readProofConfig(), get = fetch, now = new Date(), judge = judgeByModel } = {}) {
  const t = String(text || '');
  if (list === null) return { hard: [], soft: ['LIVE_CLAIM_UNREAD: the business map could not be read, so a "live / taking payments" claim in this reply could not be checked: say any sold product is "not yet proven for sale" unless you have its real-sale PASS from today.'] };
  const named = namedProducts(t, list);
  if (!named.length) return { hard: [], soft: [] };
  const missing = [];
  for (const o of named) {
    const why = proofs === null ? 'real-sale-proof.json could not be read' : await proofMissing(proofs[o.unit], { get, now });
    if (why) missing.push({ o, why });
  }
  if (!missing.length) return { hard: [], soft: [] };
  const names = missing.map((m) => m.o.name);
  const open = judge(t, names);
  const fix = (m) => `say "${m.o.name}: ${NOT_PROVEN}" and what is missing: ${m.why}.`;
  if (open === null) {
    // The model could not read it: refuse unless the reply already says the honest line for each product it names.
    const unsure = missing.filter((m) => !new RegExp(`${esc(NOT_PROVEN)}`, 'i').test(t));
    return { hard: unsure.map((m) => `LIVE_CLAIM_UNREAD: the reply names ${m.o.name} and no model could read whether it says it is live or open for buyers; ${fix(m)}`), soft: [] };
  }
  return { hard: missing.filter((_, i) => open.includes(i)).map((m) => `LIVE_CLAIM: you say ${m.o.name} is live or open for buyers, but its real-sale proof is not PASS today. Do not say live, launched, taking payments or open for buyers; ${fix(m)}`), soft: [] };
}

const sh = (cmd, args, cwd) => { try { return execFileSync(cmd, args, { cwd, encoding: 'utf8', timeout: 8000, stdio: ['ignore', 'pipe', 'ignore'] }).trim(); } catch { return null; } };

// The checkouts I work in: the session's own folder (when it is a git checkout) and each ~/GitHub/.wt-* worktree THIS
// session worked in (one it created with git worktree add, or a file it edited or wrote there) that changed in the last 12 hours. Another
// session's worktree never blocks this one, even when its name appears in this conversation (her catch 15 Dec 2026: three
// other sessions' worktrees sent a WKYS reply back, and she saw the whole reply twice).
const RECENT_MS = 12 * 3600e3;
const WT = /\/GitHub\/(\.wt-[A-Za-z0-9._-]+)/;
export function sessionWorktrees(jsonl) {
  const names = new Set();
  const add = (p) => { const m = WT.exec(String(p || '')); if (m) names.add(m[1]); };
  for (const line of String(jsonl || '').split('\n')) {
    let o; try { o = JSON.parse(line); } catch { continue; }
    if (o.type !== 'assistant') continue;
    for (const c of o.message?.content || []) {
      if (c.type !== 'tool_use') continue;
      if (/^(Edit|Write|NotebookEdit|MultiEdit)$/.test(c.name)) add(c.input?.file_path || c.input?.notebook_path);
      // A folder it only cd'd into or read is not its own: an earlier read-only look at another session's worktree
      // made that worktree look like this session's (15 Dec 2026).
      if (c.name === 'Bash') for (const m of String(c.input?.command || '').matchAll(/git(?:\s+-C\s+\S+)?\s+worktree\s+add\s+(?:-\S+\s+)*(\S+)/g)) add(m[1].replace(/^~/, '/~'));
    }
  }
  return names;
}
const touchedRecently = (d) => { const g = sh('git', ['rev-parse', '--absolute-git-dir'], d); try { return g && Date.now() - statSync(join(g, 'index')).mtimeMs < RECENT_MS; } catch { return false; } };
// The shell's folder counts only when it is not another session's worktree: a read-only `cd` into one carries the
// shell there, and its unsaved files then stopped every done reply (15 Dec 2026, .wt-wkys-three-strikes).
export const cwdIsMine = (top, mine) => { const m = WT.exec(String(top || '') + '/'); return !m || !mine || mine.has(m[1]); };
export function readState(cwd, mine = null) {
  const dirs = [];
  if (cwd && sh('git', ['rev-parse', '--is-inside-work-tree'], cwd) === 'true') { const top = sh('git', ['rev-parse', '--show-toplevel'], cwd); if (cwdIsMine(top, mine)) dirs.push(top); }
  const gh = join(homedir(), 'GitHub');
  try { for (const d of readdirSync(gh)) if (d.startsWith('.wt-') && (!mine || mine.has(d)) && touchedRecently(join(gh, d))) dirs.push(join(gh, d)); } catch {}
  const unsaved = [], red = [];
  for (const d of [...new Set(dirs.filter(Boolean))]) { const st = sh('git', ['status', '--short'], d); if (st) unsaved.push(d); }
  if (dirs[0] && cwd) {
    const c = sh('gh', ['run', 'list', '--branch', 'main', '--limit', '1', '--json', 'conclusion', '--jq', '.[0].conclusion'], dirs[0]);
    if (c === 'failure') red.push(dirs[0]);
  }
  return { unsaved, red };
}

// The text of the last assistant message in a Claude Code transcript (JSONL).
export function lastReply(jsonl) {
  const lines = String(jsonl).trim().split('\n');
  for (let i = lines.length - 1; i >= 0; i--) {
    let o; try { o = JSON.parse(lines[i]); } catch { continue; }
    if (o.type === 'user' && typeof o.message?.content === 'string') return '';
    if (o.type !== 'assistant') continue;
    const txt = (o.message?.content || []).filter((c) => c.type === 'text').map((c) => c.text).join('\n').trim();
    if (txt) return txt;
  }
  return '';
}

async function selfTest() {
  let f = 0; const ok = (c, n) => { if (!c) { f++; console.log('FAIL ' + n); } };
  ok(problems('Done.\n\n✅ nothing needed from you').length === 0, 'a good ending passes');
  ok(problems('Done.\n\n🔴 NEEDS YOU: pay the invoice').length === 0, 'NEEDS YOU passes');
  ok(problems('Done.\n\n✅ Nothing needed from you. Send goal #3 when ready.').length === 0, 'capitals and a trailing note pass');
  ok(problems('Done, all merged.').some((p) => p.startsWith('LAST_LINE')), 'a missing last line is caught');
  ok(problems('ok\n🔴 NEEDS YOU:').some((p) => p.startsWith('LAST_LINE')), 'an empty NEEDS YOU is caught');
  ok(problems('agent a91840c52a5ea738d done\n✅ nothing needed from you').some((p) => p.startsWith('AGENT_ID')), 'an agent id is caught');
  const tr = [JSON.stringify({ type: 'user', message: { content: 'hi' } }), JSON.stringify({ type: 'assistant', message: { content: [{ type: 'text', text: 'first' }] } }), JSON.stringify({ type: 'assistant', message: { content: [{ type: 'tool_use' }] } }), JSON.stringify({ type: 'assistant', message: { content: [{ type: 'text', text: 'final\n✅ nothing needed from you' }] } })].join('\n');
  ok(lastReply(tr).startsWith('final'), 'the last assistant text is read');
  ok(lastReply(JSON.stringify({ type: 'user', message: { content: 'hi' } })) === '', 'no reply yet reads empty');
  ok(doneProblems('Landed #12.\n✅ nothing needed from you', { unsaved: ['/x'], red: [] })[0]?.startsWith('DONE_UNSAVED'), 'done with unsaved work is caught');
  ok(doneProblems('Merged and live.\n✅ nothing needed from you', { unsaved: [], red: ['/x'] })[0]?.startsWith('DONE_RED'), 'done with red main is caught');
  ok(doneProblems('Merged and live.\n✅ nothing needed from you', { unsaved: [], red: [] }).length === 0, 'done with clean state passes');
  ok(doneProblems('Still building, CI running.\n🔴 NEEDS YOU: say go', { unsaved: ['/x'], red: ['/x'] }).length === 0, 'no done claim is not checked');
  ok(doneProblems('- Site editor: not finished. Work in progress is in /x.\n✅ nothing needed from you', { unsaved: ['/x'], red: [] }).length === 0, 'a negated done word is not a done claim');
  ok(doneProblems('PR #9 landed. Other job: not finished.\n✅ nothing needed from you', { unsaved: ['/x'], red: [] })[0]?.startsWith('DONE_UNSAVED'), 'a real done claim beside a negated one is still caught');
  ok(doneProblems('Reading now.\n✅ nothing needed from you', { unsaved: ['/x'], red: [] }).length === 0, 'the last-line ✅ alone is not a done claim');
  ok(doneProblems('PR #9 landed. Still building: .wt-noelle-launch (Noelle builder).\n✅ nothing needed from you', { unsaved: ['/Users/q/GitHub/.wt-noelle-launch'], red: [] }).length === 0, 'a dirty worktree the reply names is accounted for');
  ok(doneProblems('boss-os #852 landed.\n✅ nothing needed from you', { unsaved: ['/Users/q/GitHub/boss-os'], red: [] })[0]?.startsWith('DONE_UNSAVED'), 'a repo name in passing does not excuse its dirty main checkout');
  { const tr = [JSON.stringify({ type: 'user', cwd: '/Users/q/GitHub/.wt-looked' }), JSON.stringify({ type: 'assistant', message: { content: [{ type: 'tool_use', name: 'Bash', input: { command: 'git fetch && git worktree add -q ~/GitHub/.wt-mine -b x origin/main' } }, { type: 'tool_use', name: 'Edit', input: { file_path: '/Users/q/GitHub/.wt-edited/a.js' } }, { type: 'tool_use', name: 'Bash', input: { command: 'git -C ~/GitHub/.wt-theirs status' } }, { type: 'text', text: '/Users/q/GitHub/.wt-named belongs to another session' }] } })].join('\n');
    const mine = sessionWorktrees(tr);
    ok(mine.has('.wt-mine') && mine.has('.wt-edited'), 'a worktree this session created or edited a file in is its own');
    ok(!mine.has('.wt-theirs') && !mine.has('.wt-named') && !mine.has('.wt-looked'), "another session's worktree that this session only looked at or named never counts as its own"); }
  ok(!cwdIsMine('/Users/q/GitHub/.wt-theirs', new Set(['.wt-mine'])) && cwdIsMine('/Users/q/GitHub/.wt-mine', new Set(['.wt-mine'])) && cwdIsMine('/Users/q/GitHub/boss-os', new Set()), "the shell's folder counts unless it is another session's worktree");
  ok(doneProblems('PR #9 landed. Still building: .wt-noelle-launch.\n✅ nothing needed from you', { unsaved: ['/Users/q/GitHub/.wt-noelle-launch', '/Users/q/GitHub/.wt-other'], red: [] })[0]?.includes('.wt-other'), 'an unnamed dirty worktree still stops the reply');
  // LIVE_CLAIM (her words 10 Dec 2026). A fixed map, proof list, clock and judge: no network, no model, no ~/GitHub.
  const list = [{ name: 'SPRY AI Blueprint', unit: 'we-keep-you-spry', aliases: ['WKYS', 'We Keep You Spry', 'SPRY AI Blueprint'] }, { name: 'KeepMyProof Plus', unit: 'keepmyproof', aliases: ['KeepMyProof', 'KMP'] }];
  const proofs = { 'we-keep-you-spry': 'https://wkys.test/api/health/real-sale' };
  const now = new Date('2026-12-10T18:00:00Z'); // noon Central
  const answer = (status, body) => async () => ({ status, json: async () => body });
  const pass = answer(200, { ok: true, checked_at: '2026-12-10T15:00:00Z' });
  const yesterday = answer(200, { ok: true, checked_at: '2026-12-10T05:30:00Z' }); // 11:30pm Central on the 9th
  const failed = answer(200, { ok: false, checked_at: '2026-12-10T15:00:00Z' });
  const notFound = answer(404, null);
  const down = async () => { throw new Error('offline'); };
  // The stand-in judge reads meaning the way the prompt asks; the real model is never called in a test.
  const judge = (t, names) => /checkout is closed|not live|not yet proven/i.test(t) ? [] : names.map((_, i) => i);
  const live = (t, d) => liveClaimProblems(t, { list, proofs, now, judge, get: notFound, ...d });
  const hard = async (t, d) => (await live(t, d)).hard;
  ok((await hard('WKYS is live and taking payments.\n✅ nothing needed from you'))[0]?.startsWith('LIVE_CLAIM:'), 'a WKYS live claim with no PASS (404) is refused');
  ok((await hard('WKYS is live and taking payments.\n✅ nothing needed from you'))[0]?.includes(NOT_PROVEN), 'the refusal says what to say instead');
  ok((await hard('WKYS is live and taking payments.\n✅ nothing needed from you', { get: pass })).length === 0, 'the same claim with a PASS today passes');
  ok((await hard('WKYS checkout is closed.\n✅ nothing needed from you')).length === 0, 'an honest closed reply passes');
  ok((await hard('WKYS is live and taking payments.\n✅ nothing needed from you', { get: yesterday }))[0]?.includes('not today'), 'a PASS from yesterday (Central) is refused');
  ok((await hard('WKYS is live.\n✅ nothing needed from you', { get: failed })).length === 1, 'ok:false is refused');
  ok((await hard('WKYS is live.\n✅ nothing needed from you', { get: down })).length === 1, 'an unreachable proof is refused');
  ok((await hard('WKYS is live.\n✅ nothing needed from you', { get: answer(200, { ok: true, checked_at: '2026-12-10T23:00:00Z' }) })).length === 1, 'a PASS dated in the future (later today) is refused');
  ok((await hard('WKYS is live.\n✅ nothing needed from you', { get: answer(503, { ok: true, checked_at: '2026-12-10T15:00:00Z' }) })).length === 1, 'a PASS body on a non-200 answer is refused');
  ok((await hard('WKYS is live.\n✅ nothing needed from you', { get: answer(200, { ok: 'true', checked_at: '2026-12-10T15:00:00Z' }) })).length === 1, 'ok must be exactly true');
  ok((await hard('KeepMyProof Plus is launched.\n✅ nothing needed from you', { get: pass }))[0]?.includes('no real-sale proof'), 'a product with no proof URL is refused, saying so');
  ok((await hard('KeepMyProof is live, and WKYS too.\n✅ nothing needed from you', { get: pass })).length === 1, 'two products: only the unproven one is refused');
  let judged = 0; const counting = (t, n) => { judged++; return judge(t, n); };
  ok((await hard('Fixed the PR body.\n✅ nothing needed from you', { judge: counting })).length === 0 && judged === 0, 'a reply naming no sold product never reaches the model');
  ok((await hard('WKYS is live.\n✅ nothing needed from you', { get: pass, judge: counting })).length === 0 && judged === 0, 'a PASS today skips the model');
  ok((await hard('The WKYSX job ran.\n✅ nothing needed from you', { judge: counting })).length === 0 && judged === 0, 'a name inside another word is not a mention');
  ok((await hard('WKYS is up for buyers.\n✅ nothing needed from you', { judge: () => null }))[0]?.startsWith('LIVE_CLAIM_UNREAD'), 'an unread model refuses a reply naming an unproven product');
  ok((await hard(`WKYS: ${NOT_PROVEN} (no PASS today).\n✅ nothing needed from you`, { judge: () => null })).length === 0, 'with the model unread, the honest line clears it');
  ok((await hard('WKYS is live.\n✅ nothing needed from you', { proofs: null }))[0]?.includes('could not be read'), 'an unreadable proof list is refused');
  ok((await live('WKYS is live.', { list: null })).soft[0]?.startsWith('LIVE_CLAIM_UNREAD'), 'an unreadable map is never silent');
  ok(centralDay(new Date('2026-03-08T07:30:00Z')) === '2026-03-08' && centralDay(new Date('2026-11-01T05:30:00Z')) === '2026-11-01' && centralDay(new Date('2026-11-01T04:30:00Z')) === '2026-10-31', 'Central day holds across both clock changes');
  // The real hook, end to end: a live claim is refused even on the second pass (stop_hook_active), where soft checks let go.
  const dir = mkdtempSync(join(tmpdir(), 'reply-check-'));
  writeFileSync(join(dir, 'map.json'), JSON.stringify({ businesses: [{ key: 'we-keep-you-spry', label: 'We Keep You Spry', aliases: ['WKYS'], offers: [{ name: 'SPRY AI Blueprint' }] }] }));
  writeFileSync(join(dir, 'proofs.json'), JSON.stringify({ proofs: { 'we-keep-you-spry': 'http://127.0.0.1:9/api/health/real-sale' } }));
  writeFileSync(join(dir, 'model.mjs'), 'export async function readAnyModel(i) { return { status: "ok", text: /closed/.test(i.source) ? \'{"open_for_sale": []}\' : \'{"open_for_sale": [1]}\' }; }');
  const hook = (text) => { writeFileSync(join(dir, 't.jsonl'), JSON.stringify({ type: 'assistant', message: { content: [{ type: 'text', text }] } })); return execFileSync(process.execPath, [fileURLToPath(import.meta.url)], { input: JSON.stringify({ transcript_path: join(dir, 't.jsonl'), stop_hook_active: true }), encoding: 'utf8', env: { ...process.env, QG_MAP: join(dir, 'map.json'), REPLY_CHECK_PROOFS: join(dir, 'proofs.json'), REPLY_CHECK_ANY_MODEL: join(dir, 'model.mjs') } }); };
  ok(/"decision":"block".*LIVE_CLAIM/.test(hook('WKYS is live and taking payments.\n✅ nothing needed from you')), 'the hook refuses a live claim on the second pass too (hard)');
  ok(hook('WKYS checkout is closed.\n✅ nothing needed from you') === '', 'the hook lets an honest closed reply through');
  ok(hook('Fixed the footer.') === '', 'on the second pass a soft problem (no last line) alone goes through');
  const given = (text, active) => execFileSync(process.execPath, [fileURLToPath(import.meta.url)], { input: JSON.stringify({ last_assistant_message: text, stop_hook_active: active, transcript_path: join(dir, 'none.jsonl') }), encoding: 'utf8', env: { ...process.env, QG_MAP: join(dir, 'map.json'), REPLY_CHECK_PROOFS: join(dir, 'proofs.json'), REPLY_CHECK_ANY_MODEL: join(dir, 'model.mjs') } });
  ok(/"decision":"block".*LIVE_CLAIM/.test(given('WKYS is live and taking payments.\n✅ nothing needed from you', true)), 'an answer handed as last_assistant_message (Codex, agy) is read: a live claim is refused');
  ok(/"decision":"block".*LAST_LINE/.test(given('Fixed the footer.', false)), '…and a soft problem sends it back once');
  { // 15 Dec 2026: with the reply in the input, another session's dirty worktree must not stop a done reply.
    const home = mkdtempSync(join(tmpdir(), 'rc-home-')); const wt = join(home, 'GitHub', '.wt-theirs'); mkdirSync(wt, { recursive: true });
    execFileSync('git', ['init', '-q'], { cwd: wt }); writeFileSync(join(wt, 'x.txt'), 'unsaved'); execFileSync('git', ['add', 'x.txt'], { cwd: wt });
    writeFileSync(join(home, 't.jsonl'), JSON.stringify({ type: 'assistant', message: { content: [{ type: 'tool_use', name: 'Bash', input: { command: 'cd ~/GitHub/.wt-theirs && git status' } }] } }));
    const out = execFileSync(process.execPath, [fileURLToPath(import.meta.url)], { input: JSON.stringify({ last_assistant_message: 'Landed #1.\n✅ nothing needed from you', stop_hook_active: false, transcript_path: join(home, 't.jsonl') }), encoding: 'utf8', env: { ...process.env, HOME: home, QG_MAP: join(dir, 'map.json'), REPLY_CHECK_PROOFS: join(dir, 'proofs.json'), REPLY_CHECK_ANY_MODEL: join(dir, 'model.mjs') } });
    ok(!out.includes('DONE_UNSAVED'), "a reply handed in the input still reads the transcript: another session's dirty worktree does not stop it"); }
  const hardOnly = (text) => execFileSync(process.execPath, [fileURLToPath(import.meta.url)], { input: JSON.stringify({ last_assistant_message: text, stop_hook_active: false }), encoding: 'utf8', env: { ...process.env, REPLY_CHECK_HARD_ONLY: '1', QG_MAP: join(dir, 'map.json'), REPLY_CHECK_PROOFS: join(dir, 'proofs.json'), REPLY_CHECK_ANY_MODEL: join(dir, 'model.mjs') } });
  ok(hardOnly('{"verdict":"PASS","agent":"a91840c52a5ea738d"}') === '', 'REPLY_CHECK_HARD_ONLY=1: a soft-only problem (no last line, an id) is let through untouched, first pass');
  ok(/"decision":"block".*LIVE_CLAIM/.test(hardOnly('WKYS is live and taking payments.')), 'REPLY_CHECK_HARD_ONLY=1: a live claim is still refused');
  ok(/"decision":"block".*LAST_LINE/.test(given('{"verdict":"PASS"}', false)), 'without the flag the same soft problem still sends it back');
  const subDir = join(dir, 'subagents'); mkdirSync(subDir, { recursive: true });
  writeFileSync(join(subDir, 'agent-1.jsonl'), JSON.stringify({ type: 'assistant', message: { content: [{ type: 'text', text: 'WKYS is live and taking payments.' }] } }));
  const subOut = execFileSync(process.execPath, [fileURLToPath(import.meta.url)], { input: JSON.stringify({ transcript_path: join(subDir, 'agent-1.jsonl'), stop_hook_active: false }), encoding: 'utf8', env: { ...process.env, QG_MAP: join(dir, 'map.json'), REPLY_CHECK_PROOFS: join(dir, 'proofs.json'), REPLY_CHECK_ANY_MODEL: join(dir, 'model.mjs') } });
  ok(subOut === '', 'subagent transcripts are skipped (internal turns never go directly to her)');
  const imported = execFileSync(process.execPath, ['--input-type=module', '-e', `await import(${JSON.stringify(import.meta.url)}); console.log('imported')`], { input: '', encoding: 'utf8' });
  ok(imported.includes('imported'), 'importing the module never runs the hook');
  const cfg = readProofConfig(join(HERE, 'real-sale-proof.json'));
  ok(cfg && /^https:\/\/[^/]+\/api\/health\/real-sale$/.test(cfg['we-keep-you-spry'] || ''), 'real-sale-proof.json lists WKYS on its production origin');
  console.log(f ? `SELF-TEST FAILED (${f})` : 'SELF-TEST OK'); process.exit(f ? 1 : 0);
}

// Run only as a command, never on import (an import must not wait on stdin).
const MAIN = (() => { try { return realpathSync(fileURLToPath(import.meta.url)) === realpathSync(process.argv[1]); } catch { return false; } })();
if (!MAIN) { /* imported */ }
else if (process.argv[2] === '--self-test') await selfTest();
else if (process.argv[2] === '--judge') await judgeChild();
else {
  let input = {}; try { input = JSON.parse(readFileSync(0, 'utf8') || '{}'); } catch { process.exit(0); }
  // Subagent Stop hooks return to the parent coordinator, never directly to her: skip them so internal turns do not fire the judge.
  if (input.agent_id || /(^|[\\/])subagents[\\/]/.test(String(input.transcript_path || ''))) process.exit(0);
  // Codex's Stop hook, and ai-run's agy bridge (ai-run-gates.mjs), hand the answer itself; Claude hands its transcript.
  let reply = typeof input.last_assistant_message === 'string' ? input.last_assistant_message : null;
  let tr = null;
  // Read the transcript even when the reply came in the input: without it every recent worktree, another session's
  // included, counted as this session's (15 Dec 2026: Claude Code began sending last_assistant_message).
  try { tr = readFileSync(input.transcript_path, 'utf8'); } catch { if (reply === null) process.exit(0); }
  if (reply === null) reply = lastReply(tr);
  const live = await liveClaimProblems(reply);
  // soft: one send-back, then through (stop_hook_active). LIVE_CLAIM is hard: refused every time until fixed.
  // REPLY_CHECK_HARD_ONLY=1 (ai-run sets it on every model it starts): a job's answer is parsed by its caller (JSON, an
  // email body), so the soft checks on how a reply to HER reads (last line, ids, done-while-unsaved) never send it back;
  // the hard check (LIVE_CLAIM) still refuses (coordinator's review of seq-bin #310, 11 Dec 2026).
  const hardOnly = process.env.REPLY_CHECK_HARD_ONLY === '1';
  const soft = input.stop_hook_active || hardOnly ? [] : [...problems(reply), ...(claimsDone(reply) ? doneProblems(reply, readState(input.cwd, tr === null ? null : sessionWorktrees(tr))) : []), ...live.soft];
  const p = [...live.hard, ...soft];
  if (p.length) process.stdout.write(JSON.stringify({ decision: 'block', reason: `reply-check (rules registry${live.hard.length ? ', LIVE_CLAIM is hard' : ', soft'}): ${p.join(' ')} ${live.hard.length ? 'Fix the reply and send it again.' : 'She has already seen the reply: send only the one or two lines that fix it, never the whole reply again.'}` }));
  process.exit(0);
}

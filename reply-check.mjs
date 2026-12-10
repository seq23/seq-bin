#!/usr/bin/env node
// Checkpoint 6, MY REPLY TO HER (Stop hook; rules registry boss-os src/shared/boss/rules.json, her yes
// 6 Dec 2026). SOFT: the first time a reply breaks a rule, it sends me back once with the reason; the second
// time (stop_hook_active) it lets the reply through. Never calls a model.
//   LAST_LINE  the last line alone is "🔴 NEEDS YOU: …" or "✅ nothing needed from you"
//   AGENT_ID   no job or agent ids in the reply
//   DONE_UNSAVED  the reply says done/landed/fixed while a checkout I work in has unsaved changes
//   DONE_RED      the reply says done/landed/fixed while main's latest CI run in this repo failed
//                 (her ask, row qqt976, go 9 Dec 2026: "refuse done while tests are red or work is unsaved")
// Usage: hook (JSON on stdin) | reply-check.mjs --self-test
import { readFileSync, readdirSync, statSync } from 'node:fs';
import { execFileSync } from 'node:child_process';
import { homedir } from 'node:os';
import { join } from 'node:path';

const LAST_OK = /^(🔴 NEEDS YOU:\s*\S.*|✅ nothing needed from you\.?)$/u;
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
  if (state.unsaved?.length) out.push(`DONE_UNSAVED: you say done but ${state.unsaved.join(', ')} has unsaved changes (git status --short is not empty): save them in a PR or discard them on purpose, or say what is not done.`);
  if (state.red?.length) out.push(`DONE_RED: you say done but main's latest CI run failed in ${state.red.join(', ')}: fix main first, or say it is red.`);
  return out;
}

const sh = (cmd, args, cwd) => { try { return execFileSync(cmd, args, { cwd, encoding: 'utf8', timeout: 8000, stdio: ['ignore', 'pipe', 'ignore'] }).trim(); } catch { return null; } };

// The checkouts I work in: the session's own folder (when it is a git checkout) and each ~/GitHub/.wt-* worktree
// touched in the last 12 hours (its git index changed), so an old worktree another session left never blocks this one.
const RECENT_MS = 12 * 3600e3;
const touchedRecently = (d) => { const g = sh('git', ['rev-parse', '--absolute-git-dir'], d); try { return g && Date.now() - statSync(join(g, 'index')).mtimeMs < RECENT_MS; } catch { return false; } };
export function readState(cwd) {
  const dirs = [];
  if (cwd && sh('git', ['rev-parse', '--is-inside-work-tree'], cwd) === 'true') dirs.push(sh('git', ['rev-parse', '--show-toplevel'], cwd));
  const gh = join(homedir(), 'GitHub');
  try { for (const d of readdirSync(gh)) if (d.startsWith('.wt-') && touchedRecently(join(gh, d))) dirs.push(join(gh, d)); } catch {}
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

function selfTest() {
  let f = 0; const ok = (c, n) => { if (!c) { f++; console.log('FAIL ' + n); } };
  ok(problems('Done.\n\n✅ nothing needed from you').length === 0, 'a good ending passes');
  ok(problems('Done.\n\n🔴 NEEDS YOU: pay the invoice').length === 0, 'NEEDS YOU passes');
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
  console.log(f ? `SELF-TEST FAILED (${f})` : 'SELF-TEST OK'); process.exit(f ? 1 : 0);
}

if (process.argv[2] === '--self-test') selfTest();
else {
  let input = {}; try { input = JSON.parse(readFileSync(0, 'utf8') || '{}'); } catch { process.exit(0); }
  if (input.stop_hook_active) process.exit(0); // soft: one send-back, then through
  let tr = ''; try { tr = readFileSync(input.transcript_path, 'utf8'); } catch { process.exit(0); }
  const reply = lastReply(tr);
  const p = [...problems(reply), ...(claimsDone(reply) ? doneProblems(reply, readState(input.cwd)) : [])];
  if (p.length) process.stdout.write(JSON.stringify({ decision: 'block', reason: `reply-check (rules registry, soft): ${p.join(' ')} Fix the reply and send it again.` }));
  process.exit(0);
}

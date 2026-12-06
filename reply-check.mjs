#!/usr/bin/env node
// Checkpoint 6, MY REPLY TO HER (Stop hook; rules registry boss-os src/shared/boss/rules.json, her yes
// 6 Dec 2026). SOFT: the first time a reply breaks a rule, it sends me back once with the reason; the second
// time (stop_hook_active) it lets the reply through. Never calls a model.
//   LAST_LINE  the last line alone is "🔴 NEEDS YOU: …" or "✅ nothing needed from you"
//   AGENT_ID   no job or agent ids in the reply
// Usage: hook (JSON on stdin) | reply-check.mjs --self-test
import { readFileSync } from 'node:fs';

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
  console.log(f ? `SELF-TEST FAILED (${f})` : 'SELF-TEST OK'); process.exit(f ? 1 : 0);
}

if (process.argv[2] === '--self-test') selfTest();
else {
  let input = {}; try { input = JSON.parse(readFileSync(0, 'utf8') || '{}'); } catch { process.exit(0); }
  if (input.stop_hook_active) process.exit(0); // soft: one send-back, then through
  let tr = ''; try { tr = readFileSync(input.transcript_path, 'utf8'); } catch { process.exit(0); }
  const p = problems(lastReply(tr));
  if (p.length) process.stdout.write(JSON.stringify({ decision: 'block', reason: `reply-check (rules registry, soft): ${p.join(' ')} Fix the reply and send it again.` }));
  process.exit(0);
}

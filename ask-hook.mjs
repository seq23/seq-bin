#!/usr/bin/env node
// Checkpoint 1, HER ASK ARRIVES (UserPromptSubmit hook; rules registry boss-os src/shared/boss/rules.json,
// her yes 6 Dec 2026). Adds a short context note to her message; never blocks, never calls a model.
//   ENTAILS  every ask: name the expert, list what it fully entails, check each part live, name gaps.
//   RULING   her words set a standing rule: it becomes a registry rule with an enforcement, or a dated
//            Open Loops row, this turn (asks-become-checks).
//   DISCUSS  discussion mode: build nothing until she says go.
//   NOAGENTS "you yourself", "no subagents", "just do it now": work directly.
//   LASTLINE every message: end the reply with the last line alone, so reply-check's Stop hook never has to send me
//            back (her ask 18 Dec 2026, "can u fix this": the soft bounce showed her a hook error and a second reply).
//   STUCK    pr-watch's Stuck PRs block (HANDOFF.md, every 30 min by day) is put in front of the coordinator on every
//            message, so a green or stuck PR is landed or taken over that turn (her ask 10 Dec 2026, after P&P #267 sat
//            green for hours: "what are u gonna do so this bullshit doesnt happen again").
// Usage: hook (JSON on stdin) | ask-hook.mjs --self-test
import { readFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';

export const RULING = /\b(make sure|always|never|from now on|should (?:already|always)|every time|going forward|must)\b/i;
export const DISCUSS = /\b(let'?s discuss|discuss(?:ion)?|let'?s talk|thoughts on|what do (?:u|you) (?:think|suggest))\b/i;
export const NOAGENTS = /\b(no subagents?|no agents?|(?:u|you) yourself|do it yourself|just do it now)\b/i;

export const LASTLINE = 'LAST_LINE: end every reply with the last line alone: "🔴 NEEDS YOU: <only she can do it>" or "✅ nothing needed from you".';

export function stuckNote(handoff) {
  const m = String(handoff || '').match(/### Stuck PRs[^\n]*\n([\s\S]*?)<!-- STUCK-PRS:END -->/);
  if (!m) return null;
  // A PR on hold (left alone, hold or do-not-merge) asks nothing of the coordinator: it is never repeated (11 Dec 2026,
  // join-west-peek-main#51 on hold for Scooter was put in front of every message for a day).
  const rows = m[1].split('\n').filter((l) => /^- \*\*/.test(l) && !/left alone|do-not-merge|\bhold\b/i.test(l)).map((l) => l.replace(/^- \*\*([^*]+)\*\*\s*/, '$1: ').slice(0, 160));
  if (!rows.length) return null;
  return 'STUCK PRS (pr-watch): land or take over each this turn; never leave a green PR waiting.\n' + rows.join('\n');
}

export function notes(prompt) {
  const p = String(prompt || '');
  if (!p.trim()) return [];
  // A short reply ("go", "ok", "yes", a status question) is not a new ask: no ENTAILS note (11 Dec 2026, speed plan item 5:
  // reminders only when they apply).
  const words = p.trim().split(/\s+/).length;
  const out = words < 6 ? [] : ['ENTAILS: name the expert and judge as them; list what this ask fully entails; check each part against the live system; name every gap in this reply with a fix or a dated Open Loops row.'];
  if (RULING.test(p)) out.push('RULING: her words may set a standing rule. Add it to the rules registry (boss-os src/shared/boss/rules.json) with what enforces it, or a dated Open Loops row, this turn.');
  if (DISCUSS.test(p)) out.push('DISCUSS: discussion mode. Build nothing until she says go.');
  if (NOAGENTS.test(p)) out.push('NOAGENTS: work directly, no agents.');
  out.push(LASTLINE);
  let h = ''; try { h = readFileSync(join(homedir(), 'HANDOFF.md'), 'utf8'); } catch { /* no note yet */ }
  const st = stuckNote(h); if (st) out.push(st);
  return out;
}

function selfTest() {
  let f = 0; const ok = (c, n) => { if (!c) { f++; console.log('FAIL ' + n); } };
  ok(notes('fix the footer on the pricing page')[0].startsWith('ENTAILS'), 'every real ask gets ENTAILS');
  ok(notes('make sure the delete all works').some((n) => n.startsWith('RULING')), 'a ruling is flagged');
  ok(notes("let's discuss how it works").some((n) => n.startsWith('DISCUSS')), 'discussion is flagged');
  ok(notes('do it yourself no subagents').some((n) => n.startsWith('NOAGENTS')), 'no agents is flagged');
  ok(!notes('fix the footer').some((n) => /^(RULING|DISCUSS)/.test(n)), 'a plain ask is not over-flagged');
  ok(notes('').length === 0, 'an empty prompt adds nothing');
  ok(notes('go').includes(LASTLINE) && notes('fix the footer on the pricing page').includes(LASTLINE), 'every message gets the last-line reminder');
  ok(!notes('go').some((n) => n.startsWith('ENTAILS')) && !notes('ok thanks').some((n) => n.startsWith('ENTAILS')), 'a short reply gets no ENTAILS');
  ok(notes('lets discuss').some((n) => n.startsWith('DISCUSS')), 'a short reply still gets its mode flags');
  const block = (rows) => `### Stuck PRs (pr-watch 17:32 CT)\n${rows}\n<!-- STUCK-PRS:END -->`;
  ok(/p-n-p#267 green/.test(stuckNote(block('- **seq23/p-n-p#267 green** 2 h, land not started')) || ''), 'a green stuck PR is named');
  ok(stuckNote(block('- _Red: the night fix pass takes them._')) === null, 'a block with no PR rows adds nothing');
  ok(stuckNote('no block here') === null, 'no block adds nothing');
  ok(stuckNote(block('- **seq23/join-west-peek-main#51 green** 34 h, labelled hold/do-not-merge: left alone')) === null, 'a PR on hold is not repeated');
  console.log(f ? `SELF-TEST FAILED (${f})` : 'SELF-TEST OK'); process.exit(f ? 1 : 0);
}

if (process.argv[2] === '--self-test') selfTest();
else {
  let input = {}; try { input = JSON.parse(readFileSync(0, 'utf8') || '{}'); } catch { process.exit(0); }
  const n = notes(input.prompt);
  if (n.length) process.stdout.write(JSON.stringify({ hookSpecificOutput: { hookEventName: 'UserPromptSubmit', additionalContext: n.join('\n') } }));
  process.exit(0);
}

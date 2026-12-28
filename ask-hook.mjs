#!/usr/bin/env node
// Checkpoint 1, HER ASK ARRIVES (UserPromptSubmit hook; rules registry boss-os src/shared/boss/rules.json,
// her yes 6 Dec 2026). Adds a short context note to her message; never blocks, never calls a model.
//   ENTAILS  every ask: name the expert, list what it fully entails, check each part live, name gaps.
//   RULING   her words set a standing rule: it becomes a registry rule with an enforcement, or a dated
//            Open Loops row, this turn (asks-become-checks).
//   NOAGENTS "you yourself", "no subagents", "just do it now": work directly.
//   LASTLINE every message: end the reply with the last line alone, so reply-check's Stop hook never has to send me
//            back (her ask 18 Dec 2026, "can u fix this": the soft bounce showed her a hook error and a second reply).
//   STUCK    pr-watch's Stuck PRs block (HANDOFF.md, every 30 min by day) is put in front of the coordinator when it
//            changes, so a green or stuck PR is landed or taken over that turn (her ask 10 Dec 2026, after P&P #267 sat
//            green for hours: "what are u gonna do so this bullshit doesnt happen again").
//   SIZE     the session is past 250K context or 24 h old: write HANDOFF.md and tell her to open a fresh session
//            (19 Dec 2026 usage autopsy, her yes: re-reading long sessions was 67% of a day's usage).
//   BLITZ    "#blitzmode" / "#blitzmode off" in her own words switches the night-shift blitz setting (her words
//            26 Dec 2026: "maybe we just need a mode switch #blitzmode or something where it works overdrive").
//   ONLY WHAT CHANGED (26 Dec 2026): a note whose text was already given on this session's last turn is not added
//            again (hashes in ~/.boss-os/ask-hook/, one file per session). After a compaction, or when the session,
//            transcript or state cannot be read, every note is sent. BLITZ is never held back.
//            Each turn leaves one line of counts (no words from the chat) in ~/Library/Logs/ask-hook.log.
// No word list decides that she wants a discussion: the model reads that (best-method).
// Usage: hook (JSON on stdin) | ask-hook.mjs --self-test
import { readFileSync, writeFileSync, mkdirSync, mkdtempSync, appendFileSync, rmSync, statSync, openSync, readSync, fstatSync, closeSync } from 'node:fs';
import { createHash } from 'node:crypto';
import { execFileSync } from 'node:child_process';
import { homedir, tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

export const NIGHT_SHIFT = process.env.NIGHT_SHIFT_BIN || join(dirname(fileURLToPath(import.meta.url)), 'night-shift');

export const RULING = /\b(make sure|always|never|from now on|should (?:already|always)|every time|going forward|must)\b/i;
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

export const HANDOFF_AT = 250_000;
export const MAX_AGE_H = 24;

// Context = the newest assistant turn's input + cache read + cache write; age = first timestamp to now. Reads only the
// file's head and tail, so it stays fast on a big transcript; any error means no note.
export function sessionSize(path, now = Date.now()) {
  let fd; try {
    fd = openSync(path, 'r'); const n = fstatSync(fd).size;
    const read = (pos, len) => { const b = Buffer.alloc(len); readSync(fd, b, 0, len, pos); return b.toString('utf8'); };
    const head = read(0, Math.min(n, 64_000)); const tail = read(Math.max(0, n - 400_000), Math.min(n, 400_000));
    let ctx = 0;
    for (const l of tail.split('\n').reverse()) {
      if (!l.includes('"usage"')) continue;
      try { const u = JSON.parse(l).message?.usage || {}; ctx = (u.input_tokens || 0) + (u.cache_read_input_tokens || 0) + (u.cache_creation_input_tokens || 0); } catch { continue; }
      if (ctx) break;
    }
    const m = head.match(/"timestamp":"([^"]+)"/); const ageH = m ? (now - Date.parse(m[1])) / 3.6e6 : 0;
    return { ctx, ageH: Number.isFinite(ageH) ? ageH : 0 };
  } catch { return null; } finally { if (fd !== undefined) try { closeSync(fd); } catch { /* closed */ } }
}

export function sizeNote(size) {
  if (!size) return null;
  const why = [];
  // Whole steps (50K, a day), so the note reads the same until the session has grown by one.
  if (size.ctx >= HANDOFF_AT) why.push(`over ${Math.floor(size.ctx / 50_000) * 50}K context`);
  if (size.ageH >= MAX_AGE_H) why.push(`over ${Math.floor(size.ageH / 24) * 24} h old`);
  return why.length ? `SIZE: this session is ${why.join(' and ')}. Finish the current step, write ~/HANDOFF.md and tell her to open a fresh session (handoff rule, 250K).` : null;
}

// Her own words only. Claude Code also runs this hook on a subagent reporting back, another session's message and a
// scheduled task (hooks docs, UserPromptSubmit), so every tagged block (agent report, system note, pasted text) is cut
// first: a report that only mentions #blitzmode must never switch it. Quoted or backticked is a mention, not the command.
const ownWords = (prompt) => String(prompt || '').replace(/<([a-z]+(?:[-_][a-z]+)+)\b[^>]*>[\s\S]*?(?:<\/\1[^>]*>|$)/g, ' ');
export function blitzCommand(prompt) {
  const own = ownWords(prompt);
  const all = [...own.matchAll(/(?<![\w/`"'“‘])#blitzmode\b(?:[ \t:-]+(off)\b)?/gi)];
  return all.length ? (all.at(-1)[1] ? 'off' : 'on') : null;
}

// "#nightbuilder" typed from 17:00 on starts night builder mode at once, so its five-builder cap (brief-gate.mjs NIGHT_CAP,
// her words 28 Dec 2026) holds before 22:00 too. Earlier in the day it is talk about tonight, and 22:00 starts it anyway.
export const nightBuilderStarts = (prompt, now = new Date()) => now.getHours() >= 17 && /(?<![\w/`"'“‘])#night ?builder/i.test(ownWords(prompt));

export function blitzNote(cmd, run = (args) => execFileSync(NIGHT_SHIFT, args, { encoding: 'utf8', timeout: 10_000, stdio: ['ignore', 'pipe', 'ignore'] })) {
  if (!cmd) return null;
  let said = ''; try { said = String(run(['blitz', cmd])).trim(); } catch { /* said stays empty: not confirmed */ }
  if (!said.startsWith(`blitz mode is ${cmd.toUpperCase()}`)) return `BLITZ: she asked for blitz mode ${cmd} and night-shift did not confirm it. Tell her it is NOT ${cmd}, then fix night-shift.`;
  return cmd === 'on'
    ? `BLITZ: ${said} (every session). Start a background builder now for every ready step of the approved plan, each description starting \`<job>:<step id>\`, and never wait on one to start the next. If she only mentioned #blitzmode, or asks for regular mode, run \`night-shift blitz off\`.`
    : `BLITZ: ${said}. Regular mode. If a blitz-wake cron is set, CronDelete it.`;
}

export function notes(prompt, size = null, usageFlags = '') {
  const p = String(prompt || '');
  if (!p.trim()) return [];
  // A short reply ("go", "ok", "yes", a status question) is not a new ask: no ENTAILS note (11 Dec 2026, speed plan item 5:
  // reminders only when they apply).
  const words = p.trim().split(/\s+/).length;
  const out = words < 6 ? [] : ['ENTAILS: name the expert and judge as them; list what this ask fully entails; check each part against the live system; name every gap in this reply with a fix or a dated Open Loops row.'];
  if (RULING.test(p)) out.push('RULING: her words may set a standing rule. Only how I work across all her businesses, or what she calls a rule ("make this a rule"), goes in the rules registry (boss-os src/shared/boss/rules.json) with what enforces it; a decision about one product goes into that product\'s code and notes instead.');
  if (NOAGENTS.test(p)) out.push('NOAGENTS: work directly, no agents.');
  out.push(LASTLINE);
  let h = ''; try { h = readFileSync(join(homedir(), 'HANDOFF.md'), 'utf8'); } catch { /* no note yet */ }
  const st = stuckNote(h); if (st) out.push(st);
  const sz = sizeNote(size); if (sz) out.push(sz);
  if (size && size.ctx === 0 && usageFlags) out.push(`USAGE (token-report, yesterday): ${usageFlags.slice(0, 600)} Tell her in one line if a session ran long.`);
  return out;
}

export const STATE_DIR = process.env.ASK_HOOK_STATE_DIR || join(homedir(), '.boss-os', 'ask-hook');
// A compaction drops the notes given before it. These are the two entries Claude Code writes to a transcript then
// (text quoted inside a message is escaped, so it does not match).
const COMPACTED = /"subtype":"compact_boundary"|"isCompactSummary":true/;
export const SCAN_MAX = 20_000_000;
const sha = (t) => createHash('sha256').update(String(t)).digest('hex').slice(0, 24);

function readRange(path, from, len) {
  const fd = openSync(path, 'r');
  try { const b = Buffer.alloc(len); readSync(fd, b, 0, len, from); return b.toString('utf8'); } finally { closeSync(fd); }
}

// The lines this turn adds: those not given on this session's last turn. Anything that cannot be checked (no session or
// transcript, a subagent, a compaction since, an unreadable or unwritable state file) adds every line.
export function onlyChanged(lines, input, dir = STATE_DIR) {
  const { session_id: id, transcript_path: path, agent_id: agent } = input || {};
  if (!id || !path || agent) return lines;
  try {
    let size = null; // null: no transcript file yet, as on a session's first message
    try { size = statSync(path).size; } catch { /* nothing to search: every line, below */ }
    const file = join(dir, sha(id));
    let last = null; try { last = JSON.parse(readFileSync(file, 'utf8')); } catch { /* first turn, or unreadable */ }
    const now = lines.map(sha);
    mkdirSync(dir, { recursive: true });
    writeFileSync(file, JSON.stringify({ path, size: size ?? 0, lines: now }));
    if (last?.path !== path) return lines;
    // A transcript that is gone or shorter than last turn makes readRange throw: every line, below.
    const grew = size - last.size;
    if (grew > SCAN_MAX || COMPACTED.test(readRange(path, last.size, grew))) return lines;
    return lines.filter((_, i) => !last.lines.includes(now[i]));
  } catch { return lines; }
}

function selfTest() {
  let f = 0; const ok = (c, n) => { if (!c) { f++; console.log('FAIL ' + n); } };
  ok(notes('fix the footer on the pricing page')[0].startsWith('ENTAILS'), 'every real ask gets ENTAILS');
  ok(notes('make sure the delete all works').some((n) => n.startsWith('RULING')), 'a ruling is flagged');
  ok(!notes("let's discuss how it works, thoughts on it?").some((n) => n.startsWith('DISCUSS')), 'no word list calls a message a discussion');
  ok(notes('do it yourself no subagents').some((n) => n.startsWith('NOAGENTS')), 'no agents is flagged');
  ok(!notes('fix the footer').some((n) => n.startsWith('RULING')), 'a plain ask is not over-flagged');
  ok(notes('').length === 0, 'an empty prompt adds nothing');
  ok(notes('go').includes(LASTLINE) && notes('fix the footer on the pricing page').includes(LASTLINE), 'every message gets the last-line reminder');
  ok(!notes('go').some((n) => n.startsWith('ENTAILS')) && !notes('ok thanks').some((n) => n.startsWith('ENTAILS')), 'a short reply gets no ENTAILS');
  ok(notes('no agents').some((n) => n.startsWith('NOAGENTS')), 'a short reply still gets its mode flags');
  const block = (rows) => `### Stuck PRs (pr-watch 17:32 CT)\n${rows}\n<!-- STUCK-PRS:END -->`;
  ok(/p-n-p#267 green/.test(stuckNote(block('- **seq23/p-n-p#267 green** 2 h, land not started')) || ''), 'a green stuck PR is named');
  ok(stuckNote(block('- _Red: the night fix pass takes them._')) === null, 'a block with no PR rows adds nothing');
  ok(stuckNote('no block here') === null, 'no block adds nothing');
  ok(stuckNote(block('- **seq23/join-west-peek-main#51 green** 34 h, labelled hold/do-not-merge: left alone')) === null, 'a PR on hold is not repeated');
  ok(sizeNote({ ctx: 260_000, ageH: 2 })?.startsWith('SIZE: this session is over 250K context'), 'a big session gets the handoff note');
  ok(/over 24 h old/.test(sizeNote({ ctx: 50_000, ageH: 30 }) || ''), 'an old session gets the handoff note');
  ok(sizeNote({ ctx: 260_000, ageH: 30 }) === sizeNote({ ctx: 290_000, ageH: 40 }), 'a little more context or age is the same note');
  ok(sizeNote({ ctx: 260_000, ageH: 2 }) !== sizeNote({ ctx: 310_000, ageH: 2 }), 'a 50K step is a new note');
  ok(sizeNote({ ctx: 240_000, ageH: 23 }) === null && sizeNote(null) === null, 'a normal session adds nothing');
  ok(notes('go', { ctx: 300_000, ageH: 1 }).some((n) => n.startsWith('SIZE')), 'the size note rides even a short reply');
  ok(notes('go', { ctx: 0, ageH: 0 }, 'x: Long sessions: a (1 h)').some((n) => n.startsWith('USAGE')), 'a fresh session sees yesterday\'s long sessions');
  ok(!notes('go', { ctx: 90_000, ageH: 1 }, 'x').some((n) => n.startsWith('USAGE')), 'a running session does not repeat them');
  ok(sessionSize('/nonexistent/x.jsonl') === null, 'a missing transcript adds nothing');
  ok(blitzCommand('ok go #blitzmode') === 'on' && blitzCommand('#BlitzMode OFF please') === 'off', 'her switch reads on and off');
  ok(blitzCommand('#blitzmode for now ... no, #blitzmode off') === 'off', 'the last word wins');
  ok(blitzCommand('#blitzmode-off') === 'off', 'a hyphen before off still reads as off');
  ok(blitzCommand('go into overdrive') === null && blitzCommand('the `#blitzmode` switch') === null, 'no hashtag, or a quoted mention, switches nothing');
  ok(blitzCommand('<task-notification>\n<result>typed #blitzmode off</result>\n</task-notification>') === null, "an agent's report switches nothing");
  ok(blitzCommand('<agent-message from="a">#blitzmode</agent-message>') === null && blitzCommand('<cross-session-message from="b">#blitzmode') === null, "another agent's message switches nothing");
  ok(blitzCommand('<pasted_content id="1">\n#blitzmode\n</pasted_content id="1">\n#blitzmode off') === 'off', 'pasted text is not her command, her words after it are');
  ok(blitzNote('on', () => 'blitz mode is ON until Tue 22:00\n').startsWith('BLITZ: blitz mode is ON until Tue 22:00'), 'on is confirmed from night-shift');
  ok(/NOT on/.test(blitzNote('on', () => { throw new Error('gone'); })), 'a broken night-shift is never reported as on');
  ok(/NOT off/.test(blitzNote('off', () => 'blitz mode is ON until Tue 22:00')), 'an off that did not happen is said');
  ok(blitzNote(null) === null, 'no command, no note');
  const eve = new Date(2026, 11, 28, 21, 30), noon = new Date(2026, 11, 28, 12, 0);
  ok(nightBuilderStarts('ok #nightbuilder go', eve) && nightBuilderStarts('we are in #nightbuildermode', eve), 'her #nightbuilder in the evening starts it');
  ok(!nightBuilderStarts('a rule for #nightbuildermode', noon) && !nightBuilderStarts('<task-notification>#nightbuilder</task-notification>', eve) && !nightBuilderStarts('the `#nightbuilder` word', eve), 'by day, in a report or quoted it starts nothing');
  const tmp = mkdtempSync(join(tmpdir(), 'ask-hook-'));
  try {
    const t = join(tmp, 't.jsonl'); const d = join(tmp, 'state'); const line = (o) => appendFileSync(t, JSON.stringify(o) + '\n');
    const turn = (lines, more = {}, dir = d) => onlyChanged(lines, { session_id: 'a', transcript_path: t, ...more }, dir).join(',');
    ok(turn(['A', 'B']) === 'A,B', 'the first turn gets every line');
    line({ type: 'user', text: 'the words "subtype":"compact_boundary" quoted in a message' });
    ok(turn(['A', 'B']) === '', 'a session\'s first transcript and the same lines add nothing; quoted marker text is not a compaction');
    ok(turn(['A', 'C']) === 'C', 'only the changed line is added');
    ok(turn(['A', 'B']) === 'B', 'a line missing last turn counts as changed');
    ok(turn(['A', 'B'], { session_id: 'b' }) === 'A,B', 'another session has its own memory');
    ok(turn(['A', 'B'], { agent_id: 'x' }) === 'A,B' && turn(['A', 'B']) === '', 'a subagent gets every line and changes no memory');
    line({ type: 'system', subtype: 'compact_boundary' });
    ok(turn(['A', 'B']) === 'A,B', 'after a compaction every line returns');
    ok(turn(['A', 'B']) === '', 'and only once');
    line({ type: 'user', isCompactSummary: true });
    ok(turn(['A', 'B']) === 'A,B', 'a compaction summary alone also brings every line back');
    appendFileSync(t, 'x'.repeat(SCAN_MAX + 1) + '\n');
    ok(turn(['A', 'B']) === 'A,B', 'more growth than can be searched is unknown: every line');
    writeFileSync(t, '');
    ok(turn(['A', 'B']) === 'A,B', 'a transcript that shrank is unknown: every line');
    rmSync(t);
    ok(turn(['A', 'B']) === 'A,B' && turn(['A', 'B']) === 'A,B', 'a transcript that went missing is unknown: every line');
    writeFileSync(t, '{}\n');
    writeFileSync(join(tmp, 'other.jsonl'), '{}\n');
    ok(turn(['A', 'B'], { transcript_path: join(tmp, 'other.jsonl') }) === 'A,B', 'a new transcript file gets every line');
    ok(turn(['A', 'B'], {}, join(t, 'no-such-dir')) === 'A,B', 'an unwritable state folder gets every line');
    ok(turn(['A', 'B'], { transcript_path: join(t, 'under-a-file') }) === 'A,B', 'an unreadable transcript gets every line');
    ok(turn(['A'], { session_id: undefined }) === 'A' && turn(['A'], { transcript_path: undefined }) === 'A', 'no session or transcript, every line');
  } finally { rmSync(tmp, { recursive: true, force: true }); }
  console.log(f ? `SELF-TEST FAILED (${f})` : 'SELF-TEST OK'); process.exit(f ? 1 : 0);
}

if (process.argv[2] === '--self-test') selfTest();
else {
  let input = {}; try { input = JSON.parse(readFileSync(0, 'utf8') || '{}'); } catch { process.exit(0); }
  let flags = ''; try { flags = readFileSync(join(homedir(), 'Work/tasks/measure/usage-flags.txt'), 'utf8').trim(); } catch { /* no report yet */ }
  if (/Long sessions[^:]*: none$/.test(flags)) flags = '';
  const all = notes(input.prompt, input.transcript_path ? sessionSize(input.transcript_path) : null, flags);
  const n = onlyChanged(all, input);
  if (input.session_id && input.transcript_path && !input.agent_id) {
    try {
      mkdirSync(join(homedir(), 'Library', 'Logs'), { recursive: true });
      appendFileSync(join(homedir(), 'Library', 'Logs', 'ask-hook.log'), `${new Date().toISOString()} added ${n.length} of ${all.length}\n`);
    } catch { /* a log that cannot be written never changes what the turn gets */ }
  }
  // A night session or a builder is not her: its prompt never switches the mode.
  const blitz = process.env.NIGHT_SHIFT_CHILD || input.agent_id ? null : blitzNote(blitzCommand(input.prompt));
  if (blitz) n.unshift(blitz);
  if (!process.env.NIGHT_SHIFT_CHILD && !input.agent_id && nightBuilderStarts(input.prompt)) {
    const home = process.env.NIGHT_SHIFT_HOME || join(homedir(), 'Work', 'night-shift');
    let said = 'NIGHT BUILDER: on until 06:30. At most 5 builders at a time on this Mac; brief-gate refuses the sixth.';
    try { mkdirSync(home, { recursive: true }); writeFileSync(join(home, 'nightbuilder'), new Date().toISOString() + '\n'); }
    catch (e) { said = `NIGHT BUILDER: the switch could not be saved (${e.message}), so the 5-builder cap starts at 22:00. Keep to 5 yourself until then.`; }
    n.unshift(said);
  }
  if (n.length) process.stdout.write(JSON.stringify({ hookSpecificOutput: { hookEventName: 'UserPromptSubmit', additionalContext: n.join('\n') } }));
  process.exit(0);
}

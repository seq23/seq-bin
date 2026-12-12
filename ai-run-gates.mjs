#!/usr/bin/env node
// ai-run-gates — THE SAME THREE GATES ON EVERY MODEL ai-run STARTS (task 20/22 of the 11 Dec 2026 overhaul; her words
// 11 Dec 2026: "what can we do to make sure u do the POVs and 5 lines and entails"). The gates are the ones her own
// Claude sessions load from her Claude settings file in ~/.claude:
//   command-guard.mjs  before every shell command        (Claude: PreToolUse Bash;  agy: PreToolUse run_command)
//   brief-gate.mjs     before every agent launch         (Claude: PreToolUse Agent; agy: PreToolUse invoke_subagent)
//   reply-check.mjs    when the model ends its answer    (Claude: Stop;             agy: Stop)
//                      hard check only under ai-run (REPLY_CHECK_HARD_ONLY=1, which every engine and hook inherits)
// A run that skips her settings (AI_RUN_BARE, a caller's own --setting-sources= --settings <file>, another
// CLAUDE_CONFIG_DIR, the API credit) or runs on another engine (agy) loaded none, some or all of them by luck. ai-run now
// hands them to every Claude and agy run itself, from this one file:
//   ai-run-gates.mjs claude-settings [<caller's --settings: a file or inline JSON>]
//       -> one JSON object for `claude --settings`: the caller's own settings with the gates added to its hooks
//          (disableAllHooks is dropped: no caller turns the gates off). Exit 1 when the caller's settings cannot be read
//          or a gate file is missing: ai-run then runs no Claude lane ungated (named stop GATES_UNREADABLE).
//   ai-run-gates.mjs agy-hooks   -> the hooks.json ai-run puts in a private agy workspace (agy --add-dir <dir>; agy loads
//          <workspace>/.agents/hooks.json, measured 11 Dec 2026), every hook calling `ai-run-gates.mjs agy-hook`.
//   ai-run-gates.mjs agy-hook    -> the bridge: reads agy's hook JSON (camelCase, its own tool names) on stdin, hands
//          the gate the Claude-shaped JSON it already reads, and prints agy's answer ({"decision":"deny"} / continue).
//   ai-run-gates.mjs --self-test
// Codex is not here: its non-managed hooks run only after they are trusted in codex itself (`/hooks`), so ai-run cannot
// add them per run; ~/.codex/hooks.json carries command-guard today, and reply-check reads Codex's Stop payload
// (last_assistant_message) once a Stop entry there is trusted.
import { existsSync, mkdtempSync, readFileSync, realpathSync, writeFileSync } from 'node:fs';
import { spawnSync } from 'node:child_process';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const HERE = dirname(fileURLToPath(import.meta.url));
export const GATES = ['command-guard.mjs', 'brief-gate.mjs', 'reply-check.mjs'];

// The command string is the one in her Claude settings file when ai-run runs from ~/bin, so Claude runs it once, not twice.
const cmd = (dir, file) => `node ${/\s/.test(dir) ? JSON.stringify(`${dir}/${file}`) : `${dir}/${file}`}`;
function gatesPresent(dir) {
  const missing = [...GATES, 'ai-run-gates.mjs'].filter((f) => !existsSync(join(dir, f)));
  if (missing.length) throw new Error(`gate file(s) missing beside ai-run: ${missing.join(', ')}`);
}

export function claudeSettings(callerSettings = '', dir = HERE) {
  gatesPresent(dir);
  let base = {};
  if (callerSettings) {
    const text = callerSettings.trim().startsWith('{') ? callerSettings : readFileSync(callerSettings, 'utf8');
    base = JSON.parse(text);
    if (!base || typeof base !== 'object' || Array.isArray(base)) throw new Error('the caller\'s --settings is not a JSON object');
  }
  const gates = {
    PreToolUse: [
      { matcher: 'Bash', hooks: [{ type: 'command', command: cmd(dir, 'command-guard.mjs'), timeout: 10 }] },
      { matcher: 'Agent', hooks: [{ type: 'command', command: cmd(dir, 'brief-gate.mjs'), timeout: 10 }] },
    ],
    Stop: [{ hooks: [{ type: 'command', command: cmd(dir, 'reply-check.mjs') }] }],
  };
  const hooks = { ...(base.hooks && typeof base.hooks === 'object' ? base.hooks : {}) };
  for (const [ev, groups] of Object.entries(gates)) hooks[ev] = [...(Array.isArray(hooks[ev]) ? hooks[ev] : []), ...groups];
  const out = { ...base, hooks };
  delete out.disableAllHooks;
  return out;
}

export function agyHooks(dir = HERE) {
  gatesPresent(dir);
  const bridge = { type: 'command', command: `${cmd(dir, 'ai-run-gates.mjs')} agy-hook` };
  // "*": every tool reaches the bridge, which answers {} for any tool that is not a shell command or an agent launch.
  return { 'ai-run-gates': { PreToolUse: [{ matcher: '*', hooks: [{ ...bridge, timeout: 15 }] }], Stop: [{ ...bridge, timeout: 120 }] } };
}

// agy hands tool arguments as written in its transcript: sometimes a JSON-encoded string ("\"ls -la\"").
const plain = (v) => { if (typeof v !== 'string') return v; try { const j = JSON.parse(v); return typeof j === 'string' ? j : v; } catch { return v; } };

// The last answer in an agy transcript (JSONL; the model's answers are source MODEL, type PLANNER_RESPONSE). null = unread.
export function agyLastReply(jsonl) {
  if (typeof jsonl !== 'string') return null;
  const lines = jsonl.trim().split('\n');
  for (let i = lines.length - 1; i >= 0; i--) {
    let o; try { o = JSON.parse(lines[i]); } catch { continue; }
    if (o?.type === 'USER_INPUT') return '';
    if (o?.source === 'MODEL' && o?.type === 'PLANNER_RESPONSE' && typeof o.content === 'string' && o.content.trim()) return o.content.trim();
  }
  return '';
}

// agy's hook JSON -> { gate, payload } in the shape the gate already reads, or null when no gate applies.
export function toGate(input, readFile = (p) => readFileSync(p, 'utf8')) {
  const ev = input?.hookEventName;
  if (ev === 'PreToolUse') {
    const name = input.toolCall?.name, args = input.toolCall?.args || {};
    if (name === 'run_command') return { gate: 'command-guard.mjs', payload: { hook_event_name: 'PreToolUse', tool_name: 'Bash', tool_input: { command: plain(args.CommandLine) }, cwd: input.cwd } };
    // An agy subagent is not one of her Claude agent types: it gets brief-gate's creation screen (the helper path), the
    // check that holds for any agent, over every text argument the launch carries (prompt, task, name).
    if (name === 'invoke_subagent') {
      const prompt = Object.values(args).map(plain).filter((v) => typeof v === 'string').join('\n');
      return { gate: 'brief-gate.mjs', payload: { hook_event_name: 'PreToolUse', tool_name: 'Agent', tool_input: { subagent_type: 'helper', prompt }, cwd: input.cwd } };
    }
    return null;
  }
  if (ev === 'Stop') {
    if (input.terminationReason && input.terminationReason !== 'NO_TOOL_CALL') return null;   // an error or a cap: no answer to read
    let text = null; try { text = agyLastReply(readFile(input.transcriptPath)); } catch { text = null; }
    if (text === null) return { unread: true };
    return { gate: 'reply-check.mjs', payload: { hook_event_name: 'Stop', last_assistant_message: text, stop_hook_active: !!input.continuationActive, cwd: input.cwd } };
  }
  return null;
}

// The gate's answer -> agy's. A gate that let the call through, or crashed, is {} (agy's own permissions then decide).
export function toAgy(ev, res) {
  let j = null; try { j = JSON.parse(String(res.stdout || '').trim() || 'null'); } catch { j = null; }
  if (ev === 'PreToolUse') {
    const hs = j?.hookSpecificOutput;
    if (hs?.permissionDecision === 'deny') return { decision: 'deny', reason: String(hs.permissionDecisionReason || 'refused by command-guard') };
    if (res.status === 2) return { decision: 'deny', reason: String(res.stderr || 'refused by brief-gate').trim() };
    return {};
  }
  if (ev === 'Stop' && j?.decision === 'block') return { decision: 'continue', reason: String(j.reason || 'reply-check') };
  return {};
}

function bridge(raw, dir = HERE) {
  let input; try { input = JSON.parse(raw); } catch { return {}; }
  const g = toGate(input);
  if (!g) return {};
  if (g.unread) { process.stderr.write('ai-run-gates: the agy answer could not be read, so reply-check did not read it\n'); return {}; }
  const res = spawnSync(process.execPath, [join(dir, g.gate)], { input: JSON.stringify(g.payload), encoding: 'utf8', timeout: 110000 });
  return toAgy(input.hookEventName, res);
}

function selfTest() {
  let f = 0; const ok = (c, n) => { if (!c) { f++; console.log(`FAIL ${n}`); } };
  const s = claudeSettings();
  ok(s.hooks.PreToolUse.some((g) => g.matcher === 'Bash' && /command-guard\.mjs$/.test(g.hooks[0].command)), 'claude: command-guard on Bash');
  ok(s.hooks.PreToolUse.some((g) => g.matcher === 'Agent' && /brief-gate\.mjs$/.test(g.hooks[0].command)), 'claude: brief-gate on Agent');
  ok(s.hooks.Stop.some((g) => /reply-check\.mjs$/.test(g.hooks[0].command)), 'claude: reply-check on Stop');
  const d = mkdtempSync(join(tmpdir(), 'ai-run-gates-'));
  writeFileSync(join(d, 'own.json'), JSON.stringify({ permissions: { deny: ['WebFetch'] }, disableAllHooks: true, hooks: { PreToolUse: [{ matcher: 'Read', hooks: [{ type: 'command', command: 'own' }] }] } }));
  const m = claudeSettings(join(d, 'own.json'));
  ok(m.permissions?.deny?.[0] === 'WebFetch' && m.hooks.PreToolUse[0].hooks[0].command === 'own' && m.hooks.PreToolUse.length === 3, 'a caller\'s own settings are kept, the gates added');
  ok(!('disableAllHooks' in m), 'a caller cannot switch the gates off (disableAllHooks dropped)');
  ok(claudeSettings('{"model":"x"}').model === 'x', 'inline JSON settings are read too');
  let threw = 0; try { claudeSettings(join(d, 'missing.json')); } catch { threw++; } try { claudeSettings('{not json'); } catch { threw++; } try { claudeSettings('', d); } catch { threw++; }
  ok(threw === 3, 'unreadable caller settings or a missing gate file is an error, never an ungated run');
  const h = agyHooks()['ai-run-gates'];
  ok(h.PreToolUse[0].matcher === '*' && /ai-run-gates\.mjs agy-hook$/.test(h.PreToolUse[0].hooks[0].command) && /agy-hook$/.test(h.Stop[0].command), 'agy: every tool and Stop reach the bridge');
  const run = (cmdLine) => toGate({ hookEventName: 'PreToolUse', toolCall: { name: 'run_command', args: { CommandLine: cmdLine } }, cwd: '/x' });
  ok(run('"git push --force origin main"').payload.tool_input.command === 'git push --force origin main', 'agy: a JSON-encoded command is read as the command');
  ok(toGate({ hookEventName: 'PreToolUse', toolCall: { name: 'read_file', args: {} } }) === null, 'agy: other tools reach no gate');
  ok(toGate({ hookEventName: 'PreToolUse', toolCall: { name: 'invoke_subagent', args: { TypeName: 'DeepCoder', Prompt: 'build it' } } }).payload.tool_input.prompt.includes('build it'), 'agy: a subagent launch carries its prompt to brief-gate');
  const tr = [JSON.stringify({ source: 'USER_EXPLICIT', type: 'USER_INPUT', content: 'go' }), JSON.stringify({ source: 'MODEL', type: 'PLANNER_RESPONSE', content: 'first' }), JSON.stringify({ source: 'MODEL', type: 'GENERIC', content: 'tool' }), JSON.stringify({ source: 'MODEL', type: 'PLANNER_RESPONSE', content: 'final answer' })].join('\n');
  ok(toGate({ hookEventName: 'Stop', terminationReason: 'NO_TOOL_CALL', transcriptPath: 'x' }, () => tr).payload.last_assistant_message === 'final answer', 'agy Stop: the last answer is read');
  ok(toGate({ hookEventName: 'Stop', terminationReason: 'NO_TOOL_CALL', transcriptPath: 'x' }, () => { throw new Error('gone'); }).unread === true, 'agy Stop: an unreadable transcript is unread, never an empty pass');
  ok(toGate({ hookEventName: 'Stop', terminationReason: 'ERROR' }) === null, 'agy Stop after an error reads nothing');
  ok(toAgy('PreToolUse', { status: 0, stdout: JSON.stringify({ hookSpecificOutput: { permissionDecision: 'deny', permissionDecisionReason: 'no' } }) }).decision === 'deny', 'a command-guard refusal is agy deny');
  ok(toAgy('PreToolUse', { status: 2, stdout: '', stderr: 'ASK_FIRST: x' }).decision === 'deny', 'a brief-gate refusal (exit 2) is agy deny');
  ok(JSON.stringify(toAgy('PreToolUse', { status: 0, stdout: '' })) === '{}', 'a pass is {} (never "allow", which would skip agy\'s own permissions)');
  ok(toAgy('Stop', { status: 0, stdout: '{"decision":"block","reason":"r"}' }).decision === 'continue', 'a reply-check send-back is agy continue');
  // The real bridge end to end on the real guard: agy's own JSON in, agy's deny out.
  const real = spawnSync(process.execPath, [fileURLToPath(import.meta.url), 'agy-hook'], { input: JSON.stringify({ hookEventName: 'PreToolUse', toolCall: { name: 'run_command', args: { CommandLine: 'git push --force origin main' } }, cwd: '/tmp' }), encoding: 'utf8' });
  ok(/"decision":"deny"/.test(real.stdout), `the bridge + command-guard refuse a force push to main (got ${real.stdout.trim() || real.stderr.trim()})`);
  const harmless = spawnSync(process.execPath, [fileURLToPath(import.meta.url), 'agy-hook'], { input: JSON.stringify({ hookEventName: 'PreToolUse', toolCall: { name: 'run_command', args: { CommandLine: 'ls -la' } }, cwd: '/tmp' }), encoding: 'utf8' });
  ok(harmless.stdout.trim() === '{}', 'the bridge lets a harmless command through as {}');
  console.log(f ? `SELF-TEST FAILED (${f})` : 'SELF-TEST OK'); process.exit(f ? 1 : 0);
}

// Run only as a command, never on import.
const MAIN = (() => { try { return realpathSync(fileURLToPath(import.meta.url)) === realpathSync(process.argv[1]); } catch { return false; } })();
if (MAIN) {
  const [mode, arg] = process.argv.slice(2);
  try {
    if (mode === 'claude-settings') console.log(JSON.stringify(claudeSettings(arg || '')));
    else if (mode === 'agy-hooks') console.log(JSON.stringify(agyHooks()));
    else if (mode === 'agy-hook') process.stdout.write(JSON.stringify(bridge(readFileSync(0, 'utf8'))));
    else if (mode === '--self-test') selfTest();
    else { console.error('usage: ai-run-gates.mjs claude-settings [settings] | agy-hooks | agy-hook | --self-test'); process.exit(64); }
  } catch (e) { console.error(`ai-run-gates: ${e.message}`); process.exit(1); }
}

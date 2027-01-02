#!/usr/bin/env node
// quality-gates — the "worth the price" checks (her yes 6 Dec 2026: "yes do it all now - you yourself no subagents",
// after WKYS spent days building a Blueprint writer that 5 of 5 fresh buyer reads then said was not worth $1,500).
// Two checks, each a WARNING in land (22 Dec 2026: her words "take out all of the stupidity"; a missing or oddly worded
// line never stops a land; only an unreadable body file (UNREAD, rc 75) does, since nothing can then be judged):
//  1. ASKED FOR → DONE (land): every PR body carries `## Asked for → done`, one row per part of her request, quoted
//     word for word in "…" and marked ✅, ❌ or "not built". Each quote must be found in her own messages (her chat
//     transcripts, or this land's --owner words); a ❌ / not built row needs a real `## Not built` list. A PR with no
//     ask behind it (a repair a check found) says `n/a — <why, 4+ words>` under the heading.
//  2. BUYER READ (land): a PR to a repo that sells something (business map `offers[].repos`) carries
//     `Buyer read: yes|no — <YYYY-MM-DD, within 14 days> — <why, as the buyer>`, or `Buyer read: n/a — <why, 4+ words>`
//     for a change no buyer can see (CI, docs).
//  3. BUYER BAR (brief-gate imports buyerBarProblem): a builder brief naming a sold product carries
//     `BUYER BAR: <price> — <buyer> — <what they compare it to> — <the hand-made sample: path, or "make first">`, or
//     `BUYER BAR: n/a — <why no buyer sees this, 4+ words>`.
// PRs opened before QUALITY_GATES_FROM are not asked (they were briefed before these lines existed).
// Usage: quality-gates.mjs pr --body-file F --repo owner/name --created ISO [--owner-words TEXT] [--today YYYY-MM-DD]
//        → "CODE<TAB>why" per problem and "NOTE<TAB>…" lines on stdout; exit 0 clear, 1 problems, 75 could not read.
//        quality-gates.mjs --self-test
import { realpathSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { readFileSync, readdirSync, statSync, mkdirSync, openSync, readSync, closeSync, writeFileSync, chmodSync, renameSync } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';

export const QUALITY_GATES_FROM = process.env.QUALITY_GATES_FROM || '2026-12-06T13:00:00Z';
const MAP = () => process.env.QG_MAP || join(homedir(), 'GitHub', 'boss-os', 'src', 'shared', 'boss', 'business-map.json');
// Every Claude Code profile's transcripts (her sessions run under ~/.claude and ~/.claude-wp; 10 Dec 2026 a quote from a
// ~/.claude-wp session was refused as not hers). QG_TRANSCRIPTS may list several, ':'-separated.
const TRANSCRIPTS = () => process.env.QG_TRANSCRIPTS || [join(homedir(), '.claude', 'projects'), join(homedir(), '.claude-wp', 'projects')].join(':');
const DASH = /\s*(?:—|–|--)\s*/;

// Worktree folder names (.wt-<job>, with or without a path) are not product or business names: a brief saying
// "touch no .wt-wkys-* worktree" named no sold product (12 Dec 2026, the offices brief read as the WKYS Blueprint).
export const dropWorktreeNames = (t) => String(t).replace(/(?:[~\w.\/-]*\/)?\.wt-[\w*.-]+/g, ' ');
export const norm = (s) => String(s).toLowerCase().replace(/[’‘]/g, "'").replace(/[^a-z0-9$']+/g, ' ').trim();

// Sold offers from the business map: [{name, price, repos, aliases, unit}], or null when the map cannot be read.
export const offers = (path = MAP()) => {
  let m; try { m = JSON.parse(readFileSync(path, 'utf8')); } catch { return null; }
  const out = [];
  const walk = (u) => {
    for (const o of u.offers || []) out.push({ ...o, aliases: [...(u.aliases || []), u.label, o.name].filter(Boolean), unit: u.key, brain: u.brain });
    for (const c of u.units || []) walk(c);
  };
  for (const b of m.businesses || []) walk(b);
  return out;
};

// ---- 3. BUYER BAR (briefs) ----
export const buyerBarProblem = (txt, list = offers()) => {
  // An unreadable or empty business map is unknown, never a silent pass (engfix #268 item 3).
  if (!list || !list.length) return `BUYER BAR unknown: the business map (${MAP()}) could not be read or lists no offers, so whether this brief names a sold product is unknown; fix the map`;
  const T = dropWorktreeNames(txt);
  const hit = list.find((o) => o.aliases.some((a) => a.length >= 3 && new RegExp(`(^|[^A-Za-z0-9])${a.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}($|[^A-Za-z0-9])`, 'i').test(T)));
  if (!hit) return null;
  const m = T.match(/(?<![`"“'])BUYER BAR\s*:[ \t]*([^\n]*)/i);
  const v = m ? m[1].trim() : '';
  if (/^n\/?a\s*(—|–|--)\s*\S+(\s+\S+){3,}/i.test(v)) return null;
  const parts = v.split(DASH).filter((p) => p.trim());
  if (!(/\$\s?\d/.test(v) && parts.length >= 4)) {
    return `BUYER BAR for ${hit.name} (${hit.price}): ${m ? 'the line needs a $ price and four parts split by —' : 'no BUYER BAR: line'}`;
  }
  // MUST FIND (her words 6 Dec 2026: "how was this not already a thing ... obviously our system is still broken if this
  // was a miss"): a product sold to several buyer types carries, BEFORE the build or any paid test, what EACH type must
  // find or they ask for a refund. One buyer on the bar let five WKYS buyer types be judged only after paying.
  const types = (hit.buyers || []).map((b) => b.type).filter(Boolean);
  if (!types.length) return null;
  const mf = T.match(/(?<![`"“'])MUST FIND\s*:[ \t]*([^\n]*(?:\n[ \t]*[-*•][^\n]*)*)/i);
  const mv = mf ? norm(mf[1]) : '';
  const missing = types.filter((t) => !mv.includes(norm(t)));
  if (!missing.length) return null;
  return `MUST FIND for ${hit.name}: ${mf ? 'missing buyer type(s): ' + missing.join(', ') : 'no MUST FIND: line'} (the map's buyer types: ${types.join(', ')})`;
};
export const MUST_FIND_FIX = 'Add MUST FIND: one item per buyer type on the map (business-map.json offers[].buyers), each "<type>: <what they must find in it, as that buyer, or they ask for a refund>" (the map\'s mustFind is the floor; add what the expert knows the ask entails). The builder builds to it and the paid readers check it.';
export const BUYER_BAR_FIX = 'Add one line, BUYER BAR: <price> — <who buys it, in what moment> — <the 2-3 real things at that price they compare it to> — <the hand-made sample a fresh reader said "worth it: yes" to: its path, or "make first">, or "BUYER BAR: n/a — <why no buyer sees this work, 4+ words>" (her yes 6 Dec 2026: a buyer\'s read from the beginning, after WKYS).';

// ---- her own words ----
const stripMeta = (s) => String(s).replace(/<system-reminder>[\s\S]*?<\/system-reminder>/g, ' ')
  .replace(/<(local-command-[a-z]+|command-[a-z]+|task-notification|pasted_content[^>]*)>[\s\S]*?<\/\1[^>]*>/g, ' ');
const userTexts = (obj) => {
  const out = [];
  if (obj && obj.type === 'user' && obj.message && !obj.isMeta && !obj.isCompactSummary) {
    const c = obj.message.content;
    if (typeof c === 'string') out.push(c);
    else if (Array.isArray(c)) for (const x of c) if (x && x.type === 'text' && typeof x.text === 'string') out.push(x.text);
  }
  if (obj && obj.type === 'attachment' && obj.attachment && /queued/.test(obj.attachment.type || '') && typeof obj.attachment.prompt === 'string') out.push(obj.attachment.prompt);
  return out.map(stripMeta).filter((t) => !/^This session is being continued/.test(t.trim()));
};
// Her messages, kept as one normalised line each in a cache (HER_WORDS_CACHE) that is topped up from each transcript's
// last read offset, so only new bytes are read (14 days of transcripts is ~6.5 GB; a full grep took 86 s).
const CACHE = () => process.env.HER_WORDS_CACHE || join(homedir(), '.cache', 'her-words');
export const herWordsText = ({ dir = TRANSCRIPTS(), days = 30, cache = CACHE() } = {}) => {
  let files = [];
  try {
    const cut = Date.now() - days * 864e5;
    let read = 0;
    for (const d of String(dir).split(':').filter(Boolean)) {
      let top; try { top = readdirSync(d); read++; } catch { continue; }
      for (const p of top) {
        let sub; try { sub = readdirSync(join(d, p)); } catch { continue; }
        for (const f of sub) if (f.endsWith('.jsonl')) { const fp = join(d, p, f); try { const st = statSync(fp); if (st.mtimeMs >= cut) files.push([fp, st.size]); } catch {} }
      }
    }
    if (!read) return null;
  } catch { return null; }
  if (!files.length) return null;
  // Her words are private: the cache is hers alone (0700/0600), and each line carries its day so a quote
  // older than `days` never matches (engfix seq-bin #268).
  mkdirSync(cache, { recursive: true, mode: 0o700 }); try { chmodSync(cache, 0o700); } catch {}
  const idxF = join(cache, 'offsets.json'), wordsF = join(cache, 'words.txt');
  const cutDay = new Date(Date.now() - days * 864e5).toISOString().slice(0, 10);
  let idx = {}; try { idx = JSON.parse(readFileSync(idxF, 'utf8')); } catch {}
  let kept = ''; try { kept = readFileSync(wordsF, 'utf8'); } catch {}
  const keptLines = kept.split('\n').filter(Boolean);
  if (keptLines.some((l) => !/^\d{4}-\d{2}-\d{2}\t/.test(l))) { idx = {}; keptLines.length = 0; } // an old unstamped cache: rebuild it
  // A cache whose words file holds fewer lines than its offsets say were kept lost them (10 Dec 2026: a run read words.txt
  // while another was rewriting it, kept only that day's 10 lines, and every older quote of hers stopped matching, so land
  // refused true quotes as ASKED_FOR_NOT_HER_WORDS). Read again from the start rather than trust offsets past lost words;
  // an index from before the count was kept is read again too, once.
  if (keptLines.length !== idx['#lines']) { idx = {}; keptLines.length = 0; }
  delete idx['#lines'];
  const add = [];
  for (const [fp, size] of files) {
    let off = idx[fp] || 0; if (off > size) off = 0; if (off === size) continue;
    const fd = openSync(fp, 'r'); let carry = ''; const buf = Buffer.alloc(8 << 20); let pos = off, last = off;
    try {
      while (pos < size) {
        const n = readSync(fd, buf, 0, Math.min(buf.length, size - pos), pos); if (n <= 0) break; pos += n;
        const chunk = carry + buf.toString('utf8', 0, n); const lines = chunk.split('\n'); carry = lines.pop();
        last = pos - Buffer.byteLength(carry);
        for (const l of lines) {
          if (!(l.includes('"type":"user"') || l.includes('queued'))) continue;
          let o; try { o = JSON.parse(l); } catch { continue; }
          const day = String(o.timestamp || new Date().toISOString()).slice(0, 10);
          for (const t of userTexts(o)) { const w = norm(t); if (w.length >= 8) add.push(`${day}\t${w}`); }
        }
      }
    } finally { closeSync(fd); }
    idx[fp] = last;
  }
  const live = keptLines.concat(add).filter((l) => l.slice(0, 10) >= cutDay);
  // Each file is written whole to a temporary name and renamed over the old one, so a concurrent run never reads a half
  // written words file; the line count in the index lets the next run see a words file that does not match it.
  const put = (f, body) => { const tmp = `${f}.${process.pid}.tmp`; writeFileSync(tmp, body, { mode: 0o600 }); chmodSync(tmp, 0o600); renameSync(tmp, f); };
  put(wordsF, live.length ? live.join('\n') + '\n' : '');
  put(idxF, JSON.stringify({ ...idx, '#lines': live.length }));
  return live.map((l) => l.slice(11)).join('\n') + (live.length ? '\n' : '');
};
// true / false, or null when no transcript could be read (never a pass on nothing read).
export const inHerWords = (quote, { owner = '', text } = {}) => {
  const q = norm(quote);
  if (!q) return false; // a quote with no words matches nothing, never everything (engfix #268 item 4)
  if (owner && norm(owner).includes(q)) return true;
  const all = text !== undefined ? text : herWordsText();
  if (all === null) return null;
  return all.split('\n').some((l) => l.includes(q));
};

// ---- 1. ASKED FOR → DONE ----
const section = (body, re) => {
  const L = String(body).split('\n'); const i = L.findIndex((l) => re.test(l.trim()));
  if (i < 0) return null; const out = [];
  for (const l of L.slice(i + 1)) { if (/^#{1,4}\s/.test(l.trim())) break; out.push(l); }
  return out.join('\n').replace(/<!--[\s\S]*?-->/g, '').trim();
};
export const askedForRows = (body) => {
  const s = section(body, /^#{1,4}\s*asked for\b/i);
  if (s === null) return null;
  if (/^n\/?a\s*(—|–|--)\s*\S+(\s+\S+){3,}/i.test(s)) return 'n/a';
  const rows = [];
  for (const l of s.split('\n')) {
    const t = l.trim();
    if (!/^[|*-]/.test(t)) continue; // rows are table rows or bullets; other lines (e.g. Buyer read:) are not
    if (!t || /^\|?\s*:?-{3,}/.test(t) || /^\|\s*(her words|asked|part)\b/i.test(t)) continue;
    const q = (t.match(/["“]([^"”]{8,})["”]/) || [])[1];
    const mark = /✅/.test(t) ? 'done' : /❌/.test(t) ? 'not' : /not built/i.test(t) ? 'not' : null;
    rows.push({ line: t, quote: q || null, mark });
  }
  return rows;
};
export const askedForProblems = (body, opts = {}) => {
  const rows = askedForRows(body);
  if (rows === null) return [['ASKED_FOR_UNDECLARED', 'the PR body has no `## Asked for → done` section: one row per part of her request, her words in "…", each marked ✅, ❌ or not built']];
  if (rows === 'n/a') return [];
  if (!rows.length) return [['ASKED_FOR_UNDECLARED', '`## Asked for → done` has no rows']];
  const out = [];
  for (const r of rows) {
    if (!r.quote) out.push(['ASKED_FOR_UNDECLARED', `row has no quote of her words in "…" (8+ characters): ${r.line.slice(0, 120)}`]);
    else if (!r.mark) out.push(['ASKED_FOR_UNDECLARED', `row "${r.quote.slice(0, 60)}" is not marked ✅, ❌ or not built`]);
  }
  if (rows.some((r) => r.mark === 'not')) {
    const nb = section(body, /^#{1,4}\s*not built\b/i);
    if (!nb || /^nothing cut\.?$/i.test(nb)) out.push(['ASKED_FOR_UNDECLARED', 'a row is ❌ / not built but `## Not built` does not list it']);
  }
  const text = opts.inHer ? undefined : herWordsText();
  for (const r of rows.filter((x) => x.quote)) {
    const f = (opts.inHer || inHerWords)(r.quote, { ...opts, text });
    if (f === null) { out.push(['ASKED_FOR_UNREAD', 'her chat transcripts could not be read, so the quotes could not be matched (never a pass on nothing read)']); break; }
    if (!f) out.push(['ASKED_FOR_NOT_HER_WORDS', `"${r.quote.slice(0, 80)}" is not in any message of hers (last 30 days): quote her exact words, typos and all, never a summary`]);
  }
  return out;
};

// ---- 2. BUYER READ ----
export const buyerReadProblems = (body, repo, { list = offers(), today = new Date().toISOString().slice(0, 10) } = {}) => {
  if (list === null) return [['BUYER_READ_UNREAD', 'the business map could not be read, so whether this repo sells something is unknown']];
  const sold = list.filter((o) => (o.repos || []).some((r) => r.toLowerCase() === String(repo).toLowerCase()));
  if (!sold.length) return [];
  const names = sold.map((o) => `${o.name} (${o.price})`).join(', ');
  const m = String(body).match(/^\s*[-*]?\s*Buyer read:\s*(.+)$/im);
  if (!m) return [['BUYER_READ_MISSING', `${repo} sells ${names}: the PR body needs "Buyer read: yes|no — <date> — <why, as the buyer>" from a fresh reader of the real output, or "Buyer read: n/a — <why no buyer sees this change>"`]];
  const v = m[1].trim();
  if (/^n\/?a\s*(—|–|--)\s*\S+(\s+\S+){3,}/i.test(v)) return [];
  const p = v.match(/^(yes|no)\s*(?:—|–|--)\s*(\d{4}-\d{2}-\d{2})\s*(?:—|–|--)\s*(\S.{9,})$/i);
  if (!p) return [['BUYER_READ_MISSING', `"Buyer read: ${v.slice(0, 60)}" is not "yes|no — YYYY-MM-DD — <why, 10+ characters>"`]];
  const age = (Date.parse(today) - Date.parse(p[2])) / 864e5;
  if (!(age >= 0 && age <= 14)) return [['BUYER_READ_MISSING', `the buyer read is dated ${p[2]}: it must be from the last 14 days`]];
  return [];
};

const selfTest = () => {
  let fail = 0; const ok = (c, n) => { if (!c) { fail++; console.log('FAIL ' + n); } };
  const list = [{ name: 'SPRY AI Blueprint', price: '$1,500', repos: ['seq23/WKYS'], aliases: ['WKYS', 'We Keep You Spry'] }];
  ok(buyerBarProblem('fix the WKYS footer', list), 'brief naming WKYS without a bar is stopped');
  ok(!buyerBarProblem('fix the WKYS footer\nBUYER BAR: $1,500 — an ops director — a consultant audit, Gartner — make first', list), 'full bar passes');
  ok(!buyerBarProblem('WKYS ci\nBUYER BAR: n/a — only the CI workflow changes', list), 'n/a with reason passes');
  ok(buyerBarProblem('WKYS\nBUYER BAR: good', list), 'a vague bar is stopped');
  ok(!buyerBarProblem('fix boss-os', list), 'no sold product named, nothing asked');
  const typed = [{ ...list[0], buyers: [{ type: 'solo' }, { type: 'AI leader' }] }];
  const bar = 'WKYS\nBUYER BAR: $1,500 — an ops director — a consultant audit, Gartner — make first';
  ok(/no MUST FIND/.test(buyerBarProblem(bar, typed) || ''), 'several buyer types and no MUST FIND stops');
  ok(/AI leader/.test(buyerBarProblem(bar + '\nMUST FIND: solo: usable tonight', typed) || ''), 'a MUST FIND missing a buyer type stops, naming it');
  ok(!buyerBarProblem(bar + '\nMUST FIND:\n- solo: usable tonight\n- AI leader: a 10-case test per workflow', typed), 'every buyer type named passes');
  ok(!buyerBarProblem(bar, list), 'an offer with no buyer types asks no MUST FIND');
  ok(/unknown/.test(buyerBarProblem('fix the WKYS footer', null) || ''), 'an unreadable map stops, never passes');
  ok(/unknown/.test(buyerBarProblem('fix boss-os', []) || ''), 'an empty map stops, never passes');
  ok(inHerWords('!!! — ???', { text: 'yes do it all now\n' }) === false, 'a quote with no words matches nothing');
  ok(inHerWords('do it all', { text: 'yes do it all now\n' }) === true, 'a real quote still matches');
  const her = (q) => /do it all now/.test(q);
  const good = '## Asked for → done\n| Her words | Done? |\n|---|---|\n| "yes do it all now" | ✅ |\n## Not built\nNothing cut.';
  ok(askedForProblems(good, { inHer: her }).length === 0, 'quoted, marked, her words → clear');
  ok(askedForProblems('## Not built\nNothing cut.', { inHer: her })[0][0] === 'ASKED_FOR_UNDECLARED', 'no section stops');
  ok(askedForProblems(good.replace('do it all now', 'make it all happen'), { inHer: her })[0][0] === 'ASKED_FOR_NOT_HER_WORDS', 'a paraphrase stops');
  ok(askedForProblems(good.replace('✅', 'done'), { inHer: her }).length === 1, 'an unmarked row stops');
  ok(askedForProblems(good.replace('✅', '❌'), { inHer: her }).length === 1, 'a ❌ with Nothing cut stops');
  ok(askedForProblems(good.replace('✅', '❌').replace('Nothing cut.', '- the page'), { inHer: her }).length === 0, 'a ❌ listed under Not built passes');
  ok(askedForProblems('## Asked for → done\nn/a — a repair the nightly check found', { inHer: her }).length === 0, 'n/a with reason passes');
  ok(askedForProblems(good, { inHer: () => null })[0][0] === 'ASKED_FOR_UNREAD', 'unreadable transcripts stop');
  ok(buyerReadProblems('x', 'seq23/WKYS', { list, today: '2026-12-06' })[0][0] === 'BUYER_READ_MISSING', 'sold repo without a read stops');
  ok(buyerReadProblems('Buyer read: no — 2026-12-05 — one workflow, formulas sold as AI', 'seq23/WKYS', { list, today: '2026-12-06' }).length === 0, 'a dated read passes');
  ok(buyerReadProblems('Buyer read: yes — 2026-11-01 — great value for the money', 'seq23/WKYS', { list, today: '2026-12-06' }).length === 1, 'a stale read stops');
  ok(buyerReadProblems('Buyer read: n/a — only the CI workflow changes', 'seq23/WKYS', { list, today: '2026-12-06' }).length === 0, 'n/a with reason passes');
  ok(buyerReadProblems('x', 'seq23/boss-os', { list, today: '2026-12-06' }).length === 0, 'a repo that sells nothing is not asked');
  ok(buyerReadProblems('x', 'seq23/WKYS', { list: null })[0][0] === 'BUYER_READ_UNREAD', 'unreadable map stops');
  ok(norm('Yes  do it ALL now!') === 'yes do it all now', 'normalising keeps words only');
  ok(userTexts({ type: 'user', message: { content: [{ type: 'tool_result', content: 'yes do it all now' }] } }).length === 0, 'tool output is never her words');
  ok(userTexts({ type: 'user', message: { content: 'x <system-reminder>yes do it all now</system-reminder>' } }).every((t) => !/do it all/.test(t)), 'reminders are never her words');
  console.log(fail ? `SELF-TEST FAILED (${fail})` : 'SELF-TEST OK'); process.exit(fail ? 1 : 0);
};

const arg = (k) => { const i = process.argv.indexOf(k); return i > 0 ? process.argv[i + 1] : undefined; };
// Started through a shortcut folder it is still this file: compared by address alone, the gate ran nothing and said yes.
if ((() => { try { return realpathSync(fileURLToPath(import.meta.url)) === realpathSync(process.argv[1]); } catch { return false; } })()) {
  if (process.argv.includes('--self-test')) selfTest();
  if (process.argv[2] === 'pr') {
    let body; try { body = readFileSync(arg('--body-file'), 'utf8'); } catch { console.log('UNREAD\tthe PR body could not be read'); process.exit(75); }
    const created = arg('--created') || '';
    if (created < QUALITY_GATES_FROM && (created || process.env.QUALITY_GATES_FROM)) { console.log(`NOTE\tasked-for and buyer-read lines not asked: the PR was opened ${created}, before these checks (${QUALITY_GATES_FROM})`); process.exit(0); }
    const probs = [...askedForProblems(body, { owner: arg('--owner-words') || '' }), ...buyerReadProblems(body, arg('--repo') || '', { today: arg('--today') })];
    for (const [c, w] of probs) console.log(`${c}\t${w.replace(/[\t\n]/g, ' ')}`);
    if (!probs.length) console.log('NOTE\tasked for → done: every quote is her words; buyer read: present or not a selling repo');
    process.exit(probs.length ? 1 : 0);
  }
  if (!process.argv.includes('--self-test')) { console.error('usage: quality-gates.mjs pr --body-file F --repo owner/name --created ISO [--owner-words T] | --self-test'); process.exit(64); }
}

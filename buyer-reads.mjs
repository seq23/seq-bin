#!/usr/bin/env node
// buyer-reads — the CUSTOMER READ panel once per app, on each app's live main page (her words 11 Dec 2026: "we have an
// open loop about that too cutomer ready ? maybe incorpoate that int ot todays tasks"; and on what they find: "file what
// they find ... u shoul just fixit"). The output is a FIX LIST grouped by repo, so each repo gets one fix PR: every gap
// with its page or screen, the reader's quoted line and reason, and the concrete change to make. No filing step.
//
//   buyer-reads [--apps a,b] [--out FILE]   DRY RUN (default): fetches each page, prints the readers and the estimated
//                                            model cost, and stops before any model runs.
//   buyer-reads --go [--apps a,b] [--out FILE]   runs the panel (5 readers: each app is sold) and writes the fix list
//                                            (default ~/Work/tasks/buyer-reads-<today>.md).
// The apps and their live pages are buyer-reads.json; each app's repo is read from the business map (offers[].repos).
// Reads run only on the paid Claude route (pov-gates.mjs askModel: ai-run, bare, no credit); Time-2-Read (children's
// text) is marked private. A page that cannot be fetched, or whose text is too short to judge (a JS-only shell), is
// UNKNOWN and gets no readers, never a pass.
import { realpathSync } from "node:fs";
import { readFileSync, writeFileSync, mkdirSync } from 'node:fs';
import { homedir } from 'node:os';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { customerRead, readerCount, PRIVATE } from './pov-gates.mjs';

const HERE = dirname(fileURLToPath(import.meta.url));
const arg = (k) => { const i = process.argv.indexOf(k); return i > 0 ? process.argv[i + 1] : undefined; };
const GO = process.argv.includes('--go');
const STAKES = 'paid';
const MIN_CHARS = 300;
// API-equivalent prices per million tokens, for the estimate only (the reads run on her plan seat, not the API).
const PRICE_IN = Number(process.env.QG_PRICE_IN || 5), PRICE_OUT = Number(process.env.QG_PRICE_OUT || 25);

export const pageText = (html) => {
  const title = (html.match(/<title[^>]*>([\s\S]*?)<\/title>/i) || [, ''])[1];
  const desc = (html.match(/<meta[^>]+name=["']description["'][^>]*content=["']([^"']*)/i) || [, ''])[1];
  const body = html.replace(/<(script|style|noscript|svg|template)[\s\S]*?<\/\1>/gi, ' ').replace(/<br\s*\/?>|<\/(p|h[1-6]|li|div|section|button|a)>/gi, '\n')
    .replace(/<[^>]+>/g, ' ').replace(/&nbsp;/g, ' ').replace(/&amp;/g, '&').replace(/&#39;|&rsquo;/g, "'").replace(/&quot;|&ldquo;|&rdquo;/g, '"').replace(/&[a-z#0-9]+;/gi, ' ');
  return [title && `TITLE: ${title.trim()}`, desc && `DESCRIPTION: ${desc.trim()}`, body.split('\n').map((l) => l.replace(/\s+/g, ' ').trim()).filter(Boolean).join('\n')].filter(Boolean).join('\n');
};
const repoOf = (key) => {
  const p = process.env.QG_MAP || join(homedir(), 'GitHub', 'boss-os', 'src', 'shared', 'boss', 'business-map.json');
  let m; try { m = JSON.parse(readFileSync(p, 'utf8')); } catch { return 'unknown repo (business map unreadable)'; }
  let hit = null; const walk = (n) => { if (hit || !n || typeof n !== 'object') return; if (Array.isArray(n)) return n.forEach(walk); if (n.key === key && n.offers) { hit = n; return; } for (const k in n) walk(n[k]); };
  walk(m);
  return (hit && hit.offers.flatMap((o) => o.repos || [])[0]) || `unknown repo (${key} lists no offers[].repos)`;
};
const fetchPage = async (url) => {
  try {
    const r = await fetch(url, { headers: { 'user-agent': 'Mozilla/5.0 (buyer-reads)' }, redirect: 'follow', signal: AbortSignal.timeout(20000) });
    if (!r.ok) return { why: `HTTP ${r.status}` };
    return { text: pageText(await r.text()) };
  } catch (e) { return { why: e.name === 'TimeoutError' ? 'no answer in 20 s' : e.message }; }
};

const main = async () => {
  let apps; try { apps = JSON.parse(readFileSync(arg('--config') || join(HERE, 'buyer-reads.json'), 'utf8')).apps; } catch (e) { console.log(`NAMED STOP [NO_APPS] buyer-reads.json could not be read (${e.message})`); process.exit(78); }
  const only = arg('--apps'); if (only) apps = apps.filter((a) => only.split(',').includes(a.key));
  if (!apps.length) { console.log('NAMED STOP [NO_APPS] no app matched'); process.exit(64); }
  const n = readerCount(STAKES);
  const rows = [];
  for (const a of apps) { const p = await fetchPage(a.url); rows.push({ ...a, repo: repoOf(a.key), ...p, priv: PRIVATE.test(a.key + ' ' + a.label) }); }
  let tin = 0, tout = 0;
  for (const r of rows) {
    if (r.text && r.text.length >= MIN_CHARS) { tin += n * (Math.ceil(Math.min(r.text.length, 16000) / 4) + 250); tout += n * 300; }
    console.log(`${r.label} (${r.url}) → ${r.repo}: ${r.text !== undefined ? `${r.text.length} chars${r.text.length < MIN_CHARS ? ' — too short to judge (JS-only page?): no readers' : `, ${n} readers`}` : `not fetched (${r.why})`}${r.priv ? ' [private: paid Claude route only]' : ''}`);
  }
  const usd = (tin * PRICE_IN + tout * PRICE_OUT) / 1e6;
  console.log(`ESTIMATE: ${rows.filter((r) => r.text && r.text.length >= MIN_CHARS).length * n} reads, ~${tin} tokens in, ~${tout} out ≈ $${usd.toFixed(2)} at API rates ($${PRICE_IN}/$${PRICE_OUT} per M). The reads run on her Claude plan seat through ai-run (bare, credit off), so no API credit is spent.`);
  if (!GO) { console.log('DRY RUN: no model ran. Run again with --go to read and write the fix list.'); return 0; }

  const out = arg('--out') || join(homedir(), 'Work', 'tasks', `buyer-reads-${new Date().toISOString().slice(0, 10)}.md`);
  const byRepo = new Map(); let unknown = 0, fixes = 0;
  for (const r of rows) {
    let res;
    if (r.text === undefined) res = { verdict: 'UNKNOWN', why: `page not fetched (${r.why})`, readers: [] };
    else if (r.text.length < MIN_CHARS) res = { verdict: 'UNKNOWN', why: `page text is ${r.text.length} chars, too short to judge (JS-only page?)`, readers: [] };
    else res = customerRead({ text: r.text, stakes: STAKES, label: `${r.label} main page (${r.url})`, priv: r.priv });
    if (res.verdict === 'UNKNOWN') unknown++;
    const L = [`### ${r.label} — ${r.url} — ${res.verdict}${res.id ? ` (customer-read:${res.id})` : ''}${res.why ? ` — ${res.why}` : ''}`];
    if (res.readers.length) L.push(`Worth it: ${res.readers.filter((x) => x.worth === 'yes').length}/${res.readers.length}. Gaps readers 2-5 added that reader 1 missed: ${res.added_by_later_readers.length ? res.added_by_later_readers.join(', ') : 'none'}.`);
    for (const x of res.readers) {
      if (x.worth === 'unknown') { L.push(`- [not read] ${x.name}: ${x.why}`); continue; }
      if (!x.gap || /^none\b/i.test(x.gap)) continue;
      fixes++;
      L.push(`- [ ] **${x.where || 'main page'}** — ${x.name} (worth it: ${x.worth}): ${x.gap}\n  - quoted: "${x.quote}"\n  - change: ${x.fix || '(the reader named no change: write one from the gap)'}`);
    }
    if (!byRepo.has(r.repo)) byRepo.set(r.repo, []); byRepo.get(r.repo).push(L.join('\n'));
  }
  const md = [`# Buyer reads — fix list, ${new Date().toISOString().slice(0, 10)}`, '', `Each app's live main page, read by ${n} fresh readers (skimming owner, skeptic, ChatGPT comparer, non-technical, refund asker). One section per repo: hand each repo one fix PR with every change below. ${fixes} fix(es); ${unknown} app(s) not judged.`, '',
    ...[...byRepo].flatMap(([repo, secs]) => [`## ${repo}`, '', ...secs, ''])].join('\n');
  try { mkdirSync(dirname(out), { recursive: true }); writeFileSync(out, md); } catch (e) { console.log(`NAMED STOP [NOT_WRITTEN] ${out}: ${e.message}`); return 1; }
  console.log(`OUTPUT buyer-reads: ${fixes} fix(es) across ${byRepo.size} repo(s), ${unknown} app(s) not judged → ${out}`);
  return unknown ? 75 : 0;
};
// Started through a shortcut folder it is still this file: compared by address alone, the gate ran nothing and said yes.
if ((() => { try { return realpathSync(fileURLToPath(import.meta.url)) === realpathSync(process.argv[1]); } catch { return false; } })()) main().then((c) => process.exit(c));

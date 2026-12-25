#!/usr/bin/env node
/**
 * RETIRED 25 Dec 2026, her ruling: no free model anywhere in the partner tail. Nothing calls this; it is kept, not
 * deleted. What follows is how it worked.
 *
 * When the West Peek Claude login cannot take a partner tail, a free model reads the partner's words with every name
 * masked and lists what was asked, so the report is never empty. It only reads: the fix itself waits for the login.
 * Her ruling, 14 Dec 2026: "only … the westpeek login … it can always use free models just mask names".
 *
 *   cd ~/GitHub/west-peek-os && node scripts/vault/vault.mjs run -- node ~/bin/scooter-watch-free-read.mjs <prompt-file>
 *
 * Prints the list and exits 0; prints one NAMED STOP line and exits 1 when nothing was read.
 */
import { execFileSync } from "node:child_process";
import { readFileSync, realpathSync } from "node:fs";
import { homedir } from "node:os";
import { fileURLToPath } from "node:url";

const STAFF = new Set("porter percy walker wren wynn parker preston wesley central".split(" "));
let words;
const known = (w) => {
  words ??= new Set(readFileSync(process.env.WORD_LIST || "/usr/share/dict/words", "utf8").split("\n").filter((x) => /^[a-z]/.test(x)));
  const l = w.toLowerCase().replace(/['’](s|t|re|ve|ll|d|m)$/, "");
  return l.length < 3 || words.has(l) || ["s", "es", "ed", "d", "ing", "ly"].some((e) => l.endsWith(e) && (words.has(l.slice(0, -e.length)) || words.has(l.slice(0, -e.length) + "e")));
};

/** Masks addresses, links, figures, and every word that is capitalised mid-sentence or is not a plain English word. */
export function maskNames(text) {
  const t = String(text ?? "")
    .replace(/\S+@\S+/g, "[EMAIL]")
    .replace(/(?:https?:\/\/|www\.)\S+|\b[\w-]+(?:\.[\w-]+)*\.[a-z]{2,}\b(?:\/\S*)?/gi, "[LINK]")
    .replace(/[$€£]?\+?\d[\d,.()\s-]*\d[kKmMbB%]?|[$€£]\d[kKmMbB]?/g, " [FIGURE] ");
  const names = new Set();
  const pass = () => t.replace(/\[[A-Z]+\]|[\p{L}][\p{L}'’-]*/gu, (w, at) => {
    if (w.startsWith("[") || STAFF.has(w.toLowerCase()) || w === "I" || /^I['’]/.test(w)) return w;
    const starts = /(^|[.!?\n:>•*-])\s*["“(]?$/.test(t.slice(0, at));
    if (!names.has(w.toLowerCase()) && known(w) && (starts || !/^\p{Lu}/u.test(w))) return w;
    names.add(w.toLowerCase());
    return "[NAME]";
  });
  pass(); // the first pass learns the names, so the second also masks them in lower case or at a sentence's start
  return pass();
}

async function main() {
  const stop = (why) => { console.log(`NAMED STOP [FREE_READ] ${why}`); process.exit(1); };
  const cards = [...new Set(readFileSync(process.argv[2], "utf8").match(/wc_[0-9a-f-]{36}/g) ?? [])].slice(0, 5);
  if (!cards.length) stop("no card is linked to these emails yet");
  const list = cards.map((c) => `'${c}'`).join(",");
  const sql = `SELECT body, created_at FROM work_steer WHERE from_card_id IN (${list}) AND created_at > datetime('now','-2 days') UNION ALL SELECT title || ': ' || COALESCE(description,''), created_at FROM work_card WHERE id IN (${list}) ORDER BY 2 DESC LIMIT 12`;
  const raw = execFileSync("npx", ["wrangler", "d1", "execute", "west-peek-os-db", "--remote", "--env", "production", "--json", "--command", sql], { cwd: `${homedir()}/GitHub/west-peek-os`, encoding: "utf8", timeout: 90_000, stdio: ["ignore", "pipe", "ignore"] });
  const said = JSON.parse(raw.slice(raw.search(/\[\s*\{\s*"results"/)))[0].results.map((r) => r.body).filter(Boolean).join("\n---\n").slice(0, 12_000);
  if (!said.trim()) stop("the cards hold no words to read");
  const models = JSON.parse(readFileSync(`${homedir()}/GitHub/boss-os/src/shared/models/chains.json`, "utf8")).models.openrouter_free;
  let why = "no free model is listed";
  for (const model of models.filter((m) => m.endsWith(":free"))) {
    try {
      const r = await fetch("https://openrouter.ai/api/v1/chat/completions", {
        method: "POST", signal: AbortSignal.timeout(120_000),
        headers: { authorization: `Bearer ${process.env.OPENROUTER_API_KEY}`, "content-type": "application/json" },
        body: JSON.stringify({ model, max_tokens: 3000, provider: { max_price: { prompt: 0, completion: 0 } }, messages: [{ role: "user", content: `A colleague wrote the messages below, newest first; names are masked. List each separate thing they ask for, one plain line each, at most 10 lines. No preamble.\n\n${maskNames(said)}` }] }),
      });
      const text = (await r.json())?.choices?.[0]?.message?.content?.trim();
      if (text) return console.log(text);
      why = `${model} answered ${r.status} with no text`;
    } catch (e) { why = `${model}: ${e.name}`; }
  }
  stop(why);
}
if (process.argv[1] && realpathSync(process.argv[1]) === fileURLToPath(import.meta.url)) main().catch((e) => { console.log(`NAMED STOP [FREE_READ] ${e.name}: the cards could not be read`); process.exit(1); });

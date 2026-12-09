#!/usr/bin/env node
// job-usage.mjs <branch> <owner/repo> <pr> — one line: roughly what the Claude Code session(s) that built a PR used.
// Reads Claude Code transcripts (~/.claude/projects/*/*.jsonl, or $JOB_USAGE_DIR); no store of its own.
// A transcript matches when an entry's gitBranch is the PR's branch, or it names the PR's URL.
// Tokens = input + cache writes + cache reads + output over its assistant messages, each message id once.
// No match, or no usage, prints "Used: unknown (<why>)" — never a made-up number. Always exits 0.
import fs from "node:fs";
import path from "node:path";
import os from "node:os";

const [branch = "", repo = "", pr = ""] = process.argv.slice(2);
const root = process.env.JOB_USAGE_DIR || path.join(os.homedir(), ".claude", "projects");
const say = (s) => { console.log(s); process.exit(0); };

let files = [];
try {
  for (const d of fs.readdirSync(root)) {
    const dir = path.join(root, d);
    try { for (const f of fs.readdirSync(dir)) if (f.endsWith(".jsonl")) files.push(path.join(dir, f)); } catch {}
  }
} catch { say(`Used: unknown (no transcripts at ${root})`); }
if (!files.length) say(`Used: unknown (no transcripts at ${root})`);

const url = repo && pr ? `github.com/${repo}/pull/${pr}` : "";
const wantBranch = branch && !["main", "master", "HEAD"].includes(branch) ? `"gitBranch":"${branch}"` : "";
const matched = [];
let total = 0;
for (const f of files) {
  let text;
  try { text = fs.readFileSync(f, "utf8"); } catch { continue; }
  if (!((wantBranch && text.includes(wantBranch)) || (url && text.includes(url)))) continue;
  const seen = new Set();
  let sum = 0;
  for (const line of text.split("\n")) {
    if (!line.includes('"usage"')) continue;
    let e; try { e = JSON.parse(line); } catch { continue; }
    const m = e?.message, u = m?.usage;
    if (!u || (m.id && seen.has(m.id))) continue;
    if (m.id) seen.add(m.id);
    sum += (u.input_tokens || 0) + (u.cache_creation_input_tokens || 0) + (u.cache_read_input_tokens || 0) + (u.output_tokens || 0);
  }
  if (sum > 0) { matched.push(path.basename(f, ".jsonl").slice(0, 8)); total += sum; }
}
if (!matched.length) say(`Used: unknown (no transcript names branch ${branch || "?"} or ${url || "the PR"} with token usage)`);
const n = total >= 1e6 ? `${(total / 1e6).toFixed(1)}M` : total >= 1e3 ? `${Math.round(total / 1e3)}K` : String(total);
say(`Used: ~${n} tokens (session${matched.length > 1 ? "s" : ""} ${matched.join(", ")})`);

#!/usr/bin/env node
// job-usage.mjs <branch> <owner/repo> <pr> — one line: roughly what the Claude Code work on a PR used.
// Reads Claude Code transcripts (~/.claude/projects/<project>/<session>.jsonl and <session>/subagents/*.jsonl,
// or $JOB_USAGE_DIR), only those touched in the last $JOB_USAGE_DAYS (default 30). No store of its own.
// What counts, per transcript (tokens = input + cache writes + cache reads + output, each message id once):
//   - entries whose gitBranch is the PR's branch (a session run inside the PR's worktree);
//   - a subagent transcript that names the branch or the PR's URL: the whole agent (the agent was the job);
//   - any other transcript that names them (a coordinator doing many jobs): only its span from the first line
//     naming the branch or URL to the last, never the whole session.
// No match, or no usage, prints "Used: unknown (<why>)" — never a made-up number. Always exits 0.
import fs from "node:fs";
import path from "node:path";
import os from "node:os";

const [branch = "", repo = "", pr = ""] = process.argv.slice(2);
const root = process.env.JOB_USAGE_DIR || path.join(os.homedir(), ".claude", "projects");
const since = Date.now() - Number(process.env.JOB_USAGE_DAYS || 30) * 86400e3;
const say = (s) => { console.log(s); process.exit(0); };
const ls = (d) => { try { return fs.readdirSync(d); } catch { return []; } };

const files = []; // [path, isSubagent]
if (!fs.existsSync(root)) say(`Used: unknown (no transcripts at ${root})`);
for (const p of ls(root)) {
  const dir = path.join(root, p);
  for (const f of ls(dir)) {
    if (f.endsWith(".jsonl")) files.push([path.join(dir, f), false]);
    else for (const a of ls(path.join(dir, f, "subagents"))) if (a.endsWith(".jsonl")) files.push([path.join(dir, f, "subagents", a), true]);
  }
}
const recent = files.filter(([f]) => { try { return fs.statSync(f).mtimeMs >= since; } catch { return false; } });
if (!recent.length) say(`Used: unknown (no transcripts touched in the last ${process.env.JOB_USAGE_DAYS || 30} days at ${root})`);

const url = repo && pr ? `github.com/${repo}/pull/${pr}` : "";
const realBranch = branch && !["main", "master", "HEAD"].includes(branch) ? branch : "";
// Whole names only: PR 1 never matches .../pull/12, branch fix-a never matches fix-ab.
const esc = (x) => x.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
const alts = [realBranch && `(?<![\\w./-])${esc(realBranch)}(?![\\w./-])`, url && `${esc(url)}(?!\\d)`].filter(Boolean);
const re = alts.length ? new RegExp(alts.join("|")) : null;
const names = (l) => !!re && re.test(l);
const tokens = (e) => {
  const u = e?.message?.usage;
  return u ? (u.input_tokens || 0) + (u.cache_creation_input_tokens || 0) + (u.cache_read_input_tokens || 0) + (u.output_tokens || 0) : 0;
};
const matched = []; // short session ids, sorted in the line
let total = 0;
for (const [f, sub] of recent) {
  let text;
  try { text = fs.readFileSync(f, "utf8"); } catch { continue; }
  if (!names(text)) continue;
  const lines = text.split("\n");
  const onBranch = realBranch && text.includes(`"gitBranch":"${realBranch}"`);
  let first = 0, last = lines.length - 1;
  if (!sub && !onBranch) { // a coordinator: only the span that names the job
    first = lines.findIndex(names);
    for (last = lines.length - 1; last > first && !names(lines[last]); last--);
  }
  const seen = new Set();
  let sum = 0;
  for (let i = first; i <= last; i++) {
    const line = lines[i];
    if (!line.includes('"usage"')) continue;
    let e; try { e = JSON.parse(line); } catch { continue; }
    if (onBranch && !sub && e.gitBranch !== realBranch) continue;
    const id = e?.message?.id;
    if (id && seen.has(id)) continue;
    if (id) seen.add(id);
    sum += tokens(e);
  }
  if (sum > 0) { matched.push(path.basename(f, ".jsonl").replace(/^agent-/, "").slice(0, 8)); total += sum; }
}
if (!matched.length) say(`Used: unknown (no transcript names branch ${realBranch || "?"} or ${url || "the PR"} with token usage)`);
const n = total >= 1e6 ? `${(total / 1e6).toFixed(1)}M` : total >= 1e3 ? `${Math.round(total / 1e3)}K` : String(total);
say(`Used: ~${n} tokens (${matched.length > 1 ? "sessions" : "session"} ${matched.sort().join(", ")})`);

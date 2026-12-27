/**
 * The partner tail hands a technical finding to Wren instead of emailing it (26 Dec 2026, west-peek-os PR 888).
 * Her words: "when wren finds issues w/the repos and tech she should just fix them".
 *
 * POSTs to /api/chiefs/tail-finding as the Mac's own identity (the service token the vault runner injects, the same
 * one west-peek-os scripts/ops/developer-changes.mjs uses):
 *   cd ~/GitHub/west-peek-os && node scripts/vault/vault.mjs run -- node ~/bin/scooter-watch-finding.mjs <report-file> <line>
 *
 * Exit 0 only when EVERY part was accepted. Anything else (door down, not deployed, Wren off, any refusal, no token,
 * an unreadable file) exits 1, and the caller emails the report exactly as before. Nothing is ever cut: what is over
 * the door's limits goes under further ids. An id comes from the words, so a retry files once.
 */
import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";

const LINE_MAX = 300;
const REPORT_MAX = 12_000;
const BASE_URL = process.env.WP_OS_BASE_URL ?? "https://os.joinwestpeek.com";
const WAIT_MS = Number(process.env.TAIL_FINDING_RETRY_MS ?? 5_000);
const TRIES = 3;

function no(reason) {
  console.log(`not taken: ${reason}`);
  process.exit(1);
}

function chunks(text) {
  const out = [];
  let part = "";
  for (const ch of text) {
    if (part.length + ch.length > REPORT_MAX) {
      out.push(part);
      part = "";
    }
    part += ch;
  }
  out.push(part);
  return out.filter((p) => p.trim());
}

function parts(line, report) {
  let head = line.replace(/\s+/g, " ").trim();
  let body = report;
  // Room is kept for " (part 99 of 99)".
  if (head.length > LINE_MAX - 20) {
    body = `${head}\n\n${report}`;
    head = "Partner tail finding (its full line is at the top of the report)";
  }
  const bodies = chunks(body);
  const base = `tail:${createHash("sha256").update(JSON.stringify([line, report])).digest("hex").slice(0, 32)}`;
  return bodies.map((b, i) => {
    const n = bodies.length;
    return n === 1
      ? { id: base, line: head, report: b }
      : { id: `${base}.p${i + 1}of${n}`, line: `${head} (part ${i + 1} of ${n})`, report: b };
  });
}

async function file(part, headers) {
  let why = "";
  for (let attempt = 1; attempt <= TRIES; attempt++) {
    if (attempt > 1) await new Promise((r) => setTimeout(r, WAIT_MS));
    let res, body;
    try {
      res = await fetch(`${BASE_URL}/api/chiefs/tail-finding`, {
        method: "POST",
        headers,
        body: JSON.stringify(part),
        redirect: "manual",
        signal: AbortSignal.timeout(60_000),
      });
      body = await res.json().catch(() => null);
    } catch (error) {
      why = `door unreachable (${error?.cause?.code ?? error?.name ?? "error"})`;
      continue;
    }
    if (res.ok && body?.ok === true && body.id === part.id) return;
    why = `HTTP ${res.status} ${body?.error ?? body?.state ?? "no accepted answer"}`;
    // Worth another try: a server fault, or the same id still being filed. A plain refusal is not.
    const again = body?.state === "FILING" || (res.status >= 500 && body?.state !== "CHIEF_OFF");
    if (!again) break;
  }
  no(why);
}

const [reportFile, line] = process.argv.slice(2);
if (!reportFile || !line?.trim()) no("usage: scooter-watch-finding.mjs <report-file> <line>");
// NEVER CF_ACCESS_CLIENT_ID: that token is the browser agent and is refused on this route.
const id = process.env.WP_OS_MAC_ACCESS_CLIENT_ID;
const secret = process.env.WP_OS_MAC_ACCESS_CLIENT_SECRET;
if (!id || !secret) no("the Mac's service token is not in the environment");
let report = "";
try {
  report = readFileSync(reportFile, "utf8");
} catch {
  no("the report could not be read");
}
if (!report.trim()) no("the report is empty");

const headers = { "CF-Access-Client-Id": id, "CF-Access-Client-Secret": secret, "content-type": "application/json" };
const all = parts(line, report);
for (const part of all) await file(part, headers);
console.log(`to Wren: id=${all[0].id} parts=${all.length}`);

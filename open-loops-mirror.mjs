// Open Loops mirror: reads Boss OS (the source of truth) and writes the weekly board (open-loops-board.mjs).
// Prints CHANGED <file> when the page differs from the last run, UNCHANGED otherwise; a list it cannot read is a
// NAMED STOP and writes no page, never an empty board.
// Run from ~/GitHub/boss-os: npm run -s vault:run -- node ~/bin/open-loops-mirror.mjs
// Publishing needs the claude.ai Artifact tool, which only an interactive Claude session has (claude -p cannot, 5 Nov 2026):
// on CHANGED, the session publishes <dir>/index.html to https://claude.ai/artifact/QhkCPRzzuNm9Kd1ystTuDd
// (open-loops-mirror-hook.sh tells it to), then runs `node ~/bin/open-loops-mirror.mjs --published` to record what is live.
// CHANGED means "differs from the PUBLISHED page", not "differs from the last build": 6 Dec 2026 a whole day of loop
// changes never reached the page because a rebuild in the same command reset the old last-build hash. That is the whole job.
// Layout: her ask 5 Dec 2026, rebuilt from the ground up (see open-loops-board.mjs). Every run appends one line,
// `STATES open=N parked=N unproven=N decide=N claude=N spine=N <iso>` (open = her rows; claude = Claude's list; spine = months down the spine, 12+), to ~/Library/Logs/open-loops/mirror.log: the outcome check.
// Env (tests): OPEN_LOOPS_MIRROR_DIR, OPEN_LOOPS_LOG, BOSS_ORIGIN, OPEN_LOOPS_TODAY (YYYY-MM-DD).
import fs from "node:fs"; import crypto from "node:crypto"; import os from "node:os"; import path from "node:path";
import { buildBoard, todayIn, TZ } from "./open-loops-board.mjs";

const DIR = process.env.OPEN_LOOPS_MIRROR_DIR || `${os.homedir()}/.boss-os/open-loops-mirror`;
const LOG = process.env.OPEN_LOOPS_LOG || `${os.homedir()}/Library/Logs/open-loops/mirror.log`;
const O = process.env.BOSS_ORIGIN || "https://boss.sequoiataylor.com";
if (process.argv.includes("--published")) { // the session just published index.html: record its hash as live
  const h = fs.existsSync(`${DIR}/last.hash`) ? fs.readFileSync(`${DIR}/last.hash`, "utf8").trim() : "";
  if (!h) { console.log("NAMED STOP [NOTHING_BUILT] no page has been built yet, so nothing was published"); process.exit(2); }
  fs.writeFileSync(`${DIR}/published.hash`, h); console.log(`PUBLISHED ${h}`); process.exit(0);
}
const stop = (code, words) => { console.log(`NAMED STOP [${code}] ${words}`); process.exit(2); };

let r, j;
try {
  const u = await fetch(`${O}/api/boss/auth/unlock`, { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ passcode: process.env.BOSS_PASSCODE }), signal: AbortSignal.timeout(20_000) });
  const cookie = (u.headers.get("set-cookie") ?? "").split(";")[0];
  r = await fetch(`${O}/api/boss/open-loops`, { headers: { cookie }, signal: AbortSignal.timeout(20_000) });
  j = await r.json().catch(() => ({}));
} catch (e) { stop("LOOPS_UNREADABLE", `Boss OS did not answer: ${e.message}`); }
const all = j?.data?.loops;
if (!r.ok || !Array.isArray(all) || all.length === 0) stop("LOOPS_UNREADABLE", `HTTP ${r.status}`);
const open = all.filter((l) => l.status === "open");
// The state is Boss OS's call (openLoops.mjs stateOf). A row without one means an older Boss OS: say so, never guess.
const stateless = open.filter((l) => !["open", "parked", "unproven", "decide"].includes(l.state));
if (stateless.length) stop("LOOPS_NO_STATE", `${stateless.length} open rows came without a state; Boss OS is older than the weekly board`);

const today = process.env.OPEN_LOOPS_TODAY || todayIn();
const stamp = new Date().toLocaleString("en-US", { timeZone: TZ, weekday: "short", day: "numeric", month: "short", hour: "numeric", minute: "2-digit" });
const { html, body, counts } = buildBoard(all, { today, stamp });
fs.mkdirSync(DIR, { recursive: true });
fs.writeFileSync(`${DIR}/index.html`, html);
fs.writeFileSync(`${DIR}/rows.json`, `${JSON.stringify({ updated_at: new Date().toISOString(), today, counts, open_count: open.length, loops: open }, null, 2)}\n`);
const hash = crypto.createHash("sha256").update(body).digest("hex").slice(0, 16);
const live = fs.existsSync(`${DIR}/published.hash`) ? fs.readFileSync(`${DIR}/published.hash`, "utf8").trim() : "";
fs.writeFileSync(`${DIR}/last.hash`, hash);
try { fs.mkdirSync(path.dirname(LOG), { recursive: true }); fs.appendFileSync(LOG, `STATES open=${counts.open} parked=${counts.parked} unproven=${counts.unproven} decide=${counts.decide} claude=${counts.claude} spine=${counts.spine} ${new Date().toISOString()}\n`); } catch { /* the page is the job; the log is its receipt */ }
console.log(hash === live ? `UNCHANGED ${open.length} open` : `CHANGED ${DIR}/index.html (${open.length} open, not yet published)`);

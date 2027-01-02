// loop — change Open Loops in one line (her ask 5 Dec 2026: "make sure updating it is easy and doesnt require a
// builder reviewer for more than a min or so"). Talks to Boss OS's own API (/api/boss/open-loops), which checks
// every field; this file only turns words into a request and says what changed. Run through the `loop` wrapper
// (it adds the vault), or: cd ~/GitHub/boss-os && npm run -s vault:run -- node ~/bin/loop.mjs <command> …
//
//   loop add "<title>" [--hers|--mine] [--state open|parked|unproven|decide] [--on <day>] [--due <day>]
//            [--link <url>] [--biz <brain slug>] [--next "<next step>"] [--pr owner/repo#123] [--type decide|project|check|none] [--check]
//   loop move <id> [--state …] [--on <day>] [--due <day>|none] [--link <url>|none] [--hers|--mine] [--title "…"] [--next "…"]
//            [--type decide|project|check|none] [--check|--no-check]
//   loop done <id> ["what happened"]
//   loop list [--state …] [--hers|--mine] [--type decide|project|check|none] [--checks]
//
// --type says what a row is to her (31 Dec 2026): decide and project are hers, check is a dated check, none is not
// sorted yet. Without --type nothing changes. `list --type decide|check` also lists the rows with no type that Boss OS
// shows there (Decide; Checks and Not working), so a list never reads empty only because nothing is typed yet.
// --check marks a row that only waits to be looked at, with no PR to prove it (her words 25 Dec 2026: "checks for next
// day prob need their own section"). `list` and `snapshot` print the groups Boss OS sends with each row (the same one
// function its page uses), checks by day; this file never decides a row's group itself.
//   loop snapshot   writes today's list as one plain page (OPEN_LOOPS_SNAPSHOT, default ~/.boss-os/open-loops-snapshot.html)
//                   for the session to put on the Open Loops artifact when she asks (her pick 18 Dec 2026: "snapshot when I
//                   ask"). No hook, no mirror: the page says when it was taken. A list it cannot read writes no page.
//
// <day> is YYYY-MM-DD, today, tomorrow, or a weekday (fri, sat, …: the next one, today included), Central time.
// <id> is a row's id or any unique tail of it (`loop list` prints the short tail). New rows are Claude's (--mine)
// unless --hers or --type decide|project (those are hers); "open" with no --on lands today. Exit 0 only when Boss OS saved the change; anything else is a
// NAMED STOP naming why, and nothing is half-saved. --pr ties a row, in any state, to the PR whose next-day live check
// proves it: post-land-check closes it on PASS (6 Dec 2026), so a row waiting on a landed fix never outlives the proof.
import { mkdirSync, realpathSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { todayIn, addDays, isDay, dayWords, weekStart, weekWords } from "./open-loops-board.mjs";

const STATES = ["open", "parked", "unproven", "decide"];
const STATE_WORDS = { open: "Open", parked: "Parked", unproven: "Not yet proven", decide: "Needs decision" };
const ALIAS = { proving: "unproven", "not-yet-proven": "unproven", decision: "decide", "needs-decision": "decide" };
const WEEKDAYS = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"];
const VALUE_FLAGS = ["state", "on", "due", "link", "biz", "next", "pr", "title", "type"];
// What a row is to her (31 Dec 2026): Decide and Project are hers, Check is a dated check; "none" is not sorted yet.
const TYPES = ["decide", "project", "check", "none"];
const TYPE_WORDS = { decide: "Decide", project: "Project", check: "Check" };
export const USAGE = `usage:
  loop add "<title>" [--hers|--mine] [--state open|parked|unproven|decide] [--on <day>] [--due <day>] [--link <url>] [--biz <slug>] [--next "<step>"] [--pr owner/repo#n] [--type decide|project|check|none] [--check]
  loop move <id> [--state …] [--on <day>] [--due <day>|none] [--link <url>|none] [--hers|--mine] [--title "…"] [--next "…"] [--type decide|project|check|none] [--check|--no-check]
  loop done <id> ["what happened"]
  loop list [--state …] [--hers|--mine] [--type decide|project|check|none] [--checks]
  loop snapshot
<day>: YYYY-MM-DD, today, tomorrow, or a weekday (fri, sat, …), Central time.`;

export class Stop extends Error { constructor(code, words) { super(words); this.code = code; } }

/** argv → { cmd, args: positional[], f: flags }. Unknown flags are refused, never ignored. */
export function parse(argv) {
  const [cmd, ...rest] = argv;
  const args = []; const f = {};
  for (let i = 0; i < rest.length; i++) {
    const a = rest[i];
    if (a === "--hers" || a === "--mine") { if (f.who && f.who !== a.slice(2)) throw new Stop("LOOP_BAD_ARGS", "say --hers or --mine, not both"); f.who = a.slice(2); continue; }
    if (a === "--check" || a === "--no-check") { const v = a === "--check"; if (f.check != null && f.check !== v) throw new Stop("LOOP_BAD_ARGS", "say --check or --no-check, not both"); f.check = v; continue; }
    if (a === "--checks") { f.checks = true; continue; }
    if (a.startsWith("--")) {
      const k = a.slice(2);
      if (!VALUE_FLAGS.includes(k)) throw new Stop("LOOP_BAD_ARGS", `unknown flag ${a}`);
      if (i + 1 >= rest.length) throw new Stop("LOOP_BAD_ARGS", `${a} needs a value`);
      f[k] = rest[++i]; continue;
    }
    args.push(a);
  }
  if (f.state) { f.state = ALIAS[f.state.toLowerCase()] ?? f.state.toLowerCase(); if (!STATES.includes(f.state)) throw new Stop("LOOP_BAD_ARGS", `--state is one of ${STATES.join(", ")}`); }
  if (f.type != null) {
    f.type = f.type.toLowerCase();
    if (!TYPES.includes(f.type)) throw new Stop("LOOP_BAD_ARGS", `--type is one of ${TYPES.join(", ")}`);
    // The type already says whether the row is a check, so a second, disagreeing mark is refused.
    if (f.check != null && !(f.type === "check" && f.check)) throw new Stop("LOOP_BAD_ARGS", `--type ${f.type} and ${f.check ? "--check" : "--no-check"} disagree: say --type alone`);
    if ((f.type === "decide" || f.type === "project") && f.who === "mine") throw new Stop("LOOP_BAD_ARGS", `a ${TYPE_WORDS[f.type]} row is hers: drop --mine`);
    if (f.type === "check" && f.who === "hers") throw new Stop("LOOP_BAD_ARGS", "a Check is never hers: drop --hers");
  }
  return { cmd, args, f };
}

/** A day word → YYYY-MM-DD in Central. `today` is the Central day. */
export function resolveDay(word, today) {
  const w = String(word ?? "").trim().toLowerCase();
  if (isDay(w)) return w;
  if (w === "today") return today;
  if (w === "tomorrow") return addDays(today, 1);
  const i = WEEKDAYS.indexOf(w.slice(0, 3));
  if (i >= 0 && w.length >= 3) { const dow = new Date(`${today}T12:00:00Z`).getUTCDay(); return addDays(today, (i - dow + 7) % 7); }
  throw new Stop("LOOP_BAD_ARGS", `"${word}" is not a day: YYYY-MM-DD, today, tomorrow or a weekday`);
}

/** The request body for add/move from the flags. Pure. */
export function bodyFrom(f, today, { adding }) {
  const b = {};
  if (f.who) b.owner = f.who === "hers" ? "sequoia" : "claude";
  else if (adding) b.owner = f.type === "decide" || f.type === "project" ? "sequoia" : "claude";
  if (f.type != null) b.row_type = f.type === "none" ? null : f.type;
  if (f.state) b.state = f.state;
  else if (adding) b.state = "open";
  if (f.on) b.next_date = resolveDay(f.on, today);
  if (f.due != null) b.due_date = f.due.toLowerCase() === "none" ? null : resolveDay(f.due, today);
  if (f.link != null) b.link = f.link.toLowerCase() === "none" ? null : f.link;
  if (f.biz) b.business = f.biz;
  if (f.next) b.next_step = f.next;
  if (f.pr) b.proof_pr = f.pr;
  if (f.title) b.title = f.title;
  if (f.check != null) b.is_check = f.check;
  return b;
}

const short = (id) => String(id).slice(-6);
const titleOf = (l) => String(l.title ?? "").trim() || "(no title)";
/** One row in one line: tail id · dot word · state · day (week) · title. Pure. */
export function rowLine(l) {
  const who = l.owner === "sequoia" ? "yours" : "Claude's";
  const day = isDay(l.next_date) && l.state !== "parked" && l.state !== "decide" ? ` · ${dayWords(l.next_date)} (week of ${weekWords(weekStart(l.next_date))})` : "";
  const due = isDay(l.due_date) ? ` · due ${dayWords(l.due_date)}` : "";
  const type = Object.hasOwn(TYPE_WORDS, l.row_type) ? ` · ${TYPE_WORDS[l.row_type]}` : "";
  return `${short(l.id)} · ${who}${type} · ${STATE_WORDS[l.state] ?? l.state}${day}${due} · ${titleOf(l)}`;
}

/** Finds the one open row an id or id tail names. */
export function pick(loops, ref) {
  const open = loops.filter((l) => l.status === "open");
  const exact = open.find((l) => l.id === ref);
  if (exact) return exact;
  const hits = ref && ref.length >= 4 ? open.filter((l) => l.id.endsWith(ref)) : [];
  if (hits.length === 1) return hits[0];
  if (!hits.length) throw new Stop("LOOP_NOT_FOUND", `no open row ends in "${ref}" (loop list shows each row's tail)`);
  throw new Stop("LOOP_AMBIGUOUS", `"${ref}" names ${hits.length} rows: ${hits.map((l) => short(l.id)).join(", ")}`);
}

/** A signed-in client for Boss OS. Every non-2xx answer is a Stop carrying Boss OS's own words. */
export async function client(origin, passcode) {
  if (!passcode) throw new Stop("LOOP_NO_PASSCODE", "BOSS_PASSCODE is not set: run through the loop wrapper (it adds the vault)");
  const call = async (path, init = {}) => {
    let r;
    try { r = await fetch(`${origin}${path}`, { ...init, headers: { "content-type": "application/json", ...(init.headers ?? {}) }, signal: AbortSignal.timeout(20_000) }); }
    catch (e) { throw new Stop("LOOP_UNREACHABLE", `Boss OS did not answer: ${e.message}`); }
    const j = await r.json().catch(() => null);
    if (!r.ok) throw new Stop("LOOP_REFUSED", `Boss OS said ${r.status}: ${[j?.error, j?.hint].filter((x) => typeof x === "string" && x).join(" — ") || "no reason given"}`);
    return { r, j };
  };
  const u = await call("/api/boss/auth/unlock", { method: "POST", body: JSON.stringify({ passcode, jobKey: process.env.BOSS_JOB_KEY }) });
  const cookie = (u.r.headers.get("set-cookie") ?? "").split(";")[0];
  if (!cookie) throw new Stop("LOOP_REFUSED", "Boss OS gave no session");
  return (path, init = {}) => call(`/api/boss${path}`, { ...init, headers: { cookie } });
}

export const SNAPSHOT_ARTIFACT = "https://claude.ai/artifact/QhkCPRzzuNm9Kd1ystTuDd";
// The order and words of the groups Boss OS names on each row (`group`, and `bucket` for a check's day). Which row is in
// which is Boss OS's answer, never decided here. A row with no group (a Boss OS that sends none) is listed and said so.
const GROUP_WORDS = { needs: "Decide", projects: "Projects", checks: "Checks", broken: "Not working", work: "Not sorted yet", waiting: "Yours, waiting on another step", parked: "Parked", none: "Open (Boss OS sent no group)" };
const DAY_WORDS = { late: "Late", today: "Today", tomorrow: "Tomorrow", week: "This week", later: "Later", none: "No day set" };
const byDay = (rows) => [...rows].sort((a, b) => String(a.next_date ?? "9").localeCompare(String(b.next_date ?? "9")) || titleOf(a).localeCompare(titleOf(b)));

/** Rows under their group, checks also by day, empty ones left out. Every row lands exactly once. Pure. */
export function grouped(rows) {
  const groupOf = (l) => (Object.hasOwn(GROUP_WORDS, l.group) ? l.group : "none");
  const dayOf = (l) => (Object.hasOwn(DAY_WORDS, l.bucket) ? l.bucket : "none");
  return Object.keys(GROUP_WORDS).map((group) => {
    const list = byDay(rows.filter((l) => groupOf(l) === group));
    const days = group !== "checks" ? [] : Object.keys(DAY_WORDS).map((day) => ({ day, words: DAY_WORDS[day], rows: list.filter((l) => dayOf(l) === day) })).filter((d) => d.rows.length);
    const count = (day) => days.find((d) => d.day === day)?.rows.length ?? 0;
    const tail = group !== "checks" ? "" : `: ${count("late") ? `${count("late")} late, ` : ""}${count("today")} today, ${count("tomorrow")} tomorrow`;
    return { group, head: `${GROUP_WORDS[group]} (${list.length})${tail}`, rows: list, days };
  }).filter((g) => g.rows.length);
}

const esc = (v) => String(v ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));

/** One plain page in the list's groups, what needs them first, checks by day; the time it was taken on top. Pure. */
export function snapshotHtml(rows, at) {
  const when = new Intl.DateTimeFormat("en-US", { timeZone: "America/Chicago", weekday: "short", day: "numeric", month: "short", hour: "numeric", minute: "2-digit" }).format(at);
  const item = (group) => (l) => {
    const day = isDay(l.next_date) && (group === "work" || group === "needs" || group === "projects") ? dayWords(l.next_date) : "";
    const due = isDay(l.due_date) ? `due ${dayWords(l.due_date)}` : "";
    const meta = [day, due].filter(Boolean).join(" · ");
    return `<li>${esc(titleOf(l))}${meta ? ` <span>${esc(meta)}</span>` : ""}</li>`;
  };
  const ul = (group, list) => `<ul>${list.map(item(group)).join("")}</ul>`;
  const body = grouped(rows).map((g) => `<h2>${esc(g.head)}</h2>${g.days.length
    ? g.days.map((d) => `<h3>${esc(d.words)} (${d.rows.length})</h3>${ul(g.group, d.rows)}`).join("")
    : ul(g.group, g.rows)}`).join("");
  return `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Open Loops</title>
<style>body{font:16px/1.5 -apple-system,system-ui,sans-serif;max-width:46rem;margin:2rem auto;padding:0 1.25rem;color:#1a1a1a;overflow-wrap:anywhere}h1{margin-bottom:.2rem}.at{color:#666;margin-top:0}h2{margin-top:2rem;font-size:1.2rem;border-bottom:1px solid #ddd;padding-bottom:.3rem}h3{font-size:1rem;color:#444;margin:1.2rem 0 .3rem}ul{margin:0;padding-left:1.2rem}li{margin:.25rem 0}li span{color:#777;font-size:.9em;white-space:nowrap}a{color:#1a1a1a}</style></head>
<body><h1>Open Loops</h1><p class="at">Snapshot taken ${esc(when)} Central · ${rows.length} open · <a href="https://boss.sequoiataylor.com/?tab=loops" target="_blank" rel="noopener">live list in Boss OS</a></p>
${body || "<p>Nothing open.</p>"}</body></html>
`;
}

// Where Boss OS shows a row nobody has typed yet. A project is only ever a typed row.
const UNTYPED_IN = { decide: ["needs"], check: ["checks", "broken"] };
/** The rows `list --type` prints: the typed ones, and the untyped ones Boss OS shows as that type. Pure. */
export function rowsOfType(rows, type) {
  const groups = UNTYPED_IN[type];
  if (groups && rows.some((l) => l.row_type == null && !l.group)) throw new Stop("LOOP_NO_GROUPS", `Boss OS sent no groups with the rows, so which untyped rows are a ${TYPE_WORDS[type]} is unknown`);
  return rows.filter((l) => (l.row_type ?? "none") === type || (l.row_type == null && groups?.includes(l.group)));
}

/** What `list` prints: the groups, checks by day, then the counts apart (a check is never counted as work). Pure. */
export function listLines(rows, { checksOnly = false } = {}) {
  const groups = grouped(rows);
  if (checksOnly && groups.some((g) => g.group === "none")) throw new Stop("LOOP_NO_GROUPS", "Boss OS sent no groups with the rows, so which are checks is unknown");
  const out = [];
  for (const g of groups.filter((x) => !checksOnly || x.group === "checks")) {
    out.push(g.head);
    if (g.days.length) for (const d of g.days) out.push(` ${d.words} (${d.rows.length})`, ...d.rows.map((l) => `  ${rowLine(l)}`));
    else out.push(...g.rows.map((l) => `  ${rowLine(l)}`));
  }
  const n = (group) => groups.find((g) => g.group === group)?.rows.length ?? 0;
  if (checksOnly) out.push(`${n("checks")} check${n("checks") === 1 ? "" : "s"}`);
  else out.push(`${rows.length} open row${rows.length === 1 ? "" : "s"}${n("none") || !rows.length ? "" : `: ${n("needs")} to decide, ${n("projects")} projects, ${n("checks")} checks, ${n("broken")} not working, ${n("work")} not sorted`}`);
  return out;
}

export async function run(argv, { origin, passcode, today, out = console.log, snapshotPath, takenAt } = {}) {
  const { cmd, args, f } = parse(argv);
  if (!["add", "move", "done", "list", "snapshot"].includes(cmd)) throw new Stop("LOOP_BAD_ARGS", USAGE);
  if (cmd === "add" && (args.length !== 1 || !args[0].trim())) throw new Stop("LOOP_BAD_ARGS", 'add takes one quoted title: loop add "<title>" --hers|--mine');
  if ((cmd === "move" || cmd === "done") && !args[0]) throw new Stop("LOOP_BAD_ARGS", `${cmd} takes a row id (loop list shows them)`);
  // Every word is checked before anything is sent: a bad day or flag never reaches Boss OS half-read.
  const early = cmd === "add" || cmd === "move" ? bodyFrom(f, today, { adding: cmd === "add" }) : null;
  if (cmd === "move" && !Object.keys(early).length) throw new Stop("LOOP_BAD_ARGS", "move needs at least one change: --state, --on, --due, --link, --hers/--mine, --title, --next, --type or --check/--no-check");
  if (f.check != null && cmd !== "add" && cmd !== "move") throw new Stop("LOOP_BAD_ARGS", "--check and --no-check go with add or move (list --checks shows the checks)");
  if (f.type != null && cmd !== "add" && cmd !== "move" && cmd !== "list") throw new Stop("LOOP_BAD_ARGS", "--type goes with add, move or list");
  if (f.checks && cmd !== "list") throw new Stop("LOOP_BAD_ARGS", "--checks goes with list (add and move take --check)");
  const api = await client(origin, passcode);
  // An answer with no list is "did not load", never an empty list.
  const loops = async () => {
    const list = (await api("/open-loops")).j?.data?.loops;
    if (!Array.isArray(list)) throw new Stop("LOOP_LIST_UNREAD", "Open loops did not load: Boss OS sent no list");
    return list;
  };
  // POST/PUT answer with the stored row; only GET carries its state (Boss OS's stateOf), so read it back once.
  const reread = async (l) => (await loops()).find((x) => x.id === l.id) ?? { ...l, state: "?" };
  if (cmd === "list") {
    const rows = (await loops()).filter((l) => l.status === "open" && (!f.state || l.state === f.state) && (!f.who || (f.who === "hers") === (l.owner === "sequoia")));
    // A Boss OS that knows no types cannot say which rows are of one: unknown, never "none".
    if (f.type != null && rows.length && !rows.some((l) => "row_type" in l)) throw new Stop("LOOP_NO_TYPES", "Boss OS sent no types with the rows, so which are of that type is unknown");
    for (const line of listLines(f.type == null ? rows : rowsOfType(rows, f.type), { checksOnly: f.checks })) out(line);
    return;
  }
  if (cmd === "snapshot") {
    const { j } = await api("/open-loops");
    if (!Array.isArray(j?.data?.loops)) throw new Stop("LOOP_SNAPSHOT_UNREAD", "Boss OS sent no list, so no page was written");
    const rows = j.data.loops.filter((l) => l.status === "open");
    const file = snapshotPath ?? join(homedir(), ".boss-os", "open-loops-snapshot.html");
    mkdirSync(dirname(file), { recursive: true });
    writeFileSync(file, snapshotHtml(rows, takenAt ?? new Date()));
    out(`wrote ${file} (${rows.length} open rows): put it on ${SNAPSHOT_ARTIFACT}`);
    return;
  }
  const keptCheck = (l) => {
    if (f.check != null && Boolean(l.is_check) !== f.check) throw new Stop("LOOP_CHECK_NOT_SAVED", `row ${short(l.id)} was saved, but its check mark is not what you asked for (use loop move; if that fails too, Boss OS may be without migration 0441)`);
  };
  const keptType = (l) => {
    if (f.type != null && (l.row_type ?? "none") !== f.type) throw new Stop("LOOP_TYPE_NOT_SAVED", `row ${short(l.id)} was saved, but its type is not what you asked for (use loop move; if that fails too, Boss OS may be without migration 0457)`);
  };
  if (cmd === "add") {
    const b = { title: args[0].trim(), finish_line: args[0].trim(), business: "personal", ...early };
    const { r, j } = await api("/open-loops", { method: "POST", body: JSON.stringify(b) });
    const l = j?.data?.loop;
    if (!l?.id) throw new Stop("LOOP_REFUSED", "Boss OS saved nothing");
    keptCheck(l);
    keptType(l);
    out(`${j.data.deduped ? "kept (same title already open)" : r.status === 201 ? "added" : "saved"} ${rowLine(await reread(l))}`);
    return;
  }
  const row = pick(await loops(), args[0]);
  if (cmd === "done") {
    const reason = (args[1] ?? "").trim() || `Done, marked by hand ${dayWords(today)}`;
    await api(`/open-loops/${encodeURIComponent(row.id)}/close`, { method: "POST", body: JSON.stringify({ reason }) });
    out(`closed ${short(row.id)} · ${row.title} · ${reason}`);
    return;
  }
  const b = early;
  const { j } = await api(`/open-loops/${encodeURIComponent(row.id)}`, { method: "PUT", body: JSON.stringify(b) });
  const l = j?.data?.loop;
  if (!l?.id) throw new Stop("LOOP_REFUSED", "Boss OS saved nothing");
  keptCheck(l);
  keptType(l);
  out(`moved ${rowLine(await reread(l))}`);
}

if (process.argv[1] && realpathSync(process.argv[1]) === fileURLToPath(import.meta.url)) {
  run(process.argv.slice(2), {
    origin: process.env.BOSS_ORIGIN || "https://boss.sequoiataylor.com",
    passcode: process.env.BOSS_PASSCODE,
    today: process.env.OPEN_LOOPS_TODAY || todayIn(),
    snapshotPath: process.env.OPEN_LOOPS_SNAPSHOT,
  }).catch((e) => {
    if (e instanceof Stop) { console.error(`NAMED STOP [${e.code}] ${e.message}`); process.exit(e.code === "LOOP_BAD_ARGS" ? 64 : 2); }
    console.error(`NAMED STOP [LOOP_FAILED] ${e?.message ?? e}`); process.exit(2);
  });
}

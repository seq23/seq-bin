// Open Loops, the weekly board (her ask 5 Dec 2026: "start over from ground up ----weekly rows and monthly links to
// jump to each month in the margins insde each weekly row (beginning of week is fri since thats when we reset) we have
// yellow and red dots for my work or your work and suggest date of doing it during the week not a hard deadline unless
// needed by nature; across the top open / parked/ not yet proven / needs decision").
//
// Pure: rows in, one HTML page out. No network, no clock (the caller passes today, a Central YYYY-MM-DD, and the stamp).
// Each row's state comes from Boss OS (`state` on GET /api/boss/open-loops, openLoops.mjs stateOf): this file never
// decides a state itself. Used by open-loops-mirror.mjs (the pinned page) and loop.mjs (the week a day falls in).
//
//   Open            HER rows only (owner "sequoia"), in weekly rows, Friday to Thursday; each item on its suggested day;
//                   a day already past rolls into this week marked "from <day>"; a hard deadline only when the row has
//                   one ("due Sun 20 Dec").
//   Claude's list   every other open row (owner claude, codex, emp_*...), her ask 5 Dec 2026 ("why are there 99 items on
//                   open loops for this week?! ... these things need to be on a separate list"): grouped by business,
//                   past-due rows first, then by date.
//   Not yet proven  weekly rows by the day of its live check.
//   Parked, Needs decision   plain lists: nothing there has a day yet.
// The month spine: down the left margin of each weekly panel, beside every weekly row, all 12 months from this week's
// (her catch 6 Dec 2026: "the months of the year are not going down the spine to select"), each landing on its heading.

export const TZ = "America/Chicago";
/** Who a row is for, by its owner field alone: hers (red) or Claude's and the team's (yellow). One place to swap. */
export const DOTS = Object.freeze({ hers: { cls: "hers", word: "Yours" }, mine: { cls: "mine", word: "Claude's" } });
export const whose = (l) => (l?.owner === "sequoia" ? "hers" : "mine");
export const STATE_TABS = Object.freeze([
  ["open", "Open"], ["parked", "Parked"], ["unproven", "Not yet proven"], ["decide", "Needs decision"],
]);
/** The tabs across the top: the four states, then Claude's list (the open rows that are not hers). */
export const TABS = Object.freeze([...STATE_TABS, ["claude", "Claude's list"]]);

const DAY_RE = /^\d{4}-\d{2}-\d{2}$/;
const DAY_MS = 86_400_000;
export const isDay = (d) => typeof d === "string" && DAY_RE.test(d) && !Number.isNaN(Date.parse(`${d}T12:00:00Z`)) &&
  new Date(`${d}T12:00:00Z`).toISOString().slice(0, 10) === d;
const iso = (ms) => new Date(ms).toISOString().slice(0, 10);
const noon = (d) => Date.parse(`${d}T12:00:00Z`);
export const addDays = (d, n) => iso(noon(d) + n * DAY_MS);

/** Today in Central from an instant. */
export const todayIn = (now = Date.now(), tz = TZ) => new Intl.DateTimeFormat("en-CA", { timeZone: tz }).format(new Date(now));

/** The Friday that starts the week `day` falls in (Fri..Thu). Calendar days, so a clock change cannot move it. */
export function weekStart(day) {
  const dow = new Date(noon(day)).getUTCDay(); // 0 Sun .. 5 Fri
  return addDays(day, -((dow - 5 + 7) % 7));
}

const fmt = (d, o) => new Date(noon(d)).toLocaleDateString("en-GB", { timeZone: "UTC", ...o });
export const dayWords = (d) => fmt(d, { weekday: "short", day: "numeric", month: "short" }).replace(",", "");
const wd = (d) => fmt(d, { weekday: "short" });
const monthKey = (d) => d.slice(0, 7);
/** "Fri 4 – Thu 10 Dec", or "Fri 27 Nov – Thu 3 Dec" across a month. */
export function weekWords(fri) {
  const thu = addDays(fri, 6);
  const sameMonth = monthKey(fri) === monthKey(thu);
  return `${wd(fri)} ${Number(fri.slice(8))}${sameMonth ? "" : " " + fmt(fri, { month: "short" })} – ${wd(thu)} ${Number(thu.slice(8))} ${fmt(thu, { month: "short" })}`;
}

const esc = (s) => String(s ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
const safeLink = (u) => typeof u === "string" && /^https?:\/\/[^\s"'<>]+$/i.test(u) && u.length <= 500 ? u : null;
const BIZ = { brokerage: "Spry Ventures", "west-peek-ventures": "West Peek Ventures", "west-peek": "West Peek", "porch-and-party": "Porch & Party", "time-2-read": "Time-2-Read", spry: "Spry Labs", friends: "Friends", personal: "Boss OS", wkys: "We Keep You Spry", "a-player-mode": "A Player Mode", "dream-wedding": "Dream Wedding", keepmyproof: "KeepMyProof", approvalprep: "ApprovalPrep", "peace-be-still": "Peace Be Still" };
const prWords = (p) => { const m = /^[^/]+\/([^#]+)#(\d+)$/.exec(String(p ?? "")); return m ? `${m[1]} #${m[2]}` : ""; };

/**
 * Bucket rows into weeks: `{ fri, rows: [{ l, day, from }] }`, the current week always first even when empty, then
 * every later week that holds a row, in order. A suggested day before this week rolls into this week (`from` keeps the
 * day it was). A row with no day sits in this week. Pure.
 */
export function weekRows(rows, today) {
  const thisFri = weekStart(today);
  const weeks = new Map([[thisFri, []]]);
  for (const l of rows) {
    const d = isDay(l.next_date) ? l.next_date : null;
    const rolled = !d || d < thisFri;
    const day = rolled ? today : d;
    const fri = weekStart(day);
    if (!weeks.has(fri)) weeks.set(fri, []);
    weeks.get(fri).push({ l, day: rolled ? null : d, from: rolled && d ? d : null });
  }
  const order = (a, b) => (a.day ?? "0").localeCompare(b.day ?? "0") || (whose(a.l) === whose(b.l) ? 0 : whose(a.l) === "hers" ? -1 : 1) || String(a.l.title).localeCompare(String(b.l.title));
  return [...weeks.entries()].sort(([a], [b]) => a.localeCompare(b)).map(([fri, items]) => ({ fri, rows: items.sort(order) }));
}

const dot = (l) => { const d = DOTS[whose(l)]; return `<span class="dot ${d.cls}" role="img" aria-label="${d.word}" title="${d.word}"></span>`; };
function item(l, { day = null, from = null, today, proof = false, dated = false, biz = true } = {}) {
  const meta = [biz ? BIZ[l.business] ?? l.business ?? "" : ""];
  if (dated && isDay(l.next_date)) meta.push(`<span class="${l.next_date < today ? "when late" : "when"}">${esc(dayWords(l.next_date))}${l.next_date < today ? ", past its day" : ""}</span>`);
  if (proof) meta.push(prWords(l.proof_pr) || "no PR named");
  if (l.section === "growth") meta.push("growth, until Noelle's plan");
  if (from) meta.push(`${proof ? "check was" : "from"} ${dayWords(from)}`);
  if (isDay(l.due_date)) meta.push(`<span class="${l.due_date < today ? "due late" : "due"}">due ${esc(dayWords(l.due_date))}${l.due_date < today ? ", passed" : ""}</span>`);
  const link = safeLink(l.link);
  const metaHtml = meta.filter(Boolean).map((m) => (m.startsWith("<span") ? m : esc(m))).join(" · ");
  return `<li class="it">${dot(l)}<span class="dy">${day ? esc(wd(day)) : ""}</span><span class="bd"><span class="tt">${esc(l.title)}</span>` +
    `<span class="mt">${metaHtml}${link ? ` · <a href="${esc(link)}" target="_blank" rel="noopener">Open ›</a>` : ""}</span>` +
    `${l.next_step && !proof ? `<span class="nx">${esc(l.next_step)}</span>` : ""}</span></li>`;
}

/**
 * The months down the spine: this week's month and the 11 after it, always all 12, whether or not a row sits in them,
 * plus any later month that holds a week. Never derived from the rows alone: that is how the spine shrank to "Dec, Apr"
 * and vanished at one month after her week lost Claude's rows (#262; her catch 6 Dec 2026, "again"). Pure.
 */
export function spineMonths(weeks, today) {
  const first = monthKey(weekStart(today));
  const keys = new Set();
  for (let i = 0, y = Number(first.slice(0, 4)), m = Number(first.slice(5)); i < 12; i++, m = m === 12 ? 1 : m + 1, y += m === 1 ? 1 : 0) keys.add(`${y}-${String(m).padStart(2, "0")}`);
  for (const w of weeks) if (monthKey(w.fri) >= first) keys.add(monthKey(w.fri));
  return [...keys].sort();
}

function weeksHtml(rows, today, prefix, { proof = false, empty }) {
  const weeks = weekRows(rows, today);
  const months = spineMonths(weeks, today);
  const nowMonth = monthKey(weekStart(today));
  const long = (k) => fmt(`${k}-15`, { month: "long" }) + (k.slice(0, 4) !== nowMonth.slice(0, 4) ? ` ${k.slice(0, 4)}` : "");
  // One spine per panel, down the left margin beside every weekly row; a new year starts with its number.
  const spine = `<nav class="spine" aria-label="Jump to a month">${months.map((k, i) =>
    `${i > 0 && k.slice(5) === "01" ? `<span class="yr">${k.slice(0, 4)}</span>` : ""}<a href="#${prefix}-m-${k}"${k === nowMonth ? ' aria-current="date"' : ""}>${esc(fmt(`${k}-15`, { month: "short" }).slice(0, 3))}</a>`).join("")}</nav>`;
  const week = (w, i) => {
    const list = w.rows.length ? `<ul>${w.rows.map((r) => item(r.l, { day: r.day, from: r.from, today, proof })).join("")}</ul>` : `<p class="none">${esc(empty)}</p>`;
    // Each week folds (her ask, 11 Dec 2026): this week starts open, later weeks start closed. No script needed.
    return `<details class="wk${i === 0 ? " now" : ""}" id="${prefix}-w-${w.fri}"${i === 0 ? " open" : ""}>` +
      `<summary class="lbl"><span class="wl">${esc(weekWords(w.fri))}</span>${i === 0 ? '<span class="tw">This week</span>' : ""}<span class="ct">${w.rows.length ? `${w.rows.length} item${w.rows.length === 1 ? "" : "s"}` : ""}</span></summary>` +
      `<div class="items">${list}</div></details>`;
  };
  // Every month on the spine has its own heading to land on; a month with no week says so in one line.
  const body = months.map((k) => {
    const ws = weeks.map((w, i) => [w, i]).filter(([w]) => monthKey(w.fri) === k);
    return `<h2 class="mh" id="${prefix}-m-${k}">${esc(long(k))}</h2>` +
      (ws.length ? ws.map(([w, i]) => week(w, i)).join("") : `<p class="none mnone">Nothing planned in ${esc(long(k))}.</p>`);
  }).join("");
  return `<div class="cal">${spine}<div class="wks">${body}</div></div>`;
}

/** Past due: its suggested day or its hard deadline is before today. */
export const pastDue = (l, today) => (isDay(l.next_date) && l.next_date < today) || (isDay(l.due_date) && l.due_date < today);
/**
 * Claude's list: `[{ biz, rows }]`, businesses A to Z by name; in each, past-due rows first, then by suggested day
 * (earliest first), rows with no day last, then by title. Pure.
 */
export function claudeGroups(rows, today) {
  const groups = new Map();
  for (const l of rows) {
    const biz = BIZ[l.business] ?? l.business ?? "No business";
    if (!groups.has(biz)) groups.set(biz, []);
    groups.get(biz).push(l);
  }
  const day = (l) => (isDay(l.next_date) ? l.next_date : "9999-12-31");
  const order = (a, b) => Number(pastDue(b, today)) - Number(pastDue(a, today)) || day(a).localeCompare(day(b)) || String(a.title).localeCompare(String(b.title));
  return [...groups.entries()].sort(([a], [b]) => a.localeCompare(b)).map(([biz, list]) => ({ biz, rows: list.sort(order) }));
}
function claudeHtml(rows, today) {
  if (!rows.length) return `<p class="none">Nothing open on Claude's list.</p>`;
  return claudeGroups(rows, today).map((g) => {
    const late = g.rows.filter((l) => pastDue(l, today)).length;
    return `<section class="biz"><h2>${esc(g.biz)} <span class="ct">${g.rows.length}${late ? ` · ${late} past due` : ""}</span></h2>` +
      `<ul class="flat">${g.rows.map((l) => item(l, { today, dated: true, biz: false })).join("")}</ul></section>`;
  }).join("");
}

const listHtml = (rows, today, empty) => rows.length
  ? `<ul class="flat">${rows.map((l) => item(l, { today })).join("")}</ul>`
  : `<p class="none">${esc(empty)}</p>`;

/**
 * The page. `loops` = GET /api/boss/open-loops rows (closed ones are dropped here); `stamp` = when it was built, in
 * Central words. Returns `{ html, body, counts }`; `body` is what the change hash is taken over (no stamp). Pure.
 */
export function buildBoard(loops, { today, stamp = "" }) {
  const open = (loops ?? []).filter((l) => l?.status === "open");
  const by = Object.fromEntries(STATE_TABS.map(([k]) => [k, []]));
  for (const l of open) (by[l.state] ?? by.decide).push(l);
  const byTitle = (a, b) => (whose(a) === whose(b) ? 0 : whose(a) === "hers" ? -1 : 1) || String(a.title).localeCompare(String(b.title));
  by.parked.sort(byTitle); by.decide.sort(byTitle);
  // Her week holds only her rows; every other open row goes on Claude's list (her ask 5 Dec 2026).
  const claude = by.open.filter((l) => whose(l) !== "hers");
  by.open = by.open.filter((l) => whose(l) === "hers");
  // spine = the months down Open's spine (12 or more), logged by the mirror as its outcome receipt.
  const counts = { ...Object.fromEntries(STATE_TABS.map(([k]) => [k, by[k].length])), claude: claude.length, spine: spineMonths(weekRows(by.open, today), today).length };
  const hersNow = weekRows(by.open, today)[0].rows.length;
  const decideHers = by.decide.filter((l) => whose(l) === "hers").length;
  const claudeLate = claude.filter((l) => pastDue(l, today)).length;

  const sum = `Week of ${esc(weekWords(weekStart(today)))}: ${hersNow} yours · ${counts.claude} on Claude's list${claudeLate ? ` (${claudeLate} past due)` : ""}` +
    (counts.decide ? ` · ${counts.decide} need${counts.decide === 1 ? "s" : ""} a decision${decideHers ? ` (${decideHers} yours)` : ""}` : "");
  const tabs = TABS.map(([k], i) => `<input type="radio" name="tab" id="t-${k}" class="tr"${i === 0 ? " checked" : ""}>`).join("") +
    `<nav class="tabs" aria-label="States">${TABS.map(([k, w]) => `<label for="t-${k}">${esc(w)} <span class="n">${counts[k]}</span></label>`).join("")}</nav>`;
  const panels = `<div class="panels">` +
    `<section class="panel" id="p-open"><p class="key">Only your items. Each sits on the day suggested for it, not a deadline; a hard deadline shows only when the item has one. Claude's and the team's work is on Claude's list.</p>${weeksHtml(by.open, today, "o", { empty: "Nothing of yours planned this week." })}</section>` +
    `<section class="panel" id="p-parked"><p class="key">No day and no chasing. Bring one back when it is wanted.</p>${listHtml(by.parked, today, "Nothing parked.")}</section>` +
    `<section class="panel" id="p-unproven"><p class="key">Landed; a passing next-day live check closes each one by itself, a fail brings it back to Open marked not working.</p>${weeksHtml(by.unproven, today, "u", { proof: true, empty: "No live check due this week." })}</section>` +
    `<section class="panel" id="p-decide"><p class="key">Nobody could place these yet: each needs a decision on how, or a day.</p>${listHtml(by.decide, today, "Nothing waiting on a decision.")}</section>` +
    `<section class="panel" id="p-claude"><p class="key">Open work owned by Claude and the team, by business; anything past its day comes first in its business.</p>${claudeHtml(claude, today)}</section>` +
    `</div>`;
  const body = `<p class="sum">${sum}</p><p class="legend"><span class="dot hers" aria-hidden="true"></span>Yours <span class="dot mine" aria-hidden="true"></span>Claude's</p>${tabs}${panels}`;
  // Assembled by concatenation only: never String.replace with row text (a "$'" once copied half a page into itself).
  const html = `<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Open Loops</title><style>${CSS}</style></head>` +
    `<body><main class="wrap"><h1>Open Loops</h1>${body}<p class="meta">Read-only copy of Boss OS, rebuilt when the list changes${stamp ? ` · ${esc(stamp)} CT` : ""} · to change a row, tell Claude · <a href="https://boss.sequoiataylor.com/?tab=loops">Open the live list ›</a></p></main></body></html>`;
  return { html, body, counts };
}

const CSS = `:root{--bg:#fbf8f3;--ink:#2a2622;--muted:#736b63;--line:#e7e0d6;--hers:#c8463c;--mine:#e0a91b;--ring:#00000026;--link:#8a6418;--late:#b0352c;--tab:#f1ebe2;color-scheme:light}
@media (prefers-color-scheme:dark){:root:not([data-theme="light"]){--bg:#1a1715;--ink:#efe8df;--muted:#aaa196;--line:#35302b;--hers:#ef7b70;--mine:#f2c548;--ring:#ffffff30;--link:#e8c27a;--late:#f09a90;--tab:#26221f;color-scheme:dark}}
:root[data-theme="dark"]{--bg:#1a1715;--ink:#efe8df;--muted:#aaa196;--line:#35302b;--hers:#ef7b70;--mine:#f2c548;--ring:#ffffff30;--link:#e8c27a;--late:#f09a90;--tab:#26221f;color-scheme:dark}
*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--ink);font:15px/1.45 Karla,Inter,-apple-system,BlinkMacSystemFont,"Segoe UI",system-ui,sans-serif}
.wrap{max-width:860px;margin:0 auto;padding:22px 16px 64px}h1{font:600 26px/1.2 "Cormorant Garamond",Georgia,serif;margin:0 0 6px}
.sum{font-size:16px;margin:0 0 4px}.legend,.key,.meta{color:var(--muted);font-size:13px;margin:4px 0 10px}.meta a,.mt a,.spine a{color:var(--link)}
.dot{display:inline-block;width:10px;height:10px;border-radius:50%;box-shadow:0 0 0 1px var(--ring);flex:none;margin:0 6px 0 0;vertical-align:baseline}.dot.hers{background:var(--hers)}.dot.mine{background:var(--mine)}
.legend .dot.mine{margin-left:10px}
.tr{position:absolute;opacity:0;pointer-events:none}
.tabs{position:sticky;top:0;z-index:2;display:grid;grid-template-columns:repeat(5,1fr);gap:4px;background:var(--bg);padding:8px 0;border-bottom:1px solid var(--line)}
.tabs label{display:flex;align-items:center;justify-content:center;gap:6px;min-height:44px;padding:4px 6px;border-radius:10px;text-align:center;font-size:14px;line-height:1.2;cursor:pointer;color:var(--muted)}
.tabs .n{font:12px "IBM Plex Mono",ui-monospace,Menlo,monospace}
#t-open:checked~.tabs label[for=t-open],#t-parked:checked~.tabs label[for=t-parked],#t-unproven:checked~.tabs label[for=t-unproven],#t-decide:checked~.tabs label[for=t-decide],#t-claude:checked~.tabs label[for=t-claude]{background:var(--tab);color:var(--ink);font-weight:600}
#t-open:focus-visible~.tabs label[for=t-open],#t-parked:focus-visible~.tabs label[for=t-parked],#t-unproven:focus-visible~.tabs label[for=t-unproven],#t-decide:focus-visible~.tabs label[for=t-decide],#t-claude:focus-visible~.tabs label[for=t-claude]{outline:2px solid var(--link);outline-offset:2px}
.panel{display:none}#t-open:checked~.panels #p-open,#t-parked:checked~.panels #p-parked,#t-unproven:checked~.panels #p-unproven,#t-decide:checked~.panels #p-decide,#t-claude:checked~.panels #p-claude{display:block}
.biz h2{font-size:15px;font-weight:600;margin:16px 0 2px;display:flex;align-items:baseline;gap:8px}.biz h2 .ct{font-weight:400}.when{color:var(--ink)}.when.late{color:var(--late);font-weight:600}
.cal{display:grid;grid-template-columns:4.2rem minmax(0,1fr);gap:0 14px}
.spine{position:sticky;top:72px;align-self:start;display:flex;flex-direction:column;max-height:calc(100vh - 80px);overflow-y:auto;padding:10px 10px 10px 0;border-right:1px solid var(--line)}
.spine a{display:block;text-decoration:none;font-size:13px;padding:5px 0;min-height:30px}.spine a[aria-current]{font-weight:700;text-decoration:underline}
.yr{font:600 11px "IBM Plex Mono",ui-monospace,Menlo,monospace;letter-spacing:.08em;color:var(--muted);padding:8px 0 2px;border-top:1px solid var(--line);margin-top:4px}
.mh{font:600 13px "IBM Plex Mono",ui-monospace,Menlo,monospace;letter-spacing:.1em;text-transform:uppercase;color:var(--muted);margin:18px 0 0;padding-bottom:4px;border-bottom:1px solid var(--line);scroll-margin-top:72px}.mh:first-child{margin-top:10px}
.mnone{padding:8px 0;border-bottom:1px solid var(--line)}
.wk{padding:4px 0;border-bottom:1px solid var(--line);scroll-margin-top:72px}
.lbl{display:flex;align-items:center;gap:10px;flex-wrap:wrap;min-height:44px;cursor:pointer;list-style:none}.lbl::-webkit-details-marker{display:none}.lbl::before{content:"›";color:var(--link);font-size:18px;width:12px;text-align:center}.wk[open]>.lbl::before{transform:rotate(90deg)}.lbl:focus-visible{outline:2px solid var(--link);outline-offset:2px}.items{padding:0 0 10px 22px}.wl{font-weight:600;font-size:14px}.tw{font:600 11px "IBM Plex Mono",ui-monospace,Menlo,monospace;letter-spacing:.12em;text-transform:uppercase;color:var(--link)}.ct{color:var(--muted);font-size:12px}
ul{list-style:none;margin:0;padding:0}.it{display:grid;grid-template-columns:16px 2.4rem 1fr;align-items:baseline;padding:5px 0;overflow-wrap:anywhere}
ul.flat .it{grid-template-columns:16px 0 1fr;border-bottom:1px solid var(--line);padding:9px 0}
.dy{color:var(--muted);font-size:13px}.bd{display:flex;flex-direction:column;min-width:0}.tt{font-size:15px}.mt,.nx{color:var(--muted);font-size:13px}
.nx{display:-webkit-box;-webkit-line-clamp:2;-webkit-box-orient:vertical;overflow:hidden}.due{color:var(--ink);font-weight:600}.due.late{color:var(--late)}
.none{color:var(--muted);margin:2px 0}
@media (max-width:600px){.cal{grid-template-columns:2.9rem minmax(0,1fr);gap:0 10px}.spine{padding-right:6px}.lbl{gap:8px}.items{padding-left:8px}
.tabs{gap:2px}.tabs label{font-size:12px;flex-direction:column;gap:0;padding:4px 2px}}`;

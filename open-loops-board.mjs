// Open Loops day and week helpers for loop.mjs (Central time; weeks run Friday to Thursday, her ask 5 Dec 2026).
// The weekly board page and its artifact mirror were retired 18 Dec 2026 (her words: "fix open loops and make it less
// involved. and less complicated"): Boss OS's own Open Loops tab is the one live view.
export const TZ = "America/Chicago";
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

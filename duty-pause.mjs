#!/usr/bin/env node
import { realpathSync } from "node:fs";
import { fileURLToPath } from "node:url";
// duty-pause.mjs — pause or resume ONE Boss OS standing duty, and read it back (11 Dec 2026, her ask: "in teh futuer
// im going to want them to do it for me on my command"). Called by ~/bin/pause-job (and resume-paused on a dated
// duty's day), always through the vault so the passcode never sits on a command line:
//
//   cd ~/GitHub/boss-os && npm run -s vault:run -- node ~/bin/duty-pause.mjs <duty_id> pause|resume
//
// Steps: sign in (POST /api/boss/auth/unlock with BOSS_PASSCODE), find the duty in GET /api/boss/duties/all, POST
// /api/boss/duties/<id>/pause {paused}, then read the list again. Exit 0 only when the read-back shows the duty in
// the asked state. Rule 0: an outage, a refused sign-in or a read-back that disagrees is never "done".
// Exit: 0 done (or already so) · 1 NAMED STOP (Boss OS refused, unreachable, or the read-back disagrees) ·
//   2 unknown duty or bad arguments · 3 no passcode (run it through the vault).
// Env: BOSS_ORIGIN (tests; default https://boss.sequoiataylor.com), BOSS_PASSCODE and BOSS_JOB_KEY (both from the vault).

const ID_RE = /^duty_[a-z0-9_]+$/;

export async function dutyPause(id, action, { origin = process.env.BOSS_ORIGIN || "https://boss.sequoiataylor.com", passcode = process.env.BOSS_PASSCODE ?? "", fetchFn = fetch } = {}) {
  if (!ID_RE.test(String(id ?? "")) || !["pause", "resume"].includes(action)) return { code: 2, line: "usage: duty-pause.mjs <duty_id> pause|resume (a duty id reads duty_<letters, digits, _>)" };
  if (!passcode) return { code: 3, line: "NAMED STOP [NO_PASSCODE] BOSS_PASSCODE is not set: run this through the vault (cd ~/GitHub/boss-os && npm run -s vault:run -- node …)" };
  const want = action === "pause";
  const t = () => AbortSignal.timeout(20000);
  const why = (e) => e?.cause?.code ?? e?.name ?? "error";
  let cookie;
  try {
    const u = await fetchFn(`${origin}/api/boss/auth/unlock`, { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ passcode, jobKey: process.env.BOSS_JOB_KEY }), signal: t() });
    cookie = (u.headers.get("set-cookie") ?? "").split(";")[0];
    if (!u.ok || !cookie) return { code: 1, line: `NAMED STOP [BOSS_SIGNIN_REFUSED] Boss OS sign-in answered HTTP ${u.status}; ${id} was not changed` };
  } catch (e) { return { code: 1, line: `NAMED STOP [BOSS_UNREACHABLE] Boss OS could not be reached (${why(e)}); ${id} was not changed` }; }
  const read = async () => {
    const r = await fetchFn(`${origin}/api/boss/duties/all`, { headers: { cookie }, signal: t() });
    const list = (await r.json().catch(() => ({})))?.data?.duties;
    if (!r.ok || !Array.isArray(list)) throw Object.assign(new Error(`the duty list answered HTTP ${r.status}`), { name: "DUTY_LIST_UNREAD" });
    return list.find((d) => d && d.id === id) ?? null;
  };
  let before;
  try { before = await read(); } catch (e) { return { code: 1, line: `NAMED STOP [DUTY_LIST_UNREAD] ${e.message ?? why(e)}; ${id} was not changed` }; }
  if (!before) return { code: 2, line: `NAMED STOP [DUTY_UNKNOWN] Boss OS has no duty ${id} (or it was removed); nothing changed` };
  if (before.paused !== want) {
    let p;
    try {
      p = await fetchFn(`${origin}/api/boss/duties/${encodeURIComponent(id)}/pause`, { method: "POST", headers: { "content-type": "application/json", cookie }, body: JSON.stringify({ paused: want }), signal: t() });
    } catch (e) { return { code: 1, line: `NAMED STOP [BOSS_UNREACHABLE] the ${action} of ${id} could not be sent (${why(e)}); read it on the Team page before trying again` }; }
    if (!p.ok) {
      const msg = (await p.json().catch(() => ({})))?.error?.message ?? "";
      return { code: 1, line: `NAMED STOP [DUTY_${want ? "PAUSE" : "RESUME"}_REFUSED] Boss OS answered HTTP ${p.status}${msg ? `: ${msg}` : ""}; ${id} is unchanged` };
    }
  }
  let after;
  try { after = await read(); } catch (e) { return { code: 1, line: `NAMED STOP [DUTY_NOT_READ_BACK] the ${action} was sent but ${e.message ?? why(e)}, so it is not known to have held` }; }
  if (!after || after.paused !== want) return { code: 1, line: `NAMED STOP [DUTY_NOT_READ_BACK] Boss OS still shows ${id} as ${after?.paused ? "paused" : "running"} after the ${action}` };
  return { code: 0, line: `OUTPUT duty-pause ${id} ${want ? "paused" : "running"} (read back from Boss OS${before.paused === want ? "; it already was" : ""}): ${after.name ?? id}` };
}

// Started through a shortcut folder it is still this file: compared by address alone, the gate ran nothing and said yes.
if ((() => { try { return realpathSync(fileURLToPath(import.meta.url)) === realpathSync(process.argv[1]); } catch { return false; } })()) {
  const r = await dutyPause(process.argv[2], process.argv[3]);
  console.log(r.line);
  process.exit(r.code);
}

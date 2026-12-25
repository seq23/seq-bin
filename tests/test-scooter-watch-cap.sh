#!/usr/bin/env bash
# 27 Nov 2026: ai-run's 3600 s default stopped a tail at 1 h, under its 2 h watchdog, and the email was
# never looked at. The wrapper must give ai-run the watchdog budget less 5 min, and re-queue a capped
# email exactly once. Runs the real wrapper with a fake ai-run.
set -u
here="$(cd "$(dirname "$0")/.." && pwd)"; fail=0
d="$(mktemp -d)"; trap 'rm -rf "$d"' EXIT
mkdir -p "$d/GitHub/west-peek-os/scripts/vault" "$d/state"
cat > "$d/ai-run" <<'FAKE'
#!/usr/bin/env bash
d="$(dirname "$0")"; env > "$d/env.seen"
while [ $# -gt 0 ]; do [ "$1" = --out ] && [ -n "${FAKE_STOP:-}" ] && echo "$FAKE_STOP" >> "$2"; shift; done
exit "${FAKE_RC:-0}"
FAKE
chmod +x "$d/ai-run"
# A fake West Peek vault (the report send goes through it) and a fake sender that records the subject.
cat > "$d/GitHub/west-peek-os/scripts/vault/vault.mjs" <<'FAKE'
import { spawnSync } from "node:child_process";
const r = spawnSync(process.argv[4], process.argv.slice(5), { stdio: "inherit" });
process.exit(r.status ?? 1);
FAKE
mkdir -p "$d/bin"; echo 'import { appendFileSync } from "node:fs"; appendFileSync(process.env.HOME + "/sent", process.argv[3] + "\n")' > "$d/bin/scooter-watch-report.mjs"
run() { mkdir -p "$d/lock"; echo prompt > "$d/prompt"; echo "<m1@x>" > "$d/lock/ids"; :
  env -u CLAUDE_CODE_OAUTH_TOKEN HOME="$d" FAKE_RC="$1" SCOOTER_WATCH_FIX_CAP=7200 bash "$here/scooter-watch-run-fix.sh" "$d/prompt" "$d/state/tail.log" "$d/lock" "$d/ai-run" "${2:-}" "${3:-}" >/dev/null 2>&1; }
echo "<m1@x>" > "$d/state/tailed-message-ids.txt"
run 124
grep -qx 'AI_RUN_MAX_SECS=6900' "$d/env.seen" || { echo "FAIL: ai-run cap is not the watchdog budget less 5 min: $(grep AI_RUN_MAX_SECS "$d/env.seen")"; fail=1; }
grep -qx 'AI_RUN_MAX_RUNS=1000' "$d/env.seen" || { echo "FAIL: the tail must not be capped per day (her words 25 Dec 2026): $(grep AI_RUN_MAX_RUNS "$d/env.seen")"; fail=1; }
grep -qx 'AI_RUN_TAIL=1' "$d/env.seen" || { echo "FAIL: AI_RUN_TAIL=1 missing (ai-run would not use the tail's lane order)"; fail=1; }
grep -qE '^(AI_RUN_PLAN_FALLBACK|CLAUDE_CODE_OAUTH_TOKEN|WP_CLAUDE_CODE_OAUTH_TOKEN)=' "$d/env.seen" && { echo "FAIL: the wrapper hands the run a token or a fallback flag"; fail=1; }
grep -q '^AI_RUN_WORKER' "$d/env.seen" && { echo "FAIL: AI_RUN_WORKER override must not be set by default"; fail=1; }
grep -qxF '<m1@x>' "$d/state/tailed-message-ids.txt" && { echo "FAIL: a capped email stayed marked tailed (never retried)"; fail=1; }
echo "<m1@x>" >> "$d/state/tailed-message-ids.txt"
run 124
grep -qxF '<m1@x>' "$d/state/tailed-message-ids.txt" || { echo "FAIL: a second cap re-queued the email again (retry loop)"; fail=1; }
echo "<m2@x>" > "$d/state/tailed-message-ids.txt"; sed -i.bak 's/m1/m2/' "$d/state/retried-message-ids.txt" 2>/dev/null; : > "$d/state/retried-message-ids.txt"
mkdir -p "$d/lock"; echo prompt > "$d/prompt"; echo "<m2@x>" > "$d/lock/ids"
HOME="$d" FAKE_RC=0 bash "$here/scooter-watch-run-fix.sh" "$d/prompt" "$d/state/tail.log" "$d/lock" "$d/ai-run" "" "" >/dev/null 2>&1
grep -qxF '<m2@x>' "$d/state/tailed-message-ids.txt" || { echo "FAIL: a finished run re-queued its email"; fail=1; }
# EVERY named stop re-queues its email (14 Dec 2026: 76 used to lose it).
for rc in 69 75 76 78; do echo "<m1@x>" > "$d/state/tailed-message-ids.txt"; run $rc
  grep -qxF '<m1@x>' "$d/state/tailed-message-ids.txt" && { echo "FAIL: rc $rc lost the email"; fail=1; }; done
# 25 Dec 2026: all four paid plans out is a named stop in report.log with each lane's reason, and no email.
rm -f "$d/state/codex-wait" "$d/sent" "$d/state/wait.txt"; echo "<m1@x>" > "$d/state/tailed-message-ids.txt"
FAKE_STOP='NAMED STOP [TAIL_NO_PAID_LANE] none of the paid plans could take the tail: wp-claude: CLAUDE_LIMIT resets 4pm | claude: CLAUDE_LIMIT her plan 90% | agy:claude-opus-5-5-high: AGY_LIMIT reserve | codex: CODEX_LIMIT resets Dec 26' run 75 "$d/state/wait.txt" "site change"
grep -qF 'NAMED STOP [TAIL_NO_PAID_LANE] events re-queued; out: wp-claude CLAUDE_LIMIT,claude CLAUDE_LIMIT,agy:claude-opus-5-5-high AGY_LIMIT,codex CODEX_LIMIT' "$d/state/report.log" \
  || { echo "FAIL: report.log does not name the stop and every lane: $(tail -1 "$d/state/report.log")"; fail=1; }
{ [ -f "$d/sent" ] || [ -f "$d/state/wait.txt" ]; } && { echo "FAIL: an email went for an all-lanes-out stop"; fail=1; }
grep -qF 'resets Dec 26' "$d/state/codex-wait" || { echo "FAIL: the full lane reasons are not kept in codex-wait"; fail=1; }
grep -qxF '<m1@x>' "$d/state/tailed-message-ids.txt" && { echo "FAIL: all lanes out lost the email"; fail=1; }
# Any other stop: one email that names it, never "the West Peek login"; the next hour's wait sends nothing.
rm -f "$d/state/codex-wait" "$d/sent" "$d/state/wait.txt"
FAKE_STOP='NAMED STOP [RUN_CAP] 4 runs already today' run 75 "$d/state/wait.txt" "site change"
grep -qF 'WAITING: the tail could not run: NAMED STOP [RUN_CAP] 4 runs already today.' "$d/state/wait.txt" || { echo "FAIL: the wait email does not name the stop that happened"; fail=1; }
grep -qxF 'Partner tail: site change — waiting: RUN_CAP' "$d/sent" || { echo "FAIL: the subject does not name the stop: $(cat "$d/sent" 2>/dev/null)"; fail=1; }
grep -qi 'west peek login' "$d/state/wait.txt" "$d/sent" && { echo "FAIL: the email blames the West Peek login"; fail=1; }
rm -f "$d/sent"; FAKE_STOP='NAMED STOP [RUN_CAP] 4 runs already today' run 75 "$d/state/wait.txt" "site change"
[ -f "$d/sent" ] && { echo "FAIL: a second wait emailed again"; fail=1; }
# The free reader sees no name, address, link or figure. The Mac has a word list; a Linux runner gets a short one.
wl=/usr/share/dict/words; [ -f "$wl" ] || { wl="$d/words"; printf '%s\n' hey ask at about the note said yes send it to or capital > "$wl"; }
masked="$(cd "$here" && WORD_LIST="$wl" node -e 'import("./scooter-watch-free-read.mjs").then((m) => console.log(m.maskNames("Hey Porter! Ask Jordan Blake at Acme Capital about the $250k note. jordan said yes. Send it to j@acme.com or voting.topbarz.xyz.")))')"
echo "$masked" | grep -qiE 'jordan|blake|acme|capital|250|topbarz' && { echo "FAIL: a name or figure reached the free model: $masked"; fail=1; }
echo "$masked" | grep -q 'Ask .* about the .* note' || { echo "FAIL: masking ate the plain words: $masked"; fail=1; }
[ $fail = 0 ] && echo "test-scooter-watch-cap: OK (6900 s cap, one retry, no loop)"; exit $fail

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
env > "$(dirname "$0")/env.seen"; exit "${FAKE_RC:-0}"
FAKE
chmod +x "$d/ai-run"
# A fake West Peek vault: runs the command after `run --` with the plan token (or none).
cat > "$d/GitHub/west-peek-os/scripts/vault/vault.mjs" <<'FAKE'
import { spawnSync } from "node:child_process";
const r = spawnSync(process.argv[4], process.argv.slice(5), { stdio: "inherit", env: { ...process.env, WP_CLAUDE_CODE_OAUTH_TOKEN: process.env.FAKE_WP_TOKEN ?? "wp-plan-token" } });
process.exit(r.status ?? 1);
FAKE
run() { mkdir -p "$d/lock"; echo prompt > "$d/prompt"; echo "<m1@x>" > "$d/lock/ids"; : > "$d/state/report.txt"
  HOME="$d" FAKE_RC="$1" SCOOTER_WATCH_FIX_CAP=7200 bash "$here/scooter-watch-run-fix.sh" "$d/prompt" "$d/state/tail.log" "$d/lock" "$d/ai-run" "" "" >/dev/null 2>&1; }
echo "<m1@x>" > "$d/state/tailed-message-ids.txt"
run 124
grep -qx 'AI_RUN_MAX_SECS=6900' "$d/env.seen" || { echo "FAIL: ai-run cap is not the watchdog budget less 5 min: $(grep AI_RUN_MAX_SECS "$d/env.seen")"; fail=1; }
grep -qx 'AI_RUN_MAX_RUNS=4' "$d/env.seen" || { echo "FAIL: daily cap AI_RUN_MAX_RUNS=4 missing"; fail=1; }
grep -qx 'AI_RUN_NO_CREDIT=1' "$d/env.seen" || { echo "FAIL: AI_RUN_NO_CREDIT=1 missing"; fail=1; }
grep -q '^AI_RUN_WORKER' "$d/env.seen" && { echo "FAIL: AI_RUN_WORKER override must not be set by default"; fail=1; }
grep -qxF '<m1@x>' "$d/state/tailed-message-ids.txt" && { echo "FAIL: a capped email stayed marked tailed (never retried)"; fail=1; }
echo "<m1@x>" >> "$d/state/tailed-message-ids.txt"
run 124
grep -qxF '<m1@x>' "$d/state/tailed-message-ids.txt" || { echo "FAIL: a second cap re-queued the email again (retry loop)"; fail=1; }
echo "<m2@x>" > "$d/state/tailed-message-ids.txt"; sed -i.bak 's/m1/m2/' "$d/state/retried-message-ids.txt" 2>/dev/null; : > "$d/state/retried-message-ids.txt"
mkdir -p "$d/lock"; echo prompt > "$d/prompt"; echo "<m2@x>" > "$d/lock/ids"
HOME="$d" FAKE_RC=0 bash "$here/scooter-watch-run-fix.sh" "$d/prompt" "$d/state/tail.log" "$d/lock" "$d/ai-run" "" "" >/dev/null 2>&1
grep -qxF '<m2@x>' "$d/state/tailed-message-ids.txt" || { echo "FAIL: a finished run re-queued its email"; fail=1; }
# 14 Dec 2026: the West Peek login only, and EVERY named stop re-queues its email (76 used to lose it).
grep -qx 'CLAUDE_CODE_OAUTH_TOKEN=wp-plan-token' "$d/env.seen" || { echo "FAIL: the tail does not run on the West Peek plan token"; fail=1; }
for rc in 69 75 76 78; do echo "<m1@x>" > "$d/state/tailed-message-ids.txt"; run $rc
  grep -qxF '<m1@x>' "$d/state/tailed-message-ids.txt" && { echo "FAIL: rc $rc lost the email"; fail=1; }; done
rm -f "$d/env.seen"; echo "<m1@x>" > "$d/state/tailed-message-ids.txt"; FAKE_WP_TOKEN="" run 0
[ -f "$d/env.seen" ] && { echo "FAIL: with no West Peek token the agent ran on another account"; fail=1; }
grep -qxF '<m1@x>' "$d/state/tailed-message-ids.txt" && { echo "FAIL: no token lost the email"; fail=1; }
# The free reader sees no name, address, link or figure. The Mac has a word list; a Linux runner gets a short one.
wl=/usr/share/dict/words; [ -f "$wl" ] || { wl="$d/words"; printf '%s\n' hey ask at about the note said yes send it to or capital > "$wl"; }
masked="$(cd "$here" && WORD_LIST="$wl" node -e 'import("./scooter-watch-free-read.mjs").then((m) => console.log(m.maskNames("Hey Porter! Ask Jordan Blake at Acme Capital about the $250k note. jordan said yes. Send it to j@acme.com or voting.topbarz.xyz.")))')"
echo "$masked" | grep -qiE 'jordan|blake|acme|capital|250|topbarz' && { echo "FAIL: a name or figure reached the free model: $masked"; fail=1; }
echo "$masked" | grep -q 'Ask .* about the .* note' || { echo "FAIL: masking ate the plain words: $masked"; fail=1; }
[ $fail = 0 ] && echo "test-scooter-watch-cap: OK (6900 s cap, one retry, no loop)"; exit $fail

#!/bin/bash
# Tests pnp-listings.sh end-to-end with stub binaries on PATH and a temp HOME:
# no network, no Chrome, no Claude, no credentials.
# Pins:
#   1. STOP [BROWSER] alerts her at once with the right subject and log line
#   2. The retry time in her email is a real clock time, never blank
#   3. Same-day browser retries stop after 3 retries (4 runs, 3 "told her" lines)
#   4. The closing note goes once per day and asks nothing of her
#   5. "tomorrow" and "needs you to sign in" never appear in anything sent to her
#   6. No retry starts at or after 23:00 (stubbed hour)
#   7. STOP [OTHER] is the team's (even if its prose mentions Chrome/extension): 0 emails, LISTINGS_NOT_DONE
#   8. NEGATIVE: a run with no RESULT/STOP line whose output carries --chrome flags never emails her
#   9. Untyped STOP: falls back to keywords and logs NOTE [UNTYPED_STOP]
#  10. A confirmed renewal emails her nothing and removes any retry file
#  11. A weekly zero from the old output format fails and stays out of the success record
#  12. Verified unavailability stops without a retry loop and alerts once that Friday
#  13. A day with no triggers exits successfully and explains the skip
#  12. (23 Dec 2026) the runner judges counted inventory: Renew never offered passes; renewed 0 of N offered, hidden listings or uncounted inventory fail
#  15. A confirmed renewal records success with no D1 call; an untyped STOP: is typed by the reader
#  16. The job description's RESULT line is the line the runner parses
# RULE 0: zero assertions is not a pass.
set -uo pipefail

ROOT="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
JOB="$ROOT/pnp-listings.sh"
PROMPT_DOC="$ROOT/pnp-listings-job.md"
[ -f "$JOB" ] || { echo "NAMED STOP [MISSING] $JOB"; exit 3; }
[ -f "$PROMPT_DOC" ] || { echo "NAMED STOP [MISSING] $PROMPT_DOC"; exit 3; }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

asserts=0
failed=0
ok()  { asserts=$((asserts + 1)); echo "  o $*"; }
bad() { asserts=$((asserts + 1)); failed=$((failed + 1)); echo "  x $*"; }
check() { local d="$1"; shift; if "$@"; then ok "$d"; else bad "$d"; fi; }

STUBS="$TMP/stubs"
mkdir -p "$STUBS"

cat > "$STUBS/curl" <<'STUB'
#!/bin/bash
exit 22
STUB

cat > "$STUBS/open" <<'STUB'
#!/bin/bash
exit 0
STUB

cat > "$STUBS/sleep" <<'STUB'
#!/bin/bash
exit 0
STUB

cat > "$STUBS/node" <<'STUB'
#!/bin/bash
exit 1
STUB

cat > "$STUBS/date" <<'STUB'
#!/bin/bash
if [ "$#" -eq 1 ] && [ "$1" = "+%F" ]; then
  printf '%s\n' "$TEST_DATE"
  exit 0
fi
if [ "$#" -eq 1 ] && [ "$1" = "+%H" ] && [ -n "${TEST_HOUR:-}" ]; then
  printf '%s\n' "$TEST_HOUR"
  exit 0
fi
exec /bin/date "$@"
STUB

cat > "$STUBS/npm" <<'STUB'
#!/bin/bash
{
  printf 'NOTIFY_CALL:'
  for arg in "$@"; do
    printf ' %s' "$arg"
  done
  printf '\n'
} >> "$TEST_NOTIFY_LOG"
exit 0
STUB

chmod +x "$STUBS/curl" "$STUBS/open" "$STUBS/sleep" "$STUBS/node" "$STUBS/date" "$STUBS/npm"

CASE_HOME=""
CASE_LOG=""
CASE_NOTIFY=""
CASE_CALLS=""
CASE_STATE=""

setup_case() {
  local name="$1"
  local reply="$2"
  CASE_HOME="$TMP/case-$name"
  rm -rf "$CASE_HOME"
  mkdir -p "$CASE_HOME/bin" "$CASE_HOME/GitHub/boss-os" "$CASE_HOME/.boss-os/pnp-listings" "$CASE_HOME/Library/Logs/fb-renew"
  cp "$PROMPT_DOC" "$CASE_HOME/bin/pnp-listings-job.md"
  printf '%s\n' "$reply" > "$CASE_HOME/reply.txt"
  CASE_NOTIFY="$CASE_HOME/notify.log"
  CASE_CALLS="$CASE_HOME/ai-calls.log"
  CASE_STATE="$CASE_HOME/.boss-os/pnp-listings"
  : > "$CASE_NOTIFY"
  : > "$CASE_CALLS"
  # Keep the weekday cases runnable without FORCE=1.
  echo 0 > "$CASE_STATE/retry"

  cat > "$CASE_HOME/bin/ai-run" <<'STUB'
#!/bin/bash
out=""
while [ "$#" -gt 0 ]; do
  if [ "$1" = "--out" ]; then
    out="$2"
    shift 2
  else
    shift
  fi
done
echo "call" >> "$TEST_AI_CALLS"
[ -n "$out" ] && cat "$TEST_AI_REPLY_FILE" >> "$out"
exit 0
STUB
  chmod +x "$CASE_HOME/bin/ai-run"
  # The real mac-window asks for the record; only the sender behind it is a stand-in. It keeps what it was
  # asked and the piece of the log it would have read.
  ln -s "$ROOT/mac-window" "$CASE_HOME/bin/mac-window"
  cat > "$CASE_HOME/sender.js" <<'STUB'
const fs = require("fs");
const a = process.argv.slice(2);
const at = (n) => a[a.indexOf("--" + n) + 1];
fs.appendFileSync(process.env.HOME + "/record.args", `${at("label")} ${at("exit")}\n`);
fs.writeFileSync(process.env.HOME + "/record.piece", fs.readFileSync(at("log")).subarray(Number(at("from"))));
STUB
  # What launchd does for a job under a label: the name is set inside the wrapper's own process.
  cat > "$CASE_HOME/launchd.py" <<'STUB'
import os, runpy, sys
os.environ["XPC_SERVICE_NAME"] = sys.argv[1]
sys.argv = sys.argv[2:]
runpy.run_path(sys.argv[0], run_name="__main__")
STUB
}

# Set TEST_LAUNCHD=1 to run the script the way its plist does, launchd -> mac-window run -> the script; unset, it
# is a hand run.
run_case() {
  local hour="${1:-14}"
  local run_date="${2:-2026-12-10}"
  local as_launchd=()
  [ -z "${TEST_LAUNCHD:-}" ] || as_launchd=(/usr/bin/python3 "$CASE_HOME/launchd.py" com.seq.boss-fb-renew "$ROOT/mac-window" run ANY com.seq.boss-fb-renew --)
  CASE_LOG="$CASE_HOME/Library/Logs/fb-renew/$run_date.log"
  HOME="$CASE_HOME" \
  PATH="$STUBS:$PATH" \
  TEST_HOUR="$hour" \
  TEST_DATE="$run_date" \
  TEST_NOTIFY_LOG="$CASE_NOTIFY" \
  TEST_AI_CALLS="$CASE_CALLS" \
  TEST_AI_REPLY_FILE="$CASE_HOME/reply.txt" \
  XPC_SERVICE_NAME=0 \
  MAC_WINDOW_NOW=23:00 \
  MAC_WINDOW_STATE="$CASE_HOME/.local/state/mac-window" \
  PAUSED_JOBS_FILE="$CASE_HOME/no-paused" \
  MAC_RUN_SENDER="$CASE_HOME/sender.js" \
    ${as_launchd[@]+"${as_launchd[@]}"} bash "$JOB"
}

echo "=== 1–5. STOP [BROWSER]: immediate alert, real retry clock time, 3 retries (4 runs), 1 closing note, forbidden phrases absent ==="
setup_case browser "STOP [BROWSER]: Facebook is signed out in every connected Chrome (checked: 2 browsers)"
run_case 14

check "1a. notify carries 'please open Chrome and sign in to Facebook'" \
  grep -q "please open Chrome and sign in to Facebook" "$CASE_NOTIFY"
check "1b. log records 'browser not reachable; told her, retry 1 at <time>'" \
  grep -qE "browser not reachable; told her, retry 1 at [1-9][0-9]?:[0-5][0-9][AP]M$" "$CASE_LOG"

retry_alerts=$(grep -c "please open Chrome and sign in to Facebook" "$CASE_NOTIFY")
retry_with_clock=$(grep -cE "I will try again by myself at [1-9][0-9]?:[0-5][0-9][AP]M \(retry [1-3] of 3 today\)\." "$CASE_NOTIFY")
check "2. every retry email carries a real clock time, never blank ($retry_with_clock/$retry_alerts)" \
  test "$retry_alerts" -eq 3 -a "$retry_with_clock" -eq 3

ai_runs=$(wc -l < "$CASE_CALLS" | tr -d ' ')
told_lines=$(grep -c "browser not reachable; told her, retry " "$CASE_LOG")
check "3a. stops after exactly 3 retries = 4 total ai-run calls (got $ai_runs)" \
  test "$ai_runs" -eq 4
check "3b. log has exactly 3 'told her' lines (got $told_lines)" \
  test "$told_lines" -eq 3

closing_count=$(grep -c "Marketplace listings: not done today, the browser stayed closed" "$CASE_NOTIFY")
check "4a. closing note goes once (got $closing_count)" \
  test "$closing_count" -eq 1
check "4b. closing note asks nothing of her" \
  grep -q "Nothing else is needed from you today; the next run starts by itself." "$CASE_NOTIFY"

# A second run the same day must not send a second closing note (signin-told already set to today).
run_case 23
closing_after_second=$(grep -c "Marketplace listings: not done today, the browser stayed closed" "$CASE_NOTIFY")
check "4c. closing note is not sent a second time the same day (got $closing_after_second)" \
  test "$closing_after_second" -eq 1

check "5a. 'tomorrow' never appears in anything sent to her" \
  bash -c '! grep -qi "tomorrow" "$1"' _ "$CASE_NOTIFY"
check "5b. 'needs you to sign in' never appears in anything sent to her" \
  bash -c '! grep -qi "needs you to sign in" "$1"' _ "$CASE_NOTIFY"

echo "=== 6. No retry starts at or after 23:00 ==="
setup_case late "STOP [BROWSER]: Facebook is signed out in every connected Chrome (checked: 1 browsers)"
run_case 23
late_runs=$(wc -l < "$CASE_CALLS" | tr -d ' ')
late_told=$(grep -c "browser not reachable; told her, retry " "$CASE_LOG")
late_retry_mail=$(grep -c "please open Chrome and sign in to Facebook" "$CASE_NOTIFY")
check "6a. at 23:00 only 1 run happens, no retry starts (got $late_runs)" \
  test "$late_runs" -eq 1
check "6b. at 23:00 zero 'told her, retry' log lines (got $late_told)" \
  test "$late_told" -eq 0
check "6c. at 23:00 zero retry emails sent (got $late_retry_mail)" \
  test "$late_retry_mail" -eq 0

echo "=== 7. STOP [OTHER] is the team's (even when prose mentions Chrome/extension) ==="
setup_case other "STOP [OTHER]: Chrome extension crashed while editing a listing"
run_case 14
other_mails=$(wc -l < "$CASE_NOTIFY" | tr -d ' ')
check "7a. STOP [OTHER] sends zero emails to her (got $other_mails)" \
  test "$other_mails" -eq 0
check "7b. STOP [OTHER] logs NAMED STOP [LISTINGS_NOT_DONE]" \
  grep -q "NAMED STOP \[LISTINGS_NOT_DONE\] STOP \[OTHER\]:" "$CASE_LOG"
check "7c. STOP [OTHER] does not trigger keyword fallback or browser alert" \
  bash -c '! grep -qE "NOTE \[UNTYPED_STOP\]|browser not reachable" "$1"' _ "$CASE_LOG"

echo "=== 8. NEGATIVE: no RESULT/STOP line with --chrome flags in output never emails her ==="
setup_case silent "$(printf '%s\n%s\n' "AI_RUN_CLAUDE_ARGS='--chrome --allowedTools=mcp__claude-in-chrome__*'" "STOPPED unexpectedly while checking chrome")"
run_case 14
silent_mails=$(wc -l < "$CASE_NOTIFY" | tr -d ' ')
silent_runs=$(wc -l < "$CASE_CALLS" | tr -d ' ')
check "8a. silent run with --chrome output sends zero emails to her (got $silent_mails)" \
  test "$silent_mails" -eq 0
check "8b. silent run tries once more (2 total runs) and logs LISTINGS_NOT_DONE (runs=$silent_runs)" \
  bash -c 'test "$1" -eq 2 && grep -q "NAMED STOP \[LISTINGS_NOT_DONE\] no result" "$2"' _ "$silent_runs" "$CASE_LOG"

echo "=== 9. Last resort: untyped STOP: still alerts her and logs keyword read ==="
setup_case untyped "STOP: Facebook is signed out in Chrome"
run_case 14
check "9a. untyped browser STOP: still sends her the Chrome/Facebook alert" \
  grep -q "please open Chrome and sign in to Facebook" "$CASE_NOTIFY"
check "9b. untyped browser STOP: logs that it was read by keywords" \
  grep -q "NOTE \[UNTYPED_STOP\].*read by keywords" "$CASE_LOG"

echo "=== 9b. Untyped STOP: the reader types it; a sentence that only MENTIONS sign-in never reaches her as a browser stop ==="
cat > "$STUBS/free-read" <<'STUB'
#!/bin/bash
said=$(cat)
case "$said" in *"sign-in succeeded"*) echo "Class: OTHER" ;; *) echo "Class: BROWSER" ;; esac
STUB
chmod +x "$STUBS/free-read"
setup_case mention "STOP: sign-in succeeded in Chrome but the inventory count could not be verified"
POST_LAND_FREE_READ="$STUBS/free-read" run_case 14
check "9c. classed OTHER: no browser alert and no retry loop" \
  bash -c '! grep -q "please open Chrome" "$1" && ! grep -q "browser not reachable" "$2" && grep -q "classed it OTHER" "$2"' _ "$CASE_NOTIFY" "$CASE_LOG"
setup_case needs-her "STOP: Facebook wants a code from her phone"
POST_LAND_FREE_READ="$STUBS/free-read" run_case 14
check "9d. classed BROWSER with none of the keywords: she is alerted" grep -q "please open Chrome and sign in to Facebook" "$CASE_NOTIFY"

echo "=== 10. RESULT: run emails her nothing and leaves no retry file ==="
setup_case ok "RESULT: active 9, hidden 0, renew offered 1, renewed 1, posted none, edited none, mismatches none, top Game Night (12), real photos 0"
run_case 14
ok_rc=$?
ok_mails=$(wc -l < "$CASE_NOTIFY" | tr -d ' ')
check "10a. RESULT: exits 0 (rc=$ok_rc)" \
  test "$ok_rc" -eq 0
check "10b. RESULT: sends zero emails to her (got $ok_mails)" \
  test "$ok_mails" -eq 0
check "10c. RESULT: removes retry file" \
  test ! -e "$CASE_STATE/retry"
check "10d. RESULT: appends to results.log" \
  grep -q "RESULT: active 9, hidden 0, renew offered 1, renewed 1" "$CASE_STATE/results.log"

echo "=== 11. Legacy weekly zero fails, alerts that Friday and never records success ==="
setup_case zero "RESULT: renewed 0, posted none, edited none, mismatches none, top Listing (220), real photos 0"
rm "$CASE_STATE/retry"
run_case 14 2026-12-04
zero_rc=$?
check "11a. zero exits nonzero" test "$zero_rc" -ne 0
check "11b. the old uncounted format is a named stop" grep -q 'NAMED STOP \[INVENTORY_UNVERIFIED\]' "$CASE_LOG"
check "11c. legacy zero is absent from the success record" test ! -e "$CASE_STATE/results.log"
check "11d. same-day alert contains the reason" grep -q '2026-12-04 NAMED STOP \[INVENTORY_UNVERIFIED\]' "$CASE_NOTIFY"

echo "=== 12. Counted inventory: Renew never offered passes; renewed 0 of N offered, hidden listings and uncounted inventory fail loudly ==="
setup_case unavailable "RESULT: active 9, hidden 0, renew offered 0, renewed 0, posted none, edited none, mismatches none, top Porch Decor (29), real photos 0"
run_case 14 2026-12-11
unavailable_rc=$?
check "12a. every menu counted, Renew offered on none: exits 0 and sends her nothing" \
  bash -c 'test "$1" -eq 0 && test ! -s "$2"' _ "$unavailable_rc" "$CASE_NOTIFY"
check "12b. the counted result is recorded as the week's success" grep -q "renew offered 0, renewed 0" "$CASE_STATE/results.log"
check "12c. a completed audit clears the retry" test ! -e "$CASE_STATE/retry"

setup_case shortfall "RESULT: active 9, hidden 0, renew offered 3, renewed 0, posted none, edited none, mismatches none, top Porch Decor (29), real photos 0"
run_case 14 2026-12-11
short_rc=$?
check "12d. renewed 0 of 3 offered exits nonzero" test "$short_rc" -ne 0
check "12e. it is the named stop RENEWAL_SHORTFALL and says 0 of 3" grep -q 'NAMED STOP \[RENEWAL_SHORTFALL\] renewed 0 of 3' "$CASE_LOG"
check "12f. it is not in the success record and the next daily run retries" test ! -e "$CASE_STATE/results.log" -a -e "$CASE_STATE/retry"
run_case 14 2026-12-11
check "12g. the same day sends one alert across repeated runs" \
  bash -c 'test "$(grep -c "RENEWAL_SHORTFALL" "$1")" -eq 1' _ "$CASE_NOTIFY"

setup_case hidden "RESULT: active 9, hidden 2, renew offered 0, renewed 0, posted none, edited Game Night, mismatches none, top Porch Decor (29), real photos 0"
run_case 14 2026-12-12
hidden_rc=$?
check "12h. hidden listings fail on an ordinary off-cycle day too: exit nonzero, LISTINGS_HIDDEN, one alert" \
  bash -c 'test "$1" -ne 0 && grep -q "NAMED STOP \[LISTINGS_HIDDEN\] 2 of 9" "$2" && test "$(grep -c LISTINGS_HIDDEN "$3")" -eq 1' _ "$hidden_rc" "$CASE_LOG" "$CASE_NOTIFY"

for bad in "RESULT: active 2, hidden 0, renew offered 0, renewed 0, posted none, edited none" \
           "RESULT: active 9, hidden 0, renew offered 1, renewed 2, posted none, edited none" \
           "RESULT: active 9, hidden 0, renew offered 0, posted none, edited none"; do
  setup_case unverified "$bad, mismatches none, top x (1), real photos 0"
  run_case 14 2026-12-11
  bad_rc=$?
  check "12i. uncounted or impossible counts never pass ($bad)" \
    bash -c 'test "$1" -ne 0 && grep -q "NAMED STOP \[INVENTORY_UNVERIFIED\]" "$2" && test ! -e "$3"' _ "$bad_rc" "$CASE_LOG" "$CASE_STATE/results.log"
done

echo "=== 13. An off-cycle day with no triggers makes no model call ==="
setup_case idle ""
rm "$CASE_STATE/retry"
run_case 14 2026-12-12
idle_rc=$?
check "13a. idle exits zero and identifies the absent triggers" \
  bash -c 'test "$1" -eq 0 && grep -q "nothing due:.*weekly.*site change.*retry" "$2"' _ "$idle_rc" "$CASE_LOG"
check "13b. no model run or alert on a skipped day" test ! -s "$CASE_CALLS" -a ! -s "$CASE_NOTIFY"

for turn in 2027-12-16 2027-03-01; do
  setup_case "season-$turn" "RESULT: active 9, hidden 0, renew offered 0, renewed 0, posted none, edited Porch Decor, mismatches none, top none (0), real photos 0"
  rm "$CASE_STATE/retry"
  run_case 14 "$turn"
  check "13c. the porch season turn on $turn wakes the job by itself" test -s "$CASE_CALLS"
done

echo "=== 14. An off-cycle maintenance day may renew nothing ==="
setup_case offcycle "RESULT: active 9, hidden 0, renew offered 0, renewed 0, posted none, edited Game Night, mismatches none, top Game Night (12), real photos 0"
run_case 14 2026-12-12
off_rc=$?
check "14a. a site-change or retry day with renewed 0 completes (exit 0, no INVENTORY_UNVERIFIED)" \
  bash -c 'test "$1" -eq 0 && ! grep -q INVENTORY_UNVERIFIED "$2"' _ "$off_rc" "$CASE_LOG"
check "14b. no renewal alert on an off-cycle day" test ! -s "$CASE_NOTIFY"

echo "=== 15. A confirmed weekly renewal records success and writes nothing to the retired site setting ==="
setup_case mark "RESULT: active 9, hidden 0, renew offered 2, renewed 2, posted none, edited none, mismatches none, top Game Night (12), real photos 0"
cat > "$STUBS/node" <<'STUB'
#!/bin/bash
[ -z "${TEST_NODE_LOG:-}" ] || printf '%s\n' "$*" >> "$TEST_NODE_LOG"
exit 1
STUB
TEST_NODE_LOG="$CASE_HOME/node.log" run_case 14 2026-12-11
mark_rc=$?
check "15. a confirmed renewal exits 0, is recorded, and makes no D1 call or warning" \
  bash -c 'test "$1" -eq 0 && grep -q "renewed 2" "$2" && ! grep -qE "d1 execute|marketplace_renew_sent" "$3" && ! grep -q RENEW_MARK_NOT_SAVED "$4"' _ "$mark_rc" "$CASE_STATE/results.log" "$CASE_HOME/node.log" "$CASE_LOG"

echo "=== 18. Porch break: the porch listing's Renew left unused is on purpose, inside the break only and only that one ==="
porch_case() {   # <name> <date> <renewed> <left> ; sets porch_rc
  setup_case "porch-$1" "RESULT: active 9, hidden 0, renew offered 9, renewed $3, left for porch break $4, posted none, edited none, mismatches none, top Porch Decor (23), real photos 0"
  run_case 14 "$2"
  porch_rc=$?
}
porch_passes() { test "$porch_rc" -eq 0 && test -s "$CASE_STATE/results.log" && ! test -e "$CASE_STATE/retry"; }
porch_stops() { test "$porch_rc" -ne 0 && grep -q "NAMED STOP \[$1\]" "$CASE_LOG" && test ! -e "$CASE_STATE/results.log" && test -e "$CASE_STATE/retry"; }
for day in 2026-12-16 2026-12-25 2027-01-01 2027-02-28 2028-02-29 2027-12-31; do
  porch_case "in-$day" "$day" 8 1
  check "18a. $day, in the break: 8 renewed and the porch listing left is OK" porch_passes
done
for day in 2026-12-15 2027-03-01 2027-03-05 2027-11-19; do
  porch_case "out-$day" "$day" 8 1
  check "18b. $day, outside the break: the same line is a shortfall" porch_stops RENEWAL_SHORTFALL
done
porch_case two 2026-12-25 7 2
check "18c. 2 of 9 left in the break is a shortfall: only the one porch listing may be left" porch_stops RENEWAL_SHORTFALL
porch_case short 2026-12-25 7 1
check "18d. 1 porch listing left and 1 more not renewed is a shortfall" porch_stops RENEWAL_SHORTFALL
porch_case unsaid 2026-12-25 8 0
check "18e. in the break, a listing not renewed and not counted as left is a shortfall" porch_stops RENEWAL_SHORTFALL
porch_case sum 2026-12-25 9 1
check "18f. renewed plus left over the number offered does not add up" porch_stops INVENTORY_UNVERIFIED

echo "=== 16. The line the job description tells the model to write is the line the runner accepts ==="
doc_line=$(grep -E '^RESULT: ' "$PROMPT_DOC" | head -1 | sed -e 's/active <[^>]*>/active 9/' -e 's/<[^>]*count[^>]*>/0/g')
check "16a. the job description has one RESULT contract line with active, hidden, renew offered, renewed, left for porch break" \
  bash -c 'printf "%s" "$1" | grep -q "^RESULT: active 9, hidden 0, renew offered 0, renewed 0, left for porch break 0, "' _ "$doc_line"
setup_case contract "$doc_line"
run_case 14 2026-12-11
contract_rc=$?
check "16b. that line, filled in, is accepted (exit 0, recorded)" \
  bash -c 'test "$1" -eq 0 && test -s "$2"' _ "$contract_rc" "$CASE_STATE/results.log"
check "16c. the old NO_RENEWAL_AVAILABLE contract is gone from the job description" \
  bash -c '! grep -q NO_RENEWAL_AVAILABLE "$1"' _ "$PROMPT_DOC"

echo "=== 17. The run record: what this run owed and did, sent by the same sender as every other Mac job ==="
# $1 = the exit the record must carry, then every OWED / OUTPUT / NOTHING OWED line the sender must read, in order
recorded() {
  local rc="$1"; shift
  [ "$(cat "$CASE_HOME/record.args" 2>/dev/null)" = "com.seq.boss-fb-renew $rc" ] &&
    [ "$(grep -E '^(OWED|OUTPUT|NOTHING OWED) ' "$CASE_HOME/record.piece")" = "$(printf '%s\n' "$@")" ]
}
# the node stub above refuses everything, the record sender too: only the sender runs for real
REAL_NODE=$(command -v node)
check "17. the runner has a node to run the sender with" test -x "$REAL_NODE"
cat > "$STUBS/node" <<STUB
#!/bin/bash
[ "\$1" = "\$MAC_RUN_SENDER" ] && exec "$REAL_NODE" "\$@"
exit 1
STUB
TEST_LAUNCHD=1
setup_case record-idle ""
rm "$CASE_STATE/retry"
run_case 14 2026-12-12
check "17a. a day with nothing due says so, exit 0" recorded 0 "NOTHING OWED because no weekly renewal, site change, retry or season turn is due"
setup_case record-ok "$(printf '%s\n%s\n' 'OWED 9 things the model wrote' 'RESULT: active 9, hidden 0, renew offered 1, renewed 1, posted none, edited none, mismatches none, top Game Night (12), real photos 0')"
run_case 14
check "17b. a confirmed run owes 1 and did 1, and nothing the model wrote is read" recorded 0 "OWED 1 Marketplace listing checks" "OUTPUT 1 Marketplace listing checks confirmed"
setup_case record-short "RESULT: active 9, hidden 0, renew offered 3, renewed 0, posted none, edited none, mismatches none, top Porch Decor (29), real photos 0"
run_case 14 2026-12-11
check "17c. a shortfall owes 1 and did 0, exit 1" recorded 1 "OWED 1 Marketplace listing checks" "OUTPUT 0 Marketplace listing checks confirmed"
check "17d. the piece the sender reads names why" grep -q "NAMED STOP \[RENEWAL_SHORTFALL\]" "$CASE_HOME/record.piece"
TEST_LAUNCHD=""
setup_case record-hand "RESULT: active 9, hidden 0, renew offered 1, renewed 1, posted none, edited none, mismatches none, top Game Night (12), real photos 0"
run_case 14
check "17e. a hand run sends no record" test -s "$CASE_STATE/results.log" -a ! -e "$CASE_HOME/record.args"

echo "$asserts assertions, $failed failed"
[ "$asserts" -gt 0 ] || { echo "NAMED STOP [NO_ASSERTIONS] the test examined nothing"; exit 3; }
[ "$failed" -eq 0 ]

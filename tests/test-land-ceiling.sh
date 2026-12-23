#!/bin/bash
# shellcheck disable=SC2329  # the stubs are called by the block eval'd below
# How long land waits on a run, and when it may cancel one (23 Dec 2026: two healthy deploys were cancelled, one
# still waiting for a GitHub machine and one mid-build). Drives land's own functions against a stub `gh` whose
# answers go through the real jq, on a fake clock that only `sleep` moves. No network.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
LAND="${LAND_UNDER_TEST:-$HERE/../land}"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
export STATE="$W"
eval "$(sed -n '/^# --- run_conclusion begin/,/^# --- run_conclusion end/p' "$LAND")"
eval "$(sed -n '/^last_duration() {/,/^}/p' "$LAND")"
for f in run_ceiling run_last_step wait_run_bounded last_duration; do
  type "$f" >/dev/null 2>&1 || { echo "FAIL: land has no $f"; exit 1; }
done
fails=0; passes=0
ok() { echo "  ok   $1"; passes=$((passes+1)); }
bad() { echo "  FAIL $1"; fails=$((fails+1)); }

T0=1798000000
now() { cat "$W/clock"; }
iso() { jq -rn --argjson t "$1" '$t | todate'; }
date() { if [ "${1:-}" = "+%s" ]; then now; else command date "$@"; fi; }
sleep() { echo $(( $(now) + $1 )) > "$W/clock"; }
is_rate_limit() { return 1; }
# The run ends (success) END seconds in; jobs_at prints its jobs at that moment.
gh() {
  local q="" prev="" a t; t=$(( $(now) - T0 ))
  for a in "$@"; do case "$prev" in -q|--jq) q="$a" ;; esac; prev="$a"; done
  case "$*" in
    "run cancel"*) touch "$W/cancelled" ;;
    "run list"*) printf '%s' "$RUNS" | jq -r "$q" ;;
    "api repos/{owner}/{repo}/actions/runs/9/jobs"*) echo "$t" >> "$W/job-reads"; jobs_at "$t" | jq -r "$q" ;;
    "api repos/{owner}/{repo}/actions/runs/9 "*) if [ "$t" -ge "$END" ]; then echo '{"conclusion":"success"}'; else echo '{"conclusion":null}'; fi | jq -r "$q" ;;
    *) echo "unexpected gh $*" >&2; return 1 ;;
  esac
}
step_job() { # $1 when its running step began, seconds in
  printf '{"jobs":[{"status":"in_progress","steps":[{"started_at":"%s","completed_at":"%s"},{"started_at":"%s","completed_at":null},{"started_at":null,"completed_at":null}]}]}' \
    "$(iso "$T0")" "$(iso $((T0 + $1)))" "$(iso $((T0 + $1)))"
}
wait_on() { # $1 ceiling -> OUT, RC, SECS
  rm -f "$W/cancelled" "$W/job-reads"; echo "$T0" > "$W/clock"
  OUT="$(wait_run_bounded 9 "$1" 2>"$W/err")"; RC=$?; SECS=$(( $(now) - T0 ))
}
show() { echo "       out '$OUT' rc $RC after ${SECS}s, cancelled: $([ -e "$W/cancelled" ] && echo yes || echo no); $(cat "$W/err")"; }
finished() { [ "$OUT" = success ] && [ "$RC" -eq 0 ] && [ ! -e "$W/cancelled" ]; }
runs() { # seconds each successful run took
  local s o=""; for s in "$@"; do o="$o${o:+,}{\"createdAt\":\"$(iso "$T0")\",\"updatedAt\":\"$(iso $((T0 + s)))\"}"; done; RUNS="[$o]"
}

echo "=== 1. the ceiling ==="
echo "$T0" > "$W/clock"
runs 219 70 63 72 57 # boss-os deploy.yml before the cancelled run
[ "$(run_ceiling deploy.yml)" = 600 ] && ok "quick deploys: 10 minutes, not 5" || bad "floor: $(run_ceiling deploy.yml)"
runs 360 1080 400 420 380
[ "$(run_ceiling deploy.yml)" = 1620 ] && ok "one quick last run: half again the slowest of the last 5 (27 min)" || bad "slowest of 5: $(run_ceiling deploy.yml)"

echo "=== 2. still waiting for a GitHub machine (boss-os 51260335594) ==="
END=1500; jobs_at() { echo '{"jobs":[{"status":"queued","started_at":"2026-12-23T05:53:07Z","steps":[]}]}'; }
wait_on 600
if finished && grep -q "waiting for a GitHub machine: not cancelled" "$W/err"; then ok "waited on to its success, never cancelled, and says why"; else bad "a queued run"; show; fi
[ "$(grep -c "not cancelled" "$W/err")" = 1 ] && ok "said once, not every minute" || { bad "said more than once"; show; }

echo "=== 3. mid-build after a long wait for a machine (westpeek-live 51261395301) ==="
END=1100; jobs_at() { step_job 559; }
wait_on 600
if finished && grep -q "still working through its steps" "$W/err"; then ok "a build step 1 minute old at the ceiling is waited on"; else bad "a run mid-build"; show; fi

echo "=== 4. steps that keep moving, far past the ceiling ==="
END=4000; jobs_at() { step_job $(( $1 / 500 * 500 )); }
wait_on 600
if finished; then ok "a new step every 8 minutes: never cancelled"; else bad "a moving run"; show; fi

echo "=== 5. its steps cannot be read ==="
END=1500; jobs_at() { echo "HTTP 502" >&2; }
wait_on 600
if finished && grep -q "steps could not be read" "$W/err"; then ok "unreadable is not hung: never cancelled"; else bad "unreadable steps"; show; fi

echo "=== 6. a real hang is still cancelled ==="
END=999999; jobs_at() { step_job 120; }
wait_on 600
if [ "$OUT" = cancelled-at-ceiling ] && [ "$RC" -eq 1 ] && [ -e "$W/cancelled" ] && [ "$SECS" -eq 720 ]; then ok "one step stuck for a whole ceiling: cancelled at 12 min"; else bad "a hung run"; show; fi

echo "=== 7. a machine never comes ==="
END=999999; jobs_at() { echo '{"jobs":[]}'; }
wait_on 600
if [ "$OUT" = still-running ] && [ "$RC" -eq 1 ] && [ ! -e "$W/cancelled" ] && [ "$SECS" -eq "$MAIN_RUN_MAX_SECS" ]; then ok "land stops at 3 hours and leaves the run alone"; else bad "an endless queue"; show; fi

echo "=== 8. a run inside its ceiling costs no extra reads ==="
END=300; wait_on 600
if finished && [ ! -e "$W/job-reads" ]; then ok "steps are read only past the ceiling"; else bad "extra reads"; show; fi

[ "$fails" -eq 0 ] && [ "$passes" -eq 10 ] && echo "PASS test-land-ceiling ($passes)" || { echo "FAIL test-land-ceiling: $fails failed, $passes of 10 passed"; exit 1; }

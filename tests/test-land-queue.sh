#!/bin/bash
# shellcheck disable=SC2034,SC2329  # workflow vars and last_duration are used by the queue block eval'd below
export QUALITY_GATES_FROM=9999 # the asked-for and buyer-read checks have their own tests (quality-gates.mjs --self-test, test-quality-gates.sh)
# The merge queue (land's `queue` block): a post-merge run in flight on main is waited for before
# merging, and a land within 30 minutes of another prints the batch warning. Drives the block
# verbatim against a stub `gh`; no network.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
LAND="${LAND_UNDER_TEST:-$HERE/../land}"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
mkdir -p "$W/bin"
cat > "$W/bin/gh" <<'SH'
#!/bin/bash
case "$*" in
  "run list --workflow e2e --branch main --status in_progress"*) [ -f "$STATE/done" ] && echo "" || printf '901\te2e\t%s\n' abcdef1234567 ;;
  "run list"*) echo "" ;;
  "api repos/{owner}/{repo}/actions/runs/901"*) n=$(cat "$STATE/views" 2>/dev/null || echo 0); n=$((n+1)); echo $n > "$STATE/views"
                   if [ "$n" -ge 3 ]; then touch "$STATE/done"; echo success; else echo ""; fi ;;
  "pr list"*) echo "${RECENT_OUT:-}" ;;
  *) echo "" ;;
esac
SH
printf '#!/bin/bash\necho "$1" >> "$STATE/sleeps"\n' > "$W/bin/sleep"; chmod +x "$W/bin/"*
export PATH="$W/bin:$PATH" STATE="$W"
eval "$(sed -n '/^# --- run_conclusion begin/,/^# --- run_conclusion end/p;/^# --- queue begin/,/^# --- queue end/p' "$LAND")"
type queue_wait >/dev/null 2>&1 || { echo "FAIL: no queue block in land"; exit 1; }
last_duration() { echo 600; }
fail=0
E2E_WF="e2e"; DEPLOY_WF=""; PROMOTE_WF="deploy.yml"
out="$(queue_wait)"; rc=$?
{ [ $rc -eq 0 ] && grep -q "e2e run 901 on main abcdef1 is still running" <<<"$out" && grep -q "finished: success" <<<"$out"; } || { echo "FAIL: in-flight run not waited for: $out"; fail=1; }
[ "$(cat "$W/views")" -ge 3 ] || { echo "FAIL: merged before the run finished"; fail=1; }
# 22 Nov 2026 hostile review F1: one read per poll, a minute apart (it was two run views every 20 s,
# ~700 REST per e2e wait). 3 reads = 2 pending + 1 done, so 2 sleeps, each 60 s.
[ "$(cat "$W/views")" -eq 3 ] && [ "$(sort -u "$W/sleeps" | paste -sd, -)" = 60 ] && [ "$(wc -l < "$W/sleeps" | tr -d ' ')" -eq 2 ] \
  || { echo "FAIL: the wait is not one read per 60 s poll: $(cat "$W/views") reads, sleeps $(paste -sd, - < "$W/sleeps")"; fail=1; }
# no post-merge workflow on the route: nothing to wait for
E2E_WF=""; DEPLOY_WF=""; rm -f "$W/views" "$W/done"
[ -z "$(queue_workflows)" ] || { echo "FAIL: a route with no e2e/deploy workflow still queues"; fail=1; }
# ceiling: a run that never finishes is a named stop, never a cancel
E2E_WF="e2e"; last_duration() { echo 1; }
cat > "$W/bin/date" <<'SH'
#!/bin/bash
if [ "$1" = "+%s" ]; then n=$(cat "$STATE/clock" 2>/dev/null || echo 1000); echo $((n+400)) > "$STATE/clock"; echo $n; else /bin/date "$@"; fi
SH
chmod +x "$W/bin/date"
cat > "$W/bin/gh" <<'SH'
#!/bin/bash
case "$*" in "run list --workflow e2e --branch main --status in_progress"*) printf '902\te2e\t%s\n' 1234567abcdef ;; "run cancel"*) touch "$STATE/cancelled" ;; *) echo "" ;; esac
SH
chmod +x "$W/bin/gh"
out="$(queue_wait)"; rc=$?
{ [ $rc -eq 1 ] && grep -q "QUEUE_RUN_PAST_CEILING" <<<"$out" && [ ! -f "$W/cancelled" ]; } || { echo "FAIL: ceiling not a named stop (rc $rc): $out"; fail=1; }
rm -f "$W/bin/date"
# A REFUSED READ IS NOT "STILL RUNNING": land's own rate helpers (gates block) and a rate_wait that records each wait
eval "$(sed -n '/^# --- gates begin/,/^# --- gates end/p' "$LAND")"
rate_wait() { is_rate_limit "$1" || return 1; echo x >> "$W/rate-waits"; return 0; }
waits() { cat "$W/rate-waits" 2>/dev/null | grep -c .; }
cat > "$W/bin/gh" <<'SH'
#!/bin/bash
refuse() { echo "HTTP 403: API rate limit exceeded for installation ID 1." >&2; exit 1; }
case "$*" in
  "api rate_limit"*) echo $(( $(/bin/date +%s) + 600 )) ;;
  "run list --workflow e2e --branch main --status in_progress"*) [ -f "$STATE/list-403" ] && refuse; [ -f "$STATE/finished" ] && exit 0; printf '903\te2e\t%s\n' abcdef1234567 ;;
  "run list"*) echo "" ;;
  "api repos/{owner}/{repo}/actions/runs/903"*) n=$(cat "$STATE/v403" 2>/dev/null || echo 0); [ "$n" -gt 0 ] && { echo $((n-1)) > "$STATE/v403"; refuse; }
                   if [ -f "$STATE/view-done" ]; then touch "$STATE/finished"; echo success; else touch "$STATE/view-done"; echo ""; fi ;;
  *) echo "" ;;
esac
SH
chmod +x "$W/bin/gh"
cat > "$W/bin/date" <<'SH'
#!/bin/bash
if [ "$1" = "+%s" ]; then n=$(cat "$STATE/clock" 2>/dev/null || echo 1000); echo $((n+100)) > "$STATE/clock"; echo $n; else /bin/date "$@"; fi
SH
chmod +x "$W/bin/date"; last_duration() { echo 600; }
# the run view refused every time: one wait for the reset, one more ask, then rc 75 naming the reset, never a blind wait
rm -f "$W/rate-waits" "$W/view-done" "$W/clock" "$W/finished"; echo 99 > "$W/v403"
out="$(queue_wait 2>&1)"; rc=$?
{ [ $rc -eq 75 ] && grep -q "NAMED STOP \[QUEUE_UNREADABLE\]" <<<"$out" && grep -q "allowance resets at" <<<"$out" && [ "$(waits)" -eq 1 ]; } \
  || { echo "FAIL: a refused run view was read as still running (rc $rc, $(waits) waits): $out"; fail=1; }
# refused once: waits for the reset, asks again, and the queue goes on to the run's real end
rm -f "$W/rate-waits" "$W/view-done" "$W/clock" "$W/finished"; echo 1 > "$W/v403"
out="$(queue_wait 2>&1)"; rc=$?
{ [ $rc -eq 0 ] && grep -q "finished: success" <<<"$out" && [ "$(waits)" -eq 1 ]; } || { echo "FAIL: one refusal then an answer did not carry on (rc $rc): $out"; fail=1; }
# the run list refused: unknown, never "nothing in flight"
rm -f "$W/rate-waits" "$W/view-done" "$W/clock" "$W/finished" "$W/v403"; touch "$W/list-403"
out="$(queue_wait 2>&1)"; rc=$?
{ [ $rc -eq 75 ] && grep -q "QUEUE_UNREADABLE" <<<"$out"; } || { echo "FAIL: a refused run list read as nothing in flight (rc $rc): $out"; fail=1; }
# a 5xx is no rate limit: no wait, rc 75 at once
rm -f "$W/list-403" "$W/rate-waits"
printf '#!/bin/bash\necho "HTTP 502: Bad Gateway" >&2; exit 1\n' > "$W/bin/gh"
out="$(queue_wait 2>&1)"; rc=$?
{ [ $rc -eq 75 ] && [ ! -e "$W/rate-waits" ] && ! grep -q "resets at" <<<"$out"; } || { echo "FAIL: a 502 in the queue was not could-not-verify (rc $rc): $out"; fail=1; }
rm -f "$W/bin/date"
# wait_run_bounded (e2e, deploy, promote waits): a refused read stops at once, rc 75, and never cancels
# a run it could not see. (Before 22 Nov 2026 the read swallowed errors: "still running" to the ceiling, then a cancel.)
cat > "$W/bin/gh" <<'SH'
#!/bin/bash
case "$*" in "run cancel"*) touch "$STATE/cancelled" ;; *) echo "HTTP 502: Bad Gateway" >&2; exit 1 ;; esac
SH
chmod +x "$W/bin/gh"; rm -f "$W/cancelled" "$W/rate-waits" "$W/clock"
cat > "$W/bin/date" <<'SH'
#!/bin/bash
if [ "$1" = "+%s" ]; then n=$(cat "$STATE/clock" 2>/dev/null || echo 1000); echo $((n+400)) > "$STATE/clock"; echo $n; else /bin/date "$@"; fi
SH
chmod +x "$W/bin/date"
out="$(wait_run_bounded 904 600 2>"$W/err")"; rc=$?
{ [ $rc -eq 75 ] && [ "$out" = unreadable ] && [ ! -e "$W/cancelled" ] && grep -q "NAMED STOP \[RUN_UNREADABLE\] .*the result of run 904 is unknown" "$W/err"; } \
  || { echo "FAIL: wait_run_bounded read a refused run as still running (rc $rc, out '$out', cancelled: $([ -e "$W/cancelled" ] && echo yes || echo no)): $(cat "$W/err")"; fail=1; }
rm -f "$W/bin/date"
# recent lands
cat > "$W/bin/gh" <<'SH'
#!/bin/bash
echo "${RECENT_OUT:-}"
SH
chmod +x "$W/bin/gh"
export RECENT_OUT="#429" ; [ "$(recent_lands 431)" = "#429" ] || { echo "FAIL: recent land not reported"; fail=1; }
RECENT_OUT="" ; [ -z "$(recent_lands 431)" ] || { echo "FAIL: warning with no recent land"; fail=1; }
# A LONG RUN IS NOT AN UNANSWERED ONE (13 Dec 2026): a clock that moves 10 min per read, a run that answers "in_progress".
cat > "$W/bin/gh" <<'SH'
#!/bin/bash
[ -e "$STATE/mute" ] && exit 1
case "$*" in
  *"actions/runs/903 --jq .status"*) echo in_progress ;;
  *"actions/runs/903 --jq .conclusion"*) n=$(( $(cat "$STATE/reads" 2>/dev/null || echo 0) + 1 )); echo $n > "$STATE/reads"
    if [ "$n" -ge "$(cat "$STATE/ends-at")" ]; then echo success; else cat "$STATE/old" 2>/dev/null; fi ;;
esac
SH
cat > "$W/bin/date" <<'SH'
#!/bin/bash
if [ "$1" = "+%s" ]; then n=$(( $(cat "$STATE/clock2" 2>/dev/null || echo 1000) + 600 )); echo $n > "$STATE/clock2"; echo $n; else /bin/date "$@"; fi
SH
chmod +x "$W/bin/gh" "$W/bin/date"
main_run() { # <read it ends at> [past] -> $CONC and $W/mainrun
  rm -f "$W/reads" "$W/clock2"; echo "$1" > "$W/ends-at"; CONC="not set"; wait_main_run 903 "${2:-}" > "$W/mainrun" 2>&1
}
LAND_WAIT_SHEET="$W/tasks/land-wait.md"
REMOTE_URL=https://github.com/seq23/seq-bin.git
main_run 4
[ "$CONC" = success ] && [ ! -e "$LAND_WAIT_SHEET" ] || { echo "FAIL: a short wait recorded an outcome"; fail=1; }
main_run 10; { [ "$CONC" = success ] && grep -q "a long run, not a lost one" "$W/mainrun"; } || { echo "FAIL: a run of 90+ min was not waited for: '$CONC' $(cat "$W/mainrun")"; fail=1; }
{ [ "$(grep -c '^OUTCOME-SEEN ' "$LAND_WAIT_SHEET")" = 1 ] &&
  grep -Eq '^OUTCOME-SEEN [^ ]+Z seq23/seq-bin run 903 in_progress after [0-9]+ min: waited on$' "$LAND_WAIT_SHEET" &&
  grep -Eq '^run 903 ended success after [0-9]+ min$' "$LAND_WAIT_SHEET"; } ||
  { echo "FAIL: the long wait did not record its outcome and conclusion"; fail=1; }
main_run 999; [ "$CONC" = still-running ] || { echo "FAIL: a run that never ends is not said to be running: '$CONC'"; fail=1; }
[ "$(cat "$W/reads")" -lt 30 ] || { echo "FAIL: the long wait has no end"; fail=1; }
grep -qx 'run 903 still-running at the ceiling' "$LAND_WAIT_SHEET" || { echo "FAIL: the ceiling was not recorded"; fail=1; }
LAND_WAIT_SHEET="$W/tasks"
main_run 10
[ "$CONC" = success ] || { echo "FAIL: an unwritable sheet changed the result"; fail=1; }
echo cancelled > "$W/old"; main_run 4 cancelled; [ "$CONC" = success ] || { echo "FAIL: a re-run's old conclusion was read as its result: '$CONC'"; fail=1; }
main_run 4; [ "$CONC" = cancelled ] || { echo "FAIL: a cancelled run was waited past: '$CONC'"; fail=1; }
# NOT A GITHUB WORD IS NOT AN ANSWER (23 Dec 2026, #323): the read once returned ~/bin/gh's own bookkeeping lines; land read
# them as "main is <garbage>", red, on a queued run. The wait goes on past it, and never ends on it.
printf '1798045235 1\n1798045236 5168 miss api repos/{owner}/{repo}/actions/runs/903\n' > "$W/old"
main_run 4; [ "$CONC" = success ] || { echo "FAIL: a garbage answer ended the wait as a conclusion: '$CONC'"; fail=1; }
main_run 999; { [ "$CONC" = still-running ] && ! grep -q 'miss api' "$W/mainrun"; } || { echo "FAIL: a run answering garbage forever was not left as still-running: '$CONC'"; fail=1; }
for word in queued in_progress completed waiting pending requested "yes" "SUCCESS" "success failure"; do
  printf '%s\n' "$word" > "$W/old"; main_run 4
  [ "$CONC" = success ] || { echo "FAIL: '$word' was read as a conclusion: '$CONC'"; fail=1; }
done
for word in success failure cancelled skipped timed_out neutral action_required stale startup_failure; do
  known_conclusion "$word" || { echo "FAIL: GitHub's own conclusion '$word' is not known"; fail=1; }
done
for word in "" queued in_progress completed "1798045235 1" "main is red"; do
  ! known_conclusion "$word" || { echo "FAIL: '$word' counted as a conclusion"; fail=1; }
done
# the bounded wait (deploy and e2e runs) and the queue wait ignore garbage the same way
cat > "$W/bin/gh" <<'SH'
#!/bin/bash
n=$(( $(cat "$STATE/reads2" 2>/dev/null || echo 0) + 1 )); echo $n > "$STATE/reads2"
if [ "$n" -ge 3 ]; then echo failure; else printf '1798045235 1\n'; fi
SH
chmod +x "$W/bin/gh"; rm -f "$W/reads2"
out="$(wait_run_bounded 904 100000)"; { [ "$out" = failure ] && [ "$(cat "$W/reads2")" -eq 3 ]; } || { echo "FAIL: wait_run_bounded ended on garbage: '$out'"; fail=1; }
rm -f "$W/reads2"; E2E_WF="e2e"; last_duration() { echo 600; }
cat > "$W/bin/gh" <<'SH'
#!/bin/bash
case "$*" in
  "run list"*) if [ "$(cat "$STATE/reads2" 2>/dev/null || echo 0)" -lt 3 ]; then printf '905\te2e\tabcdef1234567\n'; fi ;;
  *) n=$(( $(cat "$STATE/reads2" 2>/dev/null || echo 0) + 1 )); echo $n > "$STATE/reads2"
     if [ "$n" -ge 3 ]; then echo success; else echo "1798045236 5168 miss"; fi ;;
esac
SH
chmod +x "$W/bin/gh"
cp "$W/bin/date" "$W/date.fast"; printf '#!/bin/bash\nif [ "$1" = "+%%s" ]; then echo 1000; else /bin/date "$@"; fi\n' > "$W/bin/date"   # a frozen clock: the ceiling is not the subject here
out="$(queue_wait)"; { grep -q 'finished: success' <<<"$out" && ! grep -q 'finished: 1798' <<<"$out" && [ "$(cat "$W/reads2")" -eq 3 ]; } || { echo "FAIL: the queue wait ended on garbage: $out"; fail=1; }
cp "$W/date.fast" "$W/bin/date"
rm -f "$W/old" "$W/reads2"
cat > "$W/bin/gh" <<'SH'
#!/bin/bash
[ -e "$STATE/mute" ] && exit 1
case "$*" in
  *"actions/runs/903 --jq .status"*) echo in_progress ;;
  *"actions/runs/903 --jq .conclusion"*) n=$(( $(cat "$STATE/reads" 2>/dev/null || echo 0) + 1 )); echo $n > "$STATE/reads"
    if [ "$n" -ge "$(cat "$STATE/ends-at")" ]; then echo success; else cat "$STATE/old" 2>/dev/null; fi ;;
esac
SH
chmod +x "$W/bin/gh"
touch "$W/mute"; main_run 4; [ -z "$CONC" ] || { echo "FAIL: GitHub silent is not unreadable: '$CONC'"; fail=1; }
rm -f "$W/mute" "$W/bin/date"
[ $fail -eq 0 ] && echo "test-land-queue: ok"
exit $fail

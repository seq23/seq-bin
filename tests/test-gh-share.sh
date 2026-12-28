#!/bin/bash
# ~/bin/gh, the shared GitHub allowance (22 Nov 2026: agents polling one by one spent the account's 5,000
# REST calls an hour twice in a morning, and land could not read CI). Each case drives the wrapper in
# front of a fake gh that counts its calls, and fails if the wrapper is removed or broken.
set -uo pipefail
HERE="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
cat > "$T/fake-gh" <<'EOF'
#!/bin/bash
echo "$*" >> "$FAKE_LOG"
if [ "$1 $2" = "api rate_limit" ]; then [ -n "${FAKE_RL_FAIL:-}" ] && exit 1; echo "$FAKE_REM $FAKE_RESET ${FAKE_GQL_REM:-4000} ${FAKE_GQL_RESET:-$FAKE_RESET}"; exit 0; fi
body() {
  # a run that finishes on its FAKE_DONE_AT-th look, and checks that stop pending on theirs
  local polls; polls=$(grep -c "^$1 $2" "$FAKE_LOG")
  if [ -n "${FAKE_DONE_AT:-}" ]; then
    case "$1 $2" in
      "run view") case " $* " in *" --exit-status "*) echo "run done"; [ "${FAKE_CONCL:-success}" = success ]; return $? ;; esac ;;
      "api repos/"*"/actions/runs/"*) if [ "$polls" -ge "$FAKE_DONE_AT" ]; then echo "completed ${FAKE_CONCL:-success}"; else echo "in_progress "; fi; return 0 ;;
      "pr checks")
        if [ "$polls" -lt "$FAKE_DONE_AT" ]; then printf 'lint\t%s\t1s\turl\t\nbuild\tpending\t0\turl\t\n' "${FAKE_EARLY:-pass}"; return 8; fi
        printf 'lint\tpass\t1s\turl\t\nbuild\t%s\t2s\turl\t\n' "${FAKE_CONCL:-pass}"; [ "${FAKE_CONCL:-pass}" = pass ]; return $? ;;
    esac
  fi
  # GitHub's runs and workflows lists, with --jq applied the way gh applies it (FAKE_RUNS / FAKE_WORKFLOWS: JSON)
  local a prog="" prev=""; for a in "$@"; do [ "$prev" = --jq ] && prog="$a"; prev="$a"; done
  case "$1 $2" in
    "api repos/"*"/runs?"*) [ -n "${FAKE_RUNS:-}" ] && { jq -r "${prog:-.}" <<<"$FAKE_RUNS"; return; } ;;
    "api repos/"*"/actions/workflows?"*) [ -n "${FAKE_WORKFLOWS:-}" ] && { jq -r "${prog:-.}" <<<"$FAKE_WORKFLOWS"; return; } ;;
  esac
  [ -n "${FAKE_SLOW:-}" ] && [ "$1" = pr ] && [ "$2" = view ] && sleep "$FAKE_SLOW"   # a read in flight
  echo "answer-$(wc -l < "$FAKE_LOG" | tr -d ' ') for $*"
  return "${FAKE_RC:-0}"
}
# `gh api -i` (the wrapper asks every api GET with its headers, for the ETag): GitHub's shape, CRLF
# headers. The ETag is the body's hash (FAKE_ETAG pins it: "nothing changed"); an If-None-Match that
# matches it is a 304 with no body, and gh exits 1 ("unexpected end of JSON input"), as measured.
inm=""; inc=0; prev=""
for a in "$@"; do [ "$a" = -i ] && inc=1; [ "$prev" = -H ] && case "$a" in If-None-Match:*) inm="${a#If-None-Match: }" ;; esac; prev="$a"; done
if [ "$1" = api ] && [ "$inc" = 1 ]; then
  out="$(body "$@")"; rc=$?
  etag="${FAKE_ETAG:-$(printf '%s' "$out" | cksum | cut -d' ' -f1)}"
  if [ "$rc" = 0 ] && [ -n "$inm" ] && [ "$inm" = "W/\"$etag\"" ]; then
    printf 'HTTP/2.0 304 Not Modified\r\nEtag: "%s"\r\n\r\n' "$etag"; echo "unexpected end of JSON input" >&2; exit 1
  fi
  if [ "$rc" = 0 ]; then printf 'HTTP/2.0 200 OK\r\nEtag: W/"%s"\r\nX-Ratelimit-Remaining: 1\r\n\r\n%s\n' "$etag" "$out"
  else printf 'HTTP/2.0 404 Not Found\r\n\r\n%s' "$out"; echo "gh: Not Found (HTTP 404)" >&2; fi
  exit "$rc"
fi
body "$@"
EOF
chmod +x "$T/fake-gh"
export GH_SHARE_REAL="$T/fake-gh" FAKE_LOG="$T/calls" FAKE_REM=4000 FAKE_RESET=$(( $(date +%s) + 600 ))
pass=0
fail() { echo "FAIL: $*"; exit 1; }
# Every case prints a line when it starts, and a case still running after CASE_MAX_SECS (default 180; the whole file
# takes about a minute) is a named FAIL that kills the file and every process under it (23 Dec 2026: one case read
# /dev/stdout on a pipe, hung on Linux and CI said nothing for 14 minutes before the job timeout cancelled it).
CASE_MAX_SECS="${CASE_MAX_SECS:-180}"
MAIN_PID=$$
descendants() { local c; for c in $(pgrep -P "$1" 2>/dev/null); do descendants "$c"; echo "$c"; done; }
case_start() { echo "case $1"; echo "$1 $(date +%s)" > "$T/case.now"; }
( while sleep 5; do
    read -r n t < "$T/case.now" 2>/dev/null || continue
    if [ $(( $(date +%s) - t )) -gt "$CASE_MAX_SECS" ]; then
      echo "FAIL: case $n still running after ${CASE_MAX_SECS}s (hung): stopped it and everything under it"
      # Everything under the file is listed first, and this watchdog leaves itself out: it is one of them, and
      # killing itself before the file left the file running after its FAIL (28 Dec 2026, seen on Linux).
      self="$(exec sh -c 'echo "$PPID"')"
      doomed="$(descendants "$MAIN_PID" | grep -vx "$self")"
      # shellcheck disable=SC2086 # one pid per word is the point
      kill -KILL "$MAIN_PID" $doomed 2>/dev/null; exit 0
    fi
  done ) &
WATCHDOG=$!
trap 'pkill -P "$WATCHDOG" 2>/dev/null; kill "$WATCHDOG" 2>/dev/null; rm -rf "$T"' EXIT
fresh() { rm -rf "$T/share" "$T/calls"; touch "$T/calls"; export GH_SHARE_DIR="$T/share"; unset GH_SHARE_WATCH_SECS FAKE_DONE_AT FAKE_CONCL FAKE_EARLY FAKE_RL_FAIL GH_SHARE_TTL GH_SHARE_FLOOR GH_SHARE_MAX_WAIT GH_SHARE_PER_CALLER GH_SHARE_UNTIL GH_SHARE_SWEEP_EVERY FAKE_RC FAKE_GQL_REM FAKE_GQL_RESET FAKE_SLOW FAKE_ETAG FAKE_RUNS FAKE_WORKFLOWS; export FAKE_REM=4000 FAKE_RESET=$(( $(date +%s) + 600 )); }
real_calls() { grep -vc '^api rate_limit' "$T/calls"; }
GH_UNDER_TEST="${GH_SHARE_UNDER_TEST:-$HERE/gh}"
gh() { "$GH_UNDER_TEST" "$@" </dev/null; }

case_start 1
# 1. ten agents asking the same thing inside the TTL cost GitHub one call
fresh
first="$(gh run view 123 --json conclusion)"; for _ in 1 2 3 4 5 6 7 8 9; do again="$(gh run view 123 --json conclusion)"; done
[ "$(real_calls)" = 1 ] || fail "10 identical reads made $(real_calls) GitHub calls, want 1"
[ "$first" = "$again" ] || fail "a cached read answered differently: '$first' vs '$again'"
pass=$((pass + 1))

case_start 2
# 2. never served stale past its TTL: an expired answer is fetched again, and a failed fetch is returned
fresh; export GH_SHARE_TTL=1
gh pr checks 7 >/dev/null; sleep 2
out="$(FAKE_RC=1 gh pr checks 7)"; rc=$?
[ "$rc" = 1 ] || fail "an expired entry with a failed fetch returned rc $rc, want the failure (1)"
grep -q answer-1 <<<"$out" && fail "the old (expired) answer was served after a failed fetch"
out="$(gh pr checks 7)"; grep -q answer-1 <<<"$out" && fail "the failure left the old answer in the cache"
pass=$((pass + 1))

case_start 3
# 3. pending checks (rc 8) are a real answer and are shared; a failed list (rc 1) is not kept
fresh
FAKE_RC=8 gh pr checks 9 >/dev/null; rc1=$?; gh pr checks 9 >/dev/null; rc2=$?
[ "$rc1$rc2" = 88 ] && [ "$(real_calls)" = 1 ] || fail "pending checks not shared with their rc 8 ($rc1/$rc2, $(real_calls) calls)"
FAKE_RC=1 gh pr checks 10 >/dev/null; gh pr checks 10 >/dev/null
[ "$(real_calls)" = 3 ] || fail "a failed answer was cached ($(real_calls) calls, want 3)"
pass=$((pass + 1))

case_start 4
# 4. allowance at the floor: a read waits for the reset in one bounded sleep, then runs
fresh; export FAKE_REM=0 FAKE_RESET=$(( $(date +%s) - 3 ))   # reset is "now" (+5 s margin -> ~2 s wait)
t0=$(date +%s); out="$(gh api repos/x/y/actions/runs 2>"$T/err")"; rc=$?; t1=$(date +%s)
[ "$rc" = 0 ] && grep -q '^answer' <<<"$out" || fail "the held read did not run after the reset (rc $rc)"
[ $((t1 - t0)) -ge 1 ] || fail "the read at 0 allowance did not wait for the reset"
grep -q 'waits' "$T/err" || fail "the wait was not said on stderr"
pass=$((pass + 1))

case_start 5
# 5. a write is never held: a merge at 0 allowance goes straight through
fresh; export FAKE_REM=0 FAKE_RESET=$(( $(date +%s) + 3000 ))
t0=$(date +%s); timeout 10 "$GH_UNDER_TEST" pr merge 5 --squash </dev/null >/dev/null; rc=$?; t1=$(date +%s)
[ "$rc" = 0 ] && [ $((t1 - t0)) -le 1 ] || fail "a merge was held at a spent allowance (rc $rc, $((t1 - t0)) s)"
grep -q '^pr merge 5' "$T/calls" || fail "the merge never reached gh"
gh api -X POST repos/x/y/dispatches -f event_type=go >/dev/null || fail "a dispatch (POST) was held"
pass=$((pass + 1))

case_start 6
# 6. a reset beyond the bounded wait is a named stop, exit 75, never a hang or a fake answer
fresh; export FAKE_REM=0 FAKE_RESET=$(( $(date +%s) + 3000 )) GH_SHARE_MAX_WAIT=60
out="$(timeout 10 "$GH_UNDER_TEST" run list </dev/null 2>"$T/err")"; rc=$?
[ "$rc" = 75 ] && grep -q 'NAMED STOP \[GH_ALLOWANCE_SPENT\]' "$T/err" && [ -z "$out" ] || fail "spent allowance: rc $rc, want 75 + named stop and no answer"
pass=$((pass + 1))

case_start 7
# 7. a watcher polls THROUGH the wrapper (22 Nov 2026: an exec'd watch polled GitHub uncounted): the real gh
#    never sees "run watch" or "--watch", every poll is a logged read, the interval floor holds, and gh's
#    exit codes come back (a failed run with --exit-status, failed checks, --fail-fast on an early fail)
fresh; export GH_SHARE_WATCH_SECS=1 GH_SHARE_TTL=0 FAKE_DONE_AT=3
t0=$(date +%s); perl -e 'alarm 30; exec @ARGV' "$GH_UNDER_TEST" run watch 55 --interval 0 </dev/null >/dev/null; rc=$?; t1=$(date +%s)   # bounded: a watch that never ends is a fail, not a hang
grep -qE 'run watch|--watch|--interval' "$T/calls" && fail "the real gh was handed a watch: $(cat "$T/calls")"
[ "$rc" = 0 ] && [ "$(grep -c '^api repos/{owner}/{repo}/actions/runs/55 ' "$T/calls")" = 3 ] || fail "run watch: rc $rc, $(grep -c '^api repos/{owner}/{repo}/actions/runs/55 ' "$T/calls") polls, want 0 and 3"
grep -q '^run view 55 --json' "$T/calls" && fail "run watch polled with run view --json (2 REST requests) instead of one api GET"
# 3 polls: in_progress, in_progress again (unchanged, so GitHub's free 304), completed; then the summary
[ "$(grep -c ' miss api repos/{owner}/{repo}/actions/runs/55' "$T/share/calls.log")" = 2 ] && [ "$(grep -c ' 304 api repos/{owner}/{repo}/actions/runs/55' "$T/share/calls.log")" = 1 ] && [ "$(grep -c ' miss run view' "$T/share/calls.log")" = 1 ] || fail "run watch polls not each logged as a read: $(cat "$T/share/calls.log")"
[ $((t1 - t0)) -ge 2 ] || fail "--interval 0 was not raised to the floor (3 polls in $((t1 - t0)) s)"
fresh; export GH_SHARE_WATCH_SECS=1 GH_SHARE_TTL=0 FAKE_DONE_AT=2 FAKE_CONCL=failure
gh run watch 56 --exit-status >/dev/null; rc=$?
[ "$rc" = 1 ] || fail "run watch --exit-status on a failed run returned $rc, want 1"
fresh; export GH_SHARE_WATCH_SECS=1 GH_SHARE_TTL=0 FAKE_DONE_AT=3
out="$(gh pr checks 3 --watch --interval 5)"; rc=$?
[ "$rc" = 0 ] && [ "$(grep -c '^pr checks 3$' "$T/calls")" = 3 ] && grep -q 'build.pass' <<<"$out" || fail "pr checks --watch: rc $rc, $(grep -c '^pr checks 3$' "$T/calls") polls: $out"
[ "$(grep -c ' miss pr checks' "$T/share/calls.log")" = 3 ] || fail "pr checks --watch polls not each logged as a read"
fresh; export GH_SHARE_WATCH_SECS=1 GH_SHARE_TTL=0 FAKE_DONE_AT=3 FAKE_CONCL=fail
gh pr checks 4 --watch >/dev/null; rc=$?; [ "$rc" = 1 ] || fail "pr checks --watch on failed checks returned $rc, want 1"
fresh; export GH_SHARE_WATCH_SECS=1 GH_SHARE_TTL=0 FAKE_DONE_AT=5 FAKE_EARLY=fail
gh pr checks 5 --watch --fail-fast >/dev/null; rc=$?
[ "$rc" = 1 ] && [ "$(grep -c '^pr checks 5$' "$T/calls")" = 1 ] || fail "--fail-fast did not stop at the first fail (rc $rc, $(grep -c '^pr checks 5$' "$T/calls") polls)"
fresh; export GH_SHARE_WATCH_SECS=1 FAKE_DONE_AT=9 FAKE_REM=0 FAKE_RESET=$(( $(date +%s) + 3000 )) GH_SHARE_MAX_WAIT=60
timeout 10 "$GH_UNDER_TEST" run watch 57 </dev/null >/dev/null 2>"$T/err"; rc=$?
[ "$rc" = 75 ] && grep -q GH_ALLOWANCE_SPENT "$T/err" && [ "$(real_calls)" = 0 ] || fail "a watch at a spent allowance polled anyway (rc $rc, $(real_calls) calls)"
pass=$((pass + 1))

case_start 8
# 8. one poller cannot take more than its share: over it, it waits (bounded) before GitHub sees it
fresh; export GH_SHARE_PER_CALLER=2 GH_SHARE_TTL=0 GH_SHARE_MAX_WAIT=2
( gh api a >/dev/null; gh api b >/dev/null; gh api c >/dev/null 2>"$T/err" )
grep -q 'its share is 2' "$T/err" || fail "the third read of a 2-call share was not held"
pass=$((pass + 1))

# 8b. the share is REST requests, not gh calls: run view costs 2 (measured), so a 3-request share holds
#     the second run view while three 1-request api reads fit
fresh; export GH_SHARE_PER_CALLER=3 GH_SHARE_TTL=0 GH_SHARE_MAX_WAIT=2
( gh api a >/dev/null; gh api b >/dev/null; gh api c >/dev/null 2>"$T/err" )
! grep -q 'its share is' "$T/err" || fail "three 1-request reads were held by a 3-request share"
fresh; export GH_SHARE_PER_CALLER=3 GH_SHARE_TTL=0 GH_SHARE_MAX_WAIT=2
( gh run view 1 >/dev/null; gh run view 2 >/dev/null 2>"$T/err" )
grep -q 'its share is 3' "$T/err" || fail "two run views (4 requests) passed a 3-request share: the share counts calls, not REST cost"
pass=$((pass + 1))

case_start 9
# 9. fail toward working: no cache dir -> plain pass-through; GH_SHARE_OFF=1 -> plain pass-through
fresh; mkdir -p "$T/ro"; chmod 500 "$T/ro"; export GH_SHARE_DIR="$T/ro/share"
gh run view 1 >/dev/null && gh run view 1 >/dev/null; chmod 700 "$T/ro"
[ "$(real_calls)" = 2 ] || fail "with no cache dir the reads did not pass through ($(real_calls) calls)"
fresh; GH_SHARE_OFF=1 gh run view 1 >/dev/null; GH_SHARE_OFF=1 gh run view 1 >/dev/null
[ "$(real_calls)" = 2 ] || fail "GH_SHARE_OFF=1 still cached"
pass=$((pass + 1))

case_start 10
# 10. every call is logged, so calls per hour are measured
fresh; gh run view 2 >/dev/null; gh run view 2 >/dev/null; gh pr merge 2 >/dev/null
[ "$(awk '{print $3}' "$T/share/calls.log" | sort | paste -sd, -)" = "hit,miss,write" ] || fail "calls.log: $(cat "$T/share/calls.log")"
pass=$((pass + 1))

case_start 11
# 11. a write drops every kept answer: land's "did it merge?" read after the merge reaches GitHub
fresh
gh pr view 6 --json state >/dev/null; gh pr view 6 --json state >/dev/null
[ "$(real_calls)" = 1 ] || fail "the second read inside the TTL was not shared ($(real_calls) calls)"
FAKE_RC=3 gh pr merge 6 --squash >/dev/null; rc=$?
[ "$rc" = 3 ] || fail "the write's own exit code was lost (rc $rc, want 3)"
out="$(gh pr view 6 --json state)"
[ "$(real_calls)" = 3 ] && ! grep -q answer-1 <<<"$out" || fail "a read after a merge was answered from before it ($(real_calls) calls): $out"
pass=$((pass + 1))

case_start 12
# 12. (review F1) the branch is in the key: two worktrees of one repo on different branches never share
#     "this branch's PR" (land with no number picks its PR this way)
fresh; git init -q --bare "$T/remote.git"
for b in feat-a feat-b; do git clone -q "$T/remote.git" "$T/$b" 2>/dev/null; git -C "$T/$b" checkout -q -b "$b"; done
a1="$(cd "$T/feat-a" && gh pr view --json number -q .number)"; b1="$(cd "$T/feat-b" && gh pr view --json number -q .number)"
[ "$(real_calls)" = 2 ] && [ "$a1" != "$b1" ] || fail "feat-b was answered with feat-a's PR ($(real_calls) calls: '$a1' / '$b1')"
(cd "$T/feat-a" && gh pr view --json number -q .number >/dev/null)
[ "$(real_calls)" = 2 ] || fail "the same branch asking again inside the TTL was not shared ($(real_calls) calls)"
pass=$((pass + 1))

case_start 13
# 13. the GraphQL budget is guarded too: pr reads wait on it, REST reads do not; far away -> stop, rc 75
fresh; export FAKE_GQL_REM=0 FAKE_GQL_RESET=$(( $(date +%s) - 3 ))
gh pr checks 21 >/dev/null 2>"$T/err"; grep -q 'graphql allowance is down to 0' "$T/err" || fail "a pr read at a spent GraphQL budget did not wait: $(cat "$T/err")"
gh run view 21 >/dev/null 2>"$T/err"; [ ! -s "$T/err" ] || fail "a REST read waited on the GraphQL budget: $(cat "$T/err")"
fresh; export FAKE_GQL_REM=0 FAKE_GQL_RESET=$(( $(date +%s) + 3000 )) GH_SHARE_MAX_WAIT=60
out="$(timeout 10 "$GH_UNDER_TEST" pr view 3 </dev/null 2>"$T/err")"; rc=$?
[ "$rc" = 75 ] && [ -z "$out" ] && grep -q 'rate limit: NAMED STOP \[GH_ALLOWANCE_SPENT\]' "$T/err" || fail "spent GraphQL budget: rc $rc, want 75 + 'rate limit:' stop"
pass=$((pass + 1))

case_start 14
# 14. one owner of waiting: a wait that would pass the caller's deadline (GH_SHARE_UNTIL) is not slept;
#     it comes back at once as "rate limit:" (land matches that) with rc 75, for the reset and the share
fresh; export FAKE_REM=0 FAKE_RESET=$(( $(date +%s) + 120 )) GH_SHARE_UNTIL=$(( $(date +%s) + 10 ))
t0=$(date +%s); out="$(timeout 20 "$GH_UNDER_TEST" run list </dev/null 2>"$T/err")"; rc=$?; t1=$(date +%s)
[ "$rc" = 75 ] && [ $((t1 - t0)) -le 2 ] && grep -q "^rate limit: .*past the caller's deadline" "$T/err" || fail "a reset past GH_SHARE_UNTIL: rc $rc after $((t1 - t0)) s: $(cat "$T/err")"
fresh; export GH_SHARE_PER_CALLER=1 GH_SHARE_TTL=0 GH_SHARE_UNTIL=$(( $(date +%s) + 10 ))
# (both reads under one `timeout`: one process group, so one caller; a broken cap is red in 20 s, not a hang)
t0=$(date +%s); timeout 20 bash -c '"$1" api a </dev/null >/dev/null; "$1" api b </dev/null >/dev/null 2>"$2"; echo $? > "$3"' _ "$GH_UNDER_TEST" "$T/err" "$T/rc"; t1=$(date +%s)
[ "$(cat "$T/rc")" = 75 ] && [ $((t1 - t0)) -le 3 ] && grep -q '^rate limit: .*its share is 1' "$T/err" || fail "a share hold past GH_SHARE_UNTIL: rc $(cat "$T/rc") after $((t1 - t0)) s"
pass=$((pass + 1))

case_start 15
# 15. calls.log keeps the last 48 h, not forever
fresh; mkdir -p "$T/share"; { echo "$(( $(date +%s) - 259200 )) 1 miss old"; echo "$(( $(date +%s) - 3600 )) 1 miss recent"; } > "$T/share/calls.log"
GH_SHARE_SWEEP_EVERY=1 gh run view 15 >/dev/null
! grep -q ' old$' "$T/share/calls.log" && grep -q ' recent$' "$T/share/calls.log" && grep -q ' miss run view' "$T/share/calls.log" || fail "calls.log not trimmed to 48 h: $(cat "$T/share/calls.log")"
pass=$((pass + 1))

case_start 16
# 16. a read in flight across a write is returned but not kept (it may be from before the merge)
fresh
( FAKE_SLOW=2 gh pr view 16 --json state > "$T/slow" 2>&1 ) & slow=$!
sleep 1; gh pr merge 16 --squash >/dev/null; wait "$slow"
gh pr view 16 --json state >/dev/null
grep -qx "answer-[0-9]* for pr view 16 --json state" "$T/slow" || fail "the read in flight across the merge lost its own answer: $(cat "$T/slow")"
[ "$(real_calls)" = 3 ] || fail "a read that straddled a merge was kept and served after it ($(real_calls) calls, want 3)"
pass=$((pass + 1))

case_start 17
# 17. a new commit in this checkout (a push) is a new key: the answer from before it is never reused
fresh; git init -q "$T/c17"; git -C "$T/c17" -c user.email=t@t -c user.name=t commit -q --allow-empty -m one
(cd "$T/c17" && gh pr checks >/dev/null)
git -C "$T/c17" -c user.email=t@t -c user.name=t commit -q --allow-empty -m two
(cd "$T/c17" && gh pr checks >/dev/null)
[ "$(real_calls)" = 2 ] || fail "checks after a new commit were answered from before it ($(real_calls) calls, want 2)"
pass=$((pass + 1))

case_start 18
# 18. gh api graphql is held at a spent GraphQL budget like any pr read (never cached)
fresh; export FAKE_GQL_REM=0 FAKE_GQL_RESET=$(( $(date +%s) + 3000 )) GH_SHARE_MAX_WAIT=60
out="$(timeout 10 "$GH_UNDER_TEST" api graphql -f query='{viewer{login}}' </dev/null 2>"$T/err")"; rc=$?
[ "$rc" = 75 ] && grep -q 'GH_ALLOWANCE_SPENT' "$T/err" || fail "api graphql at a spent GraphQL budget: rc $rc, want 75"
fresh; gh api graphql -f query=q >/dev/null; gh api graphql -f query=q >/dev/null
[ "$(real_calls)" = 2 ] || fail "api graphql was cached ($(real_calls) calls, want 2)"
pass=$((pass + 1))

case_start 19
# 19. OUTAGE: an allowance that cannot be read is a stop (rc 75, named), never a read sent uncounted;
#     a write still goes through (the floor is the writes')
fresh; export FAKE_RL_FAIL=1
out="$(timeout 15 "$GH_UNDER_TEST" run list </dev/null 2>"$T/err")"; rc=$?
[ "$rc" = 75 ] && [ -z "$out" ] && [ "$(real_calls)" = 0 ] && grep -q '^rate limit: NAMED STOP \[GH_ALLOWANCE_UNKNOWN\]' "$T/err" || fail "unreadable allowance: rc $rc, $(real_calls) reads sent: $(cat "$T/err")"
timeout 10 "$GH_UNDER_TEST" pr merge 19 --squash </dev/null >/dev/null || fail "a merge was held when the allowance was unreadable"
pass=$((pass + 1))

case_start 20
# 20. login shells find the wrapper (22 Nov 2026: launchd's `bash -lc`, Codex's `zsh -lc` and every script they
#     ran got Homebrew's gh, since path_helper and `brew shellenv` put /opt/homebrew/bin ahead of ~/bin)
H20="$T/home"; mkdir -p "$H20/bin"; printf '#!/bin/sh\n' > "$H20/bin/gh"; chmod +x "$H20/bin/gh"
printf 'export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"\n' > "$H20/.zprofile"   # what brew shellenv does
mkdir -p "$T/hb"; INSTALL="${GH_SHARE_INSTALL_UNDER_TEST:-$HERE/install-gh-share.sh}"
GH_SHARE_HOME="$H20" "$INSTALL" --check >/dev/null 2>&1 && fail "--check passed before the line was installed"
GH_SHARE_HOME="$H20" "$INSTALL" >/dev/null || fail "install-gh-share.sh did not leave login shells on the wrapper"
for sh in /bin/bash /bin/zsh; do
  got="$(env -i HOME="$H20" PATH=/usr/bin:/bin "$sh" -lc 'command -v gh')"
  [ "$got" = "$H20/bin/gh" ] || fail "$sh -lc finds '$got', not the wrapper"
done
grep -q '^export PATH="/opt/homebrew/bin' "$H20/.zprofile" || fail "the installer dropped what .zprofile already had"
GH_SHARE_HOME="$H20" "$INSTALL" >/dev/null; [ "$(grep -c 'gh-share:' "$H20/.zprofile")" = 1 ] || fail "a second install added the line twice"
pass=$((pass + 1))

case_start 21
# 21. (hostile review F2) A 304 IS FREE: an expired api answer is asked again with its ETag; "unchanged" is
#     served from the cache and charged to nobody, a changed one is a normal 200, a body gone missing is a
#     full fetch (never an empty answer), and the ETag survives a write (the next read revalidates free)
fresh; export GH_SHARE_TTL=0 FAKE_ETAG=e1
a1="$(gh api repos/o/r/actions/runs/1)"; a2="$(gh api repos/o/r/actions/runs/1)"
[ "$a1" = "$a2" ] && [ -n "$a1" ] || fail "an unchanged (304) answer was not served: '$a1' / '$a2'"
grep -q 'If-None-Match: W/"e1"' "$T/calls" || fail "the expired read was not asked with its ETag: $(cat "$T/calls")"
[ "$(grep -c ' 304 api' "$T/share/calls.log")" = 1 ] && [ "$(grep -c ' miss api' "$T/share/calls.log")" = 1 ] || fail "two expired reads with an unchanged ETag: $(cat "$T/share/calls.log")"
[ "$(cat "$T"/share/callers/* | awk '{n += $2} END {print n}')" = 1 ] || fail "a 304 was charged to the caller's share"
gh pr merge 1 --squash >/dev/null; a3="$(gh api repos/o/r/actions/runs/1)"
[ "$a3" = "$a1" ] && [ "$(grep -c ' 304 api' "$T/share/calls.log")" = 2 ] || fail "after a write the read did not revalidate its ETag (a 304): $(tail -2 "$T/share/calls.log")"
export FAKE_ETAG=e2; a4="$(gh api repos/o/r/actions/runs/1)"
[ "$a4" != "$a1" ] && grep -q '^answer' <<<"$a4" || fail "a changed ETag was served the old answer: '$a4'"
export FAKE_ETAG=e2; for f in "$T"/share/resp/*; do [[ $f == *.etag ]] || rm -f "$f"; done; : > "$T/calls"
a5="$(gh api repos/o/r/actions/runs/1)"
[ -n "$a5" ] && grep -q '^answer' <<<"$a5" && ! grep -q 'If-None-Match' "$T/calls" || fail "a missing body with a kept ETag gave '$a5' ($(cat "$T/calls"))"
pass=$((pass + 1))

case_start 22
# 22. (hostile review F3) the key names the question: the same `run view 123 -R o/r` from two checkouts on
#     different branches and commits is one call (branch and HEAD count only for "this branch's PR")
fresh; for b in k-a k-b; do git init -q "$T/$b"; git -C "$T/$b" checkout -q -b "$b"; git -C "$T/$b" -c user.email=t@t -c user.name=t commit -q --allow-empty -m "$b"; done
(cd "$T/k-a" && gh run view 123 -R o/r >/dev/null); (cd "$T/k-b" && gh run view 123 -R o/r >/dev/null)
[ "$(real_calls)" = 1 ] || fail "one explicit read from two checkouts made $(real_calls) GitHub calls, want 1"
pass=$((pass + 1))

case_start 23
# 23. (hostile review F5) the share is append only: 40 reads at once in one process group are 40 charges
#     (the old awk + mv rewrite dropped the lines its siblings appended meanwhile)
fresh; export GH_SHARE_TTL=0
pids=(); for i in $(seq 1 40); do gh api "repos/o/r/x$i" >/dev/null & pids+=($!); done
wait "${pids[@]}"   # the reads only: a bare wait also waits for the watchdog, which never ends
[ "$(cat "$T"/share/callers/* | grep -c .)" = 40 ] || fail "40 reads at once left $(cat "$T"/share/callers/* | grep -c .) charges, want 40"
pass=$((pass + 1))

case_start 24
# 24. (hostile review F7) the TTL is 5 s by default (a 304 makes re-asking free, and a push is not a gh write):
#     an answer 6 s old is asked again, never served
fresh; gh pr checks 24 >/dev/null
perl -e 'utime undef, time - 6, @ARGV' "$T"/share/resp/*
gh pr checks 24 >/dev/null
[ "$(real_calls)" = 2 ] || fail "an answer 6 s old was served from the cache ($(real_calls) calls, want 2): the default TTL is over 5 s"
pass=$((pass + 1))

case_start 25
# 25. RUN LIST IS ONE api GET, free while unchanged: `gh run list --json` (2 REST, never a 304) is asked as
#     …/actions/[workflows/<wf>/]runs; the answer keeps gh's shape (its field names, conclusion "" while
#     running, -q applied); a workflow NAME is looked up once; what it cannot say exactly goes to gh itself
fresh; export GH_SHARE_TTL=0
export FAKE_RUNS='{"total_count":2,"workflow_runs":[{"id":11,"head_sha":"aaa","status":"in_progress","conclusion":null,"name":"e2e","event":"push"},{"id":10,"head_sha":"bbb","status":"completed","conclusion":"success","name":"e2e","event":"push"}]}'
export FAKE_WORKFLOWS='{"total_count":2,"workflows":[{"id":77,"name":"e2e","path":".github/workflows/e2e.yml"},{"id":78,"name":"Fast Check","path":".github/workflows/fast.yml"}]}'
got="$(gh run list --workflow e2e --branch feat/x --status completed --limit 5 --json databaseId,headSha,conclusion -q '.[] | "\(.databaseId) \(.headSha) \(.conclusion)"')"
[ "$got" = "$(printf '11 aaa \n10 bbb success')" ] || fail "run list answer not in gh's shape: '$got'"
grep -q '^api repos/{owner}/{repo}/actions/workflows/77/runs?per_page=5&branch=feat/x&status=completed ' "$T/calls" || fail "run list was not one api GET of the workflow's runs: $(cat "$T/calls")"
grep -q '^run list' "$T/calls" && fail "run list reached gh's own run list (2 REST, never free)"
[ "$(gh run list -R o/r -w fast.yml -L 1 --json databaseId,name | jq -c .)" = '[{"databaseId":11,"name":"e2e"},{"databaseId":10,"name":"e2e"}]' ] || fail "run list without -q is not gh's JSON (only the fields asked)"
grep -q '^api repos/o/r/actions/workflows/fast.yml/runs?per_page=1 ' "$T/calls" || fail "-R and a workflow file were not asked directly: $(tail -2 "$T/calls")"
export FAKE_ETAG=same; gh run list -w e2e --json status >/dev/null; n0=$(wc -l < "$T/share/calls.log"); gh run list -w e2e --json status >/dev/null
again="$(tail -n +$((n0 + 1)) "$T/share/calls.log")"
[ "$(grep -c ' 304 api ' <<<"$again")" = 2 ] && ! grep -q ' miss ' <<<"$again" || fail "a repeated run list (name lookup + runs) was not two free 304s: $again"
unset FAKE_ETAG; : > "$T/calls"
gh run list --json databaseId --all >/dev/null; gh run list -L 200 --json databaseId >/dev/null; gh run list -w "No Such" --json databaseId >/dev/null; gh run list -w e2e >/dev/null
[ "$(grep -c '^run list' "$T/calls")" = 4 ] || fail "run list the api cannot say exactly (--all, --limit 200, an unknown workflow, no --json) did not go to gh: $(cat "$T/calls")"
pass=$((pass + 1))

case_start 26
# 26. BOOKKEEPING NEVER REACHES THE ANSWER (23 Dec 2026, land #323: a run's conclusion came back as "1798045235 1" +
#     "1798045236 5168 miss api repos/…", the wrapper's own charge and log lines, and land stopped "main is <that>").
#     Whatever the cause (a descriptor a parent swapped, a log path that resolves to the caller's stdout), the two
#     appends open their files with stdout and stderr already on /dev/null. Here the log is a link to the
#     caller's stdout and the charge file a link to its stderr (both end in the answer, captured with 2>&1): the
#     answer must still be exactly the answer, on a miss, a 304 and a sweep. The charge file is NOT linked to
#     stdout: the wrapper reads it inside $(...) and a read of a pipe's own /dev/stdout blocks forever on Linux
#     (CI hung 15 min twice on 23 Dec 2026), while /dev/stderr there is /dev/null (2>/dev/null) and reads empty.
fresh; export GH_SHARE_TTL=0 GH_SHARE_SWEEP_EVERY=100000000
mkdir -p "$T/share/callers"; ln -s /dev/stdout "$T/share/calls.log"
ln -s /dev/stderr "$T/share/callers/$(ps -o pgid= -p $$ | tr -d ' ')"
export FAKE_ETAG=same
for round in 1 2 3; do
  # the answer goes to a plain file, not a pipe, so the log link to /dev/stdout is a file the sweep can also read
  gh api repos/o/r/actions/runs/26 --jq '.conclusion' >"$T/answer.26" 2>&1
  got="$(cat "$T/answer.26")"
  grep -Eq '^[0-9]{10} ' <<<"$got" && fail "round $round: the wrapper's own bookkeeping came back as the answer: '$got'"
  [ "$(grep -c . <<<"$got")" = 1 ] || fail "round $round: the answer is not one line: '$got'"
done
unset FAKE_ETAG GH_SHARE_SWEEP_EVERY
pass=$((pass + 1))

case_start 27
# 27. the sweep drops lines that are not log lines (two stderr lines and two file names sat in calls.log for good:
#     "$1 > c" compares text, so a word is "after" every number), and keeps real ones
fresh; export GH_SHARE_TTL=0 GH_SHARE_SWEEP_EVERY=1
mkdir -p "$T/share"; printf 'rate limit: NAMED STOP [X] stray\nscripts/threads/x.mjs\n%s 99 miss api old\n' "$(( $(date +%s) - 100 ))" > "$T/share/calls.log"
gh api repos/o/r/x27 >/dev/null
grep -q 'NAMED STOP\|scripts/threads' "$T/share/calls.log" && fail "stray non-log lines survived the sweep: $(head -3 "$T/share/calls.log")"
grep -q ' 99 miss api old' "$T/share/calls.log" || fail "the sweep dropped a real log line"
unset GH_SHARE_SWEEP_EVERY
pass=$((pass + 1))

echo "test-gh-share: $pass cases passed — one shared cache, never stale, waits for the reset, writes never held and drop the cache, watchers poll through it, a share per poller, an unreadable allowance stops, login shells find it"

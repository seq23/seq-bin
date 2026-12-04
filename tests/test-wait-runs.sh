#!/bin/bash
# shellcheck disable=SC2016,SC2034,SC2119,SC2120  # the checks are eval strings, expanded when they run
# wait-runs against a fake gh that answers one scripted reading per poll, offline.
# Proves (her order 4 Dec 2026, after three store builds waited on one run and missed a red elsewhere): one run red
# while another is still running exits 1 AT ONCE, naming the red run and its failed-log tail; cancelled and
# startup_failure are red too; green only when EVERY run (or every named workflow) succeeded; a named workflow that
# never started is not green; a re-run's newest attempt decides; gh down or no run at all is never green; the wait
# is bounded.
set -uo pipefail
HERE="$(cd "$(dirname "$0")/.." && pwd)"; WR="${WR_UNDER_TEST:-$HERE/wait-runs}"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
fails=0; passes=0
check() { local label="$1"; shift; if "$@"; then passes=$((passes+1)); else echo "  FAIL $label"; fails=$((fails+1)); fi; }
cat > "$W/gh" <<'EOF'
#!/bin/bash
# poll k reads $FAKE_DIR/poll-k.json (the last one repeats); `gh run view <id> --log-failed` prints a log.
D="$FAKE_DIR"
if [ "$1" = run ]; then echo "build	Run tests	line 1"; echo "build	Run tests	Error: iOS signing failed for run $3"; exit 0; fi
[ -n "${FAKE_GH_DOWN:-}" ] && { echo "HTTP 502: Bad Gateway" >&2; exit 1; }
n=$(( $(cat "$D/polls" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$D/polls"
f="$D/poll-$n.json"; [ -f "$f" ] || f="$(ls "$D"/poll-*.json | sort -V | tail -1)"
cat "$f"
EOF
chmod +x "$W/gh"
run() { printf '{"id":%s,"name":"%s","status":"%s","conclusion":%s,"html_url":"https://github.com/o/r/actions/runs/%s"}' "$1" "$2" "$3" "$4" "$1"; }
polls() { mkdir -p "$W/f"; find "$W/f" -name 'poll-*' -delete; rm -f "$W/f/polls"; local i=1; for p in "$@"; do printf '{"workflow_runs":[%s]}' "$p" > "$W/f/poll-$i.json"; i=$((i+1)); done; }
wr() { FAKE_DIR="$W/f" WAIT_RUNS_GH="$W/gh" "$WR" o/r --sha abc1234def --poll 1 --timeout "${T:-5}" "$@" > "$W/out" 2>&1; echo $?; }
npolls() { cat "$W/f/polls" 2>/dev/null || echo 0; }

ANDROID_RUNNING="$(run 1 android in_progress null)"
IOS_FAILED="$(run 2 ios completed '"failure"')"
polls "$ANDROID_RUNNING,$IOS_FAILED"
rc="$(wr)"
check "iOS failed while Android is still running: exit 1 on the FIRST reading, never waiting for Android" \
  eval '[ "$rc" = 1 ] && [ "$(npolls)" = 1 ]'
check "…the line names the red run, its conclusion, link and what is still running" \
  grep -q "^red: ios failure https://github.com/o/r/actions/runs/2 (still running: android)" "$W/out"
check "…and prints the red run's failed-log tail" grep -q "iOS signing failed for run 2" "$W/out"
polls "$(run 1 android completed '"cancelled"'),$(run 2 ios in_progress null)"
check "a run cancelled at its own limit is red" eval '[ "$(wr)" = 1 ] && grep -q "^red: android cancelled" "$W/out"'
polls "$(run 3 gate completed '"startup_failure"'),$(run 4 build queued null)"
check "a device gate that never started (startup_failure) is red, while the build is still queued" eval '[ "$(wr)" = 1 ] && grep -q "^red: gate startup_failure" "$W/out"'
polls "$ANDROID_RUNNING,$(run 2 ios in_progress null)" "$(run 1 android completed '"success"'),$(run 2 ios in_progress null)" "$(run 1 android completed '"success"'),$IOS_FAILED"
check "Android goes green first, iOS fails on the third reading: still red (one green run never ends the wait)" \
  eval '[ "$(wr)" = 1 ] && [ "$(npolls)" = 3 ] && grep -q "^red: ios failure" "$W/out"'
polls "$ANDROID_RUNNING,$(run 2 ios completed '"success"')" "$(run 1 android completed '"success"'),$(run 2 ios completed '"success"'),$(run 5 lint completed '"skipped"')"
check "green only when every run succeeded (skipped counts): exit 0 with each name" \
  eval '[ "$(wr)" = 0 ] && [ "$(npolls)" = 2 ] && grep -q "^all 3 runs green: android, ios, lint" "$W/out"'
polls "$(run 1 ios completed '"failure"'),$(run 9 ios completed '"success"'),$(run 2 android completed '"success"')"
check "a re-run's newest attempt decides (an old red that was re-run green is not red)" eval '[ "$(wr)" = 0 ]'
polls "$(run 1 android completed '"success"'),$(run 2 ios completed '"failure"')"
check "--workflow android watches only that one (the other workflow's red is not its business)" eval '[ "$(wr --workflow android)" = 0 ]'
polls "$(run 1 android completed '"success"')"
check "a named workflow that never started is never green: exit 2 at the bound, named 'not started'" \
  eval '[ "$(T=2 wr --workflow android --workflow ios)" = 2 ] && grep -q "ios (not started)" "$W/out"'
polls "$ANDROID_RUNNING"
check "the wait is bounded: still running at the bound is exit 2, named" eval '[ "$(T=2 wr)" = 2 ] && grep -q "^still running after 2s: android" "$W/out"'
polls ""
check "no run at all for the commit is never green: exit 75" eval '[ "$(T=2 wr)" = 75 ] && grep -q "no workflow run found" "$W/out"'
check "gh down the whole wait: exit 75, couldn't check, never green" eval '[ "$(FAKE_GH_DOWN=1 T=2 wr)" = 75 ] && grep -q "^couldn.t check: HTTP 502" "$W/out"'
printf 'not json' > "$W/f/poll-1.json"; rm -f "$W/f/polls"
check "an answer it cannot read is not green" eval '[ "$(T=2 wr)" = 75 ]'
check "usage: no sha, a bad sha, a bad flag" eval '[ "$("$WR" o/r >/dev/null 2>&1; echo $?)" = 64 ] && [ "$("$WR" o/r --sha zz >/dev/null 2>&1; echo $?)" = 64 ] && [ "$("$WR" o/r --sha abc1234 --frob 1 >/dev/null 2>&1; echo $?)" = 64 ]'
check "builder.md's rule points at this waiter (the line her order asked for)" \
  eval '[ -n "${WR_SKIP_BUILDER_MD:-}" ] || grep -q "wait-runs <owner/repo> --sha" "${BUILDER_MD:-$HOME/.claude/agents/builder.md}"'

echo "wait-runs: $passes ok, $fails failed"
[ "$passes" -gt 0 ] && [ "$fails" -eq 0 ]

#!/usr/bin/env bash
# device-gate-merge: an app change passes only on a green iPhone test of its exact commit. Real git (a bare
# origin, a clone), a fake gh that serves runs from files. Every "no" case must be rc 1 or 75 and never say GREEN.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
DG="$HERE/../device-gate-merge"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
export PYTHONDONTWRITEBYTECODE=1
export DEVICE_GATE_POLL=0.05 DEVICE_GATE_RETRY_SECS=0 DEVICE_GATE_APPEAR_SECS=3 DEVICE_GATE_APPEAR_POLL=0.1
export DEVICE_GATE_WAIT_SECS=30 DEVICE_GATE_LOCK_DIR="$W/locks"
F="$W/fake"; BIN="$W/bin"; mkdir -p "$BIN"; export FAKE_DIR="$F"

# --- the fake gh: answers from files in $FAKE_DIR ---------------------------------------------------
cat > "$BIN/gh" <<'SH'
#!/bin/bash
a="$*"; echo "$a" >> "$FAKE_DIR/calls"
down() { [ -f "$FAKE_DIR/down-$1" ] || return 0   # an empty file: down for good; a number: for that many calls
  n="$(cat "$FAKE_DIR/down-$1")"
  if [ -n "$n" ]; then if [ "$n" -le 1 ]; then rm "$FAKE_DIR/down-$1"; else echo $((n - 1)) > "$FAKE_DIR/down-$1"; fi; fi
  echo 'error connecting to api.github.com: i/o timeout' >&2; exit 1; }
case "$a" in
  "pr view "*) down pr; cat "$FAKE_DIR/pr" ;;
  "api -X POST "*rerun-failed-jobs) n=$(grep -c 'rerun-failed-jobs' "$FAKE_DIR/calls")
     if [ -f "$FAKE_DIR/on-rerun-$n" ]; then cp "$FAKE_DIR/on-rerun-$n" "$FAKE_DIR/runs"; fi ;;
  "api repos/o/r/actions/workflows/device-gate.yml/runs?head_sha="*) down runs
     [ -f "$FAKE_DIR/garbage" ] && { echo '<html>502</html>'; exit 0; }
     cat "$FAKE_DIR/runs" 2>/dev/null || echo '{"total_count":0,"workflow_runs":[]}'
     # runs-then: what every later read answers (runs-then2: what the reads after THAT answer)
     [ ! -f "$FAKE_DIR/runs-then" ] || mv "$FAKE_DIR/runs-then" "$FAKE_DIR/runs"
     [ ! -f "$FAKE_DIR/runs-then2" ] || mv "$FAKE_DIR/runs-then2" "$FAKE_DIR/runs-then"
     [ ! -f "$FAKE_DIR/then-down" ] || mv "$FAKE_DIR/then-down" "$FAKE_DIR/down-runs" ;;
  "api repos/o/r/actions/runs/"*"/jobs"*) down jobs; k="${a#*actions/runs/}"; id="${k%%/*}"; n="${k#*attempts/}"; n="${n%%/*}"
     cat "$FAKE_DIR/jobs-$id-$n" 2>/dev/null || cat "$FAKE_DIR/jobs-$id" 2>/dev/null || echo '{"total_count":0,"jobs":[]}' ;;
  "api repos/o/r/check-runs/"*"/annotations") down ann; k="${a#*check-runs/}"; cat "$FAKE_DIR/ann-${k%%/*}" 2>/dev/null || echo '[]' ;;
  "workflow run device-gate.yml "*) [ -f "$FAKE_DIR/dispatch-refused" ] && { echo 'HTTP 422: no workflow_dispatch trigger' >&2; exit 1; }
     [ -z "${FAKE_DISPATCH_SLOW:-}" ] || sleep "$FAKE_DISPATCH_SLOW"
     [ ! -f "$FAKE_DIR/on-dispatch" ] || cp "$FAKE_DIR/on-dispatch" "$FAKE_DIR/runs"
     [ ! -f "$FAKE_DIR/on-dispatch-then" ] || cp "$FAKE_DIR/on-dispatch-then" "$FAKE_DIR/runs-then"
     [ ! -f "$FAKE_DIR/on-dispatch-then2" ] || cp "$FAKE_DIR/on-dispatch-then2" "$FAKE_DIR/runs-then2"
     [ -z "${FAKE_DISPATCH_SLOW:-}" ] || { ( sleep 2; cp "$FAKE_DIR/later" "$FAKE_DIR/runs" ) >/dev/null 2>&1 & } ;;
  *) echo "fake gh: unknown call: $a" >&2; exit 1 ;;
esac
SH
chmod +x "$BIN/gh"

# --- the fixture repo --------------------------------------------------------------------------------
gate_yml() { # $1 the path list (yaml flow sequence)
  cat <<YML
name: Device gate (Simulator)
on:
  workflow_dispatch:
    inputs:
      group: { default: all }
      mutate: { default: none }
  pull_request:
    types: [synchronize]
    paths: $1
  push:
    branches: [main]
    paths: $1
jobs:
  gate:
    uses: seq23/device-gate/.github/workflows/gate.yml@0123456789012345678901234567890123456789
YML
}
BASE_PATHS="['app/**', '!app/**/*.md', 'package.json', '.github/workflows/device-gate.yml']"
git init -q --bare -b main "$W/origin.git"
git clone -q "$W/origin.git" "$W/repo" 2>/dev/null
R="$W/repo"
mkdir -p "$R/app" "$R/docs" "$R/extra" "$R/.github/workflows"
gate_yml "$BASE_PATHS" > "$R/.github/workflows/device-gate.yml"
echo a > "$R/app/screen.tsx"; echo d > "$R/docs/a.md"; echo e > "$R/extra/x.ts"
git -C "$R" add -A; git -C "$R" commit -qm base; git -C "$R" push -q origin HEAD:main
BASE_SHA="$(git -C "$R" rev-parse HEAD)"

# pr NAME cmd...: a branch off base changed by cmd, published as refs/pull/7/head; sets H
pr() {
  local name="$1"; shift
  git -C "$R" checkout -q -B "$name" "$BASE_SHA"
  ( cd "$R" && eval "$*" )
  git -C "$R" add -A; git -C "$R" commit -qm "$name"; H="$(git -C "$R" rev-parse HEAD)"
  git -C "$R" push -qf origin HEAD:refs/pull/7/head
}
pr_json() { # [key value] of the PR view
  jq -nc --arg h "$H" '{url:"https://github.com/o/r/pull/7",headRefName:"pr",headRefOid:$h,baseRefName:"main",isCrossRepository:false}' \
    | jq -c "${1:-.}" > "$F/pr"
}
reset() { rm -rf "$F" "$DEVICE_GATE_LOCK_DIR"; mkdir -p "$F"; : > "$F/calls"; pr_json; }

# run_ ID STATUS CONCLUSION [attempt] [jq]  -> one run object of the current head
run_() {
  jq -nc --argjson id "$1" --arg s "$2" --arg c "$3" --argjson n "${4:-1}" --arg h "$H" \
    '{id:$id,status:$s,conclusion:(if $c=="" then null else $c end),run_attempt:$n,head_sha:$h,
      head_repository:{full_name:"o/r"},event:"workflow_dispatch",run_started_at:"2026-12-22T10:0\($id):0\($n)Z",
      html_url:"https://github.com/o/r/actions/runs/\($id)"}' | jq -c "${5:-.}"
}
runs() { jq -sc '{total_count:length,workflow_runs:.}'; }   # stdin: run objects
job() { # ID NAME CONCLUSION [steps count]
  jq -nc --argjson id "$1" --arg n "$2" --arg c "$3" --argjson s "${4:-1}" '{id:$id,name:$n,status:"completed",conclusion:$c,steps:[range($s)|{n:.}]}'
}
live_job() { # ID NAME STATUS [conclusion] [steps count] -> a job of a run that has not finished
  job "$1" "$2" "${4:-}" "${5:-1}" | jq -c --arg s "$3" '.status=$s | if .conclusion=="" then .conclusion=null else . end'
}
jobs_() { jq -sc '{total_count:length,jobs:.}'; }
green_jobs() { { job 11 "gate / run a" success; job 12 "gate / merge" success; } | jobs_ > "$F/jobs-$1"; }
red_jobs() { { job 11 "gate / run a" failure; job 12 "gate / merge" failure; } | jobs_ > "$F/jobs-$1"; }
unstarted_jobs() { # run id, attempt
  { job 11 "gate / build" failure 0; job 12 "gate / merge" failure 1; } | jobs_ > "$F/jobs-$1-$2"
  echo '[{"message":"The job was not acquired by Runner of type hosted even after multiple attempts"}]' > "$F/ann-11"
}

dg() { # [args...] -> OUT (stdout), ERR, RC
  local cmd="${1:-wait}"
  if [ "$cmd" = wait ]; then OUT="$(cd "$R" && PATH="$BIN:$PATH" "$DG" wait --pr 7 --head "$H" 2>"$W/err")"; RC=$?
  elif [ "$cmd" = passed ]; then OUT="$(cd "$R" && PATH="$BIN:$PATH" "$DG" passed --pr 7 --head "$H" 2>"$W/err")"; RC=$?
  else OUT="$(cd "$R" && PATH="$BIN:$PATH" "$DG" "$cmd" --pr 7 2>"$W/err")"; RC=$?; fi
  ERR="$(cat "$W/err")"
}
fails=0; passes=0
check() { local label="$1"; shift
  if "$@"; then echo "  ok   $label"; passes=$((passes+1))
  else echo "  FAIL $label"; echo "       rc=$RC out=$(head -c 300 <<<"$OUT") err=$(tail -3 <<<"$ERR")"; fails=$((fails+1)); fi
}
n_calls() { grep -c -- "$1" "$F/calls"; }
dispatches() { n_calls '^workflow run '; }
passed() { [ "$RC" -eq 0 ] && [ "$OUT" = "GREEN $H" ]; }
stops() { [ "$RC" -eq 1 ] && grep -qF "NAMED STOP [$1]" <<<"$OUT" && ! grep -q '^GREEN' <<<"$OUT"; }
inline() { [ "$RC" -eq 69 ] && grep -qF "NAMED STOP [$1]" <<<"$OUT" && ! grep -q '^GREEN' <<<"$OUT"; }   # not a failed test
unsure() { [ "$RC" -eq 75 ] && ! grep -q '^GREEN' <<<"$OUT"; }

pr app 'echo b > app/screen.tsx'; APP_H="$H"

echo "=== not needed ==="
pr docs 'echo b > docs/a.md; echo n > app/notes.md'; reset; dg
check "a change to no listed file passes without a word, and GitHub is not asked (a ! line takes a file out)" \
  eval '[ "$RC" -eq 0 ] && [ -z "$OUT" ] && [ ! -s "$F/calls" ]'

echo "=== passed: land asks after the merge, waits for nothing and starts nothing ==="
reset; dg passed
check "passed: a change to no listed file is a yes, and GitHub is not asked" eval '[ "$RC" -eq 0 ] && [ ! -s "$F/calls" ]'
H="$APP_H"; git -C "$R" push -qf origin "$H:refs/pull/7/head"
reset; run_ 1 completed success | runs > "$F/runs"; green_jobs 1; dg passed
check "passed: the head's green merge result is a yes" eval '[ "$RC" -eq 0 ] && [ "$(dispatches)" -eq 0 ]'
reset; dg passed
check "passed: no run at all is a no, and none is started" eval '[ "$RC" -eq 1 ] && [ "$(dispatches)" -eq 0 ]'
reset; run_ 1 queued "" | runs > "$F/runs"; dg passed
check "passed: a run still in line is a no, at once" eval '[ "$RC" -eq 1 ] && [ "$(n_calls head_sha)" -eq 1 ]'
reset; run_ 1 completed failure | runs > "$F/runs"; red_jobs 1; dg passed
check "passed: a red run is a no" eval '[ "$RC" -eq 1 ]'
reset; { run_ 1 completed success; run_ 2 completed failure; } | runs > "$F/runs"; green_jobs 1; red_jobs 2; dg passed
check "passed: a red newer than the green is a no" eval '[ "$RC" -eq 1 ]'
reset; run_ 1 completed success | runs > "$F/runs"; green_jobs 1; pr_json '.headRefOid="'"$BASE_SHA"'"'; dg passed
check "passed: a head that is not the PR's head is a no" eval '[ "$RC" -eq 1 ]'
reset; : > "$F/down-runs"; dg passed
check "passed: runs that cannot be read are not a yes" eval '[ "$RC" -eq 75 ]'
H="$BASE_SHA"; reset; dg passed
check "passed: a head already inside main (a merge commit) is a no, its changes cannot be read" eval '[ "$RC" -eq 1 ]'
H="$APP_H"

echo "=== green, running, red ==="
H="$APP_H"; git -C "$R" push -qf origin "$H:refs/pull/7/head"
reset; run_ 1 completed success | runs > "$F/runs"; green_jobs 1; dg
check "a green merge result on the exact head passes, nothing is started" eval 'passed && [ "$(dispatches)" -eq 0 ]'
reset; run_ 1 in_progress "" | runs > "$F/runs"; run_ 1 completed success | runs > "$F/runs-then"; green_jobs 1; dg
check "a run already going is waited for, never a second one" eval 'passed && [ "$(dispatches)" -eq 0 ]'
reset; run_ 1 queued "" | runs > "$F/runs"; run_ 1 completed failure | runs > "$F/runs-then"; red_jobs 1; dg
check "a run that ends red stops, and nothing else is started" eval 'stops DEVICE_GATE_RED && [ "$(dispatches)" -eq 0 ]'
reset; { run_ 1 completed success; run_ 2 completed failure; } | runs > "$F/runs"; green_jobs 1; red_jobs 2; dg
check "a red newer than the green stops" stops DEVICE_GATE_RED
reset; { run_ 1 completed failure; run_ 2 completed success; } | runs > "$F/runs"; red_jobs 1; green_jobs 2; dg
check "a green newer than the red passes" passed

echo "=== starting it ==="
reset; run_ 3 in_progress "" | runs > "$F/on-dispatch"; run_ 3 completed success | runs > "$F/on-dispatch-then"; green_jobs 3; dg
check "no run: ONE is started on the PR's branch, every group, no mutations, and waited for" \
  eval 'passed && [ "$(dispatches)" -eq 1 ] && grep -qx "workflow run device-gate.yml -R o/r --ref pr -f group=all -f mutate=none" "$F/calls"'
reset; dg
check "a start that never shows up is a named stop, not a pass" eval 'stops DEVICE_GATE_NOT_STARTED && [ "$(dispatches)" -eq 1 ]'
reset; : > "$F/dispatch-refused"; dg
check "a refused start is a named stop with GitHub's words" eval 'stops DEVICE_GATE_NOT_STARTED && grep -q "HTTP 422" <<<"$OUT"'
reset; run_ 3 completed cancelled | runs > "$F/on-dispatch"; dg
check "the run it started being cancelled is a stop, and no second one is started" eval 'stops DEVICE_GATE_CANCELLED && [ "$(dispatches)" -eq 1 ]'
reset; run_ 3 completed cancelled | runs > "$F/on-dispatch"; { run_ 3 completed cancelled; run_ 4 in_progress ""; } | runs > "$F/on-dispatch-then"
printf '%s\n' "$(run_ 3 completed cancelled)" "$(run_ 4 completed success)" | runs > "$F/later"; green_jobs 4
FAKE_DISPATCH_SLOW=0.1 dg
check "another session's run cancelled ours: theirs is followed" eval 'passed && [ "$(dispatches)" -eq 1 ]'
# our run shows up only on the third read: the skipped one alone is read twice and must not count as ours
reset; run_ 5 completed skipped 1 '.event="pull_request"' | runs > "$F/on-dispatch"
cp "$F/on-dispatch" "$F/on-dispatch-then"
{ run_ 5 completed skipped 1 '.event="pull_request"'; run_ 6 completed success; } | runs > "$F/on-dispatch-then2"; green_jobs 6; dg
check "a push's late skipped run is not taken for the started one" passed

echo "=== what never counts as green ==="
never() { # label: $F/runs is already set; the start yields nothing new
  dg
  check "$1 is not green (one start, then a stop)" eval '! passed && [ "$RC" -eq 1 ] && [ "$(dispatches)" -eq 1 ]'
}
reset; run_ 1 completed skipped | runs > "$F/runs"; never "a skipped run"
reset; run_ 1 completed cancelled | runs > "$F/runs"; never "a cancelled run"
reset; run_ 1 completed success | runs > "$F/runs"; job 11 "gate / run a" success | jobs_ > "$F/jobs-1"; never "a one-group run (no merge job)"
reset; run_ 1 completed success | runs > "$F/runs"; { job 11 "gate / run a" success; job 12 "gate / merge" skipped; } | jobs_ > "$F/jobs-1"; never "a skipped merge job"
reset; run_ 1 completed success 1 '.head_sha="'"$BASE_SHA"'"' | runs > "$F/runs"; green_jobs 1; never "a green run of another commit"
reset; run_ 1 completed success 1 '.head_repository.full_name="someone/r"' | runs > "$F/runs"; green_jobs 1; never "a green run from another repo"

echo "=== no Mac ==="
reset; run_ 1 completed failure | runs > "$F/runs"; unstarted_jobs 1 1
run_ 1 completed success 2 | runs > "$F/on-rerun-1"; { job 11 "gate / run a" success; job 12 "gate / merge" success; } | jobs_ > "$F/jobs-1-2"; dg
check "not acquired: re-run, then green" eval 'passed && [ "$(n_calls rerun-failed-jobs)" -eq 1 ] && [ "$(dispatches)" -eq 0 ]'
reset; run_ 1 completed cancelled | runs > "$F/runs"
for n in 1 2 3 4; do unstarted_jobs 1 $n; run_ 1 completed failure $((n + 1)) | runs > "$F/on-rerun-$n"; done; dg
check "not acquired every time: 3 re-runs, then still in line (exit 69), never a failed test" \
  eval 'inline DEVICE_GATE_NO_MAC && grep -q "still in line for a Mac" <<<"$OUT" && [ "$(n_calls rerun-failed-jobs)" -eq 3 ]'
# the next land: GitHub already shows 3 re-runs on this run, and it still asks for a Mac again
: > "$F/calls"; unstarted_jobs 1 5; run_ 1 completed success 6 | runs > "$F/on-rerun-1"; { job 11 "gate / run a" success; job 12 "gate / merge" success; } | jobs_ > "$F/jobs-1-6"; dg
check "the next land asks for a Mac again, then green" eval 'passed && [ "$(n_calls rerun-failed-jobs)" -eq 1 ]'
reset; run_ 1 completed failure | runs > "$F/runs"
{ job 11 "gate / build" failure 0; job 13 "gate / run b" failure; job 12 "gate / merge" failure; } | jobs_ > "$F/jobs-1"
echo '[{"message":"job was not acquired by Runner"}]' > "$F/ann-11"; dg
check "a real failure beside an unstarted job is red, never re-run" eval 'stops DEVICE_GATE_RED && [ "$(n_calls rerun-failed-jobs)" -eq 0 ]'

echo "=== could not read ==="
for what in runs pr; do
  reset; : > "$F/down-$what"; dg
  check "GitHub down for $what: could not verify, nothing started" eval 'unsure && [ "$(dispatches)" -eq 0 ]'
done
reset; run_ 1 completed success | runs > "$F/runs"; : > "$F/down-jobs"; dg
check "jobs unreadable: could not verify" eval 'unsure && [ "$(dispatches)" -eq 0 ]'
reset; run_ 1 completed failure | runs > "$F/runs"; unstarted_jobs 1 1; : > "$F/down-ann"; dg
check "annotations unreadable: could not verify, not re-run" eval 'unsure && [ "$(n_calls rerun-failed-jobs)" -eq 0 ]'
reset; : > "$F/garbage"; dg
check "an answer that is not JSON: could not verify" eval 'unsure && [ "$(dispatches)" -eq 0 ]'
reset; run_ 1 completed success | runs | jq -c '.total_count=101' > "$F/runs"; green_jobs 1; dg
check "a list cut short: could not verify" unsure
reset; git -C "$R" remote set-url origin "$W/nowhere.git"; dg
check "origin unreachable: could not verify" unsure
git -C "$R" remote set-url origin "$W/origin.git"
reset; OUT="$(cd "$R" && PATH="$BIN:$PATH" "$DG" wait --pr 7 --head abc 2>"$W/err")"; RC=$?; ERR="$(cat "$W/err")"
check "a short commit is refused" unsure

echo "=== in line for a Mac is not a failed test ==="
reset; run_ 1 queued "" | runs > "$F/runs"; DEVICE_GATE_WAIT_SECS=0 dg
check "queued past the bound: still in line for a Mac (exit 69), nothing started" \
  eval 'inline DEVICE_GATE_IN_LINE && grep -q "still in line for a Mac" <<<"$OUT" && [ "$(dispatches)" -eq 0 ]'
reset; run_ 1 in_progress "" | runs > "$F/runs"
{ live_job 10 "gate / plan" completed success; live_job 11 "gate / build" queued; } | jobs_ > "$F/jobs-1"; DEVICE_GATE_WAIT_SECS=0 dg
check "planned on Linux, the Mac job still queued: in line, not running" inline DEVICE_GATE_IN_LINE
reset; run_ 1 in_progress "" | runs > "$F/runs"; live_job 11 "gate / run a" in_progress | jobs_ > "$F/jobs-1"; DEVICE_GATE_WAIT_SECS=0 dg
check "on a Mac and still running at the bound: says so, exit 69" \
  eval 'inline DEVICE_GATE_PENDING && ! grep -q "in line" <<<"$OUT" && [ "$(dispatches)" -eq 0 ]'
reset; run_ 1 in_progress "" | runs > "$F/runs"
{ live_job 11 "gate / run a" completed failure; live_job 13 "gate / run b" queued; } | jobs_ > "$F/jobs-1"; DEVICE_GATE_WAIT_SECS=0 dg
check "a test that already failed is red at once, other Macs still to come" \
  eval 'stops DEVICE_GATE_RED && ! grep -q "in line" <<<"$OUT"'
reset; run_ 1 queued "" | runs > "$F/runs"
{ live_job 11 "gate / build" completed failure 0; live_job 13 "gate / run b" queued; } | jobs_ > "$F/jobs-1"; DEVICE_GATE_WAIT_SECS=0 dg
check "a job that never got a Mac in a run still going is not red" inline DEVICE_GATE_IN_LINE
reset; { run_ 1 completed failure; run_ 2 queued ""; } | runs > "$F/runs"; red_jobs 1; DEVICE_GATE_WAIT_SECS=0 dg
check "a newer run in line after an older red: in line, not red" inline DEVICE_GATE_IN_LINE
reset; { run_ 1 queued ""; run_ 2 completed failure; } | runs > "$F/runs"; red_jobs 2; DEVICE_GATE_WAIT_SECS=0 dg
check "a red newer than a run still in line: red, never in line" eval 'stops DEVICE_GATE_RED && ! grep -q "in line" <<<"$OUT"'
reset; run_ 1 completed cancelled | runs > "$F/runs"; red_jobs 1; dg
check "a cancelled run with a failed test in it is red" eval 'stops DEVICE_GATE_RED && [ "$(dispatches)" -eq 0 ]'

echo "=== GitHub goes quiet while waiting ==="
reset; run_ 1 queued "" | runs > "$F/runs"; : > "$F/then-down"; DEVICE_GATE_WAIT_SECS=1 dg
check "quiet to the end of the wait: exit 69, neither a pass nor a fail" \
  eval 'inline DEVICE_GATE_UNREADABLE && [ "$(dispatches)" -eq 0 ]'
reset; run_ 1 queued "" | runs > "$F/runs"; run_ 1 completed success | runs > "$F/runs-then"; echo 6 > "$F/then-down"; green_jobs 1; dg
check "quiet, then back: waited out and passed on the green" eval 'passed && [ "$(n_calls "device-gate.yml/runs")" -gt 6 ]'
reset; run_ 1 queued "" | runs > "$F/runs"; run_ 1 completed failure | runs > "$F/runs-then"; echo 6 > "$F/then-down"; red_jobs 1; dg
check "quiet, then back red: red" stops DEVICE_GATE_RED

echo "=== the PR itself ==="
reset; pr_json '.isCrossRepository=true'; dg
check "a fork's PR: refused, nothing started" eval 'stops DEVICE_GATE_FORK && [ "$(dispatches)" -eq 0 ]'
reset; pr_json '.baseRefName="work/other"'; run_ 1 completed success | runs > "$F/runs"; green_jobs 1; dg
check "a stacked PR: refused" stops STACKED_PR
reset; pr_json '.headRefOid="'"$BASE_SHA"'"'; run_ 1 completed success | runs > "$F/runs"; green_jobs 1; dg
check "the PR was pushed to since: refused" stops DEVICE_GATE_HEAD_MOVED

reset; run_ 1 completed failure | runs > "$F/runs"; red_jobs 1
OUT="$(cd "$R/app" && PATH="$BIN:$PATH" "$DG" wait --pr 7 --head "$H" 2>"$W/err")"; RC=$?; ERR="$(cat "$W/err")"
check "called from a folder inside the repo, the test is still needed" stops DEVICE_GATE_RED

echo "=== two lands at once ==="
reset; run_ 3 in_progress "" | runs > "$F/on-dispatch"; run_ 3 completed success | runs > "$F/later"; green_jobs 3
for i in 1 2; do (cd "$R" && PATH="$BIN:$PATH" FAKE_DISPATCH_SLOW=1 "$DG" wait --pr 7 --head "$H" > "$W/two-$i" 2>/dev/null) & eval "P$i=\$!"; done
wait "$P1"; A=$?; wait "$P2"; B=$?; RC="$A$B"; OUT="$(cat "$W/two-1" "$W/two-2")"; ERR=""
check "both pass and only ONE run is started" eval '[ "$A$B" = 00 ] && [ "$(dispatches)" -eq 1 ]'
sleep 2   # the fake's late writer

echo "=== the list comes from the workflow, at the head and at main ==="
# main narrowed its list after this PR branched: only the PR's own workflow still names the file
set_main() { git -C "$R" checkout -q -B listed origin/main; gate_yml "$1" > "$R/.github/workflows/device-gate.yml"
  git -C "$R" commit -qam "main list"; git -C "$R" push -q origin HEAD:main; }
set_main "['package.json']"
pr ownlist 'echo c > app/screen.tsx'
reset; run_ 1 completed success | runs > "$F/runs"; green_jobs 1; dg
check "a file only the PR's own list names needs the test" passed
set_main "$BASE_PATHS"
pr narrow "gate_yml \"['nothing/**']\" > .github/workflows/device-gate.yml; echo n > app/screen.tsx"
reset; run_ 1 completed success | runs > "$F/runs"; green_jobs 1; dg
check "a PR that drops a path from its own list still needs the test for it" passed
pr renamed 'git mv app/screen.tsx docs/screen.tsx'
reset; run_ 1 completed success | runs > "$F/runs"; green_jobs 1; dg
check "a file moved out of the app needs the test" passed
pr removed 'rm .github/workflows/device-gate.yml; echo n > app/screen.tsx'; reset; dg
check "a PR that deletes the gate is refused" stops DEVICE_GATE_MISSING
pr unparsed 'printf "on: [\n" > .github/workflows/device-gate.yml'; reset; dg
check "a workflow that does not parse: could not verify" unsure

echo "=== the runs land leaves to this step ==="
H="$APP_H"; git -C "$R" push -qf origin "$H:refs/pull/7/head"
reset; { run_ 1 completed cancelled; run_ 2 completed success; run_ 3 completed success 1 '.head_sha="'"$BASE_SHA"'"'; } | runs > "$F/runs"; dg runs
check "runs: this head's run ids" eval '[ "$RC" -eq 0 ] && [ "$OUT" = "$(printf "1\n2")" ] && [ "$(dispatches)" -eq 0 ]'
pr docs2 'echo c > docs/a.md'; reset; run_ 1 completed failure | runs > "$F/runs"; dg runs
check "runs: a change the gate does not list keeps its checks judged as usual" eval '[ "$RC" -eq 0 ] && [ -z "$OUT" ]'
H="$APP_H"; git -C "$R" push -qf origin "$H:refs/pull/7/head"; reset; : > "$F/down-runs"; dg runs
check "runs: unreadable is could not verify" unsure

echo "=== every gate job the workflow calls is expected (an iPhone one and an iPad one) ==="
pr two "printf '  ipad:\n    uses: seq23/device-gate/.github/workflows/gate.yml@0123456789012345678901234567890123456789\n' >> .github/workflows/device-gate.yml"
phone() { job 11 "gate / run a" success; job 12 "gate / merge" success; }
reset; run_ 1 completed success | runs > "$F/runs"; { phone; job 21 "ipad / run a" success; job 22 "ipad / merge" success; } | jobs_ > "$F/jobs-1"; dg
check "both merges green: passes" passed
reset; run_ 1 completed success | runs > "$F/runs"; { phone; job 21 "ipad" skipped 0; } | jobs_ > "$F/jobs-1"; dg
check "a green run with no iPad job at all is red" eval 'stops DEVICE_GATE_JOB_MISSING && [ "$(dispatches)" -eq 0 ]'
check "…and names the job that is expected" grep -qF "ipad / merge" <<<"$OUT"
reset; run_ 1 completed success | runs > "$F/runs"; { phone; job 22 "ipad / merge" skipped 0; } | jobs_ > "$F/jobs-1"; dg
check "a skipped iPad result is a missing one" stops DEVICE_GATE_JOB_MISSING
reset; { run_ 1 completed success; run_ 2 completed success; } | runs > "$F/runs"
{ phone; } | jobs_ > "$F/jobs-1"; { phone; job 22 "ipad / merge" success; } | jobs_ > "$F/jobs-2"; dg
check "a newer run with both is the answer" passed
reset; { run_ 1 completed success; run_ 2 completed success; } | runs > "$F/runs"
{ phone; job 22 "ipad / merge" success; } | jobs_ > "$F/jobs-1"; { phone; } | jobs_ > "$F/jobs-2"; dg passed
check "after the merge: a newer run without the iPad job is not a pass" eval '[ "$RC" -eq 1 ]'
reset; run_ 1 completed failure | runs > "$F/runs"; { phone; job 21 "ipad / build" failure 0; job 22 "ipad / merge" failure 1; } | jobs_ > "$F/jobs-1"
echo '[{"message":"The job was not acquired by Runner of type hosted even after multiple attempts"}]' > "$F/ann-21"; dg
check "an iPad job that never got a Mac: in line, not red" inline DEVICE_GATE_NO_MAC
check "…and it reads not started" eval 'grep -qF "not started" <<<"$OUT" && ! grep -q DEVICE_GATE_RED <<<"$OUT"'
reset; run_ 1 completed failure | runs > "$F/runs"; { phone; job 21 "ipad / run a" failure; job 22 "ipad / merge" failure; } | jobs_ > "$F/jobs-1"; dg
check "a failed iPad test is red, whatever the iPhone one said" stops DEVICE_GATE_RED

echo "=== a repo with no gate on main ==="
git -C "$R" checkout -q -B plain "$BASE_SHA"; git -C "$R" rm -q .github/workflows/device-gate.yml; git -C "$R" commit -qm nogate
git -C "$R" push -qf origin HEAD:main; H="1111111111111111111111111111111111111111"; reset; dg
check "no gate on main: not needed, no GitHub call, the head is not even read" eval '[ "$RC" -eq 0 ] && [ -z "$OUT" ] && [ ! -s "$F/calls" ]'
dg runs
check "…and runs says nothing" eval '[ "$RC" -eq 0 ] && [ -z "$OUT" ] && [ ! -s "$F/calls" ]'

echo "=== the path patterns (GitHub's filter syntax) ==="
OUT="$(python3 - "$DG" <<'PY'
import importlib.machinery, importlib.util, sys
loader = importlib.machinery.SourceFileLoader("dg", sys.argv[1])
m = importlib.util.module_from_spec(importlib.util.spec_from_loader("dg", loader))
loader.exec_module(m)
cases = [("a/b/c.ts", ["a/**"], True), ("a.ts", ["**/*.ts"], True), ("x/a.ts", ["*.ts"], False),
         ("a.js", ["*.jsx?"], True), ("a.jsx", ["*.jsx?"], True), ("ab", ["a+b"], True), ("v2", ["v[0-9]"], True),
         ("a.md", ["**", "!**/*.md"], False), ("a.md", ["**", "!**/*.md", "a.md"], True),
         ("apps/x", ["app"], False), ("zzz", ["?x"], True), ("zzz", ["a[b"], True), ("a.b", ["a?b"], False)]
print(" ".join(f"{f}~{p}" for f, p, want in cases if m.listed(f, p) != want) or "all right")
PY
)"; RC=0; ERR=""
check "patterns" [ "$OUT" = "all right" ]

echo "$passes passed, $fails failed"
[ "$fails" -eq 0 ] && [ "$passes" -ge 45 ]

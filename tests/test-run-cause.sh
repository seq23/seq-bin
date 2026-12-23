#!/bin/bash
# The sweep says WHY a run ended badly, and calls nothing broken that was never tested (her words, 14 Dec 2026).
# Drives ci-sweep-probe.sh's own run_cause against a fake gh. RULE 0: zero cases examined is not a pass.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"; n=0; bad=0
export OWNER=seq23
eval "$(sed -n '/^run_cause() {/,/^}/p' "$ROOT/ci-sweep-probe.sh")"
gh() { case "$*" in
  *"run view"*) [ "$JOBS" = down ] && return 1; printf '%s' "$JOBS" ;;
  *annotations*) printf '%s\n' "$NOTE" ;; esac; }
want() { local got; got="$(run_cause r 1 "$3")"; n=$((n + 1))
  if [ "${got%%	*}" = "$1" ] && [[ "$got" == *"$2"* ]]; then echo "  ok  $1: $2"; else echo "  FAIL wanted $1 ($2), got: $got"; bad=$((bad + 1)); fi; }
cut='{"jobs":[{"name":"preview","conclusion":"cancelled","databaseId":7,"steps":[]}]}'
JOBS="$cut" NOTE='The job was not acquired by Runner of type hosted even after multiple attempts'; want NO_MACHINE "nothing was tested" failure
JOBS="$cut" NOTE='The job has exceeded the maximum execution time of 10m0s'; want TIMEOUT "ran out of time (10m0s)" cancelled
JOBS="$cut" NOTE='The run was canceled by @seq23.'; want STOPPED "nothing was proven" cancelled
JOBS="$cut" NOTE=''; want UNKNOWN "could not be read" cancelled
JOBS=down NOTE=''; want UNKNOWN "could not be read" failure
# A step that failed is a break even when another job had no machine.
JOBS='{"jobs":[{"name":"t","conclusion":"failure","databaseId":8,"steps":[{"name":"Unit tests","conclusion":"failure"}]}]}' NOTE='The job was not acquired by Runner of type hosted'; want BROKE 'failed at the step "Unit tests"' failure
# The device gate, as GitHub records it (23 Dec): no Mac ever takes the job, and the ubuntu `merge` job after it fails at a step.
merge='{"name":"gate / merge","conclusion":"failure","databaseId":9,"steps":[{"name":"One result for every check","conclusion":"failure"}]}'
JOBS='{"jobs":[{"name":"gate / device","conclusion":"cancelled","databaseId":7,"steps":[]},'"$merge"']}'
NOTE='The job was not acquired by Runner of type hosted even after multiple attempts'; want NO_MACHINE "nothing was tested" failure
# The same merge step with every Mac job run is a real red, and a failed device step is the one named.
NOTE=''; want BROKE 'failed at the step "One result for every check"' failure
JOBS='{"jobs":[{"name":"gate / device","conclusion":"failure","databaseId":7,"steps":[{"name":"Drive the app","conclusion":"failure"}]},'"$merge"']}'
NOTE='The job was not acquired by Runner of type hosted'; want BROKE 'failed at the step "Drive the app"' failure
echo "OUTPUT test-run-cause: $n cases, $bad failed"; [ "$n" -eq 9 ] && [ "$bad" -eq 0 ]

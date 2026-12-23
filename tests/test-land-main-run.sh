#!/bin/bash
# Which run of main land watches after the merge (23 Dec 2026). Three landed web and server changes sat for hours
# watching main's "Device gate (Simulator)", which was in line for a Mac, while every other check on main was green.
# When the merged head's own iPhone test passed, or none was needed, that run is never the one watched; the repo's CI
# run is. Evals land's own blocks against a real git repo (workflows on origin/main) and a fake gh that serves files.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
export LAND="$HERE/../land"
block() { sed -n "/^# --- $1 begin/,/^# --- $1 end/p" "$LAND"; }
for b in deploy_gates ci_run pick_run skip_iphone merge_run; do
  [ -n "$(block "$b")" ] || { echo "FAIL: land no longer carries the $b block"; exit 1; }
done
W="$(mktemp -d)"; export W; trap 'rm -rf "$W"' EXIT
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
mkdir -p "$W/bin" "$W/repo/.github/workflows"
git -C "$W/repo" init -q

# fake gh: `run list` and `pr checks` are a fixture through the -q filter or printed whole; `pr view` answers per field.
cat > "$W/bin/gh" <<'SH'
#!/bin/bash
q=""; all="$*"; while [ $# -gt 0 ]; do [ "$1" = "-q" ] && q="$2"; shift; done
case "$all" in
  "run list "*) jq -r "$q" "$W/runs.json" ;;
  "pr checks "*) cat "$W/checks.json" ;;
  "pr view "*headRefOid*) [ -f "$W/no-head" ] && exit 1; echo 1111111111111111111111111111111111111111 ;;
  "pr view "*mergeCommit*) echo mmmmmmm ;;
  "run view "*) echo CodeQL ;;
  *) echo "fake gh: unknown call: $all" >&2; exit 1 ;;
esac
SH
chmod +x "$W/bin/gh"

wf() { printf 'name: %s\non:\n  %s:\n    branches: [main]\njobs: {}\n' "$1" "$2"; }   # name, event
repo_with() { # file=name=event...: origin/main carries exactly these workflows
  local spec f rest
  rm -rf "$W/repo/.github"; mkdir -p "$W/repo/.github/workflows"
  for spec in "$@"; do
    f="${spec%%=*}"; rest="${spec#*=}"
    wf "${rest%%=*}" "${rest#*=}" > "$W/repo/.github/workflows/$f.yml"
  done
  git -C "$W/repo" add -A; git -C "$W/repo" commit -qm w --allow-empty
  git -C "$W/repo" update-ref refs/remotes/origin/main HEAD
}
run() { # id sha workflow status
  jq -nc --argjson i "$1" --arg s "$2" --arg w "$3" --arg st "$4" '{databaseId:$i,headSha:$s,event:"push",name:$w,workflowName:$w,status:$st}'
}
runs() { jq -sc . > "$W/runs.json"; }
checks() { jq -sc 'map({workflow:.[0:(index("="))],link:("https://github.com/o/r/actions/runs/" + .[(index("=")+1):] + "/job/1")})' <<<"$(printf '"%s"\n' "$@")" > "$W/checks.json"; }

# land's path through step 4, up to the run it chooses. $1: what `device_gate passed` exits with
chose() {
  : > "$W/said"; : > "$W/asked"
  OUT="$(cd "$W/repo" && PATH="$W/bin:$PATH" GATE_RC="$1" bash -c '
    set -uo pipefail
    block() { sed -n "/^# --- $1 begin/,/^# --- $1 end/p" "$LAND"; }
    say() { printf "%s\n" "$*" >> "$W/said"; }
    device_gate() { echo "$*" >> "$W/asked"; return "$GATE_RC"; }
    PR=7; MERGESHA=mmmmmmm; LAND_RUN_APPEAR_SECS=0; RUNID=""; E2E_WF=""; GREEN="main is green"
    PR_RUNID=900; PR_WF=CodeQL          # what the first-listed check gave
    eval "$(block deploy_gates)"; eval "$(block ci_run)"; eval "$(block pick_run)"; eval "$(block skip_iphone)"
    eval "$(block merge_run)"
    printf "RID=%s PR_WF=%s PR_RUNID=%s GREEN=%s\n" "$RID" "$PR_WF" "$PR_RUNID" "$GREEN"
  ' 2>&1)"
  SAID="$(cat "$W/said")"; ASKED="$(cat "$W/asked")"
}
fails=0; passes=0
check() { local label="$1"; shift
  if "$@"; then echo "  ok   $label"; passes=$((passes+1))
  else echo "  FAIL $label"; echo "       out=$OUT said=$SAID"; fails=$((fails+1)); fi
}
rid() { grep -q "^RID=$1 " <<<"$OUT"; }
DG="Device gate (Simulator)"
APP=("device-gate=$DG=push" "ci=App checks=push")
checks "CodeQL=900" "$DG=901" "App checks=902"
{ run 30 mmmmmmm "$DG" queued; run 20 mmmmmmm "App checks" completed; run 21 mmmmmmm CodeQL completed; run 10 older "App checks" completed; } | runs

echo "=== the PR's own iPhone test passed ==="
repo_with "${APP[@]}"; chose 0
check "main's iPhone run is not watched: the CI run of the merge is" rid 20
check "one line says it is still going and is not waited for" \
  eval '[ "$(grep -c . <<<"$SAID")" -eq 1 ] && grep -q "run 30 is still going and is not waited for" <<<"$SAID"'
check "the CI run judges the PR, and its own run id is the one named" grep -q "PR_WF=App checks PR_RUNID=902 " <<<"$OUT"
check "green is not claimed for the iPhone run" grep -q "GREEN=main is green (its iPhone run is not waited for)" <<<"$OUT"
check "land asks about the merged PR's head" test "$ASKED" = "passed --pr 7 --head 1111111111111111111111111111111111111111"

echo "=== none was needed, so main started no iPhone run ==="
{ run 20 mmmmmmm "App checks" completed; run 10 older "$DG" queued; } | runs; chose 0
check "the CI run is watched and no line is printed about a run that is not there" eval 'rid 20 && [ -z "$SAID" ] && grep -q "GREEN=main is green$" <<<"$OUT"'
{ run 30 mmmmmmm "$DG" completed; run 20 mmmmmmm "App checks" completed; } | runs; chose 0
check "a finished iPhone run is said to have ended, not to be going" grep -q "run 30 has ended" <<<"$SAID"

echo "=== the PR's iPhone test did NOT pass: as before ==="
{ run 30 mmmmmmm "$DG" queued; run 20 mmmmmmm "App checks" completed; run 21 mmmmmmm CodeQL completed; } | runs; chose 1
check "the run is picked by the first check's workflow, as before, with no CI preference" eval 'rid 21 && grep -q "PR_WF=CodeQL " <<<"$OUT"'
check "and nothing is said about not waiting" test -z "$SAID"
{ run 30 mmmmmmm "$DG" queued; run 20 mmmmmmm "App checks" completed; } | runs; chose 1
check "as before: with no run of that workflow, the newest run is watched, the iPhone one" rid 30
{ run 30 mmmmmmm "$DG" queued; run 20 mmmmmmm "App checks" completed; } | runs; : > "$W/no-head"; chose 0; rm "$W/no-head"
check "a head that cannot be read counts as not passed" rid 30

echo "=== the iPhone run is kept when there is nothing else to watch ==="
{ run 30 mmmmmmm "$DG" queued; run 10 older "App checks" completed; } | runs; chose 0
check "only the iPhone run ran on this merge: it is watched, never an older commit's run" eval 'rid 30 && [ -z "$SAID" ]'
{ run 30 mmmmmmm "$DG" queued; run 22 mmmmmmm "Indexing" completed; } | runs; chose 0
check "no CI run on this merge (a paths filter): the other run is watched, not the newer iPhone one" rid 22
repo_with "device-gate=$DG=push" "ci=App checks=pull_request"
{ run 30 mmmmmmm "$DG" queued; run 20 mmmmmmm Nightly completed; } | runs; chose 0
check "a repo whose CI does not run on a push has no CI run to watch instead: as before" eval 'rid 30 && [ -z "$ASKED" ]'
repo_with "${APP[@]}" "deploy=Deploy=workflow_dispatch"
printf 'name: Deploy\non:\n  workflow_run:\n    workflows: ["%s"]\n    types: [completed]\njobs: {}\n' "$DG" > "$W/repo/.github/workflows/deploy.yml"
git -C "$W/repo" add -A; git -C "$W/repo" commit -qm d; git -C "$W/repo" update-ref refs/remotes/origin/main HEAD
{ run 30 mmmmmmm "$DG" queued; run 20 mmmmmmm "App checks" completed; } | runs; chose 0
check "a deploy that waits for the iPhone run keeps waiting for it" eval 'rid 30 && [ -z "$SAID" ]'

echo "=== a repo with no iPhone test ==="
checks "CodeQL=900" "Validate=903"
repo_with "validate=Validate=push" "codeql=CodeQL=push"
{ run 41 mmmmmmm CodeQL completed; run 40 mmmmmmm Validate completed; } | runs; chose 1
check "the repo's CI run is watched, not the first-listed check's (CodeQL)" rid 40
check "and the gate helper is never asked" test -z "$ASKED"
checks "Fast checks=904"
repo_with "check=\"Fast checks\"=push"
{ run 41 mmmmmmm CodeQL completed; run 40 mmmmmmm "Fast checks" completed; } | runs; chose 1
check "check.yml names it too, quoted or not" rid 40
repo_with "codeql=CodeQL=push"
{ run 41 mmmmmmm CodeQL completed; run 40 mmmmmmm Other completed; } | runs; chose 1
check "no validate, ci or check workflow: the first check's workflow, as before" rid 41

echo "OUTPUT test-land-main-run: $passes passed, $fails failed"
[ "$fails" -eq 0 ] && [ "$passes" -ge 19 ]

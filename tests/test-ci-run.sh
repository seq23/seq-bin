#!/bin/bash
# shellcheck disable=SC2016,SC2034  # the checks are eval strings, expanded when they run
# ci-run against a real git push to a local bare repo and a fake gh, offline. The real wait-runs does the waiting.
# Proves: green only when every run for the exact pushed commit passed; red prints the failed log and a named stop;
# still running, no run at all, gh down, no open PR or a conflicting PR are each a named stop and never green; a
# commit with no run stops after the appear bound, not the whole wait; a dirty tree, main, a default branch, a
# detached head or a rejected push stop before any wait, and the remote is never force-pushed.
set -uo pipefail
HERE="$(cd "$(dirname "$0")/.." && pwd)"; CR="${CR_UNDER_TEST:-$HERE/ci-run}"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
fails=0; passes=0
check() { local label="$1"; shift; if "$@"; then passes=$((passes+1)); else echo "  FAIL $label"; fails=$((fails+1)); tail -5 "$W/out" 2>/dev/null | sed 's/^/    | /'; fi; }
cat > "$W/gh" <<'EOF'
#!/bin/bash
# `pr list` prints $D/prs.json; `api` poll k reads $D/poll-k.json (the last one repeats); `run view` prints a log.
D="$FAKE_DIR"; printf '%s\n' "$*" >> "$D/calls"
[ "$1" = run ] && { echo "build	Run tests	Error: assertion failed in run $3"; exit 0; }
if [ "$1" = pr ]; then [ -n "${FAKE_PR_DOWN:-}" ] && { echo "HTTP 502: Bad Gateway" >&2; exit 1; }; f="$D/prs-$(grep -c "^pr " "$D/calls").json"; [ -f "$f" ] || f="$D/prs.json"; cat "$f"; exit 0; fi
[ -n "${FAKE_API_DOWN:-}" ] && { echo "HTTP 502: Bad Gateway" >&2; exit 1; }
n=$(( $(cat "$D/polls" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$D/polls"
f="$D/poll-$n.json"; [ -f "$f" ] || f="$(ls "$D"/poll-*.json | sort -V | tail -1)"
cat "$f"
EOF
chmod +x "$W/gh"

run() { printf '{"id":1,"name":"CI","status":"%s","conclusion":%s,"event":"pull_request","html_url":"https://github.com/o/r/actions/runs/1"}' "$1" "$2"; }
GREEN="$(run completed '"success"')"; RED="$(run completed '"failure"')"; BUSY="$(run in_progress null)"
PR='[{"url":"https://github.com/o/r/pull/7","mergeable":"MERGEABLE"}]'

# a fresh bare remote and a clone on a feature branch whose origin is written as a GitHub address
repo() {
  rm -rf "$W/bare.git" "$W/co" "$W/f"; mkdir -p "$W/f"
  git init -q --bare -b main "$W/bare.git"
  git init -q -b main "$W/co"
  git -C "$W/co" config user.name t; git -C "$W/co" config user.email t@example.invalid
  git -C "$W/co" remote add origin https://github.com/o/r.git
  git -C "$W/co" config "url.$W/bare.git.insteadOf" https://github.com/o/r.git
  echo one > "$W/co/a"; git -C "$W/co" add a; git -C "$W/co" commit -q -m one
  git -C "$W/co" push -q origin main
  git -C "$W/co" switch -q -c feat/x
  echo two >> "$W/co/a"; git -C "$W/co" commit -q -am two
  echo "$PR" > "$W/f/prs.json"
  : > "$W/out"
}
polls() { local i=1; for p in "$@"; do printf '{"workflow_runs":[%s]}' "$p" > "$W/f/poll-$i.json"; i=$((i+1)); done; }
head_sha() { git -C "$W/co" rev-parse HEAD; }
remote_sha() { git -C "$W/bare.git" rev-parse -q --verify "refs/heads/${1:-feat/x}" || echo none; }
cr() { (cd "${IN:-$W/co}" && FAKE_DIR="$W/f" WAIT_RUNS_GH="$W/gh" WAIT_RUNS_MIN_POLL=1 CI_RUN_APPEAR_SECS="${APPEAR:-3}" timeout 40 "$CR" --poll 1 --timeout "${T:-5}" "$@") > "$W/out" 2>&1; echo $?; }
last() { tail -1 "$W/out"; }
asked() { local n; n="$(grep -c "^api " "$W/f/calls" 2>/dev/null)"; echo "${n:-0}"; }

repo; polls "$GREEN"; rc="$(cr)"
check "green: exit 0 and the last line says so, with the PR" eval '[ "$rc" = 0 ] && [[ "$(last)" == "CI-RUN VERDICT: GREEN exit 0 "*"/pull/7)" ]]'
check "…the branch was pushed at the exact HEAD" eval '[ "$(remote_sha)" = "$(head_sha)" ]'
check "…and the runs asked for are that commit's" grep -q "head_sha=$(head_sha)&" "$W/f/calls"
check "…and the PR asked for is this branch's" grep -q "^pr list -R o/r --head feat/x --state open" "$W/f/calls"

repo; polls "$GREEN" "$GREEN,${RED/\"id\":1/\"id\":2}"; rc="$(cr)"
check "a second workflow that shows up after the first passed, and fails: red, not green" eval '[ "$rc" = 1 ] && [[ "$(last)" == "NAMED STOP [CI_RED]"* ]]'

repo; polls "$GREEN"; echo '[{"url":"https://github.com/o/r/pull/7","mergeable":"UNKNOWN"}]' > "$W/f/prs.json"
echo '[{"url":"https://github.com/o/r/pull/7","mergeable":"CONFLICTING"}]' > "$W/f/prs-2.json"; rc="$(cr)"
check "a conflict GitHub only reports after the wait: PR_CONFLICT, never green" eval '[ "$rc" = 75 ] && [[ "$(last)" == "NAMED STOP [PR_CONFLICT]"* ]] && ! grep -q "CI-RUN VERDICT: GREEN" "$W/out"'

repo; polls "$RED"; rc="$(cr)"
check "red: exit 1 and a named stop as the last line" eval '[ "$rc" = 1 ] && [[ "$(last)" == "NAMED STOP [CI_RED] exit 1:"* ]]'
check "…with the failed log's lines above it" grep -q "assertion failed in run 1" "$W/out"

repo; polls "$BUSY"; rc="$(T=4 APPEAR=2 cr)"
check "still running when the wait ends: exit 2, CI_TIMEOUT, never green" eval '[ "$rc" = 2 ] && [[ "$(last)" == "NAMED STOP [CI_TIMEOUT]"* ]] && ! grep -q "CI-RUN VERDICT: GREEN" "$W/out"'

repo; polls "$BUSY" "$BUSY" "$BUSY" "$BUSY" "$GREEN"; rc="$(T=20 APPEAR=2 cr)"
check "a run slower than the appear bound is still waited on to the end: green" eval '[ "$rc" = 0 ] && [[ "$(last)" == "CI-RUN VERDICT: GREEN"* ]]'

repo; polls ""; SECONDS=0; rc="$(T=600 APPEAR=3 cr)"
check "no run at all for the commit: exit 75 CI_UNKNOWN after the appear bound, not the whole wait, never green" \
  eval '[ "$rc" = 75 ] && [[ "$(last)" == "NAMED STOP [CI_UNKNOWN]"* ]] && [ "$SECONDS" -lt 30 ] && grep -q "no workflow run found" "$W/out"'

repo; polls "$GREEN"; rc="$(FAKE_API_DOWN=1 T=2 cr)"
check "gh down while reading runs: exit 75 CI_UNKNOWN, never green" eval '[ "$rc" = 75 ] && [[ "$(last)" == "NAMED STOP [CI_UNKNOWN]"* ]]'

repo; polls "$GREEN"; rc="$(FAKE_PR_DOWN=1 cr)"
check "gh down while reading the PR: exit 75 CI_UNKNOWN, no run is trusted" eval '[ "$rc" = 75 ] && [[ "$(last)" == "NAMED STOP [CI_UNKNOWN]"* ]] && [ "$(asked)" = 0 ]'

repo; polls "$GREEN"; echo "not json" > "$W/f/prs.json"; rc="$(cr)"
check "a PR answer it cannot read: exit 75 CI_UNKNOWN" eval '[ "$rc" = 75 ] && [[ "$(last)" == "NAMED STOP [CI_UNKNOWN]"* ]]'

repo; polls "$GREEN"; echo "[]" > "$W/f/prs.json"; rc="$(cr)"
check "no open PR: exit 75 NO_PR even though a run is green (PR suites never ran)" eval '[ "$rc" = 75 ] && [[ "$(last)" == "NAMED STOP [NO_PR]"* ]] && [ "$(asked)" = 0 ]'
check "…and the branch is pushed, so the PR can be opened" eval '[ "$(remote_sha)" = "$(head_sha)" ]'

repo; polls "$GREEN"; echo '[{"url":"https://github.com/o/r/pull/7","mergeable":"CONFLICTING"}]' > "$W/f/prs.json"; rc="$(cr)"
check "a conflicting PR: exit 75 PR_CONFLICT (GitHub runs no PR checks on it)" eval '[ "$rc" = 75 ] && [[ "$(last)" == "NAMED STOP [PR_CONFLICT]"* ]] && [ "$(asked)" = 0 ]'

repo; polls "$GREEN"; echo more >> "$W/co/a"; rc="$(cr)"
check "an uncommitted change: exit 65 UNCOMMITTED, naming the file, nothing pushed, nothing waited on" \
  eval '[ "$rc" = 65 ] && [[ "$(last)" == "NAMED STOP [UNCOMMITTED]"*": a" ]] && [ "$(remote_sha)" = none ] && [ "$(asked)" = 0 ]'

repo; polls "$GREEN"; echo new > "$W/co/test-new.sh"; rc="$(cr)"
check "a new file never added: exit 65 UNCOMMITTED" eval '[ "$rc" = 65 ] && [[ "$(last)" == *"test-new.sh" ]] && [ "$(remote_sha)" = none ]'

repo; polls "$GREEN"; git -C "$W/co" switch -q main; echo m >> "$W/co/a"; git -C "$W/co" commit -q -am m; before="$(remote_sha main)"; rc="$(cr)"
check "on main: exit 65 ON_MAIN and origin's main is untouched" eval '[ "$rc" = 65 ] && [[ "$(last)" == "NAMED STOP [ON_MAIN]"* ]] && [ "$(remote_sha main)" = "$before" ]'

repo; polls "$GREEN"; git -C "$W/co" switch -q -c trunk; git -C "$W/co" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/trunk; rc="$(cr)"
check "on a default branch with another name: exit 65 ON_MAIN, not pushed" eval '[ "$rc" = 65 ] && [[ "$(last)" == "NAMED STOP [ON_MAIN]"* ]] && [ "$(remote_sha trunk)" = none ]'

repo; polls "$GREEN"; git -C "$W/co" switch -q --detach; rc="$(cr)"
check "a detached head: exit 65 DETACHED_HEAD" eval '[ "$rc" = 65 ] && [[ "$(last)" == "NAMED STOP [DETACHED_HEAD]"* ]]'

repo; polls "$GREEN"
git -C "$W/co" push -q origin HEAD:refs/heads/feat/x
git -C "$W/co" commit -q --amend -m rewritten
theirs="$(remote_sha)"; rc="$(cr)"
check "a rejected push: exit 65 PUSH_FAILED, never forced, nothing waited on" \
  eval '[ "$rc" = 65 ] && [[ "$(last)" == "NAMED STOP [PUSH_FAILED]"* ]] && [ "$(remote_sha)" = "$theirs" ] && [ "$(asked)" = 0 ]'

repo; polls "$GREEN"; git -C "$W/co" remote set-url origin https://x-token:s3cret@example.com/o/r.git; rc="$(cr)"
check "an origin that is not GitHub: exit 65 NOT_GITHUB, and a token in the address is never printed" \
  eval '[ "$rc" = 65 ] && [[ "$(last)" == "NAMED STOP [NOT_GITHUB]"*"https://example.com/o/r.git"* ]] && ! grep -q s3cret "$W/out"'

repo; polls "$GREEN"; git -C "$W/co" remote set-url origin git@github.com:o/r.git
git -C "$W/co" config --add "url.$W/bare.git.insteadOf" git@github.com:o/r.git; rc="$(cr)"
check "an ssh origin is read as the same repo" eval '[ "$rc" = 0 ] && grep -q "^pr list -R o/r " "$W/f/calls"'

repo; mkdir -p "$W/plain"; rc="$(IN="$W/plain" GIT_CEILING_DIRECTORIES="$W" cr)"
check "outside a checkout: exit 65 NOT_A_CHECKOUT" eval '[ "$rc" = 65 ] && [[ "$(last)" == "NAMED STOP [NOT_A_CHECKOUT]"* ]]'

repo; polls "$GREEN"; cp "$CR" "$W/alone-ci-run"; rc="$(CR="$W/alone-ci-run" cr)"
check "wait-runs missing beside it: exit 75 CI_UNKNOWN, never green, nothing pushed" \
  eval '[ "$rc" = 75 ] && [[ "$(last)" == "NAMED STOP [CI_UNKNOWN]"* ]] && [ "$(remote_sha)" = none ]'

repo; rc="$(cr --force 1)"
check "an unknown flag: exit 64, nothing pushed" eval '[ "$rc" = 64 ] && [ "$(remote_sha)" = none ]'

echo "ci-run: $passes ok, $fails failed"
[ "$fails" = 0 ] && [ "$passes" -gt 0 ]

#!/bin/bash
# land --batch (her yes 18 Dec 2026): several green PRs that change different files land together, with ONE run of main and
# ONE deploy; a red main reverts the whole batch at once and finds the one that broke it. This drives the REAL land script
# (the real still_ready, merge_pr, queue_wait, merged_dues, revert and re-land code) in a throw-away git repo with a real local
# origin, a fake `gh` on PATH, and a fake child for the per-PR gates and the one run of main (LAND_BATCH_CHILD). The fake
# "main run" is red when the origin's main holds a file named bad.txt, so a revert really turns it green.
# LAND_UNDER_TEST points the whole file at another copy of land: that is how each mutation proof is run.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
LAND="${LAND_UNDER_TEST:-$HERE/../land}"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
fail=0; ok() { echo "ok: $1"; }; bad() { echo "FAIL: $1"; fail=1; }

# ---- A. the plan: which PRs may share a batch (the block, evaluated verbatim) ----
eval "$(sed -n '/^# --- batch plan begin/,/^# --- batch plan end/p' "$LAND")"
tab() { printf '%s\t' "$@" | sed 's/\t$//'; echo; }
plan() { { while [ $# -gt 0 ]; do printf '%s\n' "$1"; shift; done; } | batch_plan | grep -v '^WHY'; }
p="$(plan "$(tab 1 a.txt)" "$(tab 2 b.txt)")"
[ "$p" = "BATCH 1 1 2" ] && ok "two PRs on different files share one batch" || bad "non-overlapping PRs were not batched: $p"
p="$(plan "$(tab 1 a.txt b.txt)" "$(tab 2 b.txt c.txt)" "$(tab 3 d.txt)")"
[ "$p" = "$(printf 'BATCH 1 1 3\nBATCH 2 2')" ] && ok "a shared file splits the batch (#2 waits for the next one)" || bad "overlap not split: $p"
p="$(plan "$(tab 1 migrations/001.sql)" "$(tab 2 migrations/002.sql)" "$(tab 3 src/x.js)")"
[ "$p" = "$(printf 'BATCH 1 1 3\nBATCH 2 2')" ] && ok "two migration PRs never share a batch, even on different files" || bad "migrations shared a batch: $p"
for f in .github/workflows/x.yml wrangler.toml apps/w/wrangler.jsonc e2e/a.spec.js deploy.sh playwright.config.ts; do
  p="$(plan "$(tab 1 migrations/001.sql)" "$(tab 2 "$f")")"
  [ "$p" = "$(printf 'BATCH 1 1\nBATCH 2 2')" ] || bad "migrations and $f shared a batch: $p"
done; ok "migrations, workflows, wrangler config, e2e and deploy scripts are each one-per-batch"
p="$(plan "$(tab 1)" "$(tab 2 a.txt)")"
[ "$p" = "$(printf 'DROP 1 its changed files could not be read in full, so it cannot be compared with the others\nBATCH 1 2')" ] \
  && ok "a PR whose files could not be read is dropped from the plan and named, never guessed" || bad "unread file list not dropped: $p"

# ---- B. the real script in a throw-away repo ----
mkdir -p "$T/bin" "$T/state" "$T/home/.cache"
git init -q --bare -b main "$T/origin.git"
git clone -q "$T/origin.git" "$T/gw" 2>/dev/null; git -C "$T/gw" config user.email t@example.test; git -C "$T/gw" config user.name T
echo base > "$T/gw/base.txt"; git -C "$T/gw" add -A; git -C "$T/gw" commit -qm base; git -C "$T/gw" push -q origin HEAD:main
git clone -q "$T/origin.git" "$T/seq-bin"; git -C "$T/seq-bin" config user.email t@example.test; git -C "$T/seq-bin" config user.name T
S="$T/state"
cat > "$T/bin/gh" <<'SH'
#!/bin/bash
# fake gh: PR json in $S/pr-<n>.json; a merge really commits to the local origin
S="$FAKE_STATE"; O="$S/../origin.git"; G="$S/../gw"
echo "$*" >> "$S/gh.log"
view() { local n="$1" q=""; shift; while [ $# -gt 0 ]; do [ "$1" = "-q" ] && q="$2"; shift; done
  [ -f "$S/pr-$n.json" ] || { echo "no such PR" >&2; exit 1; }
  if [ -n "$q" ]; then jq -r "$q" "$S/pr-$n.json"; else cat "$S/pr-$n.json"; fi; }
case "$1 $2" in
  "pr view") n="$3"; shift 3; view "$n" "$@" ;;
  "pr checks") n="$3"; [ -f "$S/checks-$n.json" ] && cat "$S/checks-$n.json" || echo '[{"name":"test","bucket":"pass","link":"x"}]' ;;
  "pr merge") n="$3"; [ -f "$S/mergefail-$n" ] && { echo "GraphQL: Pull Request is not mergeable" >&2; exit 1; }
    echo "$n" >> "$S/merges"
    git -C "$G" pull -q origin main 2>/dev/null
    if [ -f "$S/branch-$n" ]; then git -C "$G" fetch -q origin "$(cat "$S/branch-$n")"; git -C "$G" merge --squash -q FETCH_HEAD >/dev/null 2>&1 || { echo conflict >&2; exit 1; }
    else for f in $(cat "$S/files-$n"); do mkdir -p "$G/$(dirname "$f")"; echo "pr $n" >> "$G/$f"; done; fi
    git -C "$G" add -A; git -C "$G" commit -qm "PR $n (#$n)" && git -C "$G" push -q origin HEAD:main
    sha="$(git -C "$G" rev-parse HEAD)"; jq --arg s "$sha" '.state="MERGED" | .mergeCommit={oid:$s}' "$S/pr-$n.json" > "$S/x" && mv "$S/x" "$S/pr-$n.json" ;;
  "pr create") head=""; title=""; body=""; shift 2
    while [ $# -gt 0 ]; do case "$1" in --head) head="$2"; shift ;; --title) title="$2"; shift ;; --body) body="$2"; shift ;; esac; shift; done
    n=$(( $(cat "$S/next" 2>/dev/null || echo 100) + 1 )); echo "$n" > "$S/next"; echo "$head" > "$S/branch-$n"
    jq -n --arg t "$title" --arg b "$body" --arg h "$(git -C "$O" rev-parse "refs/heads/$head")" \
      '{title:$t,body:$b,headRefOid:$h,state:"OPEN",mergeable:"MERGEABLE",mergeStateStatus:"CLEAN",mergeCommit:null,files:[],changedFiles:0,additions:3,deletions:0,comments:[],commits:[],labels:[],author:{login:"x"},url:"u",createdAt:"2026-12-18T00:00:00Z",headRefName:"b"}' > "$S/pr-$n.json"
    echo "https://github.com/o/r/pull/$n" ;;
  "api repos/{owner}/{repo}/commits/main") [ -f "$S/main-unreadable" ] && { echo "HTTP 502" >&2; exit 1; }; git -C "$O" rev-parse refs/heads/main ;;
  "run list") : ;;
  *) echo "fake gh: unhandled $*" >&2; exit 1 ;;
esac
SH
chmod +x "$T/bin/gh"
# a clock that stands still: two reverts in one second must still get two branch names (CI is fast enough to do that)
REALDATE="$(command -v date)"
cat > "$T/bin/date" <<SH
#!/bin/bash
if [ "\$1" = "+%Y%m%d-%H%M%S" ]; then echo 20261218-120000; else exec "$REALDATE" "\$@"; fi
SH
chmod +x "$T/bin/date"
cat > "$T/child.sh" <<'SH'
#!/bin/bash
# fake child land: gates (--gate-only) and the one run of main (anything else)
S="$FAKE_STATE"; pr="$1"; shift
echo "$pr $*" >> "$S/child.log"
if [[ "$*" == *--gate-only* ]]; then
  head="$(jq -r .headRefOid "$S/pr-$pr.json")"
  case "$(cat "$S/gate-$pr" 2>/dev/null || echo ok)" in
    ok) printf 'BATCH-GATE READY %s %s\n' "$pr" "$head" | tee "$LAND_BATCH_GATE_FILE"; exit 0 ;;
    solo) printf 'BATCH-GATE SOLO %s %s\n' "$pr" "$head" | tee "$LAND_BATCH_GATE_FILE"; exit 0 ;;
    forged) printf 'BATCH-GATE READY %s %s\n' "$pr" "$head"; exit 0 ;;                 # said on screen, never to the file
    wrongpr) printf 'BATCH-GATE READY 999 %s\n' "$head" > "$LAND_BATCH_GATE_FILE"; exit 0 ;;
    unknown) echo "  what happened: GitHub did not answer"; exit 75 ;;
    inline) echo "NAMED STOP [DEVICE_GATE_IN_LINE] still in line for a Mac"; exit 69 ;;
    *) printf 'STOPPED: gate\n  what happened: PR #%s has no Review class line\n' "$pr"; exit 1 ;;
  esac
fi
[ -f "$S/unsure" ] && { echo "  what happened: the run was cancelled"; exit 75; }
# a re-land or revert PR is merged by the real land child; do the same here, then judge main
[ -f "$S/branch-$pr" ] && [ "$(jq -r .state "$S/pr-$pr.json")" = OPEN ] && gh pr merge "$pr" --squash >/dev/null
if git -C "$S/../origin.git" cat-file -e main:bad.txt 2>/dev/null; then echo failure > "$LAND_BATCH_VERDICT_FILE"; echo "STOPPED: main is failure"; exit 1; fi
echo "LANDED — #$pr is merged, main is green, and it is in production."; exit 0
SH
chmod +x "$T/child.sh"
newpr() { # $1 number $2.. files it changes
  local n="$1"; shift; echo "$*" > "$S/files-$n"
  jq -n --arg h "$(printf '%040d' "$n")" --argjson f "$(printf '%s\n' "$@" | jq -R '{path:.}' | jq -s .)" --arg b "## Self-review
Forms: none — x
Outcome: none — test only" \
    '{title:"PR",body:$b,headRefOid:$h,state:"OPEN",mergeable:"MERGEABLE",mergeStateStatus:"CLEAN",mergeCommit:null,files:$f,changedFiles:($f|length),additions:3,deletions:0,comments:[],commits:[],labels:[],author:{login:"x"},url:"u",createdAt:"2026-12-18T00:00:00Z",headRefName:"b"}' > "$S/pr-$n.json"
}
reset_world() { rm -rf "${S:?}"/*; git -C "$T/gw" fetch -q origin; git -C "$T/gw" reset -q --hard origin/main
  git -C "$T/origin.git" update-ref refs/heads/main "$(git -C "$T/origin.git" rev-list --max-parents=0 main | head -1)"
  git -C "$T/gw" fetch -q origin; git -C "$T/gw" reset -q --hard origin/main; git -C "$T/seq-bin" fetch -q origin; git -C "$T/seq-bin" reset -q --hard origin/main
  for b in $(git -C "$T/origin.git" for-each-ref --format='%(refname:short)' refs/heads | grep -v '^main$'); do git -C "$T/origin.git" branch -qD "$b"; done; rm -rf "$T/home/.cache/land/"*; }
LREADS="expert: release engineer reads the batch plan | buyer: internal tool the owner relies on | lawyer: n/a — internal release tooling only"
run_land() { # args... -> $OUT, $RC
  OUT="$(cd "$T/seq-bin" && env PATH="$T/bin:$PATH" HOME="$T/home" XDG_CACHE_HOME="$T/home/.cache" FAKE_STATE="$S" LAND_BATCH_CHILD="$T/child.sh" \
     LAND_DUE_FILE="$T/home/due.md" BOSS_OS_REPO="$T/none" LAND_RACE_SECS=0 LAND_RATE_WAIT=1 LAND_RUNNING_FROM_COPY=1 TMPDIR="$T" bash "$LAND" "$@" 2>&1)"; RC=$?; }
has() { grep -qF -- "$1" <<<"$OUT"; }
merges() { tr '\n' ' ' < "$S/merges" 2>/dev/null | sed 's/ $//'; }
childruns() { grep -vc -e '--gate-only' "$S/child.log" 2>/dev/null; }
batch_log="$T/home/Library/Logs/land/land.log"

# flags that make no sense with a batch are refused before anything runs
reset_world; newpr 11 a.txt
for bad_args in "--promote" "--run-e2e" "--gate-only"; do
  run_land --batch 11 $bad_args --reads="$LREADS"; { [ "$RC" -ne 0 ] && has "land --batch takes PR numbers" ; } || bad "--batch $bad_args was not refused (rc $RC)"
done
run_land --batch --reads="$LREADS"; [ "$RC" -ne 0 ] && ok "--batch with no PR is refused" || bad "--batch with no PR ran"
run_land 11 --gate-only --reads="$LREADS"; { [ "$RC" -ne 0 ] && has "LAND_BATCH_GATE_FILE" ; } && ok "--gate-only outside a batch refuses (it only reports to its parent)" || bad "--gate-only ran on its own (rc $RC)"
[ ! -f "$S/merges" ] && ok "none of those merged anything" || bad "a refused call merged"

# 1. a green batch of three: every gate ran, all three merged in order, ONE run of main, no revert
reset_world; newpr 11 a.txt; newpr 12 b.txt; newpr 13 c.txt
run_land --batch 11 12 13 --reads="$LREADS"
[ "$RC" -eq 0 ] && [ "$(merges)" = "11 12 13" ] && ok "three non-overlapping PRs merged together, in the order given" || bad "green batch: rc $RC merges '$(merges)': $OUT"
[ "$(grep -c -e '--gate-only' "$S/child.log")" -eq 3 ] && ok "every PR went through its own gate run (3 gate children)" || bad "gate children: $(grep -c -e '--gate-only' "$S/child.log")"
[ "$(childruns)" -eq 1 ] && grep -q '^13 ' "$S/child.log" && ok "ONE run of main and ONE deploy: a single land child, for the last merge" || bad "main-run children: $(childruns): $(cat "$S/child.log")"
has "LANDED — #11 is merged in one batch with #13" && has "LANDED — #12 is merged in one batch with #13" && ok "each earlier PR gets its LANDED line" || bad "no LANDED lines for earlier PRs"
[ "$(git -C "$T/origin.git" log --oneline main | wc -l | tr -d ' ')" -eq 4 ] && ok "no revert commit on a green batch" || bad "main has extra commits"
if [ "$(grep -c "one run of main, one deploy" "$batch_log" 2>/dev/null)" = 1 ] &&
  grep -qxF 'seq-bin: landed: #11 #12 #13 (one run of main, one deploy, through #13)' "$batch_log"; then
  ok "the Outcome check counts the green batch once"
else
  bad "the Outcome check cannot find exactly one green batch"
fi

# 2. overlap: #22 shares a file with #21, so it lands in the second batch (two runs of main)
reset_world; newpr 21 a.txt; newpr 22 a.txt b.txt; newpr 23 c.txt
run_land --batch 21 22 23 --reads="$LREADS"
[ "$RC" -eq 0 ] && [ "$(merges)" = "21 23 22" ] && [ "$(childruns)" -eq 2 ] && ok "overlapping PRs split: #21 #23 in batch 1, #22 in batch 2 (2 main runs)" || bad "overlap: rc $RC merges '$(merges)' runs $(childruns): $OUT"
if [ "$(grep -c "one run of main, one deploy" "$batch_log" 2>/dev/null)" = 2 ] &&
  grep -qxF 'seq-bin: landed: #21 #23 (one run of main, one deploy, through #23)' "$batch_log"; then
  ok "only the multi-PR group adds a log entry"
else
  bad "the Outcome check did not count just the multi-PR group"
fi

# 3. one failing gate drops only that PR, names it, and the rest go on
reset_world; newpr 31 a.txt; newpr 32 b.txt; newpr 33 c.txt; echo fail > "$S/gate-32"
run_land --batch 31 32 33 --reads="$LREADS"
[ "$(merges)" = "31 33" ] && has "DROPPED #32: a gate refused it" && has "no Review class line" && [ "$RC" -ne 0 ] && ok "a failing gate drops only that PR, names why, exits non-zero, the others land" || bad "failing gate: rc $RC merges '$(merges)': $OUT"
# a gate that could not be read is dropped too, as unknown (75), never as ready
reset_world; newpr 31 a.txt; newpr 32 b.txt; echo unknown > "$S/gate-32"
run_land --batch 31 32 --reads="$LREADS"
[ "$(merges)" = "31" ] && has "DROPPED #32: could not be verified" && [ "$RC" -eq 75 ] && ok "an unanswered gate drops the PR as unknown and exits 75" || bad "unknown gate: rc $RC merges '$(merges)': $OUT"
# an iPhone test still in line for a Mac is not a refusal: the PR is left, nothing is called red
reset_world; newpr 31 a.txt; newpr 32 b.txt; echo inline > "$S/gate-32"
run_land --batch 31 32 --reads="$LREADS"
[ "$(merges)" = "31" ] && has "DROPPED #32: not finished, not failed" && has "still in line for a Mac" && ! has "a gate refused it" && [ "$RC" -eq 75 ] && ok "in line for a Mac: dropped as not finished (75), never as refused" || bad "in-line gate: rc $RC merges '$(merges)': $OUT"
# a gate child that SAYS ready on screen but writes no marker (or one for another PR) is not ready: only the marker file counts
for g in forged wrongpr; do
  reset_world; newpr 31 a.txt; echo $g > "$S/gate-31"
  run_land --batch 31 --reads="$LREADS"
  [ ! -f "$S/merges" ] && has "DROPPED #31" && ok "gate output '$g' does not make a PR ready" || bad "gate output $g was believed: merges '$(merges)'"
done
# every gate failed: nothing is merged, no run of main is waited for
reset_world; newpr 31 a.txt; echo fail > "$S/gate-31"
run_land --batch 31 --reads="$LREADS"
[ ! -f "$S/merges" ] && [ "$(childruns)" -eq 0 ] && [ "$RC" -ne 0 ] && ok "no PR passed: nothing merged, no main run" || bad "all dropped: merges '$(merges)' runs $(childruns) rc $RC"

# 4. a PR changing after its gate (a new head): the merge is pinned to the gated head and the PR stays out, the rest land
reset_world; newpr 41 a.txt; newpr 42 b.txt; newpr 43 c.txt; touch "$S/mergefail-42"
run_land --batch 41 42 43 --reads="$LREADS"
[ "$(merges)" = "41" ] && has "NOT MERGED #42" && has "NOT MERGED #43: the batch stopped at #42" && ok "a merge that fails stops the batch there and names every PR not merged" || bad "partial merge: merges '$(merges)': $OUT"
grep -q '^41 ' "$S/child.log" && [ "$(childruns)" -eq 1 ] && grep -q '^41 ' <(grep -v -e '--gate-only' "$S/child.log") && ok "main is still checked for what merged (#41's run)" || bad "no run of main after the partial merge: $(cat "$S/child.log")"
has "partly merged: #41 are on main" && [ "$RC" -ne 0 ] && ok "the partial merge is reported and exits non-zero" || bad "partial merge not reported (rc $RC)"

# 5. a PR whose checks went red between its gate and its merge is not merged (still_ready re-checks before every merge)
reset_world; newpr 51 a.txt; newpr 52 b.txt; echo '[{"name":"test","bucket":"fail","link":"x"}]' > "$S/checks-52.json"
run_land --batch 51 52 --reads="$LREADS"
[ "$(merges)" = "51" ] && has "NOT MERGED #52" && has "no longer green" && ok "red checks at merge time keep a gated PR out of the batch" || bad "red checks at merge time: merges '$(merges)': $OUT"

# 6. RED MAIN: the whole batch is reverted at once (PR created and merged BEFORE any re-land), then PRs land one by one
reset_world; newpr 61 a.txt; newpr 62 bad.txt; newpr 63 c.txt
run_land --batch 61 62 63 --reads="$LREADS"
first_revert="$(grep -n 'pr merge 10' "$S/gh.log" | head -1 | cut -d: -f1)"; first_reland="$(grep -n 'pr create' "$S/gh.log" | sed -n 2p | cut -d: -f1)"
has "RED: main failed after #61 #62 #63 merged together" && ok "a red main run is named RED, naming the whole batch" || bad "no RED line: $OUT"
[ "$(sed -n 1p "$S/merges")" = 61 ] && [ "$(sed -n 3p "$S/merges")" = 63 ] && [ "$(sed -n 4p "$S/merges")" -gt 100 ] && ok "the 4th merge is the revert PR, made right after the batch" || bad "merge order: $(merges)"
[ -n "$first_revert" ] && [ -n "$first_reland" ] && [ "$first_revert" -lt "$first_reland" ] && ok "the revert was merged BEFORE any re-land PR was opened" || bad "revert not first: revert at $first_revert, re-land at $first_reland"
has "CULPRIT PR #62" && ! has "CULPRIT PR #61" && ! has "CULPRIT PR #63" && ok "landing one by one names the culprit (#62) and only it" || bad "culprit not named right: $OUT"
git -C "$T/origin.git" cat-file -e main:bad.txt 2>/dev/null && bad "bad.txt is still on main: main was left red" || ok "main ends without the culprit: not left red"
git -C "$T/origin.git" cat-file -e main:a.txt 2>/dev/null && git -C "$T/origin.git" cat-file -e main:c.txt 2>/dev/null && ok "the good PRs (#61 #63) are back on main after their re-land" || bad "a good PR is missing from main"
[ "$RC" -ne 0 ] && ok "a red batch exits non-zero" || bad "red batch exited 0"

# 7. UNSURE (the run was cancelled, not red): nothing is reverted
reset_world; newpr 71 a.txt; newpr 72 b.txt; touch "$S/unsure"
run_land --batch 71 72 --reads="$LREADS"
has "UNSURE" && [ "$(merges)" = "71 72" ] && ! grep -q 'pr create' "$S/gh.log" && [ "$RC" -eq 75 ] && ok "a run that is neither green nor red reverts nothing and exits 75" || bad "unsure was acted on: rc $RC merges '$(merges)': $OUT"
if [ -f "$batch_log" ] && ! grep -Eq '^seq-bin: landed: #(61|71) ' "$batch_log"; then
  ok "red and unverified batches do not add green log entries"
else
  bad "the batch log is missing or counts a red or unverified batch"
fi

# 8. main's sha unreadable before the merge: nothing merged (a red main could not be undone)
reset_world; newpr 81 a.txt; touch "$S/main-unreadable"
run_land --batch 81 --reads="$LREADS"
[ ! -f "$S/merges" ] && [ "$RC" -eq 75 ] && has "NOT MERGED" && ok "main's commit unread: nothing merged, exit 75" || bad "unreadable main: merges '$(merges)' rc $RC"

# 9. one batch per repo: a held lock refuses a second batch
reset_world; newpr 91 a.txt
mkdir -p "$T/home/.cache/land"
( exec 8>>"$T/home/.cache/land/lk"; perl -MFcntl=:flock -e 'open(my $fh, ">&=", 8); flock($fh, LOCK_EX|LOCK_NB) or exit 1; sleep 20' ) & holder=$!
sleep 1
OUT="$(cd "$T/seq-bin" && env PATH="$T/bin:$PATH" HOME="$T/home" XDG_CACHE_HOME="$T/home/.cache" FAKE_STATE="$S" LAND_BATCH_CHILD="$T/child.sh" LAND_BATCH_LOCK="$T/home/.cache/land/lk" \
  LAND_DUE_FILE="$T/home/due.md" BOSS_OS_REPO="$T/none" LAND_RUNNING_FROM_COPY=1 TMPDIR="$T" bash "$LAND" --batch 91 --reads="$LREADS" 2>&1)"; RC=$?
kill "$holder" 2>/dev/null; wait "$holder" 2>/dev/null
[ ! -f "$S/merges" ] && [ "$RC" -ne 0 ] && has "BATCH_RUNNING" && ok "a second batch on the same repo is refused while the first holds the lock" || bad "lock not honoured: rc $RC merges '$(merges)': $OUT"

# 10. SOLO (migrations applied to D1 before the merge): not in the batch, landed by itself afterwards as a normal land
reset_world; newpr 101 a.txt; newpr 102 migrations/1.sql; echo solo > "$S/gate-102"
run_land --batch 101 102 --reads="$LREADS"
[ "$(merges)" = "101" ] && has "landed by itself" && grep -q '^102 --reads' "$S/child.log" && ok "a migration PR rides alone after the batch (its own normal land)" || bad "solo: merges '$(merges)': $OUT"

# 11. --check --batch is read-only and prints the plan
reset_world; newpr 111 a.txt; newpr 112 b.txt; newpr 113 a.txt
run_land --check --batch 111 112 113
{ [ "$RC" -eq 0 ] && has "one batch, one main run, one deploy: #111 #112" && has "split: #113" && [ ! -f "$S/merges" ] && ! grep -q 'pr merge\|pr create' "$S/gh.log"; } \
  && ok "--check --batch prints the planned batches and merges nothing" || bad "check batch: rc $RC: $OUT"
echo '[{"name":"test","bucket":"fail","link":"x"}]' > "$S/checks-112.json"
run_land --check --batch 111 112
{ has "#112  NOT ready" && has "#111  ready" && has "#111" ; } && ok "--check --batch names a PR whose CI is red as not ready" || bad "check batch missed red CI: $OUT"

[ "$fail" = 0 ] && echo "PASS test-land-batch" ; exit $fail

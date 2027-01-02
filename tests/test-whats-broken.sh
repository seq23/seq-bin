#!/bin/bash
# whats-broken, driven for real (its own scan, the real mac-window, the real ci-sweep.sh for the pause case)
# against a fake gh, a fake land-after (the real one in its own section), a fake land, a fake sweep and a HANDOFF fixture (4 Dec 2026 brief,
# "how it breaks"; each case goes red when its guard is undone, see the PR's Mutation proof):
#   night    green -> listed as waiting for the hand read, a review class too, and no land is ever started (seq-bin 304);
#            red, or a description land refuses -> the workers' inbox; a red PR in a repo land has no route for -> reported, never handed;
#            the sweep runs in its OWN state folder, so the retired sweep's pause file never blocks it
#   outage   the PR list down or rate limited -> NOT READ, exit 3, no sweep; the sweep with no verdict -> exit 4
#   list     prints the red mains and every PR from the night's records; a PR GitHub won't answer for -> couldn't check
#   no night no record, a stale or unfinished one, or a NOT READ night -> read live, "the night check did not run",
#            exit 2; GitHub unreadable too -> "NOT READ", exit 3; never "all green" (30 Dec 2026)
#   clock    22:00 CT writes that Central day's records (04:00 UTC is already tomorrow); 07:30 CT reads nothing
#   dry run  no sweep, nothing written
#   shared   (task 12, pr-watch folded in as `whats-broken day`, 11 Dec 2026) a PR the
#            06:25 list named is never bannered again by the day watch that day; the pr-watch name runs the day watch
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
WB="$HERE/../whats-broken"
[ -x "$WB" ] || { echo "FAIL: no whats-broken at $WB"; exit 1; }
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
export HOME="$W/home"; mkdir -p "$HOME/Work/tasks"
export MAC_WINDOW_STATE="$HOME/.local/state/mac-window"   # mac-window goes by the account, not HOME
F="$W/fake"; BIN="$W/bin"; mkdir -p "$F" "$BIN"
export FAKE_DIR="$F" PATH="$BIN:$PATH" TMPDIR="$W"
export WHATS_BROKEN_LAND_AFTER="$W/fake-land-after"
export WHATS_BROKEN_DIR="$W/logs" WHATS_BROKEN_SWEEP="$W/fake-sweep" WHATS_BROKEN_LAND="$W/fake-land" WHATS_BROKEN_NOTIFY="$W/fake-notify"
export WHATS_BROKEN_HANDOFF="$W/HANDOFF.md" WHATS_BROKEN_GITHUB_DIR="$W/github" WHATS_BROKEN_GRID_INBOX="$W/grid-inbox.tsv"
NIGHT=1796788800   # 2026-12-08 22:00 CT (2026-12-09 04:00Z)
MORNING=$((NIGHT + 8 * 3600 + 25 * 60))   # 2026-12-09 06:25 CT
pass=0; failn=0
check() { local d="$1"; shift; if "$@"; then pass=$((pass + 1)); echo "  ok  $d"; else failn=$((failn + 1)); echo "  FAIL $d"; fi; }

cat > "$BIN/gh" <<'SH'
#!/bin/bash
F="$FAKE_DIR"; echo "$*" >> "$F/gh-log"
case "$1 $2" in
  "search prs")
    case "$(cat "$F/list-mode" 2>/dev/null)" in
      down) echo "error connecting to api.github.com: dial tcp: i/o timeout" >&2; exit 1 ;;
      ratelimit) echo "HTTP 403: API rate limit exceeded for user ID 1." >&2; exit 1 ;;
    esac
    cat "$F/list" 2>/dev/null || echo '[]' ;;
  "search issues")
    case "$(cat "$F/issues-mode" 2>/dev/null)" in
      down) echo "error connecting to api.github.com: dial tcp: i/o timeout" >&2; exit 1 ;;
      empty) exit 0 ;;
      notalist) echo '{"message":"Bad credentials"}'; exit 0 ;;
    esac
    cat "$F/issues" 2>/dev/null || echo '[]' ;;
  "pr view")
    if [[ "$3" == https://* && "$*" == *isDraft* ]]; then   # whats-broken night, a grid line: state, draft, author, labels
      k="$(sed -E 's#https://github.com/##; s#/pull/#-#; s#/#_#' <<<"$3")"
      [ -f "$F/grid-$k" ] || { echo "HTTP 502: Bad Gateway" >&2; exit 1; }; cat "$F/grid-$k"; exit 0
    fi
    if [[ "$3" == https://* ]]; then   # whats-broken list: gh pr view <url> --json state -q .state
      k="$(sed -E 's#https://github.com/##; s#/pull/#-#; s#/#_#' <<<"$3")"
      [ -f "$F/state-$k" ] || { echo "HTTP 502: Bad Gateway" >&2; exit 1; }; cat "$F/state-$k"; exit 0
    fi
    k="${5//\//_}-$3"; [ -f "$F/view-$k" ] || { echo "HTTP 502" >&2; exit 1; }; cat "$F/view-$k" ;;
  "pr checks") k="${5//\//_}-$3"; cat "$F/checks-$k" ;;
  "run view") echo "x	y	2026-12-08T03:00:00Z FAIL tests/a.test.ts > breaks" ;;
  *) echo "FORBIDDEN $*" >> "$F/forbidden"; exit 1 ;;
esac
SH
cat > "$W/fake-land-after" <<'SH'
#!/bin/bash
F="$FAKE_DIR"
if [ "$1" = --holds ]; then [ -f "$F/held-${2//\//_}-$3" ] && { echo 4242; exit 0; }; exit 1; fi
echo "a land was started: land-after $*" >> "$F/started"; exit 1   # whats-broken lands nothing (seq-bin 304)
SH
cat > "$W/fake-land" <<'SH'
#!/bin/bash
# land's case list: the repos it has a deploy route for.
case "$NAME" in
  boss-os|dailystory) DEPLOY=x ;;
esac
F="$FAKE_DIR"; repo="seq23/$(basename "$PWD")"; echo "$repo $*" >> "$F/land-log"
[ "$1" = --check ] || { echo "a land was started: $repo $*" >> "$F/started"; exit 1; }
case "$(cat "$F/la-${repo//\//_}-$2" 2>/dev/null || echo ok)" in   # the words of the real `land --check`
  ok) echo "land --check: PR #$2's description has everything land asks at head aaaaaaaa"; exit 0 ;;
  review) echo "  1. [REVIEW_PASS_MISSING] PR #$2 needs a review (it says Review class: money)"; echo "       add: Ship-ready: PASS — <fresh reviewer>"; echo "STOPPED: NAMED STOP [REVIEW_PASS_MISSING] PR #$2 needs a review"; exit 1 ;;
  desc) echo "  1. [OUTCOME_UNDECLARED] no Outcome: line"; echo "  2. [SELF_REVIEW_MISSING] no ## Self-review"; printf '\n\033[31mSTOPPED: NAMED STOP [OUTCOME_UNDECLARED] And 1 more\033[0m\n'; exit 1 ;;
  unverified) echo "STOPPED: could not verify (network) — HTTP 502. Nothing was merged by this step."; exit 75 ;;
  stop) printf '\n\033[31mSTOPPED: PR #%s is closed without merging: there is nothing to land.\033[0m\n' "$2"; exit 1 ;;
esac
SH
cat > "$W/fake-notify" <<'SH'
#!/bin/bash
printf '%s | %s | %s\n' "$2" "$3" "$4" >> "$FAKE_DIR/banners"
SH
checkout() { # owner/repo: this Mac's checkout of it, as land --check needs
  local d="$WHATS_BROKEN_GITHUB_DIR/${1#*/}"
  [ -e "$d/.git" ] || { git init -q "$d" && git -C "$d" remote add origin "https://github.com/$1.git"; }
}
checkout seq23/boss-os; checkout seq23/dailystory
# The business map the sweep's own scope function reads (a missed night probes the same repos).
BOS="$WHATS_BROKEN_GITHUB_DIR/boss-os"; mkdir -p "$BOS/src/shared/boss"
echo '{"businesses":[{"key":"held-co","label":"Held","status":"parked","repos":["seq23/held-co"]}]}' > "$BOS/src/shared/boss/business-map.json"
git -C "$BOS" add -A && git -C "$BOS" -c user.name=t -c user.email=t@example.com commit -qm map && git -C "$BOS" update-ref refs/remotes/origin/main HEAD || exit 1
# The live probe of a missed night: its rows, its exit code, and the list as it stood while it ran.
cat > "$W/fake-probe" <<'SH'
#!/bin/bash
F="$FAKE_DIR"; echo "excluded=${CI_SWEEP_EXCLUDED_REPOS-unset}" > "$F/probe-env"
cat "$WHATS_BROKEN_DIR"/list-*.md > "$F/list-while-probing" 2>/dev/null
cat "$WHATS_BROKEN_HANDOFF" > "$F/handoff-while-probing" 2>/dev/null
cat "$F/probe" 2>/dev/null; exit "$(cat "$F/probe-rc" 2>/dev/null || echo 1)"
SH
export WHATS_BROKEN_PROBE="$W/fake-probe"; chmod +x "$W/fake-probe"
# The sweep: records how it was called, writes a run log with a verdict and a probe, unless told otherwise.
cat > "$W/fake-sweep" <<'SH'
#!/bin/bash
F="$FAKE_DIR"; { echo "LOG_DIR=$CI_SWEEP_LOG_DIR"; echo "RUN_ID=$CI_SWEEP_RUN_ID"; } > "$F/sweep-env"
cp "$CI_SWEEP_GRID_INBOX" "$F/sweep-inbox" 2>/dev/null
mkdir -p "$CI_SWEEP_LOG_DIR/$CI_SWEEP_RUN_ID.d"
cp "$F/probe" "$CI_SWEEP_LOG_DIR/$CI_SWEEP_RUN_ID.d/probe-1.tsv" 2>/dev/null
[ -f "$F/no-waiting-list" ] || cat "$F/sweep-waiting" 2>/dev/null > "$CI_SWEEP_LOG_DIR/$CI_SWEEP_RUN_ID.d/waiting-hand-read.tsv"
cp "$F/noroute" "$CI_SWEEP_LOG_DIR/$CI_SWEEP_RUN_ID.d/left-no-land-route.tsv" 2>/dev/null
[ -f "$F/sweep-no-verdict" ] && { echo "killed"; exit 137; }
echo "CI-SWEEP-COMPLETE: MAIN-RED-UNFINISHED — 4 red, 0 fixed" > "$CI_SWEEP_LOG_DIR/$CI_SWEEP_RUN_ID.log"; exit 20
SH
printf '#!/bin/bash\ncat "$FAKE_DIR/repairs" 2>/dev/null || echo "- **Night repairs: 0 problems open, 0 fixed overnight, 0 waiting for the hand read, 0 still broken.**"\nexit "$(cat "$FAKE_DIR/repairs-rc" 2>/dev/null || echo 0)"\n' > "$W/fake-repair"
export WHATS_BROKEN_REPAIR="$W/fake-repair"; chmod +x "$W/fake-repair"
chmod +x "$BIN/gh" "$W/fake-land-after" "$W/fake-notify" "$W/fake-land" "$W/fake-sweep"

iso() { jq -rn --argjson t $((NIGHT - $1 * 60)) '$t | todate'; }
reset() {
  rm -rf "${F:?}"/* "$W/logs" "$W/grid-inbox.tsv" "$HOME/Library"; echo '[]' > "$F/list"
  rm -f "$HOME/Work/tasks"/livefix-*.md "$HOME/Work/tasks"/engfix-*.md
  printf '# HANDOFF\n\n## Today\n<!-- TODAY:START -->\n<!-- JOBS:START -->\n### Jobs\n<!-- JOBS:END -->\n\nnotes kept\n<!-- TODAY:END -->\n' > "$WHATS_BROKEN_HANDOFF"
  printf 'GREEN\tboss-os\tci\tsig\t\nRED\taplayer-mode\tCI\tsig\tfailed\nRED\tapprovalprep\tDeploy\tsig\tfailed\nRED\tauthority-backlink-network\tbuild\tsig\tx\nRED\tcreator-studios\tCI\tsig\tx\nRED\tcreator-studios\tLint\tsig\tx\nQUIET\tdailystory\tApp preview\tdailystory|App preview|NO_MACHINE\trun #5 did not run: GitHub had no machine for it, so nothing was tested\nQUIET\tdailystory\tnightly\tsig\t\n' > "$F/probe"
}
pr() { # repo n author minutes-quiet pass|fail
  local repo="$1" n="$2" k="${1//\//_}-$2" b; b="$([ "$5" = fail ] && echo fail || echo pass)"
  jq --arg r "$repo" --argjson n "$n" --arg a "$3" '. + [{repository: {nameWithOwner: $r}, number: $n, title: "PR \($n)", author: {login: $a}, isDraft: false, url: "https://github.com/\($r)/pull/\($n)"}]' "$F/list" > "$F/l" && mv "$F/l" "$F/list"
  jq -n --arg d "$(iso "$4")" '{headRefOid: "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", commits: [{committedDate: $d}], labels: []}' > "$F/view-$k"
  jq -n --arg s "$(iso "$4")" --arg b "$b" '[{name: "ci", bucket: $b, startedAt: $s, completedAt: $s, link: "https://github.com/x/actions/runs/1/job/2"}]' > "$F/checks-$k"
}
# shellcheck disable=SC2034  # RC and LRC are read inside the eval strings of check
night() { (cd "$W" && WHATS_BROKEN_NOW_EPOCH="${AT:-$NIGHT}" MAC_WINDOW_NOW="${CLOCK:-22:00}" "$WB" night "$@") > "$W/out" 2>&1; RC=$?; }
# shellcheck disable=SC2034
list() { (cd "$W" && WHATS_BROKEN_NOW_EPOCH="${AT:-$MORNING}" "$WB" list) > "$W/lout" 2>&1; LRC=$?; }
has() { grep -qF -- "$1" "$W/out"; }
lhas() { grep -qF -- "$1" "$W/lout"; }
bannered() { grep "What's broken" "$F/banners" | tail -1 | grep -qF -- "$1"; }
row() { grep -q "^$1	$2	" "$W/logs/night/2026-12-08/prs.tsv"; }
fleet() {
  pr seq23/dailystory 184 seq23 45 pass                       # green, complete -> waiting
  pr seq23/boss-os 700 seq23 60 pass; echo review > "$F/la-seq23_boss-os-700"   # a review class -> waiting
  pr seq23/boss-os 701 seq23 60 fail                          # red, land route -> workers
  pr seq23/creator-studios 9 seq23 60 fail                    # red, no land route -> reported only
  pr seq23/dailystory 185 seq23 60 pass; echo desc > "$F/la-seq23_dailystory-185"   # description refused -> workers
}

echo "=== night, 22:00 CT: list for the hand read, hand to the workers, land nothing ==="
reset; fleet
printf 'seq23/boss-os\tpr_stale\thttps://github.com/seq23/boss-os/pull/701\tgrid-1\tdup of tonight\nseq23/dailystory\tpr_stale\thttps://github.com/seq23/dailystory/pull/90\tgrid-2\tstale\n' > "$W/grid-inbox.tsv"
gridpr() { printf '%s\037%s\037%s\037%s\n' "$2" "$3" "$4" "$5" > "$F/grid-${1//\//_}"; }   # repo-n state draft author labels
gridpr seq23/dailystory-90 OPEN false seq23 ""
night
check "exit 0, the census line names what waits and what the workers got" eval '[ "$RC" -eq 0 ] && has "OUTPUT whats-broken night: 5 open checked" && has "2 waiting for the hand read" && has "3 to the workers"'
check "the daily work check reads exactly one OWED line, and what was read" eval '[ "$(grep -c "^OWED " "$W/out")" -eq 1 ] && has "OWED 5 open pull requests checked" && has "OUTPUT 5 open pull requests checked"'
check "the green, complete PR: waiting for the hand read" row waiting "seq23/dailystory#184"
check "no land was started for any PR, by land or by land-after" [ ! -e "$F/started" ]
check "the review-class PR: waiting too, saying the read clears it, never handed" eval 'row waiting "seq23/boss-os#700" && grep -q "boss-os#700.*land asks for REVIEW_PASS_MISSING: that read clears it" "$W/logs/night/2026-12-08/prs.tsv" && ! grep -q "/pull/700" "$F/sweep-inbox"'
check "the red PR with a land route: handed to the workers, never started" eval 'grep -q "/boss-os/pull/701" "$F/sweep-inbox" && row to-fix "seq23/boss-os#701"'
check "the red PR with no land route: reported only, never handed" eval 'row left "seq23/creator-studios#9" && ! grep -q "creator-studios" "$F/sweep-inbox"'
check "the description land refuses: handed to the workers with its codes" eval 'grep -q "dailystory/pull/185.*OUTCOME_UNDECLARED, SELF_REVIEW_MISSING" "$F/sweep-inbox"'
check "the grid inbox is merged in, one line per PR" eval 'grep -q "dailystory/pull/90" "$F/sweep-inbox" && [ "$(grep -c "boss-os/pull/701" "$F/sweep-inbox")" -eq 1 ]'
check "the sweep ran in its OWN state folder" grep -qx "LOG_DIR=$W/logs/sweep" "$F/sweep-env"
check "the night record says COMPLETE with the sweep's verdict" eval 'grep -q "^status=COMPLETE" "$W/logs/last-night/night.txt" && grep -q "^sweep=CI-SWEEP-COMPLETE: MAIN-RED-UNFINISHED" "$W/logs/last-night/night.txt"'
check "clock: 22:00 CT is that Central day (04:00 UTC is already the 9th)" eval '[ -d "$W/logs/night/2026-12-08" ] && [ ! -d "$W/logs/night/2026-12-09" ]'
check "the night writes no HANDOFF block and no banner (the 06:25 list owns them)" eval '! grep -q "STUCK-PRS\|WHATS-BROKEN" "$WHATS_BROKEN_HANDOFF" && [ ! -s "$F/banners" ]'
check "only read verbs reached gh" eval '[ ! -s "$F/forbidden" ]'

echo "=== the 06:25 list from that night ==="
echo OPEN > "$F/state-seq23_dailystory-184"; echo MERGED > "$F/state-seq23_boss-os-700"; echo OPEN > "$F/state-seq23_boss-os-701"; echo MERGED > "$F/state-seq23_dailystory-185"
jq 'map(select(.url | test("boss-os/pull/700$|dailystory/pull/185$") | not))' "$F/list" > "$F/l" && mv "$F/l" "$F/list"   # an open-PR search never returns a merged one
: > "$F/gh-log"; list
check "exit 0 and a census line" eval '[ "$LRC" -eq 0 ] && lhas "OUTPUT whats-broken list: 6 repos read, 4 red mains, 5 stuck PRs, 1 waiting for the hand read, 0 couldn'"'"'t check, live forms broken: 0"'
check "the four red mains, with their workflows" eval 'lhas "**aplayer-mode broken on main**: \`CI\`" && lhas "**approvalprep broken on main**" && lhas "**authority-backlink-network broken on main**" && lhas "**creator-studios broken on main**: \`CI\`, \`Lint\`"'
check "a run GitHub had no machine for is said as not tested, never as broken" eval 'lhas "dailystory not broken, not tested**: \`App preview\` did not run: GitHub had no machine" && ! lhas "dailystory broken on main"'
check "a green main is not listed" eval '! lhas "boss-os broken on main" && ! lhas "dailystory broken on main"'
check "what the night did with each PR, read back from GitHub" eval 'lhas "seq23/dailystory#184 waiting for the hand read**" && lhas "seq23/boss-os#700 landed** since the night pass" && lhas "seq23/boss-os#701 still open after the workers" && lhas "seq23/dailystory#185 landed** since the night pass"'
# 4 read-backs, one open-PR search, one live-form issue search, and view+checks for the two open PRs the night did not record as waiting
check "…the read-backs and one live look at the open PRs, never a fresh probe of every repo" eval '[ "$(grep -c . "$F/gh-log")" -eq 10 ] && [ "$(grep -c "search prs" "$F/gh-log")" -eq 1 ] && ! grep -q "run list\|view 184 " "$F/gh-log"'
check "the block is in HANDOFF Today under Jobs, the rest kept; one banner" eval 'grep -A2 "JOBS:END" "$WHATS_BROKEN_HANDOFF" | grep -c "WHATS-BROKEN:START" >/dev/null && grep -q "notes kept" "$WHATS_BROKEN_HANDOFF" && [ "$(grep -c . "$F/banners")" -eq 1 ] && grep -q "4 red mains, 1 waiting for the hand read" "$F/banners"'
list
check "a second list replaces the block, never stacks it" eval '[ "$(grep -c "WHATS-BROKEN:START" "$WHATS_BROKEN_HANDOFF")" -eq 1 ]'
check "…and the daily work check reads one list written" eval '[ "$(grep -c "^OWED " "$W/lout")" -eq 1 ] && lhas "OWED 1 What" && lhas "OUTPUT 1 What"'
mkdir -p "$W/handoff-is-a-folder"; WHATS_BROKEN_HANDOFF="$W/handoff-is-a-folder" list
check "a list that did not reach HANDOFF is owed and counts 0, exit 4" eval '[ "$LRC" -eq 4 ] && lhas "OWED 1 What" && lhas "OUTPUT 0 What"'
rm -f "$F/state-seq23_boss-os-701"; list
check "a PR GitHub won't answer for: couldn't check, exit 2, never landed or green" eval '[ "$LRC" -eq 2 ] && lhas "couldn'"'"'t check** seq23/boss-os#701"'

mv "$F/state-seq23_dailystory-184" "$F/away"; list
check "…a waiting one too: never dropped, never said to wait on a guess" eval '[ "$LRC" -eq 2 ] && lhas "couldn'"'"'t check** seq23/dailystory#184" && ! lhas "dailystory#184 waiting"'

echo "=== the sweep's own green fixes are named in the 06:25 list (seq-bin 304) ==="
allopen() { local k; for k in dailystory-184 boss-os-700 boss-os-701 dailystory-185 boss-os-900; do echo OPEN > "$F/state-seq23_$k"; done; }
reset; fleet; allopen
printf 'boss-os\t900\thttps://github.com/seq23/boss-os/pull/900\tFix the red main\nboss-os\t701\thttps://github.com/seq23/boss-os/pull/701\tPR 701\n' > "$F/sweep-waiting"
night; list
check "a fix PR the sweep opened: waiting for the hand read" lhas "**boss-os#900 waiting for the hand read**: the sweep's own fix, Fix the red main"
check "a handed PR the workers drove green: fixed, waiting; named once" eval 'lhas "**seq23/boss-os#701 fixed by the workers, waiting for the hand read**" && [ "$(grep -c "boss-os#701" "$W/lout")" -eq 1 ]'
check "…and one they did not: still open" lhas "seq23/dailystory#185 still open after the workers"
check "the census counts all four that wait" lhas "4 waiting for the hand read"
reset; fleet; allopen; : > "$F/no-waiting-list"; night; list
check "the sweep's list is not there: couldn't check, exit 2, never 'nothing waits'" eval '[ "$LRC" -eq 2 ] && lhas "couldn'"'"'t check** which of the sweep'"'"'s own fixes wait"'

echo "=== the list never says green when it read nothing ==="
reset; echo down > "$F/list-mode"; list
check "no night record and GitHub down: NOT READ, exit 3, never none or green" eval '[ "$LRC" -eq 3 ] && lhas "NAMED STOP [NIGHT_NOT_READ]" && lhas "could not be read now either" && ! lhas "none:" && grep -q "NOT READ" "$WHATS_BROKEN_HANDOFF"'
check "…a NOT READ list owes one list and counts none" eval 'lhas "OWED 1 What" && lhas "OUTPUT 0 What"'
reset; fleet; night; AT=$((NIGHT + 40 * 3600)) list
check "a night record 40 h old: said as not run, exit 2" eval '[ "$LRC" -eq 2 ] && lhas "The night check did not run" && lhas "it did not run last night"'
# seq-bin 286: the 12 Dec night started, the Mac restarted at 22:57, only night.tmp was left; the list said "did not run last night"
reset; fleet; night; mkdir -p "$W/logs/night/2026-12-09"; printf 'day=2026-12-09\nstarted=%s\nscan_rc=0\n' "$((NIGHT + 32 * 3600))" > "$W/logs/night/2026-12-09/night.tmp"
AT=$((NIGHT + 40 * 3600)) list
check "a night that started and left only night.tmp: says it did not finish and ended without a verdict" eval '[ "$LRC" -eq 2 ] && lhas "The night check did not finish" && lhas "NAMED STOP [NIGHT_INCOMPLETE]" && ! lhas "Night: did not run" && lhas "2026-12-09 night DID start but has no finish record" && lhas "ended without a verdict"'
reset; fleet; : > "$F/probe"; night; list
check "a probe that read 0 repos: NOT READ, exit 3" eval '[ "$LRC" -eq 3 ] && lhas "read 0 repos"'

reset; fleet; night; sed -i.bak "s/^finished=.*/finished=$((NIGHT + 3 * 3600 + 30 * 60))/" "$W/logs/last-night/night.txt"
echo MERGED > "$F/state-seq23_dailystory-184"; echo OPEN > "$F/state-seq23_boss-os-700"; echo OPEN > "$F/state-seq23_boss-os-701"; echo MERGED > "$F/state-seq23_dailystory-185"
list
check "a night that finished at 01:30 CT is read the morning after it" eval '[ "$LRC" -eq 0 ] && ! lhas "NOT READ"'
AT=$((MORNING + 24 * 3600)) list
check "…but the morning after a SKIPPED night (record under 30 h old): said as not run, exit 2, never all green" eval '[ "$LRC" -eq 2 ] && lhas "not last night" && ! lhas "none:" && ! lhas "all green:"'

echo "=== no night check (30 Dec 2026, the Mac was off at 22:00): the list is read live and says so ==="
# MORNING follows Tuesday 8 Dec, a repair night; a day later follows Wednesday, which is not one.
reset; fleet; list
check "the list is written and says the night check did not run, exit 2, by name" eval '[ "$LRC" -eq 2 ] && lhas "**The night check did not run**: no night pass has finished" && lhas "NAMED STOP [NIGHT_NOT_RUN]" && lhas "OUTPUT 1 What" && ! lhas "NOT READ" && grep -q "night check did not run" "$WHATS_BROKEN_HANDOFF"'
check "…with the red mains read now" eval 'lhas "**aplayer-mode broken on main**" && lhas "**creator-studios broken on main**" && lhas "not broken, not tested"'
check "…and every PR the night would have recorded: waiting, red, none handed to anyone" eval 'lhas "dailystory#184 waiting for the hand read**" && lhas "boss-os#701 needs a fix, not handed to the workers" && lhas "creator-studios#9 needs a fix" && [ ! -e "$F/sweep-env" ] && [ ! -e "$F/started" ]'
check "…the banner says it too" bannered "night check did not run, 4 red mains"
check "…the probe skips a parked business, as the sweep does" grep -qx "excluded=held-co" "$F/probe-env"
check "…and the list was already written while the probe ran, mains not yet read" grep -q "red mains: couldn't check\*\* yet" "$F/list-while-probing"
check "…and HANDOFF said so too while the probe ran" grep -q "night check did not run" "$F/handoff-while-probing"
check "…with the footer night-shift takes as a whole list" lhas "- _Night: did not run."
check "…no night record or sweep state is created" eval '[ ! -e "$W/logs/last-night" ] && [ ! -e "$HOME/Library/Logs/ci-sweep" ]'
reset; echo down > "$F/list-mode"; night
rm "$F/list-mode"; fleet; list
check "a night that could not read GitHub is reported as unfinished and the PRs are read now" eval '[ "$LRC" -eq 2 ] && lhas "NAMED STOP [NIGHT_INCOMPLETE]" && lhas "pass could not read GitHub" && lhas "dailystory#184 waiting for the hand read"'

reset; fleet; AT=$((MORNING + 24 * 3600)) list
check "no repair sweep was due: mains are couldn't check, never green, and not probed" eval '[ "$LRC" -eq 2 ] && lhas "**red mains: couldn'"'"'t check**" && lhas "OUTPUT whats-broken list: red mains NOT READ" && [ ! -e "$F/probe-env" ] && ! lhas "broken on main" && ! lhas "all green:"'
reset; fleet; echo 124 > "$F/probe-rc"; list
check "a probe cut off part-way: what it read is listed, the rest couldn't check" eval '[ "$LRC" -eq 2 ] && lhas "**aplayer-mode broken on main**" && lhas "**red mains: couldn'"'"'t check** — the live read did not finish (exit 124"'
reset; : > "$F/probe"; echo 3 > "$F/probe-rc"; list
check "GitHub read for PRs but not for mains: couldn't check, never no red main" eval '[ "$LRC" -eq 2 ] && lhas "**red mains: couldn'"'"'t check**" && ! lhas "no red main" && ! lhas "all green:"'
reset; printf 'PENDING\tboss-os\t(all)\tboss-os|RUNS_UNREADABLE\tx\nGREEN\tdailystory\tci\tsig\t\n' > "$F/probe"; list
check "a main the probe could not read is named as couldn't check" lhas "**couldn't check** boss-os main"
check "…and is never counted read, or covered by a no-red-main line or banner" eval '! lhas "no red main" && lhas "OUTPUT whats-broken list: 1 repos read" && bannered "0 red mains, 1 mains not checked"'
# Every failed-read ending ci-sweep-alert-lanes.sh emits, one at a time, beside one repo that did answer.
for row in \
  'boss-os|security: dependabot|boss-os|security|dependabot|ALERTS_RATE_LIMITED' \
  'boss-os|security: dependabot|boss-os|security|dependabot|ALERTS_UNREADABLE' \
  'boss-os|security: push-protection|boss-os|security|push-protection|UNREAD' \
  'fleet|security: push-protection|fleet|security|push-protection|UNREADABLE' \
  'fleet|security: push-protection|fleet|security|push-protection|RATE_LIMITED' \
  'fleet|security: push-protection|fleet|security|push-protection|NO_PUBLIC_REPOS'; do
  IFS='|' read -r repo lane sig <<<"$row"; end="${sig##*|}"
  reset; printf 'PENDING\t%s\t%s\t%s\tx\nGREEN\tdailystory\tci\tsig\t\n' "$repo" "$lane" "$sig" > "$F/probe"; list
  check "$repo $end: couldn't check, never still running" eval 'lhas "**couldn'"'"'t check** $repo main: \`$lane\` could not be read" && ! lhas "has not finished"'
  check "$repo $end: in the banner's unread count, not a repo read, never no red main" eval 'bannered "0 red mains, 1 mains not checked" && lhas "OUTPUT whats-broken list: 1 repos read" && ! lhas "no red main"'
done
reset; printf 'PENDING\tboss-os\tCI\tboss-os|CI|PENDING\trun #7 is in_progress\nGREEN\tdailystory\tci\tsig\t\n' > "$F/probe"; list
check "a check still running is said as not finished, not as unread" eval 'lhas "**boss-os main not proven yet**: \`CI\` has not finished" && ! lhas "could not be read" && ! bannered "mains not checked" && lhas "OUTPUT whats-broken list: 2 repos read"'
reset; fleet; rm -f "$F/view-seq23_dailystory-184"; list
check "a PR that cannot be read live is couldn't check" eval '[ "$LRC" -eq 2 ] && lhas "couldn'"'"'t check** seq23/dailystory#184"'

echo "=== the grid inbox: only her own open, un-held PRs reach the workers ==="
reset; fleet
printf 'seq23/boss-os\tpr_stale\thttps://github.com/seq23/boss-os/pull/678\tgrid-3\twip\nseq23/boss-os\tpr_stale\thttps://github.com/seq23/boss-os/pull/679\tgrid-4\tbot\nseq23/boss-os\tpr_stale\thttps://github.com/seq23/boss-os/pull/680\tgrid-5\tdraft\nseq23/boss-os\tpr_stale\thttps://github.com/seq23/boss-os/pull/681\tgrid-6\tno answer\nseq23/boss-os\tpr_stale\thttps://github.com/seq23/boss-os/pull/682\tgrid-7\tok\n' > "$W/grid-inbox.tsv"
gridpr seq23/boss-os-678 OPEN false seq23 "big,wip"; gridpr seq23/boss-os-679 OPEN false dependabot ""; gridpr seq23/boss-os-680 OPEN true seq23 ""; gridpr seq23/boss-os-682 OPEN false seq23 "small"
night
check "#678-style wip label: never handed, left with the reason" eval '! grep -q "pull/678" "$F/sweep-inbox" && row left "seq23/boss-os#678" && grep -q "boss-os#678.*wip: left alone" "$W/logs/night/2026-12-08/prs.tsv"'
check "another author's PR: never handed" eval '! grep -q "pull/679" "$F/sweep-inbox" && grep -q "boss-os#679.*by dependabot" "$W/logs/night/2026-12-08/prs.tsv"'
check "a draft: never handed" eval '! grep -q "pull/680" "$F/sweep-inbox" && grep -q "boss-os#680.*a draft" "$W/logs/night/2026-12-08/prs.tsv"'
check "GitHub won't answer for its labels: never handed, couldn't check" eval '! grep -q "pull/681" "$F/sweep-inbox" && grep -q "boss-os#681.*couldn.t check" "$W/logs/night/2026-12-08/prs.tsv"'
check "her own open, unlabelled PR is still handed" grep -q "pull/682" "$F/sweep-inbox"

echo "=== a sweep PR in a repo land can't handle is listed for her ==="
reset; fleet; printf 'charm-nest\t12\thttps://github.com/seq23/charm-nest/pull/12\n' > "$F/noroute"; night; list
check "the 06:25 list names it as left open for her" lhas "**charm-nest#12 left open for you**: land has no route for charm-nest"

echo "=== outage: GitHub down or rate limited mid-run ==="
for m in down ratelimit; do
  reset; fleet; echo "$m" > "$F/list-mode"; night
  check "list $m: night NOT READ, exit 3, no sweep, nothing started" eval '[ "$RC" -eq 3 ] && has "NOT READ" && [ ! -e "$F/sweep-env" ] && [ ! -e "$F/started" ]'
  check "…one OWED line: unknown, never 0 or done" eval '[ "$(grep -c "^OWED " "$W/out")" -eq 1 ] && has "OWED unknown open pull requests checked"'
  check "…and the scan wrote no day-time HANDOFF block or banner at night" eval '! grep -qs "STUCK-PRS" "$WHATS_BROKEN_HANDOFF" && [ ! -s "$F/banners" ]'
  list
  check "…and the 06:25 list says NOT READ, exit 3, never all green" eval '[ "$LRC" -eq 3 ] && lhas "NOT READ" && lhas "could not read GitHub" && ! lhas "all green:" && ! lhas "none:"'
done
reset; fleet; : > "$F/sweep-no-verdict"; night
check "a sweep that ends with no verdict line: NAMED STOP [SWEEP_NO_VERDICT], exit 4, PARTIAL" eval '[ "$RC" -eq 4 ] && has "SWEEP_NO_VERDICT" && grep -q "^status=PARTIAL" "$W/logs/last-night/night.txt"'

echo "=== the retired sweep's pause file never blocks the night pass (the real ci-sweep.sh) ==="
reset; fleet
mkdir -p "$HOME/Library/Logs/ci-sweep/state"; echo 2099-12-31 > "$HOME/Library/Logs/ci-sweep/state/pause-until"
printf '#!/bin/bash\nexit 0\n' > "$W/probe"; chmod +x "$W/probe"
map_repo="$W/github/boss-os"
map_file=src/shared/boss/business-map.json
mkdir -p "$map_repo/${map_file%/*}"
echo '{"businesses":[{"key":"boss-os","label":"Boss OS","status":"live"}]}' > "$map_repo/$map_file"
git -C "$map_repo" init -q && git -C "$map_repo" add "$map_file" &&
  git -C "$map_repo" -c user.name=Test -c user.email=test@example.invalid -c commit.gpgsign=false \
    -c core.hooksPath=/dev/null commit -qm 'Business map fixture' &&
  git -C "$map_repo" update-ref refs/remotes/origin/main HEAD || exit 1
printf '#!/bin/bash\nCI_SWEEP_DRY_RUN=1 CI_SWEEP_PROBE_BIN="%s" CI_SWEEP_LAND_BIN="%s" CI_SWEEP_GITHUB_DIR="%s" exec "%s"\n' "$W/probe" "$W/fake-land" "$W/github" "$HERE/../ci-sweep.sh" > "$W/real-sweep"; chmod +x "$W/real-sweep"
WHATS_BROKEN_SWEEP="$W/real-sweep" night
check "the real sweep ran past the old pause file (no PAUSED), in the night's own folder" eval '! grep -q "PAUSED" "$W/logs/night/2026-12-08/sweep.out" && grep -q "\[dry-run\] schedule: nightly 22:00 CT" "$W/logs/night/2026-12-08/sweep.out"'

echo "=== only Tuesday and Saturday start a repair sweep ==="
reset; fleet; AT=$((NIGHT + 2 * 86400)) night
check "Thursday checks PRs and starts no sweep" eval '[ "$RC" -eq 0 ] && has "5 open checked" && has "sweep skipped" && [ ! -e "$F/sweep-env" ]'
echo MERGED > "$F/state-seq23_dailystory-184"; echo OPEN > "$F/state-seq23_boss-os-700"
AT=$((MORNING + 2 * 86400)) list
check "Friday reports that CI repair was skipped" eval '[ "$LRC" -eq 0 ] && lhas "CI repair skipped"'
reset; fleet; AT=$((NIGHT + 4 * 86400)) night
check "Saturday starts a sweep" eval '[ "$RC" -eq 0 ] && [ -e "$F/sweep-env" ]'

echo "=== the window and the dry run ==="
reset; fleet; CLOCK=07:30 night
check "07:30 CT: outside the window, nothing read, no sweep" eval '[ "$RC" -eq 0 ] && has "OUTSIDE_WINDOW" && [ ! -s "$F/gh-log" ] && [ ! -e "$F/sweep-env" ]'
check "…and says nothing was owed, never a silent run" has "NOTHING OWED because it is outside the night window"
reset; fleet; CLOCK=08:00 night --dry-run
check "dry run (even at 08:00): what waits, what would be handed, nothing started or written, no sweep" eval '[ "$RC" -eq 0 ] && has "waiting    seq23/dailystory#184" && has "dry run, 2 waiting for the hand read, 2 to the workers" && [ ! -e "$F/started" ] && [ ! -e "$F/sweep-env" ] && [ ! -e "$W/logs" ]'

# shellcheck disable=SC2034  # DRC is read inside the eval strings of check
dayrun() { # epoch clock [command, run with no arguments; default: whats-broken day]
  if [ -n "${3:-}" ]; then set -- "$1" "$2" "$3"; else set -- "$1" "$2" "$WB" day; fi
  (cd "$W" && WHATS_BROKEN_NOW_EPOCH="$1" MAC_WINDOW_NOW="$2" "${@:3}") > "$W/dout" 2>&1; DRC=$?
}

echo "=== the REAL land-after and its REAL reads gate (seq-bin 304, 307: a fake one hid this for two days) ==="
RLA="$HERE/../land-after"
reset; pr seq23/dailystory 184 seq23 120 pass
o="$(cd "$W" && "$RLA" 184 --repo seq23/dailystory 2>&1)"; r=$?; ok=0
[ "$r" -eq 1 ] && [[ "$o" == *"READS_MISSING"*"nothing started"* ]] && ok=1
check "a land with nobody's reads is refused by the real land-after: that is why none may be started or promised" [ "$ok" -eq 1 ]
WHATS_BROKEN_LAND_AFTER="$RLA" dayrun $((NIGHT - 1800)) 21:30
check "day, real land-after: the PR waits for the hand read; no refusal, no 'land started'" eval '[ "$DRC" -eq 0 ] && grep -q "dailystory#184 green\*\* 90 min, waiting for the hand read" "$WHATS_BROKEN_HANDOFF" && ! grep -qE "READS_MISSING|land not started|land started" "$W/dout" "$WHATS_BROKEN_HANDOFF"'
WHATS_BROKEN_LAND_AFTER="$RLA" night; echo OPEN > "$F/state-seq23_dailystory-184"; list
check "night and 06:25, real land-after: the same one state" eval 'row waiting "seq23/dailystory#184" && lhas "seq23/dailystory#184 waiting for the hand read**" && ! grep -q "READS_MISSING" "$W/out" "$W/lout"'
check "…and it left no sheet, lock or log of a land" eval '[ -z "$(find "$HOME/Work/tasks" -type f)" ]'
# A land a person started holds the PR: the real --holds reads its lock and its live process.
mkdir -p "$HOME/Work/tasks/locks/seq23_dailystory-184.lock"
printf '#!/bin/bash\nsleep 60 & wait\n' > "$W/land-after-holder"; bash "$W/land-after-holder" & HOLDER=$!
echo "$HOLDER" > "$HOME/Work/tasks/locks/seq23_dailystory-184.lock/pid"
WHATS_BROKEN_LAND_AFTER="$RLA" dayrun $((NIGHT - 1800)) 21:30
kill "$HOLDER" 2>/dev/null; wait "$HOLDER" 2>/dev/null
check "a PR a person is landing now is not called waiting" eval 'sed -n "/STUCK-PRS:START/,/STUCK-PRS:END/p" "$WHATS_BROKEN_HANDOFF" > "$W/stuck" && ! grep -q "dailystory#184" "$W/stuck" && grep -q "1 being landed" "$W/stuck"'

echo "=== shared record: a PR the 06:25 list named is not bannered again by the day watch that day ==="
reset; fleet; night
echo MERGED > "$F/state-seq23_dailystory-184"; echo OPEN > "$F/state-seq23_boss-os-700"; echo OPEN > "$F/state-seq23_boss-os-701"; echo MERGED > "$F/state-seq23_dailystory-185"
list; : > "$F/banners"
pr seq23/dailystory 186 seq23 120 fail   # stuck since the night: the list never named it
dayrun $((MORNING + 3 * 3600 + 35 * 60)) 10:00
check "day 10:00: one banner, naming only the PR the list did not name" eval '[ "$(grep -c . "$F/banners")" -eq 1 ] && grep -q "dailystory#186" "$F/banners" && ! grep -q "boss-os#70[01]\|creator-studios#9\|dailystory#185" "$F/banners"'
check "…the Stuck PRs block still names every stuck PR for the coordinator" eval 'grep -q "seq23/boss-os#701 red" "$WHATS_BROKEN_HANDOFF" && grep -q "seq23/dailystory#186 red" "$WHATS_BROKEN_HANDOFF"'
dayrun $((MORNING + 4 * 3600 + 5 * 60)) 10:30
check "day 10:30, the same red PRs: no second banner" eval '[ "$DRC" -eq 0 ] && [ "$(grep -c . "$F/banners")" -eq 1 ]'

echo "=== the pr-watch name runs the day watch (a launchd copy that still says pr-watch) ==="
reset; pr seq23/dailystory 184 seq23 120 pass
dayrun $((NIGHT - 1800)) 21:30 "$HERE/../pr-watch"
check "pr-watch: the day watch ran, listed it, and started nothing" eval '[ "$DRC" -eq 0 ] && grep -q "^OUTPUT whats-broken day: 1 open checked, 1 stuck, 1 waiting for the hand read" "$W/dout" && [ ! -e "$F/started" ]'

echo "=== the night repairs come first in the 06:25 list (13 Dec 2026) ==="
reset; echo "- **Night repairs: 3 problems open, 1 fixed overnight, 1 waiting for the hand read, 2 still broken.**" > "$F/repairs"; night; list
check "they are the first line under the heading" eval 'sed -n 2p "$W/lout" | grep -c "1 fixed overnight" >/dev/null'
echo 2 > "$F/repairs-rc"; list; check "a repair pass that could not read everything: exit 2, never all read" [ "$LRC" -eq 2 ]
check "…and its reason is the last stop said, never an older night's" eval 'grep "NAMED STOP" "$W/lout" | tail -1 | grep -q "LIST_PARTIAL"'
AT=$((NIGHT + 60 * 3600)) list; check "they are printed even when the night pass itself did not run" eval '[ "$LRC" -eq 2 ] && lhas "1 fixed overnight" && lhas "The night check did not run"'
reset; : > "$F/repairs"; night; list; check "no word from the repair pass: NOT READ, never silence" eval '[ "$LRC" -eq 2 ] && lhas "Night repairs: NOT READ"'

echo "=== a sweep cut off by a restart runs the next time, whatever the day (12 Dec 2026, 22:57) ==="
reset; mkdir -p "$W/logs/night/2026-12-08"; touch "$W/logs/night/2026-12-08/sweep.out" "$W/logs/night/2026-12-08/night.tmp"
AT=$((NIGHT + 86400)) night
check "Wednesday finishes Tuesday's cut-off sweep" eval 'has "2026-12-08 sweep was cut off" && grep -q "^sweep=CI-SWEEP-COMPLETE" "$W/logs/night/2026-12-09/night.txt"'
AT=$((NIGHT + 2 * 86400)) night; check "and only once: Thursday skips it again" eval 'has "sweep skipped"'

echo "=== the night repairs come first in the 06:25 list (13 Dec 2026) ==="
reset; echo "- **Night repairs: 3 problems open, 1 fixed overnight, 1 waiting for the hand read, 2 still broken.**" > "$F/repairs"; night; list
check "they are the first line under the heading" eval 'sed -n 2p "$W/lout" | grep -c "1 fixed overnight" >/dev/null'
echo 2 > "$F/repairs-rc"; list; check "a repair pass that could not read everything: exit 2, never all read" [ "$LRC" -eq 2 ]
AT=$((NIGHT + 60 * 3600)) list; check "they are printed even when the night pass itself did not run" eval '[ "$LRC" -eq 2 ] && lhas "1 fixed overnight" && lhas "The night check did not run"'
reset; : > "$F/repairs"; night; list; check "no word from the repair pass: NOT READ, never silence" eval '[ "$LRC" -eq 2 ] && lhas "Night repairs: NOT READ"'

echo "=== a sweep cut off by a restart runs the next time, whatever the day (12 Dec 2026, 22:57) ==="
reset; mkdir -p "$W/logs/night/2026-12-08"; touch "$W/logs/night/2026-12-08/sweep.out" "$W/logs/night/2026-12-08/night.tmp"
AT=$((NIGHT + 86400)) night
check "Wednesday finishes Tuesday's cut-off sweep" eval 'has "2026-12-08 sweep was cut off" && grep -q "^sweep=CI-SWEEP-COMPLETE" "$W/logs/night/2026-12-09/night.txt"'
AT=$((NIGHT + 2 * 86400)) night; check "and only once: Thursday skips it again" eval 'has "sweep skipped"'

echo "=== the repair backlog alarm: nothing piles up silently (24 Dec 2026) ==="
note() { # file repo kind("" = none) written("DD Mon YYYY HH:MM", "" = none) [status]
  { printf 'STATUS: %s Fix the thing on %s PR 1 — https://github.com/%s/pull/1\n# Fix the thing\n\n' "${5:-TODO}" "$2" "$2"
    [ -z "$4" ] || printf 'Written by post-land-check %s CT. Evidence: https://example.test/e\n' "$4"
    [ -z "$3" ] || printf 'Kind: %s\n' "$3"; } > "$HOME/Work/tasks/$1.md"
}
CLEAN="- **Night repairs: 0 problems open, 0 fixed overnight, 0 waiting for the hand read, 0 still broken.**"
alarm() { lhas "STUCK — NEEDS YOU"; }
fresh() { reset; echo "$CLEAN" > "$F/repairs"; night; }

fresh; list
check "an empty backlog says nothing, exit 0" eval '[ "$LRC" -eq 0 ] && ! alarm && ! bannered STUCK'
fresh; note livefix-a-1 seq23/aaa live "08 Dec 2026 06:25"; list
check "a live failure exactly 24 h old is not yet stuck" eval '[ "$LRC" -eq 0 ] && ! alarm'
fresh; note livefix-a-1 seq23/aaa live "08 Dec 2026 06:24"; list
check "a live failure older than 24 h leads the list, first line under the heading" eval 'sed -n 2p "$W/lout" | grep -qF "🔴 STUCK — NEEDS YOU: 1 repair note(s) open; 1 live failure(s) older than 24 h, the oldest seq23/aaa#1 (8 Dec 2026)."'
check "…and leads the banner" bannered "🔴 STUCK: 1 open"
check "…and is in the handoff block" grep -qF "STUCK — NEEDS YOU: 1 repair note(s) open" "$WHATS_BROKEN_HANDOFF"
fresh; note engfix-b-1 seq23/bbb engineering "01 Dec 2026 10:00"; list
check "an old engineering note alone, not growing, is no alarm" eval '! alarm'
fresh; note livefix-c-1 seq23/ccc "" "01 Dec 2026 10:00"; list
check "a livefix note with no Kind line counts as live" lhas "the oldest seq23/ccc#1 (1 Dec 2026)"
fresh; note engfix-d-1 seq23/ddd live ""; list
check "a live note with no readable date is never read as fresh" lhas "the oldest seq23/ddd#1 (date unknown)"
fresh; note livefix-e-1 seq23/eee live "01 Dec 2026 10:00" PASS; note engfix-e-2 seq23/eee live "01 Dec 2026 10:00" WAITING; list
check "closed and waiting notes are not counted" eval '! alarm'
fresh; note livefix-f-1 seq23/newer live "05 Dec 2026 10:00"; note livefix-f-2 seq23/older live "02 Dec 2026 10:00"; note livefix-f-3 seq23/today live "09 Dec 2026 01:00"; list
check "the count is every open note, the oldest live one is named" lhas "3 repair note(s) open; 2 live failure(s) older than 24 h, the oldest seq23/older#1 (2 Dec 2026)"

fresh; note engfix-g-1 seq23/g1 engineering "09 Dec 2026 01:00"; list
check "one recorded day is not growth" eval '! alarm'
note engfix-g-2 seq23/g2 engineering "09 Dec 2026 02:00"; list; note engfix-g-x seq23/gx engineering "09 Dec 2026 02:30"; list
check "more runs the same day replace that day, never fake nights of growth" eval '! alarm'
rm -f "$HOME/Work/tasks/engfix-g-x.md"; list
AT=$((MORNING + 86400)) list; note engfix-g-3 seq23/g3 engineering "09 Dec 2026 03:00"; AT=$((MORNING + 86400)) list
check "one night of growth is no alarm" eval '! alarm'
note engfix-g-4 seq23/g4 engineering "09 Dec 2026 04:00"; AT=$((MORNING + 2 * 86400)) list
check "two nights of growth lead the list, even when the night pass did not run" eval '[ "$LRC" -eq 2 ] && lhas "The night check did not run" && sed -n 2p "$W/lout" | grep -qF "🔴 STUCK — NEEDS YOU: 4 repair note(s) open, growing two nights running (2 to 3 to 4); the oldest is seq23/g1#1 (9 Dec 2026)."'
check "…and lead that banner" eval 'bannered "🔴 STUCK: 4 open; " && bannered "night check did not run"'
AT=$((MORNING + 3 * 86400)) list
check "a flat night ends the growth alarm" eval '! alarm'

fresh; mkdir -p "$W/logs/backlog-counts"; list
check "a count that cannot be kept says so and exits 2, never no backlog" eval '[ "$LRC" -eq 2 ] && lhas "the repair backlog could not be counted or recorded" && grep -q BACKLOG_NOT_COUNTED "$W/lout"'
fresh; chmod 000 "$HOME/Work/tasks"; list; chmod 755 "$HOME/Work/tasks"
check "a task folder that cannot be read says so, never no backlog" lhas "the repair backlog could not be counted or recorded"
fresh; note livefix-h-1 seq23/hhh live "01 Dec 2026 10:00"; chmod 000 "$HOME/Work/tasks/livefix-h-1.md"; list; chmod 644 "$HOME/Work/tasks/livefix-h-1.md"
check "a note that cannot be read says so, never one fewer" eval 'lhas "the repair backlog could not be counted or recorded" && [ "$LRC" -eq 2 ]'

echo "=== the RUNBOOK names the log the nightly sweep really writes (14 Dec 2026: a live check read the retired folder and saw 0) ==="
RB="$HERE/../RUNBOOK.md"
REAL_DIR="$(grep -m1 '^LOGS=' "$WB" | sed -E 's/.*:-\$HOME\/([^}]*)}.*/\1/')"   # Library/Logs/whats-broken, read from whats-broken itself
SWEEP_SUB="$(grep -m1 'CI_SWEEP_LOG_DIR="\$LOGS/' "$WB" | sed -E 's/.*CI_SWEEP_LOG_DIR="\$LOGS\/([^"]*)".*/\1/')"
check "the real sweep folder is read from whats-broken, not typed here" [ "$REAL_DIR/$SWEEP_SUB" = "Library/Logs/whats-broken/sweep" ]
TILDE='~'
check "the RUNBOOK names that folder's latest.log" grep -qF "$TILDE/$REAL_DIR/$SWEEP_SUB/latest.log" "$RB"
check "the RUNBOOK says the old ci-sweep folder is retired" eval 'grep -q "Logs/ci-sweep/.* retired" "$RB"'
check "the folder the RUNBOOK names is not the retired default of ci-sweep.sh" eval '! grep -q "~/Library/Logs/ci-sweep/latest.log" "$RB"'

echo "=== a PR green and waiting is on the list whatever the hour it turned green ==="
reset; night                                   # the night saw no open PR at all
pr seq23/dailystory 200 seq23 5 pass           # green 5 minutes ago
pr seq23/boss-os 701 seq23 5 pass; echo review > "$F/la-seq23_boss-os-701"
pr seq23/boss-os 702 seq23 5 pass; echo desc > "$F/la-seq23_boss-os-702"    # its description is refused
pr seq23/boss-os 703 seq23 5 fail
pr seq23/boss-os 704 dependabot 5 pass
pr seq23/boss-os 705 seq23 5 pass; touch "$F/held-seq23_boss-os-705"      # a land holds it
: > "$F/gh-log"; list
check "a PR that turned green after the night is listed as waiting, however new" eval '[ "$LRC" -eq 0 ] && lhas "seq23/dailystory#200 waiting for the hand read**: green, read just now (https://github.com/seq23/dailystory/pull/200)"'
check "…and one that still needs the read clears it says so" eval 'lhas "seq23/boss-os#701 waiting for the hand read**" && grep -q "boss-os#701.*land asks for REVIEW_PASS_MISSING" "$W/lout"'
check "…both counted; a red one, a refused description, another author and a held one are not" eval 'lhas "2 waiting for the hand read, 0 couldn'"'"'t check" && ! lhas "#702" && ! lhas "#703" && ! lhas "#704" && ! lhas "#705"'
check "…in the HANDOFF block too, and nothing landed or handed" eval 'grep -q "dailystory#200 waiting" "$WHATS_BROKEN_HANDOFF" && [ ! -e "$F/started" ] && [ ! -e "$F/sweep-inbox.2" ]'
check "…and marked notified, so the day watch does not ring it again" eval 'cat "$W"/logs/state/notified-* 2>/dev/null | grep -qx "seq23/dailystory#200"'

reset; pr seq23/dailystory 184 seq23 45 pass; night
list
check "a PR the night already names is on the list once, not twice" eval '[ "$(grep -c "dailystory#184" "$W/lout")" -eq 1 ] && lhas "1 waiting for the hand read"'

reset; pr seq23/boss-os 9 seq23 60 fail; night
pr_green() { jq -n '[{name: "ci", bucket: "pass", startedAt: "2026-12-09T13:00:00Z", completedAt: "2026-12-09T13:01:00Z", link: "x"}]' > "$F/checks-seq23_boss-os-9"; }
pr_green; echo OPEN > "$F/state-seq23_boss-os-9"; list
check "a PR red at night and green now: the live line replaces the night's" eval 'lhas "boss-os#9 waiting for the hand read**" && [ "$(grep -c "boss-os#9\b\|boss-os/pull/9)" "$W/lout")" -eq 1 ]'

reset; night; echo down > "$F/list-mode"; list
check "the open PRs unreadable in the morning: said, counted as couldn't check, never silently none" eval 'lhas "couldn'"'"'t check** the open PRs could not be listed just now" && lhas "1 couldn'"'"'t check" && ! lhas "none:" && ! lhas "all green:"'

reset; pr seq23/dailystory 201 seq23 5 pass; list
# shellcheck disable=SC2034  # read inside the eval of the check below
cut="$(eval "$(sed -n '/^live_waiting()/,/^}/p' "$WB")"; scan() { printf 'seq23/x#1\037- half a line\n'; return 1; }; live_waiting /dev/null)"
check "a live read cut off part-way is couldn't check, never its half list" eval 'grep -qF "the live read did not finish" <<<"$cut" && ! grep -qF "half a line" <<<"$cut"'

reset; pr seq23/dailystory 201 seq23 5 pass; list
check "no night at all: said as not run, and the waiting PR is still named" eval '[ "$LRC" -eq 2 ] && lhas "The night check did not run" && lhas "dailystory#201 waiting for the hand read**" && grep -q "dailystory#201 waiting" "$WHATS_BROKEN_HANDOFF"'

echo "=== live forms seen broken after a release are named every morning until proven working (25 Dec 2026) ==="
formissues() { # repo title date ...
  local out='[]'
  while [ "$#" -ge 3 ]; do
    out="$(jq -c --arg r "$1" --arg t "$2" --arg d "$3" '. + [{repository: {name: $r}, number: 7, title: $t, url: "https://github.com/seq23/\($r)/issues/7", createdAt: "\($d)T12:31:00Z"}]' <<<"$out")"; shift 3
  done
  printf '%s\n' "$out" > "$F/issues"
}
greenfleet() { reset; printf 'GREEN\tboss-os\tci\tsig\t\n' > "$F/probe"; night; }
greenfleet; list
check "nothing broken anywhere: says none and all green" eval '[ "$LRC" -eq 0 ] && lhas "none: " && grep -q "all green:" "$F/banners" && ! lhas "Live form"'
greenfleet; : > "$F/banners"
formissues wkys "Live form broken: /client email sign-in" 2026-12-20 quiet-site "Live form not proven: /contact" 2026-12-21
list
check "a broken form is named with site, form, date and link" eval '[ "$LRC" -eq 0 ] && lhas "**Live form broken on wkys**: /client email sign-in — open since 2026-12-20 (https://github.com/seq23/wkys/issues/7)"'
check "a form that was only not proven is not called broken" eval '! lhas "quiet-site" && lhas "live forms broken: 1"'
check "…and every main green is no longer none or all green" eval '! lhas "none:" && ! grep -q "all green:" "$F/banners" && grep -q "1 live form broken" "$F/banners" && grep -q "Live form broken on wkys: /client email sign-in" "$F/banners"'
check "…it is in the HANDOFF block too" grep -q "Live form broken on wkys" "$WHATS_BROKEN_HANDOFF"
check "…read from the titles of the open alerts this account filed" grep -q "search issues --owner seq23 --state open --match title --author @me" "$F/gh-log"
for m in down empty notalist; do
  greenfleet; : > "$F/banners"; echo "$m" > "$F/issues-mode"; list
  check "live forms $m: couldn't check, exit 2, never none or all green" eval '[ "$LRC" -eq 2 ] && lhas "Live forms: couldn'"'"'t check" && lhas "live forms broken: NOT READ" && ! lhas "none:" && ! grep -q "all green:" "$F/banners" && grep -q "live forms not read" "$F/banners"'
done
reset; formissues wkys "Live form broken: /client email sign-in" 2026-12-20; list
check "no night at all: the broken form is still named" eval '[ "$LRC" -eq 2 ] && lhas "Live form broken on wkys" && grep -q "1 live form broken" "$F/banners" && grep -q "Live form broken on wkys" "$WHATS_BROKEN_HANDOFF"'

check "--help prints the whole header, to its last line" eval '"$WB" --help | grep -qF "Last line:"'

echo
echo "whats-broken: $pass passed, $failn failed"
[ "$pass" -gt 0 ] || { echo "FAIL: zero checks ran"; exit 1; }
[ "$failn" -eq 0 ]

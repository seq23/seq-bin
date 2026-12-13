#!/bin/bash
# whats-broken, driven for real (its own scan, the real mac-window, the real ci-sweep.sh for the pause case)
# against a fake gh, a fake land-after, a fake land case list, a fake sweep and a HANDOFF fixture (4 Dec 2026 brief,
# "how it breaks"; each case goes red when its guard is undone, see the PR's Mutation proof):
#   night    green and complete -> land-after started; needs a reviewer -> listed, never started; red, or a description
#            land refuses -> the workers' inbox; a red PR in a repo land has no route for -> reported, never handed;
#            the sweep runs in its OWN state folder, so the retired sweep's pause file never blocks it
#   outage   the PR list down or rate limited -> NOT READ, exit 3, no sweep; the sweep with no verdict -> exit 4
#   list     prints the red mains and every PR from the night's records; no record, a stale one, or a NOT READ night
#            -> "NOT READ", exit 3, never "all green"; a landing GitHub won't answer for -> couldn't check, exit 2
#   clock    22:00 CT writes that Central day's records (04:00 UTC is already tomorrow); 07:30 CT reads nothing
#   dry run  land-after --dry-run only, no sweep, nothing written
#   shared   (task 12, pr-watch folded in as `whats-broken day`, 11 Dec 2026) a PR the day watch started a land for is
#            never started again by the night at the same head, nor the reverse, until 24 h or a new head; a PR the
#            06:25 list named is never bannered again by the day watch that day; the pr-watch name runs the day watch
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
WB="$HERE/../whats-broken"
[ -x "$WB" ] || { echo "FAIL: no whats-broken at $WB"; exit 1; }
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
export HOME="$W/home"; mkdir -p "$HOME/Work/tasks"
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
if [ "$1" = --holds ]; then exit 1; fi
echo "$*" >> "$F/la-log"; k="${3//\//_}-$1"
case "$(cat "$F/la-$k" 2>/dev/null || echo ok)" in
  ok) case " $* " in *" --dry-run "*) echo "land-after: would land $3#$1 (sheet x); --dry-run, nothing started" ;;
        *) echo "land-after: started (pid 9) — log x"; echo "$3#$1" >> "$F/started" ;; esac; exit 0 ;;
  review) echo "land-after: REFUSED — $3#$1 needs a reviewer: needs a review (it says Review class: money); nothing started. All 1 thing(s) to fix, each with its line:"
          echo "  1. [REVIEW_PASS_MISSING] PR #$1 needs a review (it says Review class: money)"; exit 4 ;;
  desc) echo "land-after: REFUSED — $3#$1's description has 2 thing(s) to fix (OUTCOME_MISSING, NOT_BUILT_MISSING); nothing started."
        echo "  1. [OUTCOME_MISSING] no Outcome: line"; echo "  2. [NOT_BUILT_MISSING] no ## Not built"; exit 1 ;;
esac
SH
cat > "$W/fake-notify" <<'SH'
#!/bin/bash
printf '%s | %s | %s\n' "$2" "$3" "$4" >> "$FAKE_DIR/banners"
SH
# land's case list: the repos it has a deploy route for.
printf '#!/bin/bash\ncase "$NAME" in\n  boss-os|dailystory) DEPLOY=x ;;\n  *) exit 1 ;;\nesac\n' > "$W/fake-land"
mkdir -p "$W/github/boss-os/.git" "$W/github/dailystory/.git"
# The sweep: records how it was called, writes a run log with a verdict and a probe, unless told otherwise.
cat > "$W/fake-sweep" <<'SH'
#!/bin/bash
F="$FAKE_DIR"; { echo "LOG_DIR=$CI_SWEEP_LOG_DIR"; echo "RUN_ID=$CI_SWEEP_RUN_ID"; } > "$F/sweep-env"
cp "$CI_SWEEP_GRID_INBOX" "$F/sweep-inbox" 2>/dev/null
mkdir -p "$CI_SWEEP_LOG_DIR/$CI_SWEEP_RUN_ID.d"
cp "$F/probe" "$CI_SWEEP_LOG_DIR/$CI_SWEEP_RUN_ID.d/probe-1.tsv" 2>/dev/null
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
  printf '# HANDOFF\n\n## Today\n<!-- TODAY:START -->\n<!-- JOBS:START -->\n### Jobs\n<!-- JOBS:END -->\n\nnotes kept\n<!-- TODAY:END -->\n' > "$WHATS_BROKEN_HANDOFF"
  printf 'GREEN\tboss-os\tci\tsig\t\nRED\taplayer-mode\tCI\tsig\tfailed\nRED\tapprovalprep\tDeploy\tsig\tfailed\nRED\tauthority-backlink-network\tbuild\tsig\tx\nRED\tcreator-studios\tCI\tsig\tx\nRED\tcreator-studios\tLint\tsig\tx\nQUIET\tdailystory\tnightly\tsig\t\n' > "$F/probe"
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
row() { grep -q "^$1	$2	" "$W/logs/night/2026-12-08/prs.tsv"; }
fleet() {
  pr seq23/dailystory 184 seq23 45 pass                       # green, complete -> landed
  pr seq23/boss-os 700 seq23 60 pass; echo review > "$F/la-seq23_boss-os-700"   # needs a reviewer
  pr seq23/boss-os 701 seq23 60 fail                          # red, land route -> workers
  pr seq23/creator-studios 9 seq23 60 fail                    # red, no land route -> reported only
  pr seq23/dailystory 185 seq23 60 pass; echo desc > "$F/la-seq23_dailystory-185"   # description refused -> workers
}

echo "=== night, 22:00 CT: land, list for a reviewer, hand to the workers ==="
reset; fleet
printf 'seq23/boss-os\tpr_stale\thttps://github.com/seq23/boss-os/pull/701\tgrid-1\tdup of tonight\nseq23/dailystory\tpr_stale\thttps://github.com/seq23/dailystory/pull/90\tgrid-2\tstale\n' > "$W/grid-inbox.tsv"
gridpr() { printf '%s\037%s\037%s\037%s\n' "$2" "$3" "$4" "$5" > "$F/grid-${1//\//_}"; }   # repo-n state draft author labels
gridpr seq23/dailystory-90 OPEN false seq23 ""
night
check "exit 0, the census line names lands, reviewer and workers" eval '[ "$RC" -eq 0 ] && has "OUTPUT whats-broken night: 5 open checked" && has "1 lands started, 1 need a reviewer, 3 to the workers"'
check "the green, complete PR: land-after started" eval 'grep -qx "seq23/dailystory#184" "$F/started" && row landing "seq23/dailystory#184"'
check "the reviewer's PR: listed, never started, never handed" eval 'row reviewer "seq23/boss-os#700" && ! grep -q "boss-os#700" "$F/started" && ! grep -q "/pull/700" "$F/sweep-inbox"'
check "the red PR with a land route: handed to the workers, never started" eval 'grep -q "/boss-os/pull/701" "$F/sweep-inbox" && row to-fix "seq23/boss-os#701" && ! grep -q "boss-os#701" "$F/started"'
check "the red PR with no land route: reported only, never handed (gh pr merge would skip the gates)" eval 'row left "seq23/creator-studios#9" && ! grep -q "creator-studios" "$F/sweep-inbox"'
check "the description land refuses: handed to the workers with its codes" eval 'grep -q "dailystory/pull/185.*OUTCOME_MISSING, NOT_BUILT_MISSING" "$F/sweep-inbox"'
check "the grid inbox is merged in, one line per PR" eval 'grep -q "dailystory/pull/90" "$F/sweep-inbox" && [ "$(grep -c "boss-os/pull/701" "$F/sweep-inbox")" -eq 1 ]'
check "the sweep ran in its OWN state folder" grep -qx "LOG_DIR=$W/logs/sweep" "$F/sweep-env"
check "the night record says COMPLETE with the sweep's verdict" eval 'grep -q "^status=COMPLETE" "$W/logs/last-night/night.txt" && grep -q "^sweep=CI-SWEEP-COMPLETE: MAIN-RED-UNFINISHED" "$W/logs/last-night/night.txt"'
check "clock: 22:00 CT is that Central day (04:00 UTC is already the 9th)" eval '[ -d "$W/logs/night/2026-12-08" ] && [ ! -d "$W/logs/night/2026-12-09" ]'
check "the night writes no HANDOFF block and no banner (the 06:25 list owns them)" eval '! grep -q "STUCK-PRS\|WHATS-BROKEN" "$WHATS_BROKEN_HANDOFF" && [ ! -s "$F/banners" ]'
check "only read verbs reached gh" eval '[ ! -s "$F/forbidden" ]'

echo "=== the 06:25 list from that night ==="
echo MERGED > "$F/state-seq23_dailystory-184"; echo OPEN > "$F/state-seq23_boss-os-701"; echo MERGED > "$F/state-seq23_dailystory-185"
: > "$F/gh-log"; list
check "exit 0 and a census line" eval '[ "$LRC" -eq 0 ] && lhas "OUTPUT whats-broken list: 6 repos read, 4 red mains, 5 stuck PRs, 0 couldn'"'"'t check"'
check "the four red mains, with their workflows" eval 'lhas "**aplayer-mode main red**: \`CI\`" && lhas "**approvalprep main red**" && lhas "**authority-backlink-network main red**" && lhas "**creator-studios main red**: \`CI\`, \`Lint\`"'
check "a green main is not listed" eval '! lhas "boss-os main red" && ! lhas "dailystory main red"'
check "what the night did with each PR, read back from GitHub" eval 'lhas "seq23/dailystory#184 landed** overnight" && lhas "seq23/boss-os#700 needs a reviewer** (never landed" && lhas "seq23/boss-os#701 still open after the workers" && lhas "seq23/dailystory#185 fixed and landed** overnight"'
check "…one GitHub read per landing or handed PR, never a fresh probe of every repo" eval '[ "$(grep -c . "$F/gh-log")" -eq 3 ] && ! grep -q "run list\|search prs" "$F/gh-log"'
check "the block is in HANDOFF Today under Jobs, the rest kept; one banner" eval 'grep -A2 "JOBS:END" "$WHATS_BROKEN_HANDOFF" | grep -q "WHATS-BROKEN:START" && grep -q "notes kept" "$WHATS_BROKEN_HANDOFF" && [ "$(grep -c . "$F/banners")" -eq 1 ] && grep -q "4 red mains, 1 need a reviewer" "$F/banners"'
list
check "a second list replaces the block, never stacks it" eval '[ "$(grep -c "WHATS-BROKEN:START" "$WHATS_BROKEN_HANDOFF")" -eq 1 ]'
rm -f "$F/state-seq23_boss-os-701"; list
check "a PR GitHub won't answer for: couldn't check, exit 2, never landed or green" eval '[ "$LRC" -eq 2 ] && lhas "couldn'"'"'t check** seq23/boss-os#701"'

echo "=== the list never says green when it read nothing ==="
reset; list
check "no night record: NOT READ, exit 3, never none or green" eval '[ "$LRC" -eq 3 ] && lhas "NOT READ" && ! lhas "none:" && grep -q "NOT READ" "$WHATS_BROKEN_HANDOFF"'
reset; fleet; night; AT=$((NIGHT + 40 * 3600)) list
check "a night record 40 h old: NOT READ, exit 3" eval '[ "$LRC" -eq 3 ] && lhas "it did not run last night"'
reset; fleet; : > "$F/probe"; night; list
check "a probe that read 0 repos: NOT READ, exit 3" eval '[ "$LRC" -eq 3 ] && lhas "read 0 repos"'

reset; fleet; night; sed -i.bak "s/^finished=.*/finished=$((NIGHT + 3 * 3600 + 30 * 60))/" "$W/logs/last-night/night.txt"
echo MERGED > "$F/state-seq23_dailystory-184"; echo OPEN > "$F/state-seq23_boss-os-701"; echo MERGED > "$F/state-seq23_dailystory-185"
list
check "a night that finished at 01:30 CT is read the morning after it" eval '[ "$LRC" -eq 0 ] && ! lhas "NOT READ"'
AT=$((MORNING + 24 * 3600)) list
check "…but the morning after a SKIPPED night (record under 30 h old): NOT READ, exit 3, never all green" eval '[ "$LRC" -eq 3 ] && lhas "not last night" && ! lhas "none:" && ! lhas "all green:"'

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

echo "=== a sweep PR in a repo land can't handle is listed for her, never merged ==="
reset; fleet; printf 'charm-nest\t12\thttps://github.com/seq23/charm-nest/pull/12\n' > "$F/noroute"; night; list
check "the 06:25 list names it as left open for her" lhas "**charm-nest#12 left open for you**: land has no route for charm-nest"

echo "=== outage: GitHub down or rate limited mid-run ==="
for m in down ratelimit; do
  reset; fleet; echo "$m" > "$F/list-mode"; night
  check "list $m: night NOT READ, exit 3, no sweep, nothing landed" eval '[ "$RC" -eq 3 ] && has "NOT READ" && [ ! -e "$F/sweep-env" ] && [ ! -e "$F/started" ]'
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
echo MERGED > "$F/state-seq23_dailystory-184"
AT=$((MORNING + 2 * 86400)) list
check "Friday reports that CI repair was skipped" eval '[ "$LRC" -eq 0 ] && lhas "CI repair skipped"'
reset; fleet; AT=$((NIGHT + 4 * 86400)) night
check "Saturday starts a sweep" eval '[ "$RC" -eq 0 ] && [ -e "$F/sweep-env" ]'

echo "=== the window and the dry run ==="
reset; fleet; CLOCK=07:30 night
check "07:30 CT: outside the window, nothing read, no sweep" eval '[ "$RC" -eq 0 ] && has "OUTSIDE_WINDOW" && [ ! -s "$F/gh-log" ] && [ ! -e "$F/sweep-env" ]'
reset; fleet; CLOCK=08:00 night --dry-run
check "dry run (even at 08:00): would land, would hand, nothing started or written, no sweep" eval '[ "$RC" -eq 0 ] && has "would-land" && has "dry run, 1 would land, 1 need a reviewer, 2 to the workers" && [ ! -e "$F/started" ] && [ ! -e "$F/sweep-env" ] && [ ! -e "$W/logs" ]'

# shellcheck disable=SC2034  # DRC is read inside the eval strings of check
dayrun() { # epoch clock [command, run with no arguments; default: whats-broken day]
  if [ -n "${3:-}" ]; then set -- "$1" "$2" "$3"; else set -- "$1" "$2" "$WB" day; fi
  (cd "$W" && WHATS_BROKEN_NOW_EPOCH="$1" MAC_WINDOW_NOW="$2" "${@:3}") > "$W/dout" 2>&1; DRC=$?
}
starts() { grep -c "^$1$" "$F/started" 2>/dev/null; }

echo "=== shared record: a land the day watch started is never started again by the night at that head ==="
reset; pr seq23/dailystory 184 seq23 120 pass
dayrun $((NIGHT - 1800)) 21:30
check "day 21:30: land started, recorded at this head by the day watch" eval '[ "$DRC" -eq 0 ] && [ "$(starts seq23/dailystory#184)" -eq 1 ] && grep -q "^seq23/dailystory#184	a*	[0-9]*	day$" "$W/logs/state/landed.tsv"'
night   # 22:00: that land has finished (nothing holds the PR) and the PR is still open at the same head
check "night 22:00: the same head is not started again, and the record says who started it" eval '[ "$(starts seq23/dailystory#184)" -eq 1 ] && row landed-earlier "seq23/dailystory#184" && grep -q "21:30 CT by whats-broken day" "$W/logs/night/2026-12-08/prs.tsv" && has "0 lands started"'
echo OPEN > "$F/state-seq23_dailystory-184"; list
check "…and the 06:25 list names it once: land started, still open" eval '[ "$LRC" -eq 0 ] && [ "$(grep -c "dailystory#184" "$W/lout")" -eq 1 ] && lhas "seq23/dailystory#184 land started, still open"'

echo "=== …and a land the night started is not started again by the next day's watch ==="
reset; pr seq23/dailystory 184 seq23 120 pass; night
check "night: land started" eval '[ "$(starts seq23/dailystory#184)" -eq 1 ]'
dayrun $((NIGHT + 12 * 3600)) 10:00
check "day 10:00, same head: not started again; the Stuck PRs line says the night started it" eval '[ "$DRC" -eq 0 ] && [ "$(starts seq23/dailystory#184)" -eq 1 ] && grep -q "dailystory#184 green.*already started at this head (22:00 CT by whats-broken night)" "$WHATS_BROKEN_HANDOFF"'
WHATS_BROKEN_LAND_ONCE_HOURS=12 dayrun $((NIGHT + 12 * 3600)) 10:00
check "edge: exactly the hold (12 h) after the night's land: still not started" eval '[ "$(starts seq23/dailystory#184)" -eq 1 ]'
WHATS_BROKEN_LAND_ONCE_HOURS=12 dayrun $((NIGHT + 12 * 3600 + 60)) 10:01
check "edge: one minute past it: started again" eval '[ "$(starts seq23/dailystory#184)" -eq 2 ]'
reset; pr seq23/dailystory 184 seq23 120 pass; night
dayrun $((NIGHT + 36 * 3600)) 10:00
check "the day after next (36 h, past the 24 h hold): started again" eval '[ "$(starts seq23/dailystory#184)" -eq 2 ]'
reset; pr seq23/dailystory 184 seq23 120 pass; night
jq '.headRefOid = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"' "$F/view-seq23_dailystory-184" > "$F/v" && mv "$F/v" "$F/view-seq23_dailystory-184"
dayrun $((NIGHT + 12 * 3600)) 10:00
check "a new head (a push) inside the hold: it may land" eval '[ "$(starts seq23/dailystory#184)" -eq 2 ]'

reset; pr seq23/dailystory 184 seq23 120 pass; night
chmod 000 "$W/logs/state/landed.tsv"
dayrun $((NIGHT + 12 * 3600)) 10:00
chmod 600 "$W/logs/state/landed.tsv"
check "the land record unreadable: couldn't check, exit 2, never a second land" eval '[ "$DRC" -eq 2 ] && [ "$(starts seq23/dailystory#184)" -eq 1 ] && grep -q "couldn.t check\*\* seq23/dailystory#184 — the shared land record" "$WHATS_BROKEN_HANDOFF"'

echo "=== shared record: a PR the 06:25 list named is not bannered again by the day watch that day ==="
reset; fleet; night
echo MERGED > "$F/state-seq23_dailystory-184"; echo OPEN > "$F/state-seq23_boss-os-701"; echo MERGED > "$F/state-seq23_dailystory-185"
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
check "pr-watch: the day watch ran, landed it, and said so" eval '[ "$DRC" -eq 0 ] && grep -q "^OUTPUT whats-broken day: 1 open checked, 1 stuck, 1 lands started" "$W/dout" && [ "$(starts seq23/dailystory#184)" -eq 1 ]'

echo "=== the night repairs come first in the 06:25 list (13 Dec 2026) ==="
reset; echo "- **Night repairs: 3 problems open, 1 fixed overnight, 1 waiting for the hand read, 2 still broken.**" > "$F/repairs"; night; list
check "they are the first line under the heading" eval 'sed -n 2p "$W/lout" | grep -q "1 fixed overnight"'
echo 2 > "$F/repairs-rc"; list; check "a repair pass that could not read everything: exit 2, never all read" [ "$LRC" -eq 2 ]
AT=$((NIGHT + 60 * 3600)) list; check "they are printed even when the night pass itself was not read" eval '[ "$LRC" -eq 3 ] && lhas "1 fixed overnight" && lhas "NOT READ"'
reset; : > "$F/repairs"; night; list; check "no word from the repair pass: NOT READ, never silence" eval '[ "$LRC" -eq 2 ] && lhas "Night repairs: NOT READ"'

echo "=== a sweep cut off by a restart runs the next time, whatever the day (12 Dec 2026, 22:57) ==="
reset; mkdir -p "$W/logs/night/2026-12-08"; touch "$W/logs/night/2026-12-08/sweep.out" "$W/logs/night/2026-12-08/night.tmp"
AT=$((NIGHT + 86400)) night
check "Wednesday finishes Tuesday's cut-off sweep" eval 'has "2026-12-08 sweep was cut off" && grep -q "^sweep=CI-SWEEP-COMPLETE" "$W/logs/night/2026-12-09/night.txt"'
AT=$((NIGHT + 2 * 86400)) night; check "and only once: Thursday skips it again" eval 'has "sweep skipped"'

echo
echo "whats-broken: $pass passed, $failn failed"
[ "$pass" -gt 0 ] || { echo "FAIL: zero checks ran"; exit 1; }
[ "$failn" -eq 0 ]

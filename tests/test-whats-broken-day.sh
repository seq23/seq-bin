#!/bin/bash
# whats-broken day (the day watch, pr-watch until task 12, 11 Dec 2026), driven for real against a fake gh, a fake land-after, a fake land, a fake banner and a HANDOFF fixture, with the
# real mac-window deciding the window (23 Nov 2026 brief, "how it breaks"; each case goes red when its guard
# is undone, see the PR's Mutation proof):
#   outage     the PR list down or rate-limited -> "couldn't check", exit 3, never "none stuck"; one PR unreadable
#              -> its own "couldn't check" line and exit 2, the rest still judged; land --check "could not verify" -> unknown
#   lands      nothing, ever (seq-bin 304, 13 Dec 2026): a green PR is listed as waiting for the hand read, with what its
#              description lacks; no checkout to read it in is said
#   doubles    a PR a live land holds is not listed; one banner per PR per day; a sheet that FAILED at this head is named;
#              land --check is asked once per head and description
#   edges      a draft is ignored; pending or green under 30 min is not stuck (a recent check counts as movement);
#              Dependabot or another author is reported only; a hold label is left alone; no checks at all = green
#   data loss  only read verbs reach gh; the HANDOFF block is replaced, never stacked, the rest kept byte for byte
#   window     07:00-09:59 and 22:00 CT read nothing at all
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
WB="$HERE/../whats-broken"
[ -x "$WB" ] || { echo "FAIL: no whats-broken at $WB"; exit 1; }
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
export HOME="$W/home"; mkdir -p "$HOME/Work/tasks"
export MAC_WINDOW_STATE="$HOME/.local/state/mac-window"   # mac-window goes by the account, not HOME
F="$W/fake"; BIN="$W/bin"; mkdir -p "$F" "$BIN"
export FAKE_DIR="$F" PATH="$BIN:$PATH" TMPDIR="$W"
export WHATS_BROKEN_LAND_AFTER="$W/fake-land-after" WHATS_BROKEN_NOTIFY="$W/fake-notify" WHATS_BROKEN_MAC_WINDOW="$HERE/../mac-window"
export WHATS_BROKEN_STATE="$W/state" WHATS_BROKEN_HANDOFF="$W/HANDOFF.md" WHATS_BROKEN_DIR="$W/logs"
NOW=1795456800   # 2026-11-23 12:00 CT (18:00Z), inside the LIGHT window
export WHATS_BROKEN_NOW_EPOCH=$NOW MAC_WINDOW_NOW=12:00
pass=0; failn=0
check() { local d="$1"; shift; if "$@"; then pass=$((pass + 1)); echo "  ok  $d"; else failn=$((failn + 1)); echo "  FAIL $d"; fi; }

cat > "$BIN/gh" <<'SH'
#!/bin/bash
F="$FAKE_DIR"; echo "$*" >> "$F/gh-log"
case "$1 $2" in
  "search prs")
    case "$(cat "$F/list-mode" 2>/dev/null)" in
      down) echo "error connecting to api.github.com: dial tcp: i/o timeout" >&2; exit 1 ;;
      ratelimit) echo "HTTP 403: API rate limit exceeded for user ID 1. (https://api.github.com/search/issues)" >&2; exit 1 ;;
      junk) echo "<html>502 Bad Gateway</html>"; exit 0 ;;
    esac
    cat "$F/list" 2>/dev/null || echo '[]' ;;
  "pr view")  k="${5//\//_}-$3"; [ -f "$F/view-$k" ] || { echo "HTTP 502: Bad Gateway" >&2; exit 1; }; cat "$F/view-$k" ;;
  "pr checks") k="${5//\//_}-$3"
    case "$(cat "$F/checks-$k" 2>/dev/null || echo DOWN)" in
      DOWN) echo "error connecting to api.github.com: dial tcp: i/o timeout" >&2; exit 1 ;;
      NONE) echo "no checks reported on the 'feat' branch" >&2; exit 1 ;;
      *) cat "$F/checks-$k" ;;
    esac ;;
  "run view") cat "$F/joblog" 2>/dev/null ;;
  *) echo "fake gh: a call the day watch must never make: $*" >&2; echo "FORBIDDEN $*" >> "$F/forbidden"; exit 1 ;;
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
[ "$1" = --banner ] || { echo "fake notify: not a banner call: $*" >&2; exit 9; }
printf '%s | %s | %s\n' "$2" "$3" "$4" >> "$FAKE_DIR/banners"
SH
chmod +x "$BIN/gh" "$W/fake-land-after" "$W/fake-land" "$W/fake-notify"
export WHATS_BROKEN_LAND="$W/fake-land" WHATS_BROKEN_GITHUB_DIR="$W/github"
checkout() { # owner/repo: this Mac's checkout of it, as land --check needs
  local d="$WHATS_BROKEN_GITHUB_DIR/${1#*/}"
  [ -e "$d/.git" ] || { git init -q "$d" && git -C "$d" remote add origin "https://github.com/$1.git"; }
}

iso() { jq -rn --argjson t $((NOW - $1 * 60)) '$t | todate'; }   # $1 minutes ago, as GitHub writes it
reset() {
  rm -rf "${F:?}"/* "${W:?}/state" "${HOME:?}/Work/tasks"/*; echo '[]' > "$F/list"
  printf '# HANDOFF\n\nstart-here text\n\n## Today\n<!-- TODAY:START -->\n<!-- day:2026-11-23 -->\n_Monday 23 November 2026_\n\n<!-- JOBS:START -->\n### Jobs\n- none open\n<!-- JOBS:END -->\n\n- ENG-CHECK DUE seq23/x#1 abc — a line land wrote\n\n### Session note — 11:00\nnotes\n<!-- TODAY:END -->\n\n## Later\nkept\n' > "$WHATS_BROKEN_HANDOFF"
}
# pr <owner/repo> <n> <author> <draft> <commit min ago> <checks: pass|fail|pending|none|down|json> [check min ago] [labels csv]
pr() {
  local repo="$1" n="$2" author="$3" draft="$4" cmin="$5" ck="$6" chk="${7:-$5}" labels="${8:-}" k="${1//\//_}-$2" lb
  checkout "$repo"
  jq --arg r "$repo" --argjson n "$n" --arg a "$author" --argjson d "$draft" \
     '. + [{repository: {name: ($r | split("/")[1]), nameWithOwner: $r}, number: $n, title: "PR \($n) title", author: {login: $a}, isDraft: $d, url: "https://github.com/\($r)/pull/\($n)"}]' \
     "$F/list" > "$F/list.n" && mv "$F/list.n" "$F/list"
  lb="$(jq -cn --arg l "$labels" '$l | split(",") | map(select(. != "") | {name: .})')"
  jq -n --arg d "$(iso "$cmin")" --argjson lb "$lb" '{headRefOid: "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", commits: [{committedDate: $d}], labels: $lb}' > "$F/view-$k"
  case "$ck" in
    pass) jq -n --arg s "$(iso "$((chk + 5))")" --arg c "$(iso "$chk")" '[{name: "ci", bucket: "pass", startedAt: $s, completedAt: $c, link: "https://x/actions/runs/1/job/2"}]' ;;
    fail) jq -n --arg s "$(iso "$((chk + 5))")" --arg c "$(iso "$chk")" '[{name: "ci", bucket: "pass", startedAt: $s, completedAt: $c, link: "l"}, {name: "Unit and integration tests (shard 4/4)", bucket: "fail", startedAt: $s, completedAt: $c, link: "https://github.com/seq23/boss-os/actions/runs/45205253986/job/137799094125"}]' ;;
    pending) jq -n --arg s "$(iso "$chk")" '[{name: "e2e", bucket: "pending", startedAt: $s, completedAt: "0001-01-01T00:00:00Z", link: "l"}]' ;;
    none) echo NONE ;; down) echo DOWN ;;
    *) printf '%s' "$ck" ;;
  esac > "$F/checks-$k"
}
run() { (cd "$W" && "$WB" day "$@") > "$W/out" 2>&1; RC=$?; }
has() { grep -qF -- "$1" "$W/out"; }
hf() { grep -qF -- "$1" "$WHATS_BROKEN_HANDOFF"; }
block() { sed -n '/<!-- STUCK-PRS:START -->/,/<!-- STUCK-PRS:END -->/p' "$WHATS_BROKEN_HANDOFF"; }
waits() { grep -qF -- "- **$1 green** $2, waiting for the hand read" "$WHATS_BROKEN_HANDOFF"; }   # repo#n quiet
checked() { grep -c "^$1 --check $2$" "$F/land-log" 2>/dev/null; }   # repo n -> how often land --check was asked
reads_only() { [ ! -s "$F/forbidden" ] && ! grep -qvE '^(search prs|pr view|pr checks|run view) ' "$F/gh-log"; }

echo "=== outage: the list unreadable is couldn't check, never none stuck ==="
for m in down ratelimit junk; do
  reset; echo "$m" > "$F/list-mode"
  run
  check "list $m: exit 3, NAMED STOP [PR_LIST_FAILED]" eval '[ "$RC" -eq 3 ] && has "NAMED STOP [PR_LIST_FAILED]"'
  check "…HANDOFF says couldn't check, never none stuck" eval 'block | grep -c "couldn.t check" >/dev/null && ! block | grep -c "none stuck" >/dev/null'
  check "…the OUTPUT line says couldn't check" has "OUTPUT whats-broken day: couldn't check"
  check "…one OWED line: unknown, never 0 or done" eval '[ "$(grep -c "^OWED " "$W/out")" -eq 1 ] && has "OWED unknown open pull requests checked"'
  [ "$m" = ratelimit ] && check "rate limit: the reason names it" eval 'block | grep -c "rate limit" >/dev/null'
done
run
check "a second outage run the same day: still exit 3, ONE banner" eval '[ "$RC" -eq 3 ] && [ "$(wc -l < "$F/banners")" -eq 1 ]'

echo "=== green, the owner's own, quiet 45 min: waiting for the hand read, never landed; and the doubles ==="
reset; pr seq23/dailystory 184 seq23 false 45 pass 40
run
check "rc 0, land --check read its description, and no land was started" eval '[ "$RC" -eq 0 ] && [ "$(checked seq23/dailystory 184)" -eq 1 ] && [ ! -e "$F/started" ]'
check "…HANDOFF line says it waits for the hand read, in ONE block right under the Jobs list" eval 'waits seq23/dailystory#184 "40 min" && ! hf "land started" && [ "$(grep -c "STUCK-PRS:START" "$WHATS_BROKEN_HANDOFF")" -eq 1 ] && grep -A2 "JOBS:END" "$WHATS_BROKEN_HANDOFF" | grep -c "STUCK-PRS:START" >/dev/null'
check "…one banner naming it" eval '[ "$(wc -l < "$F/banners")" -eq 1 ] && grep -q "dailystory#184" "$F/banners"'
check "…the census line" has "OUTPUT whats-broken day: 1 open checked, 1 stuck, 1 waiting for the hand read, 0 couldn't check"
check "…one OWED line and what was read" eval '[ "$(grep -c "^OWED " "$W/out")" -eq 1 ] && has "OWED 1 open pull requests checked" && has "OUTPUT 1 open pull requests checked"'
cp "$WHATS_BROKEN_HANDOFF" "$W/h1"
run
check "the same head and description: land --check is not asked twice, and it is still listed" eval '[ "$(checked seq23/dailystory 184)" -eq 1 ] && waits seq23/dailystory#184 "40 min"'
jq '.body = "a new description"' "$F/view-seq23_dailystory-184" > "$F/v" && mv "$F/v" "$F/view-seq23_dailystory-184"; echo desc > "$F/la-seq23_dailystory-184"
run
check "a changed description at the same head is read again, and what it lacks is named" eval '[ "$(checked seq23/dailystory 184)" -eq 2 ] && hf "dailystory#184 green** 40 min, its description lacks OUTCOME_UNDECLARED, SELF_REVIEW_MISSING" && ! waits seq23/dailystory#184 "40 min"'
cp "$WHATS_BROKEN_HANDOFF" "$W/h1"
: > "$F/held-seq23_dailystory-184"; : > "$F/gh-log"
run
check "held by a live land: not listed, not even read" eval '! hf "dailystory#184" && ! grep -q "^pr view 184" "$F/gh-log"'
check "…and no second banner that day" eval '[ "$(wc -l < "$F/banners")" -eq 1 ]'
check "…the block was replaced, not stacked; everything else byte for byte" eval '[ "$(grep -c "STUCK-PRS:START" "$WHATS_BROKEN_HANDOFF")" -eq 1 ] && diff <(sed "/STUCK-PRS:START/,/STUCK-PRS:END/d" "$W/h1") <(sed "/STUCK-PRS:START/,/STUCK-PRS:END/d" "$WHATS_BROKEN_HANDOFF") >/dev/null && hf "ENG-CHECK DUE seq23/x#1" && hf "### Session note — 11:00" && hf "## Later"'
rm -f "$F/held-seq23_dailystory-184"; pr seq23/aplayer-mode 101 seq23 false 60 pass 60; echo review > "$F/la-seq23_aplayer-mode-101"
run
check "a later run: a banner names only the PR new today" eval '[ "$(wc -l < "$F/banners")" -eq 2 ] && tail -1 "$F/banners" | grep -c "aplayer-mode#101" >/dev/null && ! tail -1 "$F/banners" | grep -c "dailystory#184" >/dev/null'
check "a review class: it waits for the hand read too, which clears it" eval 'hf "aplayer-mode#101 green** 60 min, waiting for the hand read (land asks for REVIEW_PASS_MISSING: that read clears it)"'
reset; pr seq23/dailystory 184 seq23 false 45 pass 40
printf 'STATUS: FAIL seq23/dailystory#184 aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa 2026-11-23 — land: deploy failed; log x\nGoal: y\n' > "$HOME/Work/tasks/ds.md"
run
check "a sheet that FAILED at this head: named with its sheet, not listed as waiting" eval '! waits seq23/dailystory#184 "40 min" && hf "land FAILED at this head" && hf "$HOME/Work/tasks/ds.md"'
reset; for i in 1 2 3 4 5; do pr seq23/r$i "$i" seq23 false 50 pass 50; done
run
check "five green: all five listed, none queued behind a number of lands" eval '[ "$(block | grep -c "waiting for the hand read")" -eq 5 ] && has "5 waiting for the hand read" && [ ! -e "$F/started" ]'
reset; pr seq23/x 1 seq23 false 50 pass 50; mv "$W/github/x" "$W/x-away"
run
check "no checkout of the repo here: it waits, and the line says its description was not checked" eval 'hf "seq23/x#1 green** 50 min, waiting for the hand read (its description was not checked: no checkout of seq23/x"'
git init -q "$W/github/x"; git -C "$W/github/x" remote add origin https://github.com/seq23/other.git; run
check "…and a folder of that name holding ANOTHER repo is never asked about this PR's number" eval '[ ! -s "$F/land-log" ] && hf "its description was not checked"'
reset; pr seq23/y 1 seq23 false 50 pass 50; echo stop > "$F/la-seq23_y-1"
run
check "land --check stopping for another reason: its words, not listed as waiting" eval 'hf "seq23/y#1 green** 50 min, but land --check stopped: PR #1 is closed without merging" && ! waits seq23/y#1 "50 min"'

echo "=== edges ==="
reset
pr seq23/a 1 seq23 true 90 pass 90            # draft
pr seq23/b 2 seq23 false 90 pending 10        # pending under 30 min
pr seq23/c 3 seq23 false 90 pending 45        # pending 45 min
pr seq23/d 4 seq23 false 10 pass 5            # green, commit 10 min ago
pr seq23/e 5 seq23 false 120 pass 10          # old commit, but its checks finished 10 min ago (a re-run or a push)
pr seq23/f 6 app/dependabot false 90 pass 90  # another author
pr seq23/g 7 seq23 false 90 pass 90 hold      # a hold label
pr seq23/h 8 seq23 false 90 none              # no checks at all
run
check "rc 0" [ "$RC" -eq 0 ]
check "a draft is ignored: never read, never counted" eval '! grep -q "^pr view 1 -R seq23/a" "$F/gh-log" && ! hf "seq23/a#1" && has "OUTPUT whats-broken day: 7 open checked"'
check "pending under 30 min: not stuck" eval '! hf "seq23/b#2"'
check "pending 45 min: reported, nothing started" eval 'hf "seq23/c#3 checks pending** 45 min: e2e" && ! waits seq23/c#3 "45 min"'
check "green with a commit 10 min ago: not stuck" eval '! hf "seq23/d#4"'
check "an old commit whose checks finished 10 min ago: not stuck" eval '! hf "seq23/e#5"'
check "Dependabot's PR: reported only, not waiting for her" eval 'hf "seq23/f#6 green** 90 min, by app/dependabot: reported only" && ! waits seq23/f#6 "90 min"'
check "a hold label: left alone" eval 'hf "seq23/g#7 green** 90 min, labelled hold" && ! waits seq23/g#7 "90 min"'
check "no checks at all: green, waiting for the hand read" waits seq23/h#8 "90 min"
check "only read verbs ever reached gh (never close, push, comment, edit, merge)" reads_only

echo "=== red: the failing check and its first failing line (boss-os #552's shape) ==="
reset; pr seq23/boss-os 552 seq23 false 200 fail 190
printf 'Unit\tRun tests\t2026-11-23T15:00:00.1Z \033[31m×\033[0m phase 3: nothing new goes public without a PASS > every sender carries a PASS 7ms\nUnit\tRun tests\t2026-11-23T15:00:00.2Z ##[error]Process completed with exit code 1.\n' > "$F/joblog"
run
check "red: one line with the check name, the first failing line and the link" eval 'hf "seq23/boss-os#552 red** 3 h: \`Unit and integration tests (shard 4/4)\` — × phase 3: nothing new goes public" && hf "/job/137799094125"'
check "…ANSI codes and timestamps stripped" eval '! grep -q $'"'"'\033'"'"' "$WHATS_BROKEN_HANDOFF" && ! hf "2026-11-23T15:00"'
check "…never landed" eval '[ ! -e "$F/started" ]'
: > "$F/gh-log"; run
check "…the failing line is read once per head (cached)" eval '! grep -q "^run view" "$F/gh-log" && hf "× phase 3"'

echo "=== outage per PR: unknown, never judged ==="
reset; pr seq23/ok 1 seq23 false 45 pass 40; pr seq23/bad 2 seq23 false 45 down; pr seq23/unv 3 seq23 false 45 pass 40
echo unverified > "$F/la-seq23_unv-3"
run
check "a PR whose checks cannot be read: exit 2, its own couldn't check line" eval '[ "$RC" -eq 2 ] && hf "couldn'"'"'t check** seq23/bad#2"'
check "…the rest still judged (the readable one waits for the hand read)" waits seq23/ok#1 "40 min"
check "land --check could not verify (exit 75): couldn't check, never 'waiting'" eval 'hf "couldn'"'"'t check** seq23/unv#3 — green, but land --check could not read it (STOPPED: could not verify" && ! waits seq23/unv#3 "40 min"'
check "…and the census counts them" has "2 couldn't check"
check "…three owed, only the judged one counted" eval 'has "OWED 3 open pull requests checked" && has "OUTPUT 1 open pull requests checked"'
echo ok > "$F/la-seq23_unv-3"; run
check "…and it is asked again next time, not remembered as unknown" eval 'waits seq23/unv#3 "40 min"'
reset; pr seq23/ok 1 seq23 false 45 pass 40; rm -f "$F/view-seq23_ok-1"
run
check "a PR whose head cannot be read: exit 2, couldn't check" eval '[ "$RC" -eq 2 ] && hf "couldn'"'"'t check** seq23/ok#1 — its head could not be read"'
reset; for i in 1 2 3; do pr seq23/m "$i" seq23 false 50 pass 50; done
WHATS_BROKEN_LIMIT=3 run
check "a list cut at its limit: exit 2, never a full answer" eval '[ "$RC" -eq 2 ] && hf "the list stopped at 3 PRs"'

echo "=== the window: 07:00-09:59 and 22:00 CT read nothing ==="
for t in 07:00 08:00 09:59 22:00; do
  reset; pr seq23/dailystory 184 seq23 false 45 pass 40; cp "$WHATS_BROKEN_HANDOFF" "$W/h0"
  MAC_WINDOW_NOW=$t run
  check "$t: exit 0, OUTSIDE_WINDOW, no gh call, no land, HANDOFF untouched, no banner" eval '[ "$RC" -eq 0 ] && has "OUTSIDE_WINDOW" && [ ! -s "$F/gh-log" ] && [ ! -s "$F/land-log" ] && cmp -s "$W/h0" "$WHATS_BROKEN_HANDOFF" && [ ! -s "$F/banners" ]'
  check "$t: nothing was owed" has "NOTHING OWED because it is outside the day window"
done
reset; WHATS_BROKEN_MAC_WINDOW=/nonexistent run
check "a window that cannot be read: NAMED STOP, exit 3, nothing read" eval '[ "$RC" -eq 3 ] && has "MAC_WINDOW_UNREAD" && [ ! -s "$F/gh-log" ]'

echo "=== --dry-run: reads and classifies, writes nothing ==="
reset; pr seq23/dailystory 184 seq23 false 45 pass 40; cp "$WHATS_BROKEN_HANDOFF" "$W/h0"
MAC_WINDOW_NOW=08:00 run --dry-run
check "dry run (even at 08:00): the list is printed, no land started" eval '[ "$RC" -eq 0 ] && has "dailystory#184 green** 40 min, waiting for the hand read" && [ ! -e "$F/started" ]'
check "…HANDOFF untouched, no banner, no state written" eval 'cmp -s "$W/h0" "$WHATS_BROKEN_HANDOFF" && [ ! -s "$F/banners" ] && [ ! -e "$W/state" ]'

echo "=== none stuck, and a HANDOFF with no Today ==="
reset; pr seq23/d 4 seq23 false 10 pass 5
run
check "nothing stuck: 'none stuck (1 open PRs checked)'" eval '[ "$RC" -eq 0 ] && block | grep -c "none stuck (1 open PRs checked)" >/dev/null'
printf '# HANDOFF\nonly a pinned block\n' > "$WHATS_BROKEN_HANDOFF"; run
check "a HANDOFF with no Today gets one, the pinned text kept" eval 'hf "<!-- TODAY:START -->" && hf "only a pinned block" && block | grep -c "none stuck" >/dev/null'
mkdir -p "$W/ro"; chmod 500 "$W/ro"; WHATS_BROKEN_HANDOFF="$W/ro/HANDOFF.md" run; chmod 700 "$W/ro"
check "an unwritable HANDOFF: NAMED STOP [HANDOFF_NOT_WRITTEN], exit 4, never a silent 0" eval '[ "$RC" -eq 4 ] && has "HANDOFF_NOT_WRITTEN"'

echo "=== the banner sender (ci-sweep-notify.sh --banner) ==="
NB="$HERE/../ci-sweep-notify.sh"
o="$(CI_SWEEP_NOTIFY_DRY=1 "$NB" --banner "Stuck PRs" "2 stuck" 'boss-os#552 red')"; r=$?; ok=0
[ "$r" -eq 0 ] && [ "$o" = '[notify:dry] banner: "Stuck PRs: 2 stuck" / "boss-os#552 red"' ] && ok=1
check "--banner: one banner, files no issue" [ "$ok" -eq 1 ]
o="$(CI_SWEEP_NOTIFY_DRY=1 "$NB" --banner "Stuck PRs" "" "")"; r=$?; ok=0
[ "$r" -eq 2 ] && [[ "$o" == *NO_BANNER_TEXT* ]] && ok=1
check "--banner with no body: exit 2, NO_BANNER_TEXT" [ "$ok" -eq 1 ]

echo
echo "whats-broken day: $pass passed, $failn failed"
[ "$pass" -gt 0 ] || { echo "FAIL: zero checks ran"; exit 1; }
[ "$failn" -eq 0 ]

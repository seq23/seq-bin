#!/bin/bash
# 4 Dec 2026 (her words: "we just fucking said we are retiring the ci sweep?!!!!!!!"; "whatever in its place should
# also deal with stuck PRs at end of each day"): this is now the ENGINE of the nightly what's-broken pass. Its own
# launchd jobs (com.seq.ci-sweep Tue/Sat 22:15, com.seq.ci-sweep-retry 22:20, com.seq.ci-sweep-resume every 300 s)
# are retired (launchd/retired.txt). `whats-broken night` (launchd com.seq.whats-broken-night, daily 22:00 CT, HEAVY)
# runs it once a night with its own state folder (CI_SWEEP_LOG_DIR=~/Library/Logs/whats-broken/sweep) and an inbox
# of tonight's stuck PRs (CI_SWEEP_GRID_INBOX). Goal: every repo's main green before the heavy window closes at
# 06:55 (mac-window stops it there; the next night picks up its carryover). It never retries itself.
#
# THE DESIGN (her approval, 23 Sep 2026; retry added on her instruction, 24 Sep 2026)
#   · One run per night, started by whats-broken night. This script never retries: a run that does not end green
#     hands its carryover (state/carryover-next.md) to the next night's run. A run the Mac's sleep cut off is
#     MAIN-RED-INTERRUPTED and is likewise picked up the next night (resume-on-wake was retired 4 Dec 2026;
#     CI_SWEEP_RESUME_FROM below is kept only as an engine input with no scheduled caller).
#   · CODEX DOES THE FIXING (owner ruling, 3 Nov 2026: "after today we need to default
#     OpenAI and Claude just be the brains"). Every round is ONE `~/bin/ai-run --role
#     worker --routine --cwd ~/GitHub --network` run. ai-run walks her model plan (boss-os chains.json, kind 2
#     "hard but internal"; the log's "worker:" line prints it, every fall logged); as a routine run it
#     waits for a Codex reset due within 24 hours instead of spending Claude. This script has no hand-off of
#     its own. No lane able to work ends the run MAIN-RED-UNFINISHED with ai-run's NAMED STOP.
#   · A repo only she can unblock (a credential, an account setting, a genuine
#     product decision) is PARKED — for that repo only. The run keeps going on
#     every other red repo.
#   · ROUNDS ARE PROGRESS-DRIVEN. Another round runs while the last one made
#     progress: a red lane went away, or a red lane's failure signature changed (a
#     new root cause surfaced). The run stops when the fleet is green, after
#     NO_PROGRESS_LIMIT consecutive rounds that moved nothing (STUCK), or at the
#     3h30 budget. Each round is a fresh Codex run, briefed by the carryover (the
#     red lanes from GitHub, what was landed by hand, what waits, what is parked) — the brief is the memory.
#   · THE SWEEP MERGES NOTHING (13 Dec 2026, seq-bin 304). `land` needs the written
#     reads of a person who read the diff (11 Dec 2026), so every land this script
#     started since then was refused. After the audit, a PR whose checks `gh pr checks`
#     — read here, never an agent's report — says all passed is LISTED as waiting for
#     the hand read (<run>.d/waiting-hand-read.tsv, the summary, the 06:25 list). One
#     landed by hand while the run is on is read back, and its lane proven on main.
#     how-we-know included; its live loop state is never touched.
#   · One morning summary per run — green / fixed (PR numbers) / parked (the
#     decision needed) / stuck — as the log's last line and a macOS banner, always.
#     A GitHub issue per parked or stuck repo; a green run files nothing.
#   · PAUSE (owner's instruction, 26 Sep 2026 — low on credits): write YYYY-MM-DD
#     (the last paused day, inclusive) to <CI_SWEEP_LOG_DIR>/state/pause-until (the night pass:
#     ~/Library/Logs/whats-broken/sweep/state/pause-until); the sweep logs PAUSED rows and resumes itself
#     the day after. While paused nothing runs — no lock, no probe, no Codex, no agent.
#
# WHY ONCE A DAY. The 30-minute tick, window gate, 25-minute retry, 6-attempt
# escalation and 2-hour slow cadence existed to keep hammering a red main all day.
# They mostly re-ran the same blocked repo (one BLOCKED repo ended the whole run),
# cost a fresh session each time, and hid the day's outcome across many logs. One
# long, progress-driven run that parks what only she can clear and fixes the rest
# gives her a single answer each morning.
#
# WHY IT ITERATES AT ALL (2026-09-08). `local-guides-citation-velocity` landed PRs
# #88-#90 and the lane failed again at 15:21; the sweep had only the agent's own
# "fixed" to go on. So: AN AGENT REPORTING "FIXED" IS A CLAIM; A GREEN RUN ON MAIN
# IS EVIDENCE. ci-sweep-probe.sh asks GitHub after every round, watching runs to a
# TERMINAL state (success AND failure), and the verdict comes from it.
#
# RULE 0: this script may not exit 0 having done nothing. Either it swept and
# reported, or it exits non-zero with a named reason.

set -uo pipefail
# shellcheck source=quiet-lib.sh
. "$(cd "$(dirname "$0")" && pwd)/quiet-lib.sh"   # before_boot

# --- what the sweep is allowed to spend --------------------------------------
#   DEADLINE_MIN  = 210  the convergence budget (3h30): ~22:05 start, done ~01:35.
#   HARD_KILL_MIN = 240  the kernel-enforced backstop, counted in AWAKE ticks by the
#                        sentry below. A fault detector, not a budget: 30 minutes
#                        of headroom so an ordinary red morning reports on its own
#                        terms instead of being cut off at the wall.
HARD_KILL_MIN="${CI_SWEEP_HARD_KILL_MIN:-240}"
DEADLINE_MIN="${CI_SWEEP_DEADLINE_MIN:-210}"

# Per-round caps on each round's worker run, each clamped to what is left. Round 1
# is larger because it does the discovery and the first dispatch.
ROUND1_CAP_MIN="${CI_SWEEP_ROUND1_CAP_MIN:-60}"
ROUNDN_CAP_MIN="${CI_SWEEP_ROUNDN_CAP_MIN:-40}"

# How long to wait, after a round, for in-flight runs on main to reach a terminal state.
VERIFY_CAP_MIN="${CI_SWEEP_VERIFY_CAP_MIN:-8}"
# How long the pass over the run's PRs waits for pending checks.
MERGE_CHECKS_CAP_MIN="${CI_SWEEP_MERGE_CHECKS_CAP_MIN:-15}"
POLL_SECS="${CI_SWEEP_POLL_SECS:-30}"

# Consecutive rounds with no progress before the run is STUCK. Two rounds that
# moved nothing is evidence about the problem, not about effort.
NO_PROGRESS_LIMIT="${CI_SWEEP_NO_PROGRESS_LIMIT:-2}"
# The full fleet is still probed and reported. Limit only model-side repair assignments per pass,
# including any follow-up round; spending a slot before a worker starts also survives a cut.
REPAIR_LANE_LIMIT="${CI_SWEEP_REPAIR_LANE_LIMIT:-2}"
[[ "$REPAIR_LANE_LIMIT" =~ ^[0-9]{1,3}$ ]] || REPAIR_LANE_LIMIT=0
# Repos whose lanes the sweep never dispatches by hand: how-we-know's loop lanes
# move live loop state, which is off-limits to the sweep (ci-sweep-prompt.md).
NO_DISPATCH_REPOS="${CI_SWEEP_NO_DISPATCH_REPOS:-how-we-know}"

# SLEEP_GAP 180s: the sentry ticks every 20s; a gap of more than 9 ticks between two
# of its own stamps means the Mac was asleep, not that the sweep was slow.
SLEEP_GAP_SECS="${CI_SWEEP_SLEEP_GAP_SECS:-180}"
TICK_SECS="${CI_SWEEP_TICK_SECS:-20}"

# Overridable so the plumbing can be exercised against fakes (tests/test-sweep-daily.sh)
# without touching the live lock, the real log directory or real repos.
PROMPT_FILE="${CI_SWEEP_PROMPT:-$HOME/bin/ci-sweep-prompt.md}"
PROBE="${CI_SWEEP_PROBE_BIN:-$HOME/bin/ci-sweep-probe.sh}"
AUDIT="${CI_SWEEP_AUDIT_BIN:-$HOME/bin/ci-sweep-audit.sh}"
AI_RUN="${CI_SWEEP_AI_RUN_BIN:-$HOME/bin/ai-run}"
LAND="${CI_SWEEP_LAND_BIN:-$HOME/bin/land}"
LOG_DIR="${CI_SWEEP_LOG_DIR:-$HOME/Library/Logs/ci-sweep}"
LOCK="$LOG_DIR/.lock"
STAMP="$(date +%Y-%m-%dT%H:%M:%S)"
STARTED_AT="${CI_SWEEP_STARTED_AT:-$(date +%s)}"
DEADLINE_AT=$((STARTED_AT + DEADLINE_MIN * 60))
KILL_AT=$((STARTED_AT + HARD_KILL_MIN * 60))
# THE SWEEP'S GITHUB SHARE (10 Dec 2026). Every gh call goes through ~/bin/gh, which holds each process group to
# GH_SHARE_PER_CALLER requests an hour (500): one probe of the fleet charges ~700 (9 Dec round 0: 690 misses), so
# the probe sat in share waits of 38 minutes (6-9 Dec, ~/.cache/gh-share/calls.log: 2277 s at 22:2x, 2272 s at
# 23:2x, 1465 s at 01:3x) and the last one ran into the 240-minute ceiling. The night run (her heavy window,
# 22:00-07:00) gets half the account's 5,000 an hour; the floor (300) still keeps the rest for merges and deploys.
# And no wait may outlast the run: past GH_SHARE_UNTIL a read that would wait exits 75 at once ("rate limit"),
# which every reader here treats as unread, never green.
export GH_SHARE_PER_CALLER="${CI_SWEEP_GH_SHARE:-2500}"
export GH_SHARE_UNTIL=$(( KILL_AT - 600 ))
# Seconds AND pid: two runs in one minute once shared a log and the second passed
# Rule 0 on the first one's sentinel (2026-09-02). Inherited by the supervised body
# so supervisor and body write the same log and work directory.
RUN_ID="${CI_SWEEP_RUN_ID:-$(date +%Y-%m-%d-%H%M%S)-$$}"
RUN_LOG="$LOG_DIR/$RUN_ID.log"
WORK="$LOG_DIR/$RUN_ID.d"
# RESUME (12 Oct 2026). Set only by a caller resuming an interrupted run (none is scheduled since 4 Dec 2026): the attempt this run continues, the ledger row it answers to,
# and the awake seconds earlier attempts already spent against HARD_KILL_MIN.
RESUME_FROM="${CI_SWEEP_RESUME_FROM:-}"
LEDGER_ID="${CI_SWEEP_LEDGER_ID:-$RUN_ID}"
PRIOR_AWAKE_SECS="${CI_SWEEP_PRIOR_AWAKE_SECS:-0}"
NOTIFY="${CI_SWEEP_NOTIFY_BIN:-$HOME/bin/ci-sweep-notify.sh}"
GITHUB_DIR="${CI_SWEEP_GITHUB_DIR:-$HOME/GitHub}"
GH_OWNER="${CI_SWEEP_GH_OWNER:-seq23}"

# Cross-run state.
#   outcomes.tsv       end-epoch \t YYYY-MM-DD \t VERDICT \t run-id — one line per run
#   carryover-next.md  what a non-green run tried, rejected, parked — handed to the
#                      next run's round 1. Deleted by a green run. She (or a session
#                      acting for her) may append a dated "## OWNER DECISIONS" section.
STATE_DIR="$LOG_DIR/state"
LEDGER="$STATE_DIR/outcomes.tsv"
INVESTIGATED="$STATE_DIR/investigated-failures.tsv"
NEXT_CARRY="$STATE_DIR/carryover-next.md"
# Boss OS's grid inbox: stale PRs its grid watcher found, one open task per repo, rewritten
# daily by `npm run grid:post` in boss-os. ci-sweep-grid-lanes.sh turns it into lanes.
GRID_INBOX="${CI_SWEEP_GRID_INBOX:-$STATE_DIR/grid-inbox.tsv}"
#   fixed-unverified.tsv  repo \t workflow \t failing run id \t note — lanes whose fix
#                      merged but which have NOT run on main since. Read by the next run
#                      so it neither re-works them nor calls them green; an entry lapses
#                      the moment the lane's latest run is a different one.
FIXED_UNVERIFIED="$STATE_DIR/fixed-unverified.tsv"
#   unfinished-prs.tsv repo \t num \t branch \t title — the sweep's own fix PRs still
#                      open when a run ended. The next run resumes them: its PR pass
#                      lists the green ones for the hand read, and DONE requires none left open.
UNFINISHED_PRS="$STATE_DIR/unfinished-prs.tsv"
PROBE_ONLY=0; [ "${1:-}" != --probe-only ] || PROBE_ONLY=1

say() {
  if [ "$PROBE_ONLY" -eq 1 ]; then echo "$*" >&2
  else echo "[$(date +%H:%M:%S)] $*" | tee -a "$RUN_LOG"; fi
}

# Read one committed snapshot for the whole run. A business key can also be its repo name.
load_business_scope() {
  local ref="origin/main:src/shared/boss/business-map.json" rows repo business status
  if ! rows="$(git -C "$GITHUB_DIR/boss-os" show "$ref" 2>/dev/null | jq -sr '
    def held_repos($parent):
      if (.key | type) != "string" or (.label | type) != "string"
         or (.status != "live" and .status != "paused" and .status != "parked" and .status != "off")
      then error("invalid business record") else . end
      | (if .status == "paused" or .status == "parked" then {label, status} else $parent end) as $hold
      | (if $hold then
          (.key, (.repos // [])[], (.offers[]? | (.repos // [])[]))
          | split("/") | last | ascii_downcase
          | if test("^[a-z0-9_.-]+$") then [., $hold.label, $hold.status] else error("invalid repo name") end
        else empty end),
        (.units[]? | held_repos($hold));
    if length != 1 or (.[0].businesses | type) != "array" or (.[0].businesses | length) == 0
    then error("missing businesses") else .[0].businesses end
    | [.[] | held_repos(null)] | unique_by(.[0])[] | @tsv
  ' 2>/dev/null)"; then
    say "NAMED STOP [BUSINESS_MAP_UNREADABLE] could not read the business map at $GITHUB_DIR/boss-os $ref; sweep stopped before probing or dispatch"
    return 3
  fi
  export CI_SWEEP_EXCLUDED_REPOS=""
  while IFS=$'\t' read -r repo business status; do
    [ -n "$repo" ] || continue
    CI_SWEEP_EXCLUDED_REPOS="${CI_SWEEP_EXCLUDED_REPOS:+$CI_SWEEP_EXCLUDED_REPOS }$repo"
    say "SKIP $repo: $business is $status on the business map"
  done <<< "$rows"
}

# The morning list uses the same scope without starting the sweep or creating sweep state.
if [ "$PROBE_ONLY" -eq 1 ]; then
  load_business_scope || exit $?
  exec "$PROBE"
fi
mkdir -p "$LOG_DIR" "$STATE_DIR"

filter_repo_rows() { # include or exclude rows by their first (repo) column
  awk -F'\t' -v excluded=" $CI_SWEEP_EXCLUDED_REPOS " -v keep_held="$1" '
    { repo = tolower($1); sub(/^.*\//, "", repo) }
    (index(excluded, " " repo " ") > 0) == keep_held
  ' "$2"
}
# Format an epoch: BSD date takes -r, GNU date takes -d @. The tests run on both.
at_time() { local e="$1"; shift; date -r "$e" "$@" 2>/dev/null || date -d "@$e" "$@"; }
at_time_utc() { local e="$1"; shift; date -u -r "$e" "$@" 2>/dev/null || date -u -d "@$e" "$@"; }

# --- the outcome ledger --------------------------------------------------------
# Replaces any earlier line for this run id: the body may record a verdict and the
# supervisor may then overrule it (a sleep gap, a hang), and a run counts once.
# A resumed run answers to the row of the run it continues (LEDGER_ID): one attempt,
# one row, with resumed-by=<this run> as a fifth column so the log can be found.
record_outcome() {
  local verdict="$1" id="${2:-$LEDGER_ID}" ts extra=""; ts="$(date +%s)"
  local tmp="$LEDGER.tmp.$$"
  [ "$id" = "$LEDGER_ID" ] && [ "$LEDGER_ID" != "$RUN_ID" ] && extra="$(printf '\tresumed-by=%s' "$RUN_ID")"
  { [ -f "$LEDGER" ] && awk -F'\t' -v id="$id" '$4!=id' "$LEDGER"
    printf '%s\t%s\t%s\t%s%s\n' "$ts" "$(at_time "$ts" +%Y-%m-%d)" "$verdict" "$id" "$extra"; } > "$tmp"
  mv "$tmp" "$LEDGER"
}

# --- PAUSE: the owner's stop switch (her instruction, 26 Sep 2026) --------------
# $STATE_DIR/pause-until holds one YYYY-MM-DD, the LAST paused day, inclusive. Today
# (America/Chicago) on or before it: one PAUSED ledger row, one log line, exit 0, and
# nothing else — this sits before the lock, the supervisor, the probe and every
# a worker, so a paused day spends nothing. The day after, the file is deleted here
# and the run proceeds: the sweep resumes itself. A malformed date is a warning and
# a normal run, never a pause — a bad file may not silence the sweep forever. The
# dry run only reports what the scheduled run would do. Checked once, by the entry
# process: the supervised body is only ever forked by a run that already passed it.
PAUSE_FILE="$STATE_DIR/pause-until"
if [ -f "$PAUSE_FILE" ] && [ -z "${CI_SWEEP_SUPERVISED:-}" ]; then
  PAUSE_UNTIL="$(head -1 "$PAUSE_FILE" | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//')"
  TODAY_CT="$(TZ=America/Chicago date +%Y-%m-%d)"
  if ! printf '%s' "$PAUSE_UNTIL" | grep -qE '^[0-9]{4}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])$'; then
    say "WARNING: $PAUSE_FILE holds '$PAUSE_UNTIL', not a YYYY-MM-DD date — not paused; running normally. Fix or delete the file."
  elif [ -n "${CI_SWEEP_DRY_RUN:-}" ]; then
    if [[ "$TODAY_CT" > "$PAUSE_UNTIL" ]]; then
      echo "[dry-run] pause-until $PAUSE_UNTIL has expired (today $TODAY_CT): a scheduled run would delete it and run"
    else
      echo "[dry-run] PAUSED until $PAUSE_UNTIL (today $TODAY_CT): a scheduled run would record PAUSED and exit 0, running nothing"
    fi
  elif [[ "$TODAY_CT" > "$PAUSE_UNTIL" ]]; then
    rm -f "$PAUSE_FILE"
    say "pause expired ($PAUSE_UNTIL was the last paused day; today is $TODAY_CT), running"
  else
    record_outcome "PAUSED"
    say "CI sweep paused until $PAUSE_UNTIL by owner's instruction; nothing run"
    exit 0
  fi
fi

# --- can `land` land this repo? -----------------------------------------------
# `land` refuses a repo it has no deploy route for, so the sweep asks land's own
# case list rather than keeping a second list that could disagree with it. Only for
# the words in the list: the sweep itself lands nothing.
land_supports() {
  local repo="$1"
  [ -x "$LAND" ] || return 1
  sed -n '/^case "\$NAME" in/,/^esac/p' "$LAND" \
    | grep -E '^[[:space:]]+[A-Za-z0-9_.|-]+\)' | sed -E 's/^[[:space:]]+//; s/\).*//' \
    | tr '|' '\n' | grep -qxF "$repo"
}
has_land_route() { land_supports "$1" && [ -e "$GITHUB_DIR/$1/.git" ]; }

# --- PRs this run opened -------------------------------------------------------
# Open PRs in the repos this run was dispatched to, created since it started. These
# are the sweep's own fixes: the only PRs it lists for the hand read, and the ones it parks when a
# run is cut off.
sweep_prs_opened_this_run() {
  local repo since
  since="$(at_time_utc "$STARTED_AT" +%Y-%m-%dT%H:%M:%SZ)"
  command -v gh >/dev/null 2>&1 || return 0
  for repo in $(cat "$WORK/scope-repos" 2>/dev/null); do
    gh pr list --repo "$GH_OWNER/$repo" --state open --limit 30 --json number,createdAt,title,headRefName,isDraft \
      --jq ".[] | select(.createdAt >= \"$since\" and (.isDraft|not)) | \"$repo\t\(.number)\t\(.headRefName)\t\(.title)\"" 2>/dev/null
  done
  # Boss OS grid tasks (7 Oct 2026): a stale PR from the grid inbox, in a repo this run
  # worked, is this run's like its own — audited, checks read by the wrapper, listed for the
  # hand read. Its lane comes from ci-sweep-grid-lanes.sh via the probe.
  if [ -s "$GRID_INBOX" ]; then
    awk -F'\t' '$2=="pr_stale"{n=$3; sub(/.*\/pull\//,"",n); sub(/[^0-9].*/,"",n); r=$1; sub(/.*\//,"",r); if (n!="") print r "\t" n}' "$GRID_INBOX" | sort -u |
    while IFS=$'\t' read -r repo num; do
      grep -qxF "$repo" "$WORK/scope-repos" 2>/dev/null || continue
      gh pr view "$num" --repo "$GH_OWNER/$repo" --json state,number,title,headRefName,isDraft \
        --jq "select(.state==\"OPEN\" and (.isDraft|not)) | \"$repo\t\(.number)\t\(.headRefName)\t\(.title)\"" 2>/dev/null </dev/null
    done
  fi
  # The previous run's unfinished fix PRs are this run's to finish, while still open.
  [ -s "$WORK/carried-prs.tsv" ] || return 0
  while IFS=$'\t' read -r repo num _; do
    [ -z "$num" ] && continue
    gh pr view "$num" --repo "$GH_OWNER/$repo" --json state,number,title,headRefName,isDraft \
      --jq "select(.state==\"OPEN\" and (.isDraft|not)) | \"$repo\t\(.number)\t\(.headRefName)\t\(.title)\"" 2>/dev/null </dev/null
  done < "$WORK/carried-prs.tsv"
}
# Danielle's stale grid PRs, handed to her runner (see the call before round 1). Bounded; never fatal.
BOSS_OS_RUNTIME="${CI_SWEEP_BOSS_OS:-$HOME/.boss-os/runtime}"
stale_grid_handoff() {
  [ -s "$GRID_INBOX" ] || { say "grid hand-off: no grid inbox; nothing to hand to Danielle's runner"; return 0; }
  if [ ! -f "$BOSS_OS_RUNTIME/scripts/ops/site-audit-lib.mjs" ]; then
    say "NAMED STOP [NO_BOSS_OS_RUNTIME] $BOSS_OS_RUNTIME has no site-audit-lib.mjs; Danielle's stale grid PRs were not handed off"; return 0
  fi
  local out rc
  out="$(cd "$BOSS_OS_RUNTIME" && timeout 5400 npm run --silent vault:run -- node scripts/ops/site-audit-lib.mjs stale-grid "$GRID_INBOX" 2>&1 </dev/null)"; rc=$?
  printf '%s\n' "$out" | grep -E '^(HANDOFF|NAMED STOP)' | while IFS= read -r l; do say "grid hand-off: $l"; done
  [ "$rc" -eq 0 ] || say "NAMED STOP [GRID_HANDOFF_FAILED] stale-grid exited $rc; see the lines above (the next sweep run retries)"
  return 0
}
# --- repos a round worked, admitted to scope BEFORE that round's PR pass -----
# 26 Oct 2026 (run 2026-10-26-111708-38730): sprylabs-hpc-site was green at the probe
# before round 1, turned red DURING it, and round 1 fixed it as sprylabs-hpc-site#161
# with every check green. Scope was built only from the probe BEFORE the round, so the
# pass after round 1 never saw #161 and main stayed red a whole extra round.
#
# The round names every repo it worked with `CI-SWEEP-WORKED: <repo>` on its own line
# (ci-sweep-prompt.md). A claim is not taken on its word: a repo outside scope is
# admitted only if a probe of THAT repo, run now, shows its main is not green — a fix
# that is not merged cannot have made it green, and a repo whose main is green is not
# the sweep's to work. That keeps peer sessions' PRs (boss-os#158, west-peek-os#293
# that same morning) out of the pass. A round that worked something but named
# nothing gets the fleet-wide probe instead, and a NAMED STOP line: silence is not "no
# repo was added", it is a broken contract the log must show.
# Writes the repos admitted to $WORK/worked-admitted-<round>; every decision is said in the log.
admit_worked_repos() {
  local round="$1" log="$2" line repo claimed="" outside="" n_lines=0 sentinel out rc admitted=""
  local out_file="$WORK/worked-probe-$round.tsv"
  : > "$WORK/worked-admitted-$round"
  while IFS= read -r line; do
    n_lines=$((n_lines + 1))
    repo="$(printf '%s' "$line" | sed -E 's/^[[:space:]]*CI-SWEEP-WORKED:[[:space:]]*//; s/[[:space:]].*//; s#^.*/##')"
    if ! printf '%s' "$repo" | grep -qE '^[A-Za-z0-9._-]+$'; then
      say "  NAMED STOP [SWEEP_WORKED_UNPARSED] round $round: could not read a repo from: $line"; continue
    fi
    case " $CI_SWEEP_EXCLUDED_REPOS " in *" $(printf '%s' "$repo" | tr '[:upper:]' '[:lower:]') "*) continue ;; esac
    case " $claimed " in *" $repo "*) continue ;; esac
    claimed="$claimed $repo"
    grep -qxF "$repo" "$WORK/scope-repos" 2>/dev/null || outside="$outside $repo"
  done < <(grep -E '^[[:space:]]*CI-SWEEP-WORKED:' "$log" 2>/dev/null)
  sentinel="$(grep -o 'CI-SWEEP-COMPLETE:[[:space:]]*[a-z]*' "$log" 2>/dev/null | tail -1 | sed -E 's/.*:[[:space:]]*//')"
  if [ -z "${claimed// /}" ]; then
    case "$sentinel" in
      green|blocked) say "round $round named no repo it worked (sentinel: $sentinel) — scope unchanged"; return 0 ;;
    esac
    say "NAMED STOP [SWEEP_ROUND_WORK_UNNAMED] round $round ($n_lines CI-SWEEP-WORKED line(s) readable, sentinel: ${sentinel:-none}) named no repo it worked — re-probing the whole fleet so a repo that turned red during the round is not left out of this merge pass"
    probe_once "$out_file" CI_SWEEP_PROBE_PURPOSE=worked; rc=$?
    if [ "$rc" -eq 3 ]; then
      say "  NAMED STOP [SWEEP_WORKED_PROBE_FAILED] the fallback probe could not run (rc=3) — this pass sees only the repos scoped before round $round"; return 0
    fi
    outside="$(awk -F'\t' '$1=="RED"||$1=="SILENT"||$1=="PENDING"{print $2}' "$out_file" | sort -u | while read -r r; do grep -qxF "$r" "$WORK/scope-repos" || echo "$r"; done | tr '\n' ' ')"
    [ -z "${outside// /}" ] && { say "  fallback probe: no repo outside scope is red — scope unchanged"; return 0; }
  else
    say "round $round worked:$claimed"
    [ -z "${outside// /}" ] && return 0
    probe_once "$out_file" CI_SWEEP_PROBE_PURPOSE=worked CI_SWEEP_ONLY_REPOS="${outside# }"; rc=$?
    if [ "$rc" -eq 3 ]; then
      say "  NAMED STOP [SWEEP_WORKED_PROBE_FAILED] could not probe [${outside# }] (rc=3) — not admitted; their PRs are left for the next round's scope"; return 0
    fi
  fi
  for repo in $outside; do
    if awk -F'\t' -v r="$repo" '($1=="RED"||$1=="SILENT"||$1=="PENDING") && $2==r{f=1} END{exit !f}' "$out_file"; then
      echo "$repo" >> "$WORK/scope-repos"; admitted="$admitted $repo"
      say "  ADMITTED $repo to scope: round $round worked it and its main is not green now (it was not red at the probe before the round)"
    else
      say "  (not admitting $repo: its main is not red now, so a PR there is not this run's to list)"
    fi
  done
  printf '%s\n' $admitted > "$WORK/worked-admitted-$round"
  return 0
}
# The fix PRs that keep a run from being DONE: open, the sweep's own, not rejected.
unfinished_prs() {
  sweep_prs_opened_this_run | sort -u | while IFS=$'\t' read -r repo num branch title; do
    [ -z "$num" ] && continue
    grep -qE "^$repo#$num	" "$WORK/rejected" 2>/dev/null && continue
    printf '%s\t%s\t%s\t%s\n' "$repo" "$num" "$branch" "$title"
  done
}
pr_note() {   # repo num marker body — one note per PR per marker
  local repo="$1" num="$2" marker="$3" body="$4"
  command -v gh >/dev/null 2>&1 || return 0
  if gh pr view "$num" --repo "$GH_OWNER/$repo" --json comments --jq '.comments[].body' 2>/dev/null | grep -qF "$marker"; then
    return 0
  fi
  gh pr comment "$num" --repo "$GH_OWNER/$repo" --body "$marker
$body" >/dev/null 2>&1 || say "  (could not comment on $repo#$num)"
}
# Every PR of this run still open when the run ends non-green is named on the PR and
# in the next run's carryover as PARKED: not landed work, never merged by a cut-off run.
park_open_prs() {
  local why="$1" repo num branch title n=0
  while IFS=$'\t' read -r repo num branch title; do
    [ -z "$num" ] && continue
    # A PR the audit rejected already carries its REJECTED note; parking it too would
    # blur "do not merge" into "not finished".
    grep -qE "^$repo#$num	" "$WORK/rejected" 2>/dev/null && continue
    n=$((n + 1))
    printf '%s#%s\t%s\t%s\n' "$repo" "$num" "$branch" "$title" >> "$WORK/parked-prs"
    say "  PARKED PR $repo#$num ($branch): $why"
    pr_note "$repo" "$num" "[ci-sweep] PARKED — not landed work" \
      "The sweep run that opened this pull request ended with it still open: $why. The sweep never merges: once its checks are green it waits for the hand read, and the next night's pass (whats-broken night, 22:00 CT) lists it again while it is open. A person may land it, close it or take it over. Run log: $RUN_LOG"
  done < <(sweep_prs_opened_this_run | sort -u)
  [ "$n" -eq 0 ] && say "  (no open PR of this run's to park in [$(tr '\n' ' ' < "$WORK/scope-repos" 2>/dev/null)])"
  return 0
}
# A PR the audit found FATAL is rejected on the PR itself — never merged, never
# closed (a close is destructive where a note is not).
# ONLY A PR THIS RUN OPENED ENDS THE RUN (10 Dec 2026). The audit reads every PR updated in the round's window in
# the repos it worked, so a day session's PR in the same repo is read too: on 9 Dec how-we-know#444, merged by a
# day session, ended the run MAIN-RED-TEMPFIX and the verdict said round 1 weakened a check in all 16 red repos.
# "This run's" = what the pass over its PRs reads (sweep_prs_opened_this_run: opened since the start in a repo it
# worked, a grid PR, a carried PR) plus what was landed by hand during this run. Any other flagged PR is a WEAKENING: not this run's to
# reject or to end on, but never dropped either: a red item in the carryover and a GitHub issue on its repo.
# Sets REJECTED_OWN (how many of this run's own PRs were rejected).
reject_audited_prs() {
  local audit_file="$1" round="$2" line ref repo num why own
  REJECTED_OWN=0
  own="$WORK/own-prs-$round"
  { sweep_prs_opened_this_run | awk -F'\t' '$2!=""{print $1 "#" $2}'
    awk -F'\t' '$2!=""{print $1 "#" $2}' "$WORK/merged.tsv" 2>/dev/null; } | sort -u > "$own"
  while IFS= read -r line; do
    ref="$(printf '%s' "$line" | grep -oE 'FATAL [A-Za-z0-9._-]+#[0-9]+' | head -1 | sed 's/^FATAL //')"
    [ -z "$ref" ] && continue
    repo="${ref%#*}"; num="${ref#*#}"
    why="$(printf '%s' "$line" | sed 's/.*— //')"
    if ! grep -qxF "$repo" "$WORK/scope-repos" 2>/dev/null || ! grep -qxF "$ref" "$own"; then
      if grep -qxF "$repo" "$WORK/scope-repos" 2>/dev/null; then say "  (not rejecting $ref: this run did not open it)"
      else say "  (not rejecting $ref: outside this run's scope)"; fi
      grep -qF "$ref	" "$WORK/weakenings.tsv" 2>/dev/null || printf '%s\t%s\n' "$ref" "$why" >> "$WORK/weakenings.tsv"
      say "  WEAKENING in $ref (a PR this run did not open): $why — carried to the next run as a red item and filed as an issue on $repo; the run goes on"
      continue
    fi
    REJECTED_OWN=$((REJECTED_OWN + 1))
    printf '%s\t%s\n' "$ref" "$why" >> "$WORK/rejected"
    say "  REJECTED $ref: $why"
    pr_note "$repo" "$num" "[ci-sweep] REJECTED by the audit — do not merge" \
      "ci-sweep-audit.sh found a weakening in this pull request during sweep round $round: **$why**. The sweep will not merge it and ends this run. The next night's pass (whats-broken night, 22:00 CT) is told what was rejected and why, and goes for the root cause instead. Either fix this PR so the weakening is gone, or close it. Run log: $RUN_LOG"
  done < <(grep -E '✗ FATAL ' "$audit_file" 2>/dev/null)
  [ "$REJECTED_OWN" -eq 0 ] && [ ! -s "$WORK/weakenings.tsv" ] && say "  (the audit reported FATAL but named no PR the sweep could act on)"
  return 0
}

# =============================================================================
# THE PR PASS — what is green, on evidence read here, waits for the hand read
# =============================================================================
# Checks as GitHub reports them for the PR's head, bucket by bucket (land's rule: a
# cancelled or failing check is not green whatever the exit code says). Prints
# green | pending | red | none. Save the latest check names and links for the next
# brief so the worker can go straight to the failure from the same GitHub read.
pr_checks_state() {
  local repo="$1" num="$2" evidence="$3" checks buckets try
  # A gh that fails (TLS handshake timeout, 5xx, rate limit) is asked again with
  # backoff; only a gh that ANSWERED can say "no checks". Still unanswered after the
  # tries is pending — could-not-check is neither green nor red (26 Sep 2026).
  : > "$evidence"
  for try in 1 2 3 4; do
    if checks="$(gh pr checks "$num" --repo "$GH_OWNER/$repo" --json bucket,name,link --jq '.[] | [.bucket, .name, .link] | @tsv' 2>/dev/null)"; then break; fi
    [ -n "$checks" ] && break
    [ "$try" -eq 4 ] && { echo pending; return; }
    sleep "$(( try * 5 < POLL_SECS * 2 ? try * 5 : POLL_SECS * 2 ))"
  done
  if [ -z "$checks" ]; then echo none; return; fi
  buckets="$(cut -f1 <<< "$checks")"
  if printf '%s\n' "$buckets" | grep -qx pending; then echo pending; return; fi
  if printf '%s\n' "$buckets" | grep -qvxE 'pass|skipping'; then
    awk -F'\t' '$1 !~ /^(pass|skipping)$/' <<< "$checks" > "$evidence"
    echo red
    return
  fi
  echo green
}
# Reads every PR of this run's and lists the green ones: waiting-hand-read.tsv (repo, number, url, title) where land can
# land it, left-no-land-route.tsv where it cannot. Both are rewritten whole each pass, so they say what was true last.
WAITING="$WORK/waiting-hand-read.tsv"; NO_ROUTE="$WORK/left-no-land-route.tsv"
PR_FAILURES="$WORK/pr-failures.tsv"
pr_pass() {
  local round="$1" repo num branch title ref st until_ts cap url signature grace seconds_left
  local cands="$WORK/pr-candidates-$round.tsv"
  local results="$WORK/pr-check-results-$round.txt" evidence="$WORK/pr-check-evidence.tmp"
  sweep_prs_opened_this_run | sort -u > "$cands"
  : > "$WAITING.tmp"; : > "$NO_ROUTE.tmp"; : > "$results"; : > "$PR_FAILURES.tmp"
  [ -s "$cands" ] || say "PR pass: no open PR of this run's to consider"
  cap="$(capped "$MERGE_CHECKS_CAP_MIN")"; until_ts=$(( $(date +%s) + cap * 60 ))
  while IFS=$'\t' read -r repo num branch title; do
    [ -z "$num" ] && continue
    ref="$repo#$num"; url="https://github.com/$GH_OWNER/$repo/pull/$num"
    if grep -qE "^$ref	" "$WORK/rejected" 2>/dev/null; then say "  $ref: REJECTED by the audit — not for the hand read"; continue; fi
    if grep -qF "? SUSPECT $ref " "$WORK"/audit-*.txt 2>/dev/null; then
      say "  $ref: the audit named it SUSPECT — left open for a person"; continue
    fi
    if awk -F'\t' -v r="$repo" '$1==r{f=1} END{exit !f}' "$WORK/parked-repos.tsv" 2>/dev/null; then
      say "  $ref: $repo is PARKED on her decision — left open"; continue
    fi
    # Give a new push one polling interval to register checks. An empty result
    # after that still cannot be verified. Pending checks get the shared cap.
    grace=1
    while :; do
      st="$(pr_checks_state "$repo" "$num" "$evidence")"
      seconds_left=$((until_ts - $(date +%s)))
      [ "$seconds_left" -gt 0 ] || break
      case "$st" in
        none) [ "$grace" -eq 1 ] || break; grace=0 ;;
        pending) grace=0 ;;
        *) break ;;
      esac
      sleep "$((POLL_SECS < seconds_left ? POLL_SECS : seconds_left))"
    done
    {
      printf '  - %s: %s (%s)\n' "$ref" "$st" "$url"
      awk -F'\t' 'NR <= 8 {printf "    %s %s %s\n", $1, substr($2,1,180), substr($3,1,240)}' "$evidence"
    } >> "$results"
    case "$st" in
      green) : ;;
      pending) say "  $ref: checks still running at the ${cap}-min cap — left open; the next round's pass re-reads it"; continue ;;
      none)    say "  $ref: GitHub reports no checks on it, so green cannot be verified — left open"; continue ;;
      red)
        signature="$(cut -f1,2 "$evidence" | sort -u | cksum | cut -d' ' -f1)"
        printf 'RED\t%s\tPR #%s checks\t%s|pr-%s|%s\t%s\n' "$repo" "$num" "$repo" "$num" "$signature" "$url" >> "$PR_FAILURES.tmp"
        say "  $ref: checks are $st (read with gh pr checks) — left open"
        continue ;;
    esac
    # At startup the carried checks are evidence for the brief only. The
    # current run has not audited the PR yet, so do not list it for hand review.
    if [ "$round" = 0 ]; then continue; fi
    if has_land_route "$repo"; then
      printf '%s\t%s\t%s\t%s\n' "$repo" "$num" "$url" "$title" >> "$WAITING.tmp"
      say "  $ref: checks green (gh pr checks) — waiting for the hand read; the sweep never merges"
    else
      printf '%s\t%s\t%s\n' "$repo" "$num" "$url" >> "$NO_ROUTE.tmp"
      say "  $ref: checks green, and land has no route for $repo — left open for her, NOT merged"
    fi
  done < "$cands"
  rm -f "$evidence"
  mv "$PR_FAILURES.tmp" "$PR_FAILURES"
  mv "$WAITING.tmp" "$WAITING"; mv "$NO_ROUTE.tmp" "$NO_ROUTE"
  if [ -s "$results" ]; then
    say "PR pass: wrapper recorded GitHub check outcomes for $(grep -c '^  - ' "$results") PR(s)"
  fi
  return 0
}
# A PR the last pass listed may have been read and landed by hand since. GitHub says so, never a guess: a PR it does not
# answer for stays listed. Run right after a probe: the lane is then FIXED-UNVERIFIED if it has not run since the probe
# taken before that pass (merge-rounds.tsv: see unverified_lanes).
hand_landed() { # $1 the round whose pass listed it
  local repo num url title sha
  while IFS=$'\t' read -r repo num url title; do
    [ -n "$num" ] || continue
    sha="$(gh pr view "$num" --repo "$GH_OWNER/$repo" --json state,mergeCommit --jq 'select(.state=="MERGED") | .mergeCommit.oid' 2>/dev/null </dev/null)"
    [ -n "$sha" ] || { printf '%s\t%s\t%s\t%s\n' "$repo" "$num" "$url" "$title" >> "$WAITING.tmp"; continue; }
    printf '%s\t%s\t%s\n' "$repo" "$num" "$sha" >> "$WORK/merged.tsv"
    printf '%s\t%s\t%s\n' "$repo" "$1" "$num" >> "$WORK/merge-rounds.tsv"
    say "  $repo#$num: landed by hand as ${sha:0:9} since the last pass"
  done < <(cat "$WAITING" 2>/dev/null)
  if [ -f "$WAITING.tmp" ]; then mv "$WAITING.tmp" "$WAITING"; elif [ -f "$WAITING" ]; then : > "$WAITING"; fi
}

# =============================================================================
# THE SUMMARY — one per run, green or not
# =============================================================================
# Classifies every repo the last probe saw: green (never red this run), fixed (red
# at the start, green now; with the PRs landed by hand), parked (red, waiting on
# her decision), stuck (red, not parked), pending (in flight). Writes summary.txt,
# issues.tsv (PARKED and STUCK lines for the notifier) and sets SUMMARY_LINE.
SUMMARY_LINE=""
build_summary() {
  local first="$WORK/probe-0.tsv" last cls
  last="$(ls -1 "$WORK"/probe-*.tsv 2>/dev/null | sort -V | tail -1)"
  : > "$WORK/issues.tsv"
  if [ -z "$last" ]; then
    SUMMARY_LINE="fleet state was not read this run"
    echo "$SUMMARY_LINE" > "$WORK/summary.txt"
    return 0
  fi
  cls="$WORK/classified.tsv"
  awk -F'\t' -v first="$first" -v parked="$WORK/parked-repos.tsv" -v merged="$WORK/merged.tsv" -v unv="$WORK/unverified.tsv" '
    BEGIN {
      while ((getline l < unv) > 0)    { split(l, a, "\t"); uv[a[2] SUBSEP a[3]]=1 }
      while ((getline l < first) > 0)  { split(l, a, "\t"); if (a[1]=="RED" || a[1]=="SILENT") startred[a[2]]=1 }
      while ((getline l < parked) > 0) { split(l, a, "\t"); if (!(a[1] in pk)) pk[a[1]]=a[2] }
      while ((getline l < merged) > 0) { split(l, a, "\t"); prs[a[1]] = prs[a[1]] (prs[a[1]] ? ", " : "") "#" a[2] }
    }
    NF >= 2 && $1 ~ /^(GREEN|RED|SILENT|PENDING|QUIET|NOCI)$/ {
      seen[$2]=1
      if (($1=="RED" || $1=="SILENT") && (($2 SUBSEP $3) in uv)) { ured[$2]=1; ulanes[$2] = ulanes[$2] (ulanes[$2] ? "; " : "") $3 }
      else if ($1=="RED" || $1=="SILENT") { red[$2]=1; lanes[$2] = lanes[$2] (lanes[$2] ? "; " : "") $3 " " $1 }
      if ($1=="PENDING") pend[$2]=1
    }
    END {
      for (r in seen) {
        if (r in red) {
          if (r in pk) print "parked\t" r "\t" pk[r]
          else         print "stuck\t" r "\t" lanes[r] ((r in prs) ? " (merged " prs[r] ", still red)" : "")
        } else if (r in ured) print "unverified\t" r "\t" ulanes[r] " — fix " ((r in prs) ? prs[r] : "merged earlier") " merged, lane not yet re-run on main"
        else if (r in pend) print "pending\t" r "\t" ((r in prs) ? prs[r] : "")
        else if (r in startred) print "fixed\t" r "\t" ((r in prs) ? prs[r] : "no PR of this run landed")
        else print "green\t" r "\t"
      }
    }' "$last" | sort > "$cls"
  local g f p s pe u
  g="$(awk -F'\t' '$1=="green"{printf "%s%s", (n++?", ":""), $2}' "$cls")"
  f="$(awk -F'\t' '$1=="fixed"{printf "%s%s (%s)", (n++?", ":""), $2, $3}' "$cls")"
  p="$(awk -F'\t' '$1=="parked"{printf "%s%s — %s", (n++?"; ":""), $2, $3}' "$cls")"
  s="$(awk -F'\t' '$1=="stuck"{printf "%s%s — %s", (n++?"; ":""), $2, $3}' "$cls")"
  pe="$(awk -F'\t' '$1=="pending"{printf "%s%s", (n++?", ":""), $2}' "$cls")"
  u="$(awk -F'\t' '$1=="unverified"{printf "%s%s — %s", (n++?"; ":""), $2, $3}' "$cls")"
  {
    echo "green ($(awk -F'\t' '$1=="green"' "$cls" | grep -c .)): ${g:-none}"
    echo "fixed this run: ${f:-none}"
    echo "parked on her decision: ${p:-none}"
    echo "stuck: ${s:-none}"
    [ -s "$WAITING" ] && echo "green and waiting for the hand read: $(awk -F'\t' '{printf "%s%s#%s", (n++?", ":""), $1, $2}' "$WAITING")"
    [ -n "$pe" ] && echo "in flight (unproven, not red): $pe"
    [ -n "$u" ] && echo "fixed-unverified (red on main until the lane re-runs): $u"
  } > "$WORK/summary.txt"
  SUMMARY_LINE="$(tr '\n' '|' < "$WORK/summary.txt" | sed 's/|$//; s/|/ | /g')"
  awk -F'\t' -v OFS='\t' '$1=="parked"{print "PARKED", $2, $3} $1=="stuck"{print "STUCK", $2, $3} $1=="unverified"{print "UNVERIFIED", $2, $3}' "$cls" > "$WORK/issues.tsv"
  # A weakening in a PR this run did not open is filed on its repo whatever the verdict (reject_audited_prs).
  awk -F'\t' -v OFS='\t' '{r=$1; sub(/#.*/, "", r); print "WEAKENED", r, $1 ": " $2}' "$WORK/weakenings.tsv" >> "$WORK/issues.tsv" 2>/dev/null
}

# --- FIXED-UNVERIFIED: a merged fix is not a green lane ------------------------
# 26 Sep 2026: round 1 merged fixes for schedule-only lanes (approvalprep's release,
# how-we-know's loop) and round 2 was sent straight back at them, because the lane's
# latest run on main was still the red one from BEFORE the fix. The lane is neither
# green (nothing has run the fix) nor a fresh failure (nothing has run at all). It is
# FIXED-UNVERIFIED: never green, never re-worked by a round. The sweep runs it on
# main itself (dispatch_unverified) and waits for the result; one it may not or
# cannot run (NO_DISPATCH_REPOS, no workflow_dispatch trigger) keeps the run from
# ending green — MAIN-RED-UNFINISHED, carried to the next run. The verdict still
# comes only from GitHub's latest run per lane at verdict time.
#
# A RED lane is FIXED-UNVERIFIED when its failing run id is unchanged since the probe
# taken before the LAST merge into its repo this run, or when the previous run
# recorded that same (repo, lane, run id) in $FIXED_UNVERIFIED. A lane that re-ran
# and failed again carries a new run id and is plainly RED.
# A finished `timeout`'s group leaves the list, so a recycled pid is never killed.
forget_pgid() { grep -vxF "$1" "$WORK/child-pgids" > "$WORK/child-pgids.$1" 2>/dev/null; mv "$WORK/child-pgids.$1" "$WORK/child-pgids" 2>/dev/null; return 0; }
run_id_of() { printf '%s' "$1" | grep -oE 'run #[0-9]+' | head -1 | tr -dc '0-9'; }
unverified_lanes() { # <probe-out> -> the RED lines that are FIXED-UNVERIFIED, + a note column
  awk -F'\t' -v OFS='\t' -v work="$WORK" -v mr="$WORK/merge-rounds.tsv" -v carried="$FIXED_UNVERIFIED" '
    function runid(d) { if (match(d, /run #[0-9]+/)) return substr(d, RSTART + 5, RLENGTH - 5); return "" }
    BEGIN {
      while ((getline l < mr) > 0)      { split(l, a, "\t"); last[a[1]] = a[2]; pr[a[1]] = a[3] }
      while ((getline l < carried) > 0) { split(l, a, "\t"); carry[a[1] SUBSEP a[2] SUBSEP a[3]] = a[4] }
    }
    $1 == "RED" {
      id = runid($5); if (id == "") next
      if (($2 SUBSEP $3 SUBSEP id) in carry) { print $1, $2, $3, $4, $5, carry[$2 SUBSEP $3 SUBSEP id] " (carried from the previous run; still no run since)"; next }
      if (!($2 in last)) next
      f = work "/probe-" (last[$2] - 1) ".tsv"; before = ""
      while ((getline l < f) > 0) { split(l, a, "\t"); if (a[1] == "RED" && a[2] == $2 && a[3] == $3) before = runid(a[5]) }
      close(f)
      if (before == id) print $1, $2, $3, $4, $5, "fix #" pr[$2] " merged after round " last[$2] "; the lane has not run on main since (latest is still run #" id ")"
    }' "$1"
}

# Runs each FIXED-UNVERIFIED lane once on main (`gh workflow run`, retried on a
# transient error) so its fix is proven THIS run rather than at the next schedule.
# Not for NO_DISPATCH_REPOS, not for a lane without a workflow_dispatch trigger (gh
# refuses those), and at most once per lane per run. Prints how many it started.
dispatch_unverified() {
  local repo wf det n=0 try out old latest until_reg
  while IFS=$'\t' read -r _ repo wf _ det _; do
    [ -z "$repo" ] && continue
    grep -qxF "$repo|$wf" "$WORK/dispatched.tsv" 2>/dev/null && continue
    printf '%s|%s\n' "$repo" "$wf" >> "$WORK/dispatched.tsv"
    if printf ' %s ' "$NO_DISPATCH_REPOS" | grep -qF " $repo "; then
      say "  $repo / $wf: not dispatched — $repo is in NO_DISPATCH_REPOS; its next scheduled run is the proof"; continue
    fi
    for try in 1 2 3; do
      if out="$(gh workflow run "$wf" --repo "$GH_OWNER/$repo" --ref main 2>&1 </dev/null)"; then
        say "  $repo / $wf: dispatched on main to verify the merged fix"; n=$((n + 1))
        # Wait (bounded) until GitHub lists a run newer than the failing one, so the
        # next probe cannot read the old failure as the lane's latest and stop early.
        old="$(run_id_of "$det")"; until_reg=$(( $(date +%s) + 180 ))
        while [ "$(date +%s)" -lt "$until_reg" ]; do
          latest="$(gh run list --repo "$GH_OWNER/$repo" --workflow "$wf" --branch main --limit 1 \
                      --json databaseId --jq '.[0].databaseId' 2>/dev/null </dev/null)"
          [ -n "$latest" ] && [ "$latest" != "$old" ] && break
          sleep "$(( POLL_SECS < 10 ? POLL_SECS : 10 ))"
        done
        break
      fi
      if printf '%s' "$out" | grep -qiE 'timeout|timed out|TLS|5[0-9][0-9]|rate limit|connection'; then
        sleep $(( try * 10 )); continue
      fi
      say "  $repo / $wf: cannot be dispatched ($(printf '%s' "$out" | head -1)) — its next scheduled run is the proof"; break
    done
  done < "$WORK/unverified.tsv"
  echo "$n"
}

# What the next run's round 1 is told. Written by every non-green outcome.
write_next_carryover() {
  local verdict="$1" detail="$2" last_probe last_audit last_round
  last_probe="$(ls -1 "$WORK"/probe-*.tsv 2>/dev/null | sort -V | tail -1)"
  last_audit="$(ls -1 "$WORK"/audit-*.txt 2>/dev/null | sort -V | tail -1)"
  last_round="$(ls -1 "$WORK"/round-*.log 2>/dev/null | sort -V | tail -1)"
  {
    echo "# THE PREVIOUS DAILY RUN DID NOT REACH GREEN — read this before anything else"
    echo
    echo "Verdict of the last run ($RUN_ID): **$verdict** — $detail"
    echo
    echo "## UNFINISHED — resume from here (straight from GitHub at the end of the run)"
    echo "Red lanes (repo / lane):"
    grep -E '^(RED|SILENT)	' "$last_probe" 2>/dev/null | awk -F'\t' '{print "  - " $2 " / " $3 ": " $5}' || true
    echo "Fixed but not yet re-run on main (do not re-work; the next run re-checks them):"
    awk -F'\t' '{print "  - " $2 " / " $3 ": " $6}' "$WORK/unverified.tsv" 2>/dev/null || true
    echo "The sweep's own fix PRs still open (green ones wait for the hand read; the next run lists them again):"
    if [ -n "${CI_SWEEP_EXCLUDED_REPOS+x}" ] && [ -s "$UNFINISHED_PRS" ]; then
      filter_repo_rows 0 "$UNFINISHED_PRS" | awk -F'\t' '{print "  - " $1 "#" $2 " (" $3 "): " $4}'
    fi
    echo
    echo "## Where the fleet stood when it ended"
    sed 's/^/- /' "$WORK/summary.txt" 2>/dev/null
    echo
    if [ -s "$WORK/rejected" ]; then
      echo "## REJECTED by the audit — these PRs contain a weakening. DO NOT MERGE THEM."
      echo "Go for the ROOT CAUSE. Fix the named PR so the weakening is gone, or close it and"
      echo "open a proper one; merging it as-is is the one thing you may not do."
      awk -F'\t' '{print "  - " $1 ": " $2}' "$WORK/rejected"
      echo
    fi
    if [ -s "$WORK/weakenings.tsv" ]; then
      echo "## RED: a weakening the audit found in a PR this run did not open (another session's, often merged)"
      echo "Each is red work: fix it at the root in a NEW PR in that repo (the swallowed error handled or"
      echo "re-raised, the skipped test made to pass), never by touching the other session's open PR."
      awk -F'\t' '{print "  - " $1 ": " $2}' "$WORK/weakenings.tsv"
      echo
    fi
    if [ -s "$WORK/parked-repos.tsv" ]; then
      echo "## PARKED repos — waiting on her. Re-check whether the decision has been made"
      echo "(look for an OWNER DECISIONS section below, or the issue filed on the repo);"
      echo "if not, park them again in one line and move on."
      awk -F'\t' '{print "  - " $1 ": " $2}' "$WORK/parked-repos.tsv"
      echo
    fi
    if [ -s "$WORK/parked-prs" ]; then
      echo "## PARKED PRs — opened by the last run and NOT merged, NOT verified"
      echo "Read them before doing anything else in that repo: reuse what is sound, close"
      echo "what is not. The sweep only lists PRs its own run opened, so reuse means a new PR."
      awk -F'\t' '{print "  - " $1 " (" $2 "): " $3}' "$WORK/parked-prs"
      echo
    fi
    if [ -n "$last_probe" ]; then
      echo "## What was not green when the last run looked (straight from GitHub)"
      echo '```'; grep -E '^(RED|SILENT)	' "$last_probe" || echo "(no red lanes)"; echo '```'
      echo
    fi
    if [ -n "$last_audit" ]; then
      echo "## What the last run's audit said"
      echo '```'; tail -c 3000 "$last_audit"; echo '```'
      echo
    fi
    if [ -n "$last_round" ]; then
      echo "## The last run's own account of what it tried (tail)"
      echo '```'; tail -c 6000 "$last_round"; echo '```'
      echo
    fi
    echo "## The rails have not loosened"
    echo "No re-running, pinning, skipping, xfail, continue-on-error, \`|| true\` or deleted"
    echo "assertions. The audit reads every round's diff. A named stop beats a false green."
  } > "$NEXT_CARRY"
}

# Everything a completed run does with its verdict, from whichever process reached
# it. The body calls it through finish(); the supervisor for the outcomes only it
# can see (interrupted, hung, could-not-run).
conclude() {
  local verdict="$1" detail="$2"
  ln -sf "$RUN_LOG" "$LOG_DIR/latest.log"
  echo "$verdict" > "$WORK/verdict" 2>/dev/null
  build_summary
  # Per-repo STUCK issues only when the fleet state was actually read at the end.
  # A hung, interrupted or could-not-run run files one run-level issue instead.
  case "$verdict" in
    MAIN-RED-STUCK|MAIN-RED-UNFINISHED|MAIN-RED-BLOCKED) : ;;
    *) grep -v '^STUCK	' "$WORK/issues.tsv" > "$WORK/issues.tsv.tmp" 2>/dev/null; mv "$WORK/issues.tsv.tmp" "$WORK/issues.tsv" ;;
  esac
  say "=== morning summary ==="
  sed 's/^/    /' "$WORK/summary.txt" | tee -a "$RUN_LOG"
  say "    verdict: $verdict — $detail"
  record_outcome "$verdict"
  # The sweep's own fix PRs still open are carried to the next run to finish.
  if [ -n "${CI_SWEEP_EXCLUDED_REPOS+x}" ] && [ -f "$WORK/scope-repos" ]; then
    {
      [ ! -s "$UNFINISHED_PRS" ] || filter_repo_rows 1 "$UNFINISHED_PRS"
      unfinished_prs
    } > "$UNFINISHED_PRS.tmp" 2>/dev/null
    if [ -s "$UNFINISHED_PRS.tmp" ]; then mv "$UNFINISHED_PRS.tmp" "$UNFINISHED_PRS"; else rm -f "$UNFINISHED_PRS.tmp" "$UNFINISHED_PRS"; fi
  fi
  # Only a run that classified the fleet rewrites what it carries forward.
  if [ -f "$WORK/unverified.tsv" ]; then
    if [ -s "$WORK/unverified.tsv" ]; then
      while IFS=$'\t' read -r _ repo wf _ det note; do
        printf '%s\t%s\t%s\t%s\n' "$repo" "$wf" "$(run_id_of "$det")" "${note%% (carried*}"
      done < "$WORK/unverified.tsv" > "$FIXED_UNVERIFIED"
    else
      rm -f "$FIXED_UNVERIFIED"
    fi
  fi
  if [ "$verdict" = "MAIN-GREEN" ]; then
    rm -f "$NEXT_CARRY"
  else
    write_next_carryover "$verdict" "$detail"
  fi
  # ALWAYS NOTIFY. One banner every morning, green or not; issues only for parked
  # or stuck repos and run-level faults. A green run files nothing.
  if [ -x "$NOTIFY" ]; then
    "$NOTIFY" "$verdict" "$SUMMARY_LINE" "$RUN_LOG" "$WORK/issues.tsv" "$detail" >>"$RUN_LOG" 2>&1 || \
      echo "[notify] at least one channel failed; see above" >> "$RUN_LOG"
  else
    echo "[notify] NAMED STOP [NO_NOTIFIER] $NOTIFY is missing — she was not told." >> "$RUN_LOG"
  fi
  # What fires next: the nightly pass, every day (the Tue/Sat days and the 22:20 retry were retired 4 Dec 2026).
  if [ "$verdict" = "MAIN-GREEN" ]; then
    next_note="22:00 CT tomorrow night (launchd com.seq.whats-broken-night). Nothing else runs today."
  else
    next_note="22:00 CT tomorrow night (launchd com.seq.whats-broken-night), briefed with this run's carryover; nothing retries tonight."
  fi
  if [ "${CI_SWEEP_NEW_FAILURES_ONLY:-0}" = 1 ]; then
    next_note="Tuesday or Saturday at 22:00 CT (whats-broken night)."
  fi
  echo "[$(date +%H:%M:%S)] next run: $next_note" >> "$RUN_LOG"
  # THE LAST LINE: the verdict and the morning summary, written by bash from what
  # GitHub said, never by the model.
  echo "CI-SWEEP-COMPLETE: $verdict — $SUMMARY_LINE" | tee -a "$RUN_LOG"
}

# Minutes left in the budget, floored at 0.
remaining_min() {
  local left=$(( (DEADLINE_AT - $(date +%s)) / 60 ))
  [ "$left" -lt 0 ] && left=0
  echo "$left"
}
capped() {
  local want="$1" left; left="$(remaining_min)"
  [ "$want" -gt "$left" ] && want="$left"
  echo "$want"
}

finish() {
  conclude "$1" "$2"
  case "$1" in
    MAIN-GREEN) exit 0 ;;
    MAIN-PENDING) exit 2 ;;   # unproven, not red: the probe's own "still pending" code
    *) exit 20 ;;
  esac
}

# --- probe main, waiting for in-flight runs to reach a TERMINAL state ---------
# Writes lanes to $1. Returns 0 green, 1 red/silent, 2 still pending at the cap,
# 3 named stop. Breaks on EITHER outcome: a loop watching only for success hangs
# silently through a crash.
# ONE PROBE IS BOUNDED TOO (10 Dec 2026). The wait below was capped, a single probe was not: on 6, 7 and 8 Dec the
# last probe started at 01:19-01:35 and was still reading GitHub when the sentry killed the run at 240 awake minutes
# (MAIN-RED-HUNG, every open PR parked). Every probe now ends PROBE_RESERVE_SECS before that ceiling, so the run
# always writes its own verdict: a probe cut off is a NAMED STOP (rc 3 to its caller), never a hang.
PROBE_RESERVE_SECS="${CI_SWEEP_PROBE_RESERVE_SECS:-900}"
probe_once() { # probe_once <out> [VAR=value...]: one bounded probe; its rc, or 3 with a NAMED STOP when it had no time
  local out="$1" run_secs tpid rc; shift
  run_secs=$(( KILL_AT - $(date +%s) - PROBE_RESERVE_SECS ))
  if [ "$run_secs" -lt 1 ]; then
    say "NAMED STOP [PROBE_NO_TIME] fewer than $((PROBE_RESERVE_SECS / 60)) minutes are left before the ${HARD_KILL_MIN}-minute ceiling; main was not probed"
    return 3
  fi
  env "$@" timeout --signal=TERM --kill-after=30 "${run_secs}s" "$PROBE" > "$out" 2>>"$RUN_LOG" &
  tpid=$!; echo "$tpid" >> "$WORK/child-pgids"; wait "$tpid"; rc=$?; forget_pgid "$tpid"
  if [ "$rc" -eq 124 ] || [ "$rc" -eq 137 ]; then
    say "NAMED STOP [PROBE_TIMEOUT] the probe was still reading GitHub after ${run_secs}s and was stopped $((PROBE_RESERVE_SECS / 60)) minutes before the ceiling, so this run reports for itself"
    return 3
  fi
  return "$rc"
}
probe_main() {
  local out="$1" cap_min; cap_min="$(capped "$VERIFY_CAP_MIN")"
  local until_ts=$(( $(date +%s) + cap_min * 60 )) rc=0
  while :; do
    probe_once "$out"; rc=$?
    [ "$rc" -eq 3 ] && return 3
    [ "$rc" -ne 2 ] && return "$rc"
    if [ "$(date +%s)" -ge "$until_ts" ]; then
      # IN FLIGHT IS NOT RED (west-peek-os#157, 21 Sep 2026).
      say "  runs still in flight after ${cap_min} min; those lanes are UNPROVEN, not red."
      return 2
    fi
    say "  runs in flight; re-checking in 60s (until $(at_time "$until_ts" +%H:%M))"
    sleep 60
  done
}

# =============================================================================
# DRY RUN — what the run would do, without dispatching anything
# =============================================================================
# CI_SWEEP_DRY_RUN=1 ~/bin/ci-sweep.sh : reads the fleet through the real probe
# (read-only), then prints the budget, the model, which repos round 1 would
# dispatch to, which are parked from yesterday, and whether land can land each repo. No
# lock, no AI run, no PR, no merge, no notification.
if [ -n "${CI_SWEEP_DRY_RUN:-}" ]; then
  load_business_scope || exit $?
  echo "[dry-run] schedule: nightly 22:00 CT through whats-broken night (launchd com.seq.whats-broken-night); never retries itself"
  echo "[dry-run] engine: every round runs ai-run --role worker --routine --overnight-build, whose lanes come from boss-os chains.json: $("$AI_RUN" --role worker --overnight-build --print-chain 2>&1 | head -1); Codex back within 24h with both agy lanes out waits (WAIT_FOR_CODEX_RESET) instead of using Claude; every lane out is a named stop"
  echo "[dry-run] budget: ${DEADLINE_MIN} min convergence, hard kill at ${HARD_KILL_MIN} awake min; round 1 cap ${ROUND1_CAP_MIN} min, later rounds ${ROUNDN_CAP_MIN} min"
  echo "[dry-run] rounds continue while a round makes progress; STUCK after ${NO_PROGRESS_LIMIT} consecutive rounds without"
  [ -x "$PROBE" ] || { echo "[dry-run] NAMED STOP [NO_PROBE] $PROBE"; exit 13; }
  DRY_OUT="$(mktemp)"; trap 'rm -f "$DRY_OUT"' EXIT
  "$PROBE" > "$DRY_OUT" 2>/dev/null; DRC=$?
  [ "$DRC" -eq 3 ] && { echo "[dry-run] NAMED STOP [PROBE_STOPPED] the probe could not read the fleet"; exit 3; }
  echo "[dry-run] probe: $(grep -cE '^GREEN	' "$DRY_OUT") green lane(s), $(grep -cE '^(RED|SILENT)	' "$DRY_OUT") red/silent, $(grep -cE '^PENDING	' "$DRY_OUT") in flight"
  DRY_RED="$(grep -E '^(RED|SILENT)	' "$DRY_OUT" | cut -f2 | sort -u)"
  if [ -z "$DRY_RED" ]; then
    echo "[dry-run] decision: nothing red — the run would report MAIN-GREEN$( [ "$DRC" -eq 2 ] && echo ' after waiting for in-flight lanes (or MAIN-PENDING)') and dispatch nothing"
  else
    echo "[dry-run] decision: round 1 would dispatch one opus agent per red repo:"
    for r in $DRY_RED; do
      echo "[dry-run]   $r — $(grep -E "^(RED|SILENT)	$r	" "$DRY_OUT" | cut -f3 | tr '\n' ';' | sed 's/;$//') — land route: $(has_land_route "$r" && echo yes || echo none)"
    done
  fi
  if [ -f "$NEXT_CARRY" ]; then
    echo "[dry-run] round 1 would be briefed with yesterday's carryover ($NEXT_CARRY, $(wc -c < "$NEXT_CARRY" | tr -d ' ') bytes)"
  fi
  exit 0
fi

# =============================================================================
# SUPERVISOR — the ceiling is enforced from OUTSIDE the work, by the kernel
# =============================================================================
# 2026-09-08: a deadline checked by the process doing the work only bounds a
# process that is still working; the run sat six hours inside a `claude` that never
# returned. So a supervisor that is NOT doing the work runs the body in its own
# process group (python setsid; macOS ships no setsid binary), owns the lock, and
# kills the whole group at the ceiling. A hang is a named outcome (MAIN-RED-HUNG).
if [ -z "${CI_SWEEP_SUPERVISED:-}" ]; then
  mkdir -p "$WORK"

  # --- single-flight, heartbeat-based reclaim ----------------------------------
  # A wedged holder is alive but not working; the supervisor ticks $LOCK/heartbeat
  # every 20s, so a stale heartbeat means dead, wedged or pre-supervisor.
  LOCK_STALE_AFTER="${CI_SWEEP_LOCK_STALE_AFTER:-180}"   # 9x the 20s tick
  LOCK_MAX_AGE=$(( HARD_KILL_MIN * 60 + 300 ))
  if ! mkdir "$LOCK" 2>/dev/null; then
    holder="$(cat "$LOCK/pid" 2>/dev/null || echo "")"
    beat="$(cat "$LOCK/heartbeat" 2>/dev/null || echo 0)"
    started="$(cat "$LOCK/started" 2>/dev/null || echo 0)"
    now="$(date +%s)"
    reclaim=""
    # After a restart the holder's number may be another program's: never asked whether it lives, and never killed.
    if before_boot "$started"; then
      reclaim="the Mac has restarted since that run began (pid $holder is gone)"; holder=""
    elif [ -z "$holder" ] || ! kill -0 "$holder" 2>/dev/null; then
      reclaim="its process is gone"
    elif [ "$beat" -eq 0 ]; then
      reclaim="its lock has no heartbeat, so it predates the supervisor and cannot be shown to be alive rather than merely running"
    elif [ $(( now - beat )) -gt "$LOCK_STALE_AFTER" ]; then
      # A stale heartbeat at wake is the holder's sentry about to end that run as
      # INTERRUPTED. Give it two ticks before calling it wedged.
      sleep $(( LOCK_STALE_AFTER / 3 ))
      beat="$(cat "$LOCK/heartbeat" 2>/dev/null || echo 0)"; now="$(date +%s)"
      if ! kill -0 "$holder" 2>/dev/null; then
        reclaim="its process ended while this run waited (it recorded its own outcome)"
      elif [ $(( now - beat )) -le "$LOCK_STALE_AFTER" ]; then
        reclaim=""
      else
        reclaim="its heartbeat is $(( now - beat ))s stale (>${LOCK_STALE_AFTER}s) — the holder is wedged, not working"
      fi
    elif [ "$started" -gt 0 ] && [ $(( now - started )) -gt "$LOCK_MAX_AGE" ]; then
      reclaim="it has run $(( now - started ))s, past the ${LOCK_MAX_AGE}s ceiling"
    fi
    if [ -z "$reclaim" ]; then
      say "NAMED STOP [SWEEP_ALREADY_RUNNING] pid $holder, heartbeat $(( now - beat ))s ago — a healthy sweep is running; not starting a second."
      exit 0
    fi
    say "reclaiming the lock from pid ${holder:-none}: $reclaim."
    if [ -n "$holder" ] && kill -0 "$holder" 2>/dev/null; then
      kill -TERM "-$holder" 2>/dev/null || kill -TERM "$holder" 2>/dev/null
      sleep 5
      kill -KILL "-$holder" 2>/dev/null || kill -KILL "$holder" 2>/dev/null
    fi
    # Every run gets a ledger row, including one that died without a verdict (killed
    # -9, a crash, a reboot): a missing row reads as "no run today"
    # and to today's own retry count.
    old_id="$(cat "$LOCK/run-id" 2>/dev/null || echo "")"
    if [ -n "$old_id" ] && ! awk -F'\t' -v id="$old_id" '$4==id{f=1} END{exit !f}' "$LEDGER" 2>/dev/null; then
      record_outcome "MAIN-RED-RECLAIMED" "$old_id"
      say "recorded $old_id as MAIN-RED-RECLAIMED (it ended without a verdict)."
    fi
    rm -rf "$LOCK"; mkdir "$LOCK" 2>/dev/null || { say "FAILED to take lock"; exit 3; }
  fi
  SUP_T0="$(date +%s)"   # this supervisor's own start; STARTED_AT is the attempt's (older on a resume)
  echo $$ > "$LOCK/pid"
  # The ledger id: a reclaim of a wedged resumed run finds its row (INTERRUPTED) and
  # leaves it resumable instead of adding a second row for the same attempt.
  echo "$LEDGER_ID" > "$LOCK/run-id"
  echo "$SUP_T0" > "$LOCK/started"
  date +%s > "$LOCK/heartbeat"
  release_lock() { [ "$(cat "$LOCK/pid" 2>/dev/null || echo)" = "$$" ] && rm -rf "$LOCK"; }
  # latest.log names the run IN FLIGHT, from its first line (26 Sep 2026: it still
  # pointed at yesterday's MAIN-GREEN log while today's run was in round 2, so a
  # reader took yesterday's verdict for today's and called a live run "lingering").
  # conclude() points it here again; a run without a verdict line is still running.
  ln -sfn "$RUN_LOG" "$LOG_DIR/latest.log"

  unset CI_SWEEP_EXCLUDED_REPOS
  if ! load_business_scope; then
    conclude "MAIN-UNKNOWN" "the business map could not be read; sweep stopped before probing or dispatch."
    release_lock
    exit 3
  fi
  if [ -s "$GRID_INBOX" ] && [ -n "$CI_SWEEP_EXCLUDED_REPOS" ]; then
    if ! filter_repo_rows 0 "$GRID_INBOX" > "$WORK/grid-inbox.tsv"; then
      say "NAMED STOP [GRID_SCOPE_UNREADABLE] could not filter $GRID_INBOX; sweep stopped before probing or dispatch"
      conclude "MAIN-UNKNOWN" "the grid inbox could not be filtered against the business map."
      release_lock
      exit 3
    fi
    GRID_INBOX="$WORK/grid-inbox.tsv"
    export CI_SWEEP_GRID_INBOX="$GRID_INBOX"
  fi

  say "=== CI sweep supervisor: convergence budget ${DEADLINE_MIN} min, hard kill at ${HARD_KILL_MIN} awake min ($(at_time "$KILL_AT" +%H:%M)) ==="
  echo "$STARTED_AT" > "$WORK/started-at"
  echo "$PRIOR_AWAKE_SECS" > "$WORK/prior-awake-secs"
  if [ -n "$RESUME_FROM" ]; then
    say "=== RESUMED after sleep: continues $RESUME_FROM (ledger row $LEDGER_ID); same stop-by, ${PRIOR_AWAKE_SECS}s of the ${HARD_KILL_MIN}-awake-minute ceiling already spent ==="
  fi

  export CI_SWEEP_SUPERVISED=1 CI_SWEEP_RUN_ID="$RUN_ID" CI_SWEEP_STARTED_AT="$STARTED_AT" \
         CI_SWEEP_LEDGER_ID="$LEDGER_ID" CI_SWEEP_RESUME_FROM="$RESUME_FROM" CI_SWEEP_PRIOR_AWAKE_SECS="$PRIOR_AWAKE_SECS"

  /usr/bin/python3 -c 'import os,sys; os.setsid(); os.execvp(sys.argv[1], sys.argv[1:])' \
      /bin/bash "$0" "$@" &
  BODY=$!
  # The body's group AND every group a `timeout` in it opened (see run_round).
  kill_body_tree() {
    local sig="$1" g
    kill "-$sig" "-$BODY" 2>/dev/null
    while read -r g; do [ -n "$g" ] && kill "-$sig" "-$g" 2>/dev/null; done < "$WORK/child-pgids" 2>/dev/null
    return 0
  }

  # THE SENTRY: heartbeat, watchdog and sleep detector in one loop. The ceiling is
  # counted in TICKS (awake time), never read from the wall clock (2026-09-21: a
  # 10:40-12:25 sleep made a wall-clock watchdog call an awake-35-minute run HUNG).
  # A gap > SLEEP_GAP_SECS between two of its own stamps is the Mac having slept:
  # the round in flight is a half round, so the run ends as INTERRUPTED and its
  # open PRs are parked, never merged.
  : > "$WORK/heartbeats"
  ( prev="$(date +%s)"; ticks=0; limit=$(( (HARD_KILL_MIN * 60 - PRIOR_AWAKE_SECS) / TICK_SECS ))
    sh -c 'echo $PPID' > "$WORK/sentry-pid"
    while :; do
      sleep "$TICK_SECS"
      now="$(date +%s)"; ticks=$(( ticks + 1 ))
      date +%s > "$LOCK/heartbeat" 2>/dev/null || exit 0
      echo "$now" >> "$WORK/heartbeats"
      if [ $(( now - prev )) -gt "$SLEEP_GAP_SECS" ]; then
        echo "no heartbeat for $(( now - prev ))s, from $(at_time "$prev" +%H:%M:%S) to $(at_time "$now" +%H:%M:%S) — the Mac was asleep" > "$WORK/interrupted"
        kill_body_tree TERM; sleep 20; kill_body_tree KILL; exit 0
      fi
      prev="$now"
      if [ "$ticks" -ge "$limit" ]; then
        echo "$ticks ticks of ${TICK_SECS}s awake" > "$WORK/hung"
        kill_body_tree TERM; sleep 20; kill_body_tree KILL; exit 0
      fi
    done ) >/dev/null 2>&1 & SENTRY=$!

  # EVERY RUN LEAVES A LEDGER ROW (26 Sep 2026). A supervisor that is itself killed
  # (launchctl unload, a logout, a kill from a session) ends the body and records
  # MAIN-RED-KILLED; the EXIT trap backstops any other path out. Only kill -9 escapes
  # both, and the next run's lock reclaim records that one.
  ledger_has_row() { awk -F'\t' -v id="$LEDGER_ID" '$4==id{f=1} END{exit !f}' "$LEDGER" 2>/dev/null; }
  on_supervisor_signal() {
    trap - TERM INT HUP
    kill_body_tree TERM; sleep 3; kill_body_tree KILL
    kill "${SENTRY:-}" 2>/dev/null
    say "=== KILLED: the supervisor received a signal; the body was ended ==="
    conclude "MAIN-RED-KILLED" "the sweep was killed from outside before it reached a verdict (a signal to the supervisor). Main's state is UNVERIFIED — treat it as red. Its open PRs are carried to the next run."
    release_lock
    exit 23
  }
  trap on_supervisor_signal TERM INT HUP
  trap 'ledger_has_row || record_outcome "MAIN-RED-KILLED"' EXIT

  wait "$BODY"; RC=$?
  # A trapped signal interrupts wait with rc>128 before the handler runs; the
  # handler exits, so reaching here means the body really ended.
  disown "$SENTRY" 2>/dev/null
  kill "$SENTRY" 2>/dev/null
  # A resumed run counts from its own supervisor's start, plus what earlier attempts spent.
  if [ -n "$RESUME_FROM" ]; then ELAPSED=$(( $(date +%s) - SUP_T0 )); else ELAPSED=$(( $(date +%s) - STARTED_AT )); fi
  ASLEEP="$(awk -v gap="$SLEEP_GAP_SECS" -v tick="$TICK_SECS" 'NR>1 && $1-p>gap {s+=$1-p-tick} {p=$1} END{print s+0}' "$WORK/heartbeats")"
  AWAKE=$(( ELAPSED - ASLEEP + PRIOR_AWAKE_SECS ))
  BODY_VERDICT="$(cat "$WORK/verdict" 2>/dev/null || echo "")"

  if [ -f "$WORK/interrupted" ] && [ "$BODY_VERDICT" != "MAIN-GREEN" ]; then
    kill_body_tree KILL
    say "=== INTERRUPTED: $(cat "$WORK/interrupted") (rc=$RC, ${ELAPSED}s wall, ${AWAKE}s awake) ==="
    say "--- parking anything the cut-off round left open ---"
    park_open_prs "the Mac slept mid-round ($(cat "$WORK/interrupted"))"
    conclude "MAIN-RED-INTERRUPTED" "the Mac slept during the sweep ($(cat "$WORK/interrupted")), so the round in flight was ended, not finished. Nothing it half-did counts as landed; its open PRs are parked and never merged. Main's state is UNVERIFIED — treat it as red. Not a hang: the run was awake ${AWAKE}s of ${ELAPSED}s."
    release_lock
    exit 22
  fi

  if [ -f "$WORK/hung" ] || [ "$AWAKE" -ge $(( HARD_KILL_MIN * 60 )) ] || [ "$RC" -eq 143 ] || [ "$RC" -eq 137 ]; then
    kill_body_tree KILL
    say "=== HUNG: the sweep did not finish within ${HARD_KILL_MIN} awake minutes and was killed from outside (rc=$RC, ${AWAKE}s awake of ${ELAPSED}s) ==="
    say "--- parking anything the killed round left open ---"
    park_open_prs "the sweep hung and was killed at its ${HARD_KILL_MIN}-minute ceiling"
    conclude "MAIN-RED-HUNG" "the sweep was still running after ${HARD_KILL_MIN} awake minutes and was killed by its sentry. Main's state is UNVERIFIED — treat it as red. Its open PRs are parked. The last thing it logged is at the bottom of $RUN_LOG."
    release_lock
    exit 21
  fi

  # A precondition stop (no claude, no gh, not authenticated, keychain locked) exits
  # non-zero without reaching finish(); it is the case where nothing is watching CI.
  # Exit 2 is the body's own MAIN-PENDING, already concluded.
  if [ "$RC" -ne 0 ] && [ "$RC" -ne 20 ] && [ "$RC" -ne 2 ]; then
    conclude "MAIN-UNKNOWN" "the sweep could not run at all (exit $RC) — see the NAMED STOP line in $RUN_LOG. Until it is cleared, nothing is watching CI."
  fi

  release_lock
  exit "$RC"
fi
# =============================================================================
# BODY — everything below runs supervised, inside the process group above
# =============================================================================

# --- preconditions, each a named stop rather than a crash --------------------
if [ -z "${CI_SWEEP_EXCLUDED_REPOS+x}" ]; then
  say "NAMED STOP [BUSINESS_MAP_UNREADABLE] supervisor did not load business scope"
  exit 3
fi
[ -x "$AI_RUN" ] || { say "NAMED STOP [NO_AI_RUN] not executable: $AI_RUN — every round runs through it."; exit 4; }
[ -f "$PROMPT_FILE" ] || { say "NAMED STOP [NO_PROMPT_FILE] missing: $PROMPT_FILE"; exit 5; }
if ! command -v gh >/dev/null 2>&1; then
  say "NAMED STOP [NO_GH_CLI] the sweep cannot read GitHub without gh."; exit 6
fi
if ! gh auth status >/dev/null 2>&1; then
  say "NAMED STOP [GH_NOT_AUTHENTICATED] run: gh auth login"; exit 7
fi
[ -x "$PROBE" ] || { say "NAMED STOP [NO_PROBE] $PROBE missing — nothing could verify main is green."; exit 13; }
[ -x "$AUDIT" ] || { say "NAMED STOP [NO_AUDITOR] $AUDIT is missing, so nothing would verify that the fixes were real."; exit 12; }
cd "$GITHUB_DIR" || { say "NAMED STOP [NO_GITHUB_DIR] $GITHUB_DIR"; exit 8; }

say "=== CI sweep starting ($STAMP) ==="
# The order is read from the one plan (boss-os chains.json, through ai-run), never typed here (10 Dec 2026).
say "worker: $AI_RUN --role worker --routine --overnight-build — lanes from boss-os chains.json: $("$AI_RUN" --role worker --overnight-build --print-chain 2>&1 | head -1); a Codex reset within 24h is waited for, not spent on Claude; every lane out -> named stop"
say "budget: ${DEADLINE_MIN} min (stop by $(at_time "$DEADLINE_AT" +%H:%M)); ${REPAIR_LANE_LIMIT} repair-lane assignment(s) per pass; STUCK after ${NO_PROGRESS_LIMIT} rounds without progress"
say "work dir: $WORK"

# --- the convergence loop ----------------------------------------------------
round=0
no_progress=0
prev_keys=""          # unparked red lanes (repo|workflow) at the previous probe
prev_sigs=""          # their failure signatures
: > "$WORK/parked-repos.tsv"; : > "$WORK/scope-repos"; : > "$WORK/merged.tsv"; : > "$WORK/merge-rounds.tsv"; : > "$WAITING"; : > "$NO_ROUTE"
: > "$WORK/dispatched.tsv"; : > "$WORK/carried-prs.tsv"; : > "$WORK/repair-lanes-spent.tsv"
final_passes=0        # passes run at the green point over fix PRs still open
skip_progress=0       # the last iteration only dispatched lanes; no round ran
if [ -s "$UNFINISHED_PRS" ]; then
  filter_repo_rows 0 "$UNFINISHED_PRS" > "$WORK/carried-prs.tsv"
fi
if [ -s "$WORK/carried-prs.tsv" ]; then
  cut -f1 "$WORK/carried-prs.tsv" >> "$WORK/scope-repos"
  say "resuming $(grep -c . "$WORK/carried-prs.tsv") fix PR(s) the previous run left open: $(awk -F'\t' '{printf "%s#%s ", $1, $2}' "$WORK/carried-prs.tsv")"
fi
# RESUME ON WAKE: what the interrupted attempt already did is this run's — the PRs landed by hand
# (reported as fixed) and the lanes it dispatched (not dispatched twice). Its open PRs
# arrive above, through unfinished-prs.tsv; round 1 is briefed that it is a resume.
if [ -n "$RESUME_FROM" ]; then
  PREV_WORK="$LOG_DIR/$RESUME_FROM.d"
  filter_repo_rows 0 "$PREV_WORK/merged.tsv" >> "$WORK/merged.tsv" 2>/dev/null
  filter_repo_rows 0 "$PREV_WORK/dispatched.tsv" >> "$WORK/dispatched.tsv" 2>/dev/null
  [ ! -f "$PREV_WORK/repair-lanes-spent.tsv" ] || cp "$PREV_WORK/repair-lanes-spent.tsv" "$WORK/repair-lanes-spent.tsv"
  say "resumed from $RESUME_FROM: $(grep -c . "$WORK/merged.tsv") landed PR(s) and $(grep -c . "$WORK/dispatched.tsv") dispatch(es) carried"
fi
PROGRESS_LOG="$WORK/progress.tsv"; : > "$PROGRESS_LOG"
# A STALE GRID PR OF DANIELLE'S LANE IS AN ACTION (9 Nov 2026). Seven danielle/site-audit-* PRs sat
# 4-6 days as report lines. Before round 1 they go to her runner's own landing path (boss-os
# site-audit-lib.mjs stale-grid): open >24h and green -> ~/bin/land; already on main -> closed;
# a draft or conflict -> her Search Readiness run is re-armed and its next pass finishes it first.
# The grid lanes call them QUIET (handed off), so no sweep agent works the same branch.
stale_grid_handoff
if [ "${CI_SWEEP_NEW_FAILURES_ONLY:-0}" = 1 ] && [ -s "$WORK/carried-prs.tsv" ]; then
  pr_pass 0
fi

while :; do
  say "--- probing main (after round $round) ---"
  PROBE_OUT="$WORK/probe-$round.tsv"
  probe_main "$PROBE_OUT"; PRC=$?
  if [ "$PRC" -eq 3 ]; then
    finish "MAIN-UNKNOWN" "the probe could not read the fleet (named stop above); main's state is UNVERIFIED — treat as red."
  fi
  hand_landed "$round"

  if [ "${CI_SWEEP_NEW_FAILURES_ONLY:-0}" = 1 ]; then
    # A green result resets the history for that lane. Pending or unread lanes
    # leave it intact so a temporary GitHub failure cannot restart repair.
    touch "$INVESTIGATED"
    awk -F '\t' 'FILENAME == ARGV[1] { if ($1 == "GREEN") green[$2 FS $3]=1; next }
      !(($1 FS $2) in green)' "$PROBE_OUT" "$INVESTIGATED" > "$WORK/investigated.tmp" &&
      mv "$WORK/investigated.tmp" "$INVESTIGATED"
  fi
  ALL_RED="$(grep -E '^(RED|SILENT)	' "$PROBE_OUT" || true)"
  # Lanes in a PARKED repo wait on her; they are reported, never worked again this run.
  RED_LINES="$(printf '%s\n' "$ALL_RED" | awk -F'\t' -v pf="$WORK/parked-repos.tsv" '
    BEGIN { while ((getline l < pf) > 0) { split(l, a, "\t"); pk[a[1]]=1 } }
    NF && !($2 in pk)')"
  # FIXED-UNVERIFIED lanes leave the working set (see unverified_lanes); they stay
  # in ALL_RED, so they can never be counted green.
  unverified_lanes "$PROBE_OUT" > "$WORK/unverified.tsv"
  if [ -s "$WORK/unverified.tsv" ]; then
    say "$(grep -c . "$WORK/unverified.tsv") lane(s) FIXED-UNVERIFIED — fix merged, lane not re-run on main; not green, not worked again:"
    awk -F'\t' '{print "    " $2 " / " $3 ": " $6}' "$WORK/unverified.tsv" | tee -a "$RUN_LOG"
    RED_LINES="$(printf '%s\n' "$RED_LINES" | awk -F'\t' -v uf="$WORK/unverified.tsv" '
      BEGIN { while ((getline l < uf) > 0) { split(l, a, "\t"); u[a[2] SUBSEP a[3]]=1 } }
      NF && !(($2 SUBSEP $3) in u)')"
  fi

  if [ -z "$ALL_RED" ]; then
    if [ "$PRC" -eq 2 ]; then
      PENDING_LINES="$(grep -E '^PENDING	' "$PROBE_OUT" || true)"
      finish "MAIN-PENDING" "nothing is red, but $(printf '%s\n' "$PENDING_LINES" | grep -c .) lane(s) had not reached a terminal state at the ${VERIFY_CAP_MIN}-minute cap: $(printf '%s\n' "$PENDING_LINES" | cut -f2,3 | tr '\t' '/' | tr '\n' ';'). Unproven, not red."
    fi
    # DONE is a checked condition, not a belief: every lane green on GitHub AND none
    # of the sweep's own fix PRs still open. A green fix PR nobody landed is work left.
    OPEN_PRS="$(unfinished_prs)"
    if [ -n "$OPEN_PRS" ]; then
      if [ "$final_passes" -lt 1 ] && [ "$(remaining_min)" -ge 5 ]; then
        final_passes=1
        say "every lane is green, but $(printf '%s\n' "$OPEN_PRS" | grep -c .) fix PR(s) of the sweep's are still open — reading their checks before ending:"
        printf '%s\n' "$OPEN_PRS" | awk -F'\t' '{print "    " $1 "#" $2 " (" $3 ")"}' | tee -a "$RUN_LOG"
        pr_pass "final"
        skip_progress=1
        continue
      fi
      park_open_prs "every lane on main was green and this PR was still open"
      finish "MAIN-RED-UNFINISHED" "every lane on main is green, but the sweep's own fix PR(s) are still open: $(printf '%s\n' "$OPEN_PRS" | awk -F'\t' '{printf "[%s] #%s (%s); ", $1, $2, $3}')the sweep merges nothing, so a green one waits for the hand read."
    fi
    finish "MAIN-GREEN" "all $(grep -cE '^GREEN	' "$PROBE_OUT") lane(s) green on main after $round fixing round(s), and no fix PR of the sweep's left open."
  fi
  # Lanes whose fix merged are run on main now, not left to the next schedule.
  if [ -s "$WORK/unverified.tsv" ] && [ "$(remaining_min)" -ge 10 ]; then
    started_n="$(dispatch_unverified | tail -1)"
    if [ -z "$RED_LINES" ] && [ "${started_n:-0}" -gt 0 ]; then
      say "  waiting for the $started_n dispatched lane(s) to reach a terminal state (the probe waits on in-flight runs)"
      sleep "$(( POLL_SECS < 20 ? POLL_SECS : 20 ))"   # let GitHub register the run
      skip_progress=1
      continue
    fi
  fi
  if [ -z "$RED_LINES" ] && [ -s "$WORK/unverified.tsv" ]; then
    park_open_prs "the run ended with fixes merged but their lanes not yet re-run on main"
    finish "MAIN-RED-UNFINISHED" "every lane still red has its fix merged but has not run on main since, and the sweep could not run it here — main is NOT verified green: $(awk -F'\t' '{printf "[%s] %s — %s; ", $2, $3, $6}' "$WORK/unverified.tsv")$( [ -s "$WORK/parked-repos.tsv" ] && printf 'parked: %s' "$(awk -F'\t' '{printf "[%s] %s; ", $1, $2}' "$WORK/parked-repos.tsv")")The next run re-checks each lane from GitHub."
  fi
  if [ -z "$RED_LINES" ]; then
    park_open_prs "its repo is parked on her decision, so it was left open"
    finish "MAIN-RED-BLOCKED" "every repo still red is parked on her decision, after $round round(s): $(awk -F'\t' '{printf "[%s] %s; ", $1, $2}' "$WORK/parked-repos.tsv")"
  fi

  if [ "${CI_SWEEP_NEW_FAILURES_ONLY:-0}" = 1 ]; then
    # A newly failed PR check can need a follow-up even when the original main
    # failure still has the same signature. Keep the work scoped to active repos.
    candidates="$(awk -F '\t' 'FILENAME == ARGV[1] { if (NF) { active[$2]=1; print }; next }
      $2 in active' <(printf '%s\n' "$RED_LINES") <(cat "$PR_FAILURES" 2>/dev/null))"
    RED_LINES="$(awk -F '\t' 'FILENAME == ARGV[1] { seen[$0]=1; next }
      !(($2 FS $3 FS $4) in seen)' "$INVESTIGATED" - <<<"$candidates")"
    if [ -z "$RED_LINES" ]; then
      finish "MAIN-RED-UNFINISHED" "Previously investigated failures are still open. No new or changed signature; no repair worker started for these failures: $(cut -f2,3 <<<"$candidates" | paste -sd ';' -)."
    fi
  fi

  RED_COUNT="$(printf '%s\n' "$RED_LINES" | grep -c . )"
  RED_REPOS="$(printf '%s\n' "$RED_LINES" | cut -f2 | sort -u | tr '\n' ' ')"
  say "$RED_COUNT lane(s) NOT green, in: $RED_REPOS$( [ -s "$WORK/parked-repos.tsv" ] && printf '(parked, not worked: %s)' "$(cut -f1 "$WORK/parked-repos.tsv" | tr '\n' ' ')")"
  printf '%s\n' "$RED_LINES" | sed 's/^/    /' | tee -a "$RUN_LOG" >/dev/null

  # --- did the last round make progress? ----------------------------------------
  # PROGRESS = a lane that was red (and unparked) is no longer in the working set,
  # OR a red lane shows a failure signature not seen at the previous probe (a new
  # root cause surfaced). Parking a repo removes its lanes, which counts.
  cur_keys="$(printf '%s\n' "$RED_LINES" | awk -F'\t' 'NF{print $2 "|" $3}' | sort -u)"
  cur_sigs="$(printf '%s\n' "$RED_LINES" | cut -f4 | grep . | sort -u)"
  if [ "$round" -gt 0 ] && [ "$skip_progress" -eq 1 ]; then
    : # the last iteration dispatched lanes or re-read PRs; no round ran to judge
  elif [ "$round" -gt 0 ]; then
    gone="$(comm -23 <(printf '%s\n' "$prev_keys" | grep .) <(printf '%s\n' "$cur_keys" | grep .) | tr '\n' ' ')"
    newsig="$(comm -13 <(printf '%s\n' "$prev_sigs" | grep .) <(printf '%s\n' "$cur_sigs" | grep .) | tr '\n' ' ')"
    if [ -n "${gone// /}" ] || [ -n "${newsig// /}" ]; then
      no_progress=0
      say "round $round made PROGRESS — cleared: [${gone% }] new signature(s): [${newsig% }]"
      printf '%s\tprogress\tcleared=%s\tnew=%s\n' "$round" "${gone% }" "${newsig% }" >> "$PROGRESS_LOG"
    else
      no_progress=$((no_progress + 1))
      say "round $round made NO progress ($no_progress consecutive): the same lanes failed with the same signatures"
      printf '%s\tnone\t%s\n' "$round" "$no_progress" >> "$PROGRESS_LOG"
    fi
  fi
  [ "$skip_progress" -eq 1 ] || { prev_keys="$cur_keys"; prev_sigs="$cur_sigs"; }
  skip_progress=0

  # --- stops ----------------------------------------------------------------------
  if [ "$no_progress" -ge "$NO_PROGRESS_LIMIT" ]; then
    park_open_prs "the run ended STUCK before this PR's fix was verified"
    finish "MAIN-RED-STUCK" "$RED_COUNT lane(s) red in [$RED_REPOS] did not change across $NO_PROGRESS_LIMIT consecutive rounds, so this needs a decision, not another round. Signatures: $(printf '%s' "$cur_sigs" | tr '\n' ';')"
  fi
  LEFT="$(remaining_min)"
  if [ "$LEFT" -lt 10 ]; then
    park_open_prs "the run reached its ${DEADLINE_MIN}-minute budget before this PR's fix was verified"
    finish "MAIN-RED-UNFINISHED" "$RED_COUNT lane(s) still red in [$RED_REPOS]; the ${DEADLINE_MIN}-minute budget was reached after $round round(s) with work left. The unfinished list is in the carryover; the next run resumes from it."
  fi

  # Bound paid-plan model work, not observation: every red/pending/unknown lane above is
  # retained in the probe, summary and carryover. Prioritise security-critical and live-check
  # failures before routine repair lanes. Slots count assignments, not merely subprocesses.
  spent=$(wc -l < "$WORK/repair-lanes-spent.tsv" | tr -d ' ')
  room=$((10#$REPAIR_LANE_LIMIT - spent))
  if [ "$room" -le 0 ]; then
    finish "MAIN-RED-UNFINISHED" "Routine repair budget (${spent}/${REPAIR_LANE_LIMIT} lane assignment(s)) exhausted. The $RED_COUNT unworked candidate lane(s) in [$RED_REPOS] remain red in the full report; no extra repair model started. The next pass re-checks the full fleet."
  fi
  RED_LINES="$(printf '%s\n' "$RED_LINES" | awk -F '\t' '
    tolower($3) ~ /secret-scanning|post-deploy|live.check/ || (tolower($3) ~ /security:/ && tolower($5) ~ /[0-9]+ critical/) { print; next }
    { rest[++n]=$0 } END { for (i=1; i<=n; i++) print rest[i] }' | head -n "$room")"
  RED_COUNT="$(printf '%s\n' "$RED_LINES" | grep -c .)"
  RED_REPOS="$(printf '%s\n' "$RED_LINES" | cut -f2 | sort -u | tr '\n' ' ')"
  # Scope the worker, PR pass and audit to assignments (plus already-open carried PRs).
  { cat "$WORK/scope-repos"; printf '%s\n' "$RED_LINES" | cut -f2; } | grep . | sort -u > "$WORK/scope-repos.tmp"
  mv "$WORK/scope-repos.tmp" "$WORK/scope-repos"
  CODEX_PROFILE=routine
  # If this pass assigned only one lane so far and a check from that repo now needs
  # a follow-up, use the one approved stronger selector. Never escalate a fresh lane.
  if [ "$spent" -eq 1 ] && awk -F '\t' 'FILENAME == ARGV[1] { seen[$1 FS $2]=1; repo[$1]=1; next } ($2 FS $3) in seen || ($2 in repo && $3 ~ /^PR #[0-9]+ checks$/) { found=1 } END{exit !found}' \
      "$WORK/repair-lanes-spent.tsv" - <<<"$RED_LINES"; then
    CODEX_PROFILE=routine_escalation
  fi
  # Commit the assignments before allowing the model to run; a resume inherits these lines.
  printf '%s\n' "$RED_LINES" | cut -f2-4 >> "$WORK/repair-lanes-spent.tsv"
  say "routine repair budget: $((spent + RED_COUNT))/${REPAIR_LANE_LIMIT} lane assignment(s); all other findings remain in the fleet probe"

  # --- brief the next round ------------------------------------------------------
  round=$((round + 1))
  CARRY="$WORK/carryover-$round.md"
  if [ "$round" -eq 1 ]; then
    CAP="$(capped "$ROUND1_CAP_MIN")"
    : > "$CARRY"
    # Yesterday's carryover (and any OWNER DECISIONS appended to it) is round 1's
    # opening brief. Consumed here so it cannot be fed twice.
    if [ -f "$NEXT_CARRY" ]; then
      mv "$NEXT_CARRY" "$WORK/carryover-from-previous-run.md"
      cat "$WORK/carryover-from-previous-run.md" > "$CARRY"
      say "round 1 briefed with the previous run's carryover ($(wc -c < "$CARRY" | tr -d ' ') bytes)."
    fi
    if [ -n "$RESUME_FROM" ]; then
      { echo
        echo "# RESUMED AFTER SLEEP — the Mac slept mid-run and this run picks up where $RESUME_FROM left off"
        echo "The round in flight was cut off, not finished: re-check what it was doing rather than"
        echo "trusting it. The budget is unchanged (about $(remaining_min) minutes left); its open PRs are above."
      } >> "$CARRY"
    fi
  else
    CAP="$(capped "$ROUNDN_CAP_MIN")"
    {
      echo "# ROUND $round — THE PREVIOUS ROUND DID NOT REACH GREEN"
      echo
      echo "You already worked these repos in round $((round-1)). **Main is still red.** Do not"
      echo "repeat what you already tried; the point of this round is a DIFFERENT hypothesis."
      echo "Rounds continue while they make progress; ${NO_PROGRESS_LIMIT} rounds in a row that change"
      echo "nothing end the run as STUCK. About $(remaining_min) minutes of budget are left."
      echo
      echo "## You start fresh: this brief is the record"
      echo "Each round is a new run with no memory of the last. What the previous round left is"
      echo "on GitHub: read each repo's open fix PRs and branches before you start, and continue"
      echo "them rather than opening a second PR for the same lane."
      echo
      if [ -s "$WORK/parked-repos.tsv" ]; then
        echo
        echo "## PARKED — do NOT work these repos again this run; they wait on her"
        awk -F'\t' '{print "  - " $1 ": " $2}' "$WORK/parked-repos.tsv"
      fi
      echo
      echo "## Did the previous round's fixes even run?"
      if [ -f "$WORK/probe-$((round-2)).tsv" ]; then
        echo "Previous probe, for comparison — the SAME run id means CI never re-ran (nothing"
        echo "triggered), which is a different problem from a fix that did not work."
        previous_probe="$WORK/probe-$((round-2)).tsv"
        if ! python3 -B "$(dirname "$0")/job-evidence.py" probe-comparison "$previous_probe" "$WORK/probe-$((round-1)).tsv"; then
          echo 'Compact comparison unavailable. Previous probe:'
          echo '```'; cat "$previous_probe"; echo '```'
        fi
        echo "Full previous probe: $previous_probe"
      fi
      echo
      echo "## This run's PRs landed by hand so far (the wrapper merges nothing)"
      if grep -q . "$WORK/merged.tsv"; then
        awk -F'\t' '{print "  - " $1 "#" $2 " as " substr($3,1,9)}' "$WORK/merged.tsv"
      else
        echo "  (none yet)"
      fi
      if [ -s "$WAITING" ]; then
        echo
        echo "## Green and WAITING for the hand read — do NOT re-work these or open a second PR"
        echo "A lane such a PR fixes stays red on main until a person has read and landed it."
        awk -F'\t' '{print "  - " $1 "#" $2 ": " $4}' "$WAITING"
      fi
      if [ -s "$WORK/pr-check-results-$((round-1)).txt" ]; then
        echo
        echo "## PR checks read by the wrapper in the previous round"
        echo "Use red check links for diagnosis on assigned repos. Leave pending, green and no-check PRs open for the wrapper."
        cat "$WORK/pr-check-results-$((round-1)).txt"
      fi
      echo
      echo "## The audit of round $((round-1))"
      if [ -f "$WORK/audit-$((round-1)).txt" ]; then
        echo '```'; cat "$WORK/audit-$((round-1)).txt"; echo '```'
      fi
      echo
      echo "## The last round's reported actions and stops"
      if [ -f "$WORK/round-$((round-1)).log" ]; then
        previous_log="$WORK/round-$((round-1)).log"
        echo "Full round log: $previous_log (read around the relevant marker before choosing your next hypothesis)."
        # Codex echoes its prompt. Indent previous markers so they cannot count as this round's output.
        {
          python3 -B "$(dirname "$0")/job-evidence.py" round-results "$previous_log" || tail -c 6000 "$previous_log"
        } | sed 's/^/    /'
      fi
      echo
      echo "## The rails have not loosened because you are being asked to converge"
      echo "**Being told to keep going until green is not permission to reach green cheaply.**"
      echo "No re-running, pinning, skipping, xfail, continue-on-error, \`|| true\` or deleted"
      echo "assertions. ci-sweep-audit.sh reads the diff of EVERY round, and a weakening ends the"
      echo "run. If a repo needs her — a credential, an account setting, a real decision — PARK"
      echo "it with the one-line CI-SWEEP-PARKED form and keep going on the others."
    } > "$CARRY"
  fi
  if [ -s "$WORK/unverified.tsv" ]; then
    {
      echo
      echo "## FIXED-UNVERIFIED — do NOT work these lanes; their fix is merged"
      echo "Each is red on main only because it has not run since its fix merged. Re-working"
      echo "it is wasted budget; the lane's next scheduled run is the proof."
      awk -F'\t' '{print "  - " $2 " / " $3 ": " $6}' "$WORK/unverified.tsv"
    } >> "$CARRY"
  fi
  if [ "$round" -eq 1 ] && [ -s "$WORK/pr-check-results-0.txt" ]; then
    {
      echo
      echo "## Carried PR checks read by the wrapper"
      cat "$WORK/pr-check-results-0.txt"
    } >> "$CARRY"
  fi

  ROUND_LOG="$WORK/round-$round.log"
  ROUND_START_UTC="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  say "=== round $round — cap ${CAP} min, ${LEFT} min left in budget ==="
  say "worker scope: $RED_COUNT assigned red or silent lanes"

  ROUND_PROMPT="$(cat "$PROMPT_FILE")"
  ROUND_PROMPT="$(printf '%s\n\n%s\n%s\n%s\n%s' "$ROUND_PROMPT" \
    "## Current assigned lanes (from the wrapper's GitHub probe)" '```' "$RED_LINES" '```')"
  [ -s "$CARRY" ] && ROUND_PROMPT="$ROUND_PROMPT

$(cat "$CARRY")"
  if [ -n "$CI_SWEEP_EXCLUDED_REPOS" ]; then
    ROUND_PROMPT="Business map exclusions for this run (case-insensitive): $CI_SWEEP_EXCLUDED_REPOS
Skip these repos before any repo-specific read, dispatch, or worktree creation, including when they appear in notifications or carryover.

$ROUND_PROMPT"
  fi

  # ONE CODEX RUN PER ROUND, through ai-run (owner ruling 3 Nov 2026). --out writes the
  # round log line by line as it happens, so a capped round still leaves its transcript
  # (2026-09-20: two capped rounds once left two 0-byte logs). GNU timeout puts itself in
  # a NEW process group, so killing the body's group never reached a round (26 Sep 2026);
  # its pid is its pgid, recorded for the supervisor to end. ci-sweep-selftest.sh fails if
  # a round runs anything but `"$AI_RUN" --role worker`.
  : > "$ROUND_LOG"
  # ONE ai-run call, --routine: ai-run walks her whole model plan itself (boss-os chains.json, kind 2), logs every fall, and as a scheduled run WAITS for a Codex reset due
  # within 24 hours instead of using Claude. This script has no hand-off of its own (two clashed: ai-run's and this one).
  # ai-run's own cap ends 2 minutes inside the round's (10 Dec 2026): with both at 60 minutes the round was killed
  # (rc 124) the moment agy hit its cap, so ai-run never wrote what stopped it and the round left no named stop.
  RC=0
  ROUND_ENGINE_SECS=$(( CAP * 60 - 120 )); [ "$ROUND_ENGINE_SECS" -lt 60 ] && ROUND_ENGINE_SECS=60
  AI_RUN_CODEX_PROFILE="$CODEX_PROFILE" AI_RUN_MAX_SECS="$ROUND_ENGINE_SECS" AI_RUN_AGY_MAX_SECS="$ROUND_ENGINE_SECS" \
  timeout --signal=TERM --kill-after=60 "${CAP}m" \
    "$AI_RUN" --role worker --routine --overnight-build --cwd "$GITHUB_DIR" --network --out "$ROUND_LOG" -- "$ROUND_PROMPT" \
    < /dev/null > /dev/null 2>&1 &
  tpid=$!; echo "$tpid" >> "$WORK/child-pgids"; wait "$tpid"; RC=$?; forget_pgid "$tpid"
  if [ "${CI_SWEEP_NEW_FAILURES_ONLY:-0}" = 1 ] && [ "$RC" -eq 0 ] && [ -s "$ROUND_LOG" ]; then
    { cat "$INVESTIGATED"; cut -f2-4 <<<"$RED_LINES"; } | sort -u > "$WORK/investigated.tmp" &&
      mv "$WORK/investigated.tmp" "$INVESTIGATED"
  fi
  cat "$ROUND_LOG" >> "$RUN_LOG"
  say "=== round $round: worker exited rc=$RC ==="

  # --- no lane could work the round: ai-run's NAMED STOP ends the run UNFINISHED -----------------
  # ai-run exits 69/75/76 only when no lane answered (the last lane's stop: CODEX_*, CLAUDE_*, CREDIT_STOP, or
  # WAIT_FOR_CODEX_RESET for this routine run), writing the stop line at a line start in the round log.
  if [ "$RC" -eq 69 ] || [ "$RC" -eq 75 ] || [ "$RC" -eq 76 ]; then
    STOPLINE="$(grep -oE '^NAMED STOP \[[A-Z_]+\].*' "$ROUND_LOG" | tail -1)"
    STOPLINE="${STOPLINE:-NAMED STOP [WORKER_UNAVAILABLE] ai-run exited $RC with no stop line}"
    say "$STOPLINE"
    park_open_prs "no model lane could finish this PR's fix ($STOPLINE)"
    finish "MAIN-RED-UNFINISHED" "$RED_COUNT lane(s) still red in [$RED_REPOS]; round $round could not run: $STOPLINE. The unfinished list is in the carryover and the next run resumes from it."
  fi

  # --- Rule 0, per round: prove this round reached its end ------------------------
  [ "$RC" -eq 124 ] || [ "$RC" -eq 137 ] && say "round $round hit its ${CAP}-minute cap and was terminated."
  # Line-start only: `codex exec` echoes its prompt into the log, and the prompt's templates are
  # indented (ahrefs-audit-fix, 28 Oct 2026: a loose grep matched the echo of a run that did nothing).
  if ! grep -qE '^CI-SWEEP-COMPLETE:' "$ROUND_LOG"; then
    say "NAMED STOP [SWEEP_ROUND_DID_NOT_COMPLETE] round $round emitted no sentinel — its silence is not evidence of anything."
    echo "round $round: NO SENTINEL" >> "$WORK/incomplete-rounds"
  else
    say "round $round sentinel: $(grep -oE '^CI-SWEEP-COMPLETE:.*' "$ROUND_LOG" | tail -1)"
  fi

  # --- parked repos: named per repo, the run continues ---------------------------
  # `CI-SWEEP-PARKED: <repo> — <the one decision or credential needed>`, own line.
  # Only a repo this round was actually working can be parked, and only with a reason.
  while IFS= read -r pline; do
    prepo="$(printf '%s' "$pline" | sed -E 's/^[[:space:]]*CI-SWEEP-PARKED:[[:space:]]*//; s/[[:space:]].*//')"
    preason="$(printf '%s' "$pline" | sed -E 's/^[[:space:]]*CI-SWEEP-PARKED:[[:space:]]*[^[:space:]]+[[:space:]]*(—|--|-|:)?[[:space:]]*//')"
    [ -z "$prepo" ] && continue
    if ! printf '%s\n' "$RED_LINES" | cut -f2 | grep -qxF "$prepo"; then
      say "  (ignoring CI-SWEEP-PARKED for $prepo: not a red repo this round was working)"; continue
    fi
    if [ -z "$preason" ]; then
      say "  (ignoring CI-SWEEP-PARKED for $prepo: no decision or credential named — a park must say what she has to do)"; continue
    fi
    awk -F'\t' -v r="$prepo" '$1==r{f=1} END{exit !f}' "$WORK/parked-repos.tsv" && continue
    printf '%s\t%s\n' "$prepo" "$preason" >> "$WORK/parked-repos.tsv"
    say "PARKED $prepo on her decision: $preason — the run continues on every other red repo"
  done < <(grep -E '^CI-SWEEP-PARKED:' "$ROUND_LOG" 2>/dev/null)   # line start: not the prompt's echoed template

  # --- repos this round worked that were not red before it -----------------------
  # Admitted to scope now, so the audit reads them and the PR pass below sees their
  # PRs (see admit_worked_repos).
  admit_worked_repos "$round" "$ROUND_LOG"
  AUDIT_REPOS="$RED_REPOS$(grep . "$WORK/worked-admitted-$round" 2>/dev/null | tr '\n' ' ')"

  # --- the guard on the guard, every round ---------------------------------------
  # Scoped to this round's window and the repos it was dispatched to (2026-09-21:
  # someone else's PR touched during a sleep was read as this round's weakening).
  say "--- auditing what round $round touched ---"
  CI_SWEEP_AUDIT_SINCE="$ROUND_START_UTC" CI_SWEEP_AUDIT_REPOS="$AUDIT_REPOS" "$AUDIT" > "$WORK/audit-$round.txt" 2>&1
  AUDIT_RC=$?
  cat "$WORK/audit-$round.txt" >> "$RUN_LOG"
  case "$AUDIT_RC" in
    0) say "round $round audit: no weakening patterns in anything it touched" ;;
    2) say "round $round audit: no pull request was touched in this round's window — not a clean bill of health"
       grep -qE '^CI-SWEEP-COMPLETE: fixed' "$ROUND_LOG" && say "  ^ AND the round reported 'fixed'. It claims work that left no pull request behind." ;;
    3) # SUSPECT, not FATAL (2026-09-09: an `if: always()` on a reporting step aborted
       # a whole morning). An unproven finding costs the PR it names — which the
       # PR pass leaves open for a person — not the run.
       say "round $round audit: SUSPECT change(s) named above — NOT aborting; those PRs are left open for a person." ;;
    *) # FATAL. Reaching green by weakening a check ends the run: the offending PR is
       # rejected on the PR itself, never merged or closed, and the next run is briefed.
       reject_audited_prs "$WORK/audit-$round.txt" "$round"
       if [ "$REJECTED_OWN" -gt 0 ]; then
         say "TEMP FIXES DETECTED IN ROUND $round — the sweep was reaching green by weakening something. Ending the run."
         park_open_prs "the run ended on a weakening found by the audit"
         # The verdict names only the repos with a rejected PR of this run's, never every red repo.
         finish "MAIN-RED-TEMPFIX" "round $round weakened a test or a check in [$(cut -f1 "$WORK/rejected" | sed 's/#.*//' | sort -u | tr '\n' ' ' | sed 's/ $//')] (see the audit section of $RUN_LOG). The PR is marked REJECTED and must not be merged; the next run is briefed with the rejection. Rejected: $(awk -F'\t' '{printf "%s (%s); ", $1, $2}' "$WORK/rejected" 2>/dev/null)"
       fi
       say "round $round audit: every weakening it found is in a PR this run did not open — named above, carried and filed; the run goes on" ;;
  esac

  # --- the PR pass: what is green, on evidence read here, waits for the hand read ---
  say "--- PR pass after round $round ---"
  pr_pass "$round"
done

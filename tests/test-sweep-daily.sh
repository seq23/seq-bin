#!/bin/bash
# ci-sweep.sh end to end, against fakes: THE DAILY DESIGN (23 Sep 2026).
#
# WHAT IS UNDER TEST — the wrapper's OWN decisions, with codex, claude, gh, land, the
# keychain, the probe and the audit all faked:
#   · a PARKED repo does not end the run; the other red repos are still worked;
#   · rounds continue while they make progress (past two), and the run is STUCK
#     only after two CONSECUTIVE rounds without progress;
#   · the sweep merges NOTHING and starts no land (13 Dec 2026, seq-bin 304: the real
#     land refuses any land without a person's written reads). A PR whose checks IT read
#     green is listed as waiting for the hand read, never a rejected, suspect,
#     parked-repo or failing-check PR; one landed by hand meanwhile is read back;
#   · every round is ONE `codex exec` through the real ~/bin/ai-run --role worker, and claude is
#     never run (owner ruling 3 Nov 2026); a Codex usage limit ends the run UNFINISHED, no claude;
#   · every run ends with one banner; issues only for parked/stuck repos and
#     run-level faults; a green run files nothing; nothing schedules a retry;
#   · sleep is INTERRUPTED (not HUNG) (the next night picks it up; resume-on-wake retired 4 Dec 2026), a stall is HUNG, a TEMPFIX rejects the PR
#     without merging or closing it;
#   · a state/pause-until date on or after today (America/Chicago) is a PAUSED row,
#     exit 0 and NOTHING run (no lock, no probe, no gh, no codex); an expired date
#     is deleted and the run proceeds; a malformed one is a warning and a normal run.
# The notifier is the real one in dry mode, so the summary and issues are proven on
# the real text.
#
# RULE 0: zero assertions executed is NOT a pass. One assertion is proven
# negatively: with the checks gate neutralised, the failing-check PR must get
# listed, or the assertion was never reading the gate.

set -uo pipefail
# THE CLOCK IS PINNED TO MIDDAY (30 Oct 2026, seq-bin #43): scenario 8a's resume rebuilds a stop-by
# from HH:MM on today's date, so a fixture of now + 2 h run after 22:00 wrapped past midnight and 7
# assertions failed at 22:59 UTC with no change to either file. A real sweep runs 08:00-11:30 CT and
# never crosses midnight; here it is always ~12:00 local. (Scenario 20 computes CT itself.)
_utc_h=$((10#$(date -u +%H)))
export TZ="TST$(( _utc_h - 12 ))"

# ISOLATION FROM A LIVE SWEEP. The sweep's fixing agents run this file from inside a supervised run
# and inherit CI_SWEEP_SUPERVISED / CI_SWEEP_RUN_ID / CI_SWEEP_STARTED_AT (26 Sep 2026: 51 of 83
# assertions failed that way — the fake sweep skipped its supervisor, never made its work dir, and
# every scenario read nothing). Every CI_SWEEP_* the harness did not set itself is dropped here;
# each scenario then sets, per call, exactly the ones it depends on (see sweep() below).
# (Folded in from seq-bin #14.)
while IFS= read -r v; do unset "$v"; done < <(compgen -e | grep '^CI_SWEEP_')
[ -z "$(compgen -e | grep '^CI_SWEEP_')" ] || { echo "NAMED STOP [ENV_LEAK] a CI_SWEEP_* variable survived the reset."; exit 3; }

ROOT="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
if [ -f "$ROOT/tests/test_job_evidence.py" ]; then
  python3 -B -m unittest discover -s "$ROOT/tests" -p test_job_evidence.py || exit 1
fi
SWEEP="$ROOT/ci-sweep.sh"
for f in "$SWEEP" "$ROOT/ci-sweep-notify.sh" "$ROOT/ai-run"; do
  [ -x "$f" ] || { echo "NAMED STOP [MISSING] $f is missing or not executable."; exit 3; }
done
command -v timeout >/dev/null 2>&1 || { echo "NAMED STOP [NO_TIMEOUT] GNU timeout is required by the sweep."; exit 3; }

TMP="$(mktemp -d)"
. "$ROOT/tests/model-plan.sh"; model_plan "$TMP"   # the real ai-run reads boss-os chains.json
model_plan_codex_first "$TMP"   # every round here is a fake Codex round: kind 2 walked from Codex (see model-plan.sh)
# Scenario 8 backgrounds a real sweep run and only reaps it on the success
# path (after the sentry announces itself and `wait "$SWEEP_PID"` returns).
# When the sentry never announces itself, the `bad` branch used to fall
# through with the sweep (and its timeout/codex children) still running —
# confirmed 2026-09-24: four such orphans survived this trap's own `rm -rf`,
# still holding a path into the now-deleted $TMP. pkill by that unique path
# before removing it, so no run of this file can outlive it regardless of
# which branch exits.
trap 'pkill -TERM -f "$TMP" 2>/dev/null; sleep 1; pkill -KILL -f "$TMP" 2>/dev/null; rm -rf "$TMP"' EXIT
asserts=0; failed=0
ok()  { asserts=$((asserts + 1)); echo "  o $*"; }
bad() { asserts=$((asserts + 1)); failed=$((failed + 1)); echo "  x $*"; }
check() { local what="$1"; shift; if "$@" >/dev/null 2>&1; then ok "$what"; else bad "$what"; fi; }
# `!` is a reserved word, not a command, so the negation lives here.
absent() { local what="$1"; shift; if "$@" >/dev/null 2>&1; then bad "$what"; else ok "$what"; fi; }

# --- the fakes ---------------------------------------------------------------
BIN="$TMP/bin"; mkdir -p "$BIN" "$TMP/github/gamma/.git" "$TMP/github/alpha/.git" "$TMP/github/delta/.git" "$TMP/logs"
MAP_REPO="$TMP/github/boss-os"
MAP_FILE=src/shared/boss/business-map.json
mkdir -p "$MAP_REPO/${MAP_FILE%/*}"
git -C "$MAP_REPO" init -q || exit 1
commit_map() {
  git -C "$MAP_REPO" add "$MAP_FILE" &&
  git -C "$MAP_REPO" -c user.name=Test -c user.email=test@example.invalid -c commit.gpgsign=false \
    -c core.hooksPath=/dev/null commit -qm 'Business map fixture' &&
  git -C "$MAP_REPO" update-ref refs/remotes/origin/main HEAD
}
echo '{"businesses":[{"key":"alpha","label":"Alpha","status":"live"}]}' > "$MAP_REPO/$MAP_FILE"
commit_map || exit 1
# The real ai-run runs this fake codex. Every `exec` invocation's argv (minus the prompt, its last
# argument) is logged: each must be `exec -s workspace-write` with network on.
cat > "$BIN/codex" <<'SH'
#!/bin/bash
if [ "$1 $2" = "login status" ]; then
  [ "$(cat "$FAKE_DIR/codex-mode" 2>/dev/null)" = logged-out ] && { echo "Not logged in"; exit 1; }
  echo "Logged in using ChatGPT"; exit 0
fi
args=("$@"); unset 'args[${#args[@]}-1]'
echo "${args[*]}" >> "$FAKE_DIR/codex-args.log"
echo "${AI_RUN_MAX_SECS:-unset} ${AI_RUN_AGY_MAX_SECS:-unset}" >> "$FAKE_DIR/round-engine-caps.log"
# Like the real `codex exec`, echo the prompt into the output first (its templates included).
printf '%s\n' "${!#}" > "$FAKE_DIR/codex-prompt-$(wc -l < "$FAKE_DIR/codex-args.log" | tr -d ' ')"
echo "user"; printf '%s\n' "${!#}"; echo "codex"
case "$(cat "$FAKE_DIR/codex-mode" 2>/dev/null)" in
  sleep) echo "round started; working..."; sleep 300 ;;
  limit) echo "ERROR: You've hit your usage limit. Try again at 3:05 PM."; exit 1 ;;
  silent) echo "I looked around." ;;
  # 26 Oct 2026: delta turned red DURING the round; the round fixed it and names it. It
  # also (wrongly) names peer, whose main is green — another session's repo.
  worked-delta)
    echo "alpha fixed as alpha#7; delta went red mid-round, fixed as delta#161."
    echo "CI-SWEEP-WORKED: alpha"
    echo "CI-SWEEP-WORKED: seq23/delta"
    echo "CI-SWEEP-WORKED: peer"
    echo "CI-SWEEP-COMPLETE: fixed" ;;
  park-beta)
    echo "Both repos worked. alpha#7 is green and merged; checks all pass."
    echo "CI-SWEEP-PARKED: beta — rotate the BETA_API_KEY secret in the repo settings"
    echo "CI-SWEEP-PARKED: zeta — not a repo this round had"
    echo "CI-SWEEP-COMPLETE: fixed" ;;
  *) echo "Worked the red repo; opened a PR; all checks green, merged."; echo "CI-SWEEP-COMPLETE: fixed" ;;
esac
SH
# Claude runs a round only when Codex is out (fallback chain, 6 Nov 2026). Every call is recorded;
# claude-mode: fail (default: exit 1, no sentinel), fixed (finishes the round), limit (Claude's own limit).
# The overnight order (24 Dec 2026) has two Claude seats: West Peek's second, hers last. This fake tells them
# apart by the FAKE token it was handed: West Peek's calls go to claude-wp-calls.log (mode file wp-mode),
# hers to claude-calls.log (mode file claude-mode). The token itself is never written down.
cat > "$BIN/claude" <<'SH'
#!/bin/bash
who=claude mode=claude-mode
case "${CLAUDE_CODE_OAUTH_TOKEN:-}" in *FAKE-sweep-wp-*) who=claude-wp mode=wp-mode ;; esac
echo "$*" >> "$FAKE_DIR/$who-calls.log"
case "$(cat "$FAKE_DIR/$mode" 2>/dev/null)" in
  fixed) cat > /dev/null; echo "Worked the red repo on Claude; PR merged, checks green."; echo "CI-SWEEP-COMPLETE: fixed"; exit 0 ;;
  limit) cat > /dev/null; echo "Claude AI usage limit reached|1762470000"; exit 1 ;;
  *) exit 1 ;;
esac
SH
# Antigravity, faked: ai-run's agy lanes must NEVER reach her real agy (it is on her PATH; credits are hers).
# agy-mode: out (default: `agy usage` shows every group at 0%, so ai-run skips the lane uncalled), fixed (room;
# a call finishes the round). Every call that is not a usage read is recorded with its argv.
cat > "$BIN/agy" <<'SH'
#!/bin/bash
if [ "$1" = usage ]; then
  f=0; [ "$(cat "$FAKE_DIR/agy-mode" 2>/dev/null)" = fixed ] && f=0.6
  printf '{"command":{"data":{"groups":[{"name":"Gemini Models","buckets":[{"window":"weekly","remaining_fraction":%s,"reset_time":"2026-12-09T13:08:57Z"}]},{"name":"Claude and GPT models","buckets":[{"window":"weekly","remaining_fraction":%s,"reset_time":"2026-12-09T17:00:09Z"}]}]}}}\n' "$f" "$f"
  exit 0
fi
printf '%s\n' "${*%%--print=*}" >> "$FAKE_DIR/agy-calls.log"
case "$(cat "$FAKE_DIR/agy-mode" 2>/dev/null)" in
  fixed) echo "Worked the red repo on agy; PR merged, checks green."; echo "CI-SWEEP-COMPLETE: fixed" ;;
  *) echo "error: Individual quota reached." >&2; exit 3 ;;
esac
SH
cat > "$BIN/gh" <<'SH'
#!/bin/bash
echo "$*" >> "$FAKE_DIR/gh-calls.log"
repo=""; for ((i=1;i<=$#;i++)); do [ "${!i}" = "--repo" ] && { j=$((i+1)); repo="${!j##*/}"; }; done
case "$1 $2" in
  "auth status"|"repo view") exit 0 ;;
  "pr list") echo "${GH_SHARE_PER_CALLER:-unset} ${GH_SHARE_UNTIL:-unset}" >> "$FAKE_DIR/gh-share-env.log"
             [ -f "$FAKE_DIR/open-prs" ] && grep -E "^$repo	" "$FAKE_DIR/open-prs"; exit 0 ;;
  "pr checks")
    check_file="$FAKE_DIR/checks-$repo-$3"
    if [ -f "$check_file" ]; then
      state="$(head -1 "$check_file")"
      case "$state" in
        none-once|pending-once)
          sed '1d' "$check_file" > "$check_file.tmp"
          mv "$check_file.tmp" "$check_file"
          if [ "$state" = pending-once ]; then printf 'pending\tValidation\t\n'; exit 8; fi
          exit 0 ;;
      esac
      cat "$check_file"
    fi
    exit 0 ;;
  "pr view")
    case "$*" in
      *mergeCommit*) [ -f "$FAKE_DIR/merged-$repo-$3" ] && echo "sha$3$repo" ;;
      *headRefOid*)  echo "head$3" ;;
    esac; exit 0 ;;
  "run list") printf 'completed\tsuccess\n'; exit 0 ;;
  "workflow run")
    [ -f "$FAKE_DIR/no-dispatch" ] && { echo "HTTP 422: Workflow does not have 'workflow_dispatch' trigger" >&2; exit 1; }
    exit 0 ;;
  *) exit 0 ;;
esac
SH
cat > "$TMP/land" <<'SH'
#!/bin/bash
NAME="$(basename "$PWD")"
case "$NAME" in
  gamma|alpha|delta)  DEPLOY="" ;;
  *) echo "no route"; exit 1 ;;
esac
echo "$PWD land $*" >> "$FAKE_DIR/land-calls.log"
exec "$REAL_LAND" "$@"   # the real lander: with no reads it refuses, which is what every land of the sweep's met
SH
export REAL_LAND="$ROOT/land"
printf '#!/bin/bash\nexit 0\n' > "$BIN/security"
# The probe replays a sequence, one entry per call; the last entry repeats.
cat > "$TMP/probe.sh" <<'SH'
#!/bin/bash
n="$(cat "$FAKE_DIR/probe-n" 2>/dev/null || echo 0)"
if [ "${CI_SWEEP_PROBE_PURPOSE:-}" = worked ]; then
  # A probe taken between a round and its PR pass reads main AS IT IS NOW: the
  # probe-now override when the scenario sets one, else the last state the sequence
  # reported. It never consumes a sequence entry.
  echo "${CI_SWEEP_ONLY_REPOS:-*}" >> "$FAKE_DIR/worked-probes.log"
  mode="$(cat "$FAKE_DIR/probe-now" 2>/dev/null)"
  [ -z "$mode" ] && mode="$(sed -n "${n}p" "$FAKE_DIR/probe-seq")"
  [ -z "$mode" ] && mode="$(tail -1 "$FAKE_DIR/probe-seq")"
  CI_SWEEP_PROBE_PURPOSE="" FAKE_PROBE_MODE="$mode" "$0" | if [ -n "${CI_SWEEP_ONLY_REPOS:-}" ]; then
    awk -F'\t' -v only=" $CI_SWEEP_ONLY_REPOS " 'index(only, " " $2 " ")'; else cat; fi
  exit "${PIPESTATUS[0]}"
fi
# A person lands the PRs named in hand-land ("<repo> <num>" a line) between the first pass and the next probe.
if [ -z "${FAKE_PROBE_MODE:-}" ] && [ "$n" -ge 1 ] && [ -f "$FAKE_DIR/hand-land" ]; then
  while read -r repo num; do
    : > "$FAKE_DIR/merged-$repo-$num"; grep -vE "^$repo	$num	" "$FAKE_DIR/open-prs" > "$FAKE_DIR/open-prs.t"; mv "$FAKE_DIR/open-prs.t" "$FAKE_DIR/open-prs"
  done < "$FAKE_DIR/hand-land"; rm -f "$FAKE_DIR/hand-land"
fi
if [ -n "${FAKE_PROBE_MODE:-}" ]; then mode="$FAKE_PROBE_MODE"; else
echo $((n + 1)) > "$FAKE_DIR/probe-n"
mode="$(sed -n "$((n + 1))p" "$FAKE_DIR/probe-seq")"; [ -z "$mode" ] && mode="$(tail -1 "$FAKE_DIR/probe-seq")"
fi
G() { printf 'GREEN\t%s\tbuild\t%s|build|success|-\tok\n' "$1" "$1"; }
R() { printf 'RED\t%s\tbuild\t%s|build|failure|%s\tfailed\n' "$1" "$1" "$2"; }
# RI <repo> <sig> <run id>: a red lane as the real probe reports it, naming its run.
RI() { printf 'RED\t%s\tbuild\t%s|build|failure|%s\trun #%s concluded failure\n' "$1" "$1" "$2" "$3"; }
case "$mode" in
  green)   G alpha; G beta; exit 0 ;;
  late-d)  R alpha test; G beta; G delta; G peer; exit 1 ;;
  now-d)   R alpha test; G beta; R delta unit; G peer; exit 1 ;;
  green-d) G alpha; G beta; G delta; G peer; exit 0 ;;
  ru-a*)   RI alpha test "${mode#ru-a}"; G beta; exit 1 ;;
  red-ab)  R alpha test; R beta lint; exit 1 ;;
  red-cap) R alpha test; R beta lint; printf 'RED\tgamma\tsecurity: dependabot\tgamma|security|dependabot|critical\t1 critical alert\n'; exit 1 ;;
  red-a2b) R alpha test2; R beta lint; exit 1 ;;
  red-b)   G alpha; R beta lint; exit 1 ;;
  red-a*)  R alpha "${mode#red-}"; G beta; exit 1 ;;
  red-g)   R gamma unit; G alpha; exit 1 ;;
  green-g) G gamma; G alpha; exit 0 ;;
  slow)    exec sleep 120 ;;
  pending) printf 'PENDING\talpha\tplaywright\talpha|playwright|PENDING\trun #1 is in_progress\n'; exit 2 ;;
esac
SH
cat > "$TMP/audit.sh" <<'SH'
#!/bin/bash
: > "$FAKE_DIR/audit-called"
echo "$CI_SWEEP_AUDIT_REPOS" > "$FAKE_DIR/audit-repos"
case "$(cat "$FAKE_DIR/audit-mode")" in
  fatal)         echo "  ✗ FATAL alpha#7 (a fix) — a command's failure is being swallowed"; echo "TEMP FIXES DETECTED"; exit 1 ;;
  fatal-foreign) echo "  ✗ FATAL alpha#8 (a day session's, merged) — an exception handler's entire body is \`pass\`"; echo "TEMP FIXES DETECTED"; exit 1 ;;
  fatal-outside) echo "  ✗ FATAL zeta#9 (someone else's) — a command's failure is being swallowed"; echo "TEMP FIXES DETECTED"; exit 1 ;;
  suspect)       echo "  ? SUSPECT alpha#7 (a fix) — a broad except was added with no comment"; exit 3 ;;
  *)             echo "  ✓ alpha#7 — no weakening pattern"; echo "No weakening patterns found."; exit 0 ;;
esac
SH
chmod +x "$BIN"/* "$TMP/probe.sh" "$TMP/audit.sh" "$TMP/land"
# The prompt carries its sentinel and park templates INDENTED, as ci-sweep-prompt.md does; the fake
# codex echoes it, so a loose grep would read the template as the round's own line.
printf 'trivial prompt\n\n    CI-SWEEP-PARKED: <repo> — <the one decision>\n    CI-SWEEP-COMPLETE: fixed\n' > "$TMP/prompt.md"
export FAKE_DIR="$TMP"
LOGS="$TMP/logs"; LEDGER="$LOGS/state/outcomes.tsv"; CARRY="$LOGS/state/carryover-next.md"

# setup <probe-seq...> — fresh fakes for one scenario
setup() {
  printf '%s\n' "$@" > "$TMP/probe-seq"; rm -f "$TMP/probe-n" "$TMP"/merged-* "$TMP"/checks-* "$TMP/audit-called" "$TMP/hand-land" "$TMP/no-dispatch" "$TMP/probe-now" "$TMP/audit-repos"
  : > "$TMP/open-prs"; : > "$TMP/worked-probes.log"; : > "$TMP/gh-calls.log"; : > "$TMP/codex-args.log"; : > "$TMP/claude-calls.log"; : > "$TMP/claude-wp-calls.log"; : > "$TMP/land-calls.log"; : > "$TMP/ai-run.log"; : > "$TMP/agy-calls.log"; : > "$TMP/round-engine-caps.log"; : > "$TMP/gh-share-env.log"
  echo clean > "$TMP/audit-mode"; echo fixed > "$TMP/codex-mode"; echo fail > "$TMP/claude-mode"; echo fail > "$TMP/wp-mode"; echo out > "$TMP/agy-mode"
}
# ai-run's Claude lane runs only on a plan token (ai-run THE SEAT, 9 Dec 2026); the real sweep's comes from the vault,
# which the test has none of, so the sweep's caller carries a fake one. West Peek's seat (second in the overnight
# order) gets a fake token too, and its vault points nowhere, so this test never reads the real one.
sweep() { # sweep <run-id> [ENV=VAL ...]
  local id="$1"; shift
  env PATH="$BIN:$PATH" CI_SWEEP_LOG_DIR="$LOGS" CI_SWEEP_PROMPT="$TMP/prompt.md" \
      CI_SWEEP_PROBE_BIN="$TMP/probe.sh" CI_SWEEP_AUDIT_BIN="$TMP/audit.sh" \
      CI_SWEEP_NOTIFY_BIN="$ROOT/ci-sweep-notify.sh" CI_SWEEP_NOTIFY_DRY=1 \
      CI_SWEEP_AI_RUN_BIN="$ROOT/ai-run" AI_RUN_LOG="$TMP/ai-run.log" AI_RUN_VAULT_REPO="$TMP/no-boss-os" \
      CLAUDE_CODE_OAUTH_TOKEN="sk-ant-oat01-FAKE-sweep-test-only-5c1e9b" \
      WP_CLAUDE_CODE_OAUTH_TOKEN="sk-ant-oat01-FAKE-sweep-wp-test-only-8a2d" AI_RUN_WP_VAULT_REPO="$TMP/no-west-peek" AI_RUN_CLAUDE_USAGE_FILE="$TMP/no-usage" \
      AI_RUN_AGY_BIN="$BIN/agy" AI_RUN_AGY_USAGE_SECS=5 \
      CI_SWEEP_LAND_BIN="$TMP/land" CI_SWEEP_POLL_SECS=1 \
      CI_SWEEP_GITHUB_DIR="$TMP/github" CI_SWEEP_RUN_ID="$id" CI_SWEEP_REPAIR_LANE_LIMIT=999 \
      "$@" "$SWEEP" >"$TMP/$id.out" 2>&1
}
waits() { grep -qE "^$2	$3	https://github.com/seq23/$2/pull/$3	" "$LOGS/$1.d/waiting-hand-read.tsv" 2>/dev/null; }   # run repo num: listed for the hand read
no_merge() { [ ! -s "$TMP/land-calls.log" ] && ! grep -q '^pr merge' "$TMP/gh-calls.log"; }
last_verdict() { awk -F'\t' 'END{print $3}' "$LEDGER" 2>/dev/null; }
last_line() { tail -1 "$LOGS/$1.log"; }
rounds() { grep -c . "$TMP/codex-args.log"; }
every_round_is_codex() { [ "$(rounds)" -gt 0 ] && ! grep -v -- '^exec -s workspace-write .*network_access=true' "$TMP/codex-args.log" | grep -q . && [ ! -s "$TMP/claude-calls.log" ] && [ ! -s "$TMP/claude-wp-calls.log" ] && [ ! -s "$TMP/agy-calls.log" ]; }
no_retry_anywhere() { ! grep -qiE 'RETRY:|next attempt is|ESCALATING' "$LOGS/$1.log"; }

# =============================================================================
echo "=== 1. GREEN: no rounds, one banner, no issue, no retry ==="
setup green
sweep run-green; rc=$?
check "green run exits 0 (rc=$rc)" [ "$rc" -eq 0 ]
check "the ledger records MAIN-GREEN" [ "$(last_verdict)" = "MAIN-GREEN" ]
check "the LAST line is the verdict plus the summary: $(last_line run-green)" grep -q '^CI-SWEEP-COMPLETE: MAIN-GREEN — green (2): alpha, beta' <<<"$(last_line run-green)"
check "a banner is sent even when green" grep -q '^\[notify:dry\] banner: "CI sweep: every main is green"' "$LOGS/run-green.log"
absent "a green run files no issue" grep -q 'notify:dry\] issue' "$LOGS/run-green.log"
check "no round was run" [ "$(rounds)" -eq 0 ]
check "no carryover is left" [ ! -f "$CARRY" ]
check "the log names tomorrow's 22:00 night pass, nothing more today" grep -q 'next run: 22:00 CT tomorrow night (launchd com.seq.whats-broken-night). Nothing else runs today.' "$LOGS/run-green.log"
check "nothing schedules a retry" no_retry_anywhere run-green

echo "=== scheduled repair investigates a failure once ==="
setup red-a1
sweep run-new-failure CI_SWEEP_NEW_FAILURES_ONLY=1
check "new failure reaches Codex only once" [ "$(rounds)" -eq 1 ]
check "round 1 already supplies the exact red lane" grep -qE $'^RED\talpha\tbuild' "$TMP/codex-prompt-1"
setup red-a1
sweep run-seen-failure CI_SWEEP_NEW_FAILURES_ONLY=1
check "unchanged failure stays visible without a Codex call" eval '[ "$(rounds)" -eq 0 ] && grep -q "Previously investigated failures" "$LOGS/run-seen-failure.log"'

echo "=== routine cap keeps the full fleet visible and prioritises urgent repair lanes ==="
cap_logs="$LOGS"; LOGS="$TMP/cap-logs"; mkdir -p "$LOGS"
setup red-cap
sweep run-lane-cap CI_SWEEP_REPAIR_LANE_LIMIT=2 CI_SWEEP_NEW_FAILURES_ONLY=1
check "one worker is assigned two lanes, and no extra repair round starts" [ "$(rounds)" -eq 1 ]
check "urgent security lane takes the first slot" grep -qE $'^RED\tgamma\tsecurity: dependabot' "$TMP/codex-prompt-1"
check "only two lanes are assigned" [ "$(wc -l < "$LOGS/run-lane-cap.d/repair-lanes-spent.tsv" | tr -d ' ')" -eq 2 ]
absent "the deferred lane was not given to the model" grep -qE $'^RED\tbeta\tbuild' "$TMP/codex-prompt-1"
check "all three red lanes survive the final scan and summary" grep -qE $'^RED\tbeta\tbuild' "$LOGS/run-lane-cap.d/probe-1.tsv"
check "the deferred red lane is not called green" grep -q 'MAIN-RED-UNFINISHED' "$LOGS/run-lane-cap.log"
check "the explicitly exhausted lane budget is reported" grep -q 'Routine repair budget (2/2 lane assignment(s)) exhausted' "$LOGS/run-lane-cap.log"
absent "the deferred beta signature is not falsely marked investigated" grep -q '^beta' "$LOGS/state/investigated-failures.tsv"
LOGS="$cap_logs"

echo "=== the wrapper waits for PR checks and sends a new failure to one repair round ==="
daily_logs="$LOGS"
LOGS="$TMP/async-logs"
mkdir -p "$LOGS"
setup red-a2
printf 'alpha\t11\tfix/check\tFix alpha check\n' > "$TMP/open-prs"
printf 'none-once\npending-once\nfail\tValidation\thttps://github.com/seq23/alpha/actions/runs/12/job/13\n' > "$TMP/checks-alpha-11"
sweep run-async-pr CI_SWEEP_NEW_FAILURES_ONLY=1
check "PR failure earns a follow-up even though main's failure did not change" [ "$(rounds)" -eq 2 ]
check "the follow-up receives the failed check and its link" grep -Fq 'fail Validation https://github.com/seq23/alpha/actions/runs/12/job/13' "$TMP/codex-prompt-2"
check "the wrapper waited for check registration and then for pending to finish" test "$(grep -c '^pr checks 11 ' "$TMP/gh-calls.log")" -ge 4
absent "the failing PR is kept out of the hand read list" waits run-async-pr alpha 11
LOGS="$daily_logs"

# =============================================================================
echo "=== 2. a PARKED repo does not end the run; the others are fixed and listed ==="
setup red-ab red-a2b red-b
echo park-beta > "$TMP/codex-mode"
printf 'alpha\t7\tfix/a\tFix alpha\nalpha\t9\tfix/a2\tClaims green\nbeta\t8\tfix/b\tHalf of beta\n' > "$TMP/open-prs"
echo pass > "$TMP/checks-alpha-7"; printf 'pass\nfail\n' > "$TMP/checks-alpha-9"; echo pass > "$TMP/checks-beta-8"
echo "alpha 7" > "$TMP/hand-land"
sweep run-park; rc=$?
check "ends MAIN-RED-BLOCKED once only parked repos are red (rc=$rc)" [ "$(last_verdict)" = "MAIN-RED-BLOCKED" ]
check "beta was parked with its reason" grep -q 'PARKED beta on her decision: rotate the BETA_API_KEY' "$LOGS/run-park.log"
check "a park for a repo the round did not have is ignored" grep -q 'ignoring CI-SWEEP-PARKED for zeta' "$LOGS/run-park.log"
check "the run CONTINUED: round 2 ran after the park" [ "$(rounds)" -eq 2 ]
check "round 2's brief lists beta as PARKED, not to be worked" grep -q 'PARKED — do NOT work' "$LOGS/run-park.d/carryover-2.md"
work_block() { awk '/^## Current assigned lanes/{f=1; next} f && /^```$/ { if (++delimiters == 2) exit; next } f' "$TMP/codex-prompt-2"; }
check "round 2's work list holds alpha" grep -qE $'^RED\talpha' <(work_block)
absent "…and not beta's lanes" grep -qE $'^RED\tbeta' <(work_block)
check "alpha#7 (checks green, read by the sweep) is listed as waiting for the hand read" grep -q 'alpha#7: checks green (gh pr checks) — waiting for the hand read' "$LOGS/run-park.log"
check "…and the sweep starts no land and merges nothing" no_merge
check "…after the sweep read its checks itself" grep -q '^pr checks 7 --repo seq23/alpha' "$TMP/gh-calls.log"
absent "alpha#9 is NOT listed: the agent said green, gh pr checks says fail" grep -q 'alpha#9: checks green' "$LOGS/run-park.log"
check "…and the log says why" grep -q 'alpha#9: checks are red (read with gh pr checks)' "$LOGS/run-park.log"
absent "beta#8 is NOT listed: its repo is parked" grep -q 'beta#8: checks green' "$LOGS/run-park.log"
check "a land a person made meanwhile is read back from GitHub" grep -q 'alpha#7: landed by hand as sha7alpha' "$LOGS/run-park.log"
absent "…and alpha#7 is no longer listed as waiting" waits run-park alpha 7
check "summary: fixed alpha with its PR number" grep -q 'fixed this run: alpha (#7)' <<<"$(last_line run-park)"
check "summary: parked beta with the decision needed" grep -q 'parked on her decision: beta — rotate the BETA_API_KEY' <<<"$(last_line run-park)"
check "an issue is filed on beta naming the decision" grep -q 'notify:dry\] issue -> seq23/beta' "$LOGS/run-park.log"
check "…titled as parked" grep -q 'title: \[ci-sweep\] beta is parked on your decision' "$LOGS/run-park.log"
absent "no issue is filed on alpha (it is fixed)" grep -q 'notify:dry\] issue -> seq23/alpha' "$LOGS/run-park.log"
check "every round was codex exec -s workspace-write with network, and claude never ran" every_round_is_codex
# ai-run's own cap ends inside the round's (10 Dec 2026): both at 60 min, the round was killed the moment agy hit its
# cap and no stop was ever written. Round 1's cap is 60 min, so ai-run's must be 58 (3480 s), for Claude and agy alike.
# The sweep's GitHub share (10 Dec 2026): ~/bin/gh held its process group to 500 requests an hour and one probe
# needs ~700, so the probe waited 38 minutes at a time. Its gh calls carry the night share, and a deadline 10
# minutes before the ceiling past which no rate wait is slept.
read -r share until_ts < <(head -1 "$TMP/gh-share-env.log")
check "the sweep's gh calls carry the night share (GH_SHARE_PER_CALLER=$share >= 1500)" [ "${share:-0}" -ge 1500 ] 2>/dev/null
check "…and a deadline inside the run's ceiling (GH_SHARE_UNTIL=$until_ts)" \
  [ "${until_ts:-0}" -gt "$(date +%s)" ] 2>/dev/null && [ "$until_ts" -lt $(( $(date +%s) + 240 * 60 )) ]
check "ai-run is capped 2 minutes inside the round's cap, Claude and agy alike ($(head -1 "$TMP/round-engine-caps.log"))" \
  [ "$(head -1 "$TMP/round-engine-caps.log")" = "3480 3480" ]
check "round 2 is a fresh run briefed that it starts fresh" grep -q 'You start fresh: this brief is the record' "$LOGS/run-park.d/carryover-2.md"
check "the next run's carryover names the parked repo" grep -q 'beta: rotate the BETA_API_KEY' "$CARRY"
check "nothing schedules a retry" no_retry_anywhere run-park
absent "nothing was ever closed" grep -q '^pr close' "$TMP/gh-calls.log"

echo "=== 2b. a green PR in a repo land has no route for is left open for her, never gh pr merge ==="
rm -f "$CARRY" "$LOGS/state/unfinished-prs.tsv"; setup red-b green
rm -f "$TMP/codex-mode"; printf 'beta\t8\tfix/b\tFix beta\n' > "$TMP/open-prs"; echo pass > "$TMP/checks-beta-8"
sweep run-noroute
absent "beta#8 is never merged with gh pr merge (it would skip land's review gates)" grep -q '^pr merge' "$TMP/gh-calls.log"
absent "…nor with land (no route)" grep -q 'beta land' "$TMP/land-calls.log"
check "…the log says it was left open for her" grep -q 'beta#8: checks green, and land has no route for beta — left open for her, NOT merged' "$LOGS/run-noroute.log"
check "…and it is listed for the morning list" grep -qE $'^beta\t8\thttps://github.com/seq23/beta/pull/8$' "$LOGS/run-noroute.d/left-no-land-route.tsv"

# =============================================================================
echo "=== 3. STUCK only after TWO CONSECUTIVE rounds without progress ==="
setup red-a1
sweep run-stuck; rc=$?
check "an unchanging red lane is STUCK (rc=$rc)" [ "$(last_verdict)" = "MAIN-RED-STUCK" ]
check "…after exactly 2 rounds" [ "$(rounds)" -eq 2 ]
check "an issue is filed on the stuck repo" grep -q 'title: \[ci-sweep\] alpha is stuck red' "$LOGS/run-stuck.log"
check "summary names alpha as stuck" grep -q 'stuck: alpha — build RED' <<<"$(last_line run-stuck)"
setup red-a1 red-a2 red-a2 red-a3 red-a3 red-a3
sweep run-stuck2
check "progress in between resets the count: 5 rounds (p, -, p, -, -)" [ "$(rounds)" -eq 5 ]
check "…then STUCK" [ "$(last_verdict)" = "MAIN-RED-STUCK" ]
check "the progress ledger reads progress,none,progress,none,none" [ "$(cut -f2 "$LOGS/run-stuck2.d/progress.tsv" | tr '\n' ,)" = "progress,none,progress,none,none," ]

# =============================================================================
echo "=== 4. rounds are NOT capped at 2 while each makes progress ==="
setup red-a1 red-a2 red-a3 red-a4 green
sweep run-progress; rc=$?
check "a new failure signature each round keeps it going to green (rc=$rc)" [ "$(last_verdict)" = "MAIN-GREEN" ]
check "…in 4 rounds" [ "$(rounds)" -eq 4 ]
check "summary calls alpha fixed" grep -q 'fixed this run: alpha' <<<"$(last_line run-progress)"

# =============================================================================
echo "=== 5. a green fix PR WAITS for the hand read: no land is started, and every reader is told (seq-bin 304) ==="
rm -f "$CARRY" "$LOGS/state/unfinished-prs.tsv"; setup red-g
printf 'gamma\t5\tfix/g\tFix gamma\n' > "$TMP/open-prs"; echo pass > "$TMP/checks-gamma-5"
sweep run-wait; rc=$?
check "the PR is in the list the 06:25 list reads" waits run-wait gamma 5
check "…no land is started and nothing is merged" no_merge
absent "…and no log line says it was landed or that land refused it" grep -qE 'LANDED|land refused|landing with' "$LOGS/run-wait.log"
check "main is red until a person lands it: never green (rc=$rc, $(last_verdict))" eval '[ "$rc" -ne 0 ] && [ "$(last_verdict)" != MAIN-GREEN ]'
check "the summary names it" grep -q 'green and waiting for the hand read: gamma#5' <<<"$(last_line run-wait)"
check "round 2 is told to leave it alone" eval 'grep -A3 "WAITING for the hand read — do NOT re-work" "$LOGS/run-wait.d/carryover-2.md" | grep -c "gamma#5: Fix gamma" >/dev/null'
check "it is carried to the next run" grep -q $'^gamma\t5\t' "$LOGS/state/unfinished-prs.tsv"
rm -f "$CARRY" "$LOGS/state/unfinished-prs.tsv"; setup red-g green-g
printf 'gamma\t5\tfix/g\tFix gamma\n' > "$TMP/open-prs"; echo pass > "$TMP/checks-gamma-5"; echo "gamma 5" > "$TMP/hand-land"
sweep run-land; rc=$?
check "landed by hand meanwhile and main green: MAIN-GREEN (rc=$rc)" [ "$(last_verdict)" = "MAIN-GREEN" ]
check "summary: fixed gamma (#5)" grep -q 'fixed this run: gamma (#5)' <<<"$(last_line run-land)"
check "…and nothing is left waiting" eval '[ -f "$LOGS/run-land.d/waiting-hand-read.tsv" ] && [ ! -s "$LOGS/run-land.d/waiting-hand-read.tsv" ]'

# =============================================================================
echo "=== 6. SUSPECT and failing checks are never listed ==="
setup red-a1 green
echo suspect > "$TMP/audit-mode"
printf 'alpha\t7\tfix/a\tFix alpha\n' > "$TMP/open-prs"; echo pass > "$TMP/checks-alpha-7"
sweep run-suspect
absent "a PR the audit named SUSPECT is not listed as waiting" waits run-suspect alpha 7
check "…and the log says so" grep -q 'alpha#7: the audit named it SUSPECT' "$LOGS/run-suspect.log"

# =============================================================================
echo "=== 7. TEMPFIX rejects the PR — never merges, never closes — and ends the run ==="
setup red-ab
echo fatal > "$TMP/audit-mode"
printf 'alpha\t7\tfix/a\tFix alpha\n' > "$TMP/open-prs"; echo pass > "$TMP/checks-alpha-7"
sweep run-tempfix
check "verdict is MAIN-RED-TEMPFIX" [ "$(last_verdict)" = "MAIN-RED-TEMPFIX" ]
check "…and it names only the repo with the rejected PR, never every red repo (9 Dec: all 16)" grep -q 'weakened a test or a check in \[alpha\] ' "$LOGS/run-tempfix.log"
check "a REJECTED note went on the PR" grep -q '^pr comment 7 --repo seq23/alpha' "$TMP/gh-calls.log"
absent "the sweep never merged or closed anything" grep -qE '^pr (merge|close)' "$TMP/gh-calls.log"
check "the next run is told what was rejected" grep -q 'alpha#7' "$CARRY"
check "a run-level issue is filed on alpha" grep -q 'notify:dry\] issue -> seq23/alpha' "$LOGS/run-tempfix.log"
check "nothing schedules a retry" no_retry_anywhere run-tempfix
setup red-a1
echo fatal-outside > "$TMP/audit-mode"
sweep run-tempfix-outside
check "a FATAL outside the run's repos is not the sweep's to reject" grep -q 'not rejecting zeta#9: outside this run' "$LOGS/run-tempfix-outside.log"
absent "…so no note went on that PR" grep -q '^pr comment 9' "$TMP/gh-calls.log"
check "…and it does not end the run (it is not this run's PR)" [ "$(last_verdict)" != "MAIN-RED-TEMPFIX" ]

echo "=== 7b. a weakening in a PR this run did NOT open (a day session's) never ends the run: carried red + an issue ==="
setup red-a1
echo fatal-foreign > "$TMP/audit-mode"
printf 'alpha\t7\tfix/a\tFix alpha\n' > "$TMP/open-prs"; echo pass > "$TMP/checks-alpha-7"
sweep run-foreign
check "the run is not ended on it: no MAIN-RED-TEMPFIX (got $(last_verdict))" [ "$(last_verdict)" != "MAIN-RED-TEMPFIX" ]
check "…it says the run did not open alpha#8" grep -q 'not rejecting alpha#8: this run did not open it' "$LOGS/run-foreign.log"
absent "…no REJECTED note on the day session's PR" grep -q '^pr comment 8' "$TMP/gh-calls.log"
check "…this run's own green PR alpha#7 is still listed" waits run-foreign alpha 7
check "…the next run gets it as a RED item" grep -q 'alpha#8: an exception handler' "$CARRY"
check "…and an issue is filed on alpha naming it" grep -q 'notify:dry\] title: \[ci-sweep\] alpha: a pull request weakened a check' "$LOGS/run-foreign.log"

# =============================================================================
echo "=== 8. SLEEP IS NOT A HANG: a heartbeat gap is INTERRUPTED and parks its PR ==="
setup red-a1
echo sleep > "$TMP/codex-mode"
printf 'alpha\t11\twork/half-done\tHalf a fix\n' > "$TMP/open-prs"; echo pass > "$TMP/checks-alpha-11"
sweep run-sleep CI_SWEEP_TICK_SECS=1 CI_SWEEP_SLEEP_GAP_SECS=3 CI_SWEEP_HARD_KILL_MIN=45 &
SWEEP_PID=$!
for _ in $(seq 1 40); do [ -s "$LOGS/run-sleep.d/sentry-pid" ] && break; sleep 0.5; done
SENTRY="$(cat "$LOGS/run-sleep.d/sentry-pid" 2>/dev/null || echo "")"
if [ -z "$SENTRY" ]; then
  bad "the sentry never announced itself; cannot simulate a sleep"
else
  check "latest.log names the run IN FLIGHT, not the last finished one" [ "$(readlink "$LOGS/latest.log")" = "$LOGS/run-sleep.log" ]
  sleep 2
  kill -STOP "$SENTRY"; sleep 6; kill -CONT "$SENTRY"   # the Mac "sleeps" 6s > 3s gap
  wait "$SWEEP_PID"; rc=$?
  check "the run ends as MAIN-RED-INTERRUPTED (rc=$rc)" [ "$rc" -eq 22 ]
  check "the ledger says INTERRUPTED, not HUNG" [ "$(last_verdict)" = "MAIN-RED-INTERRUPTED" ]
  check "the half round was NOT audited as landed work" [ ! -f "$TMP/audit-called" ]
  check "the PR the cut-off round opened is PARKED" grep -q 'PARKED PR alpha#11' "$LOGS/run-sleep.log"
  absent "…and never merged or closed" grep -qE '^pr (merge|close)' "$TMP/gh-calls.log"
  check "the lock was released" [ ! -d "$LOGS/.lock" ]
  check "a banner still went out" grep -q 'notify:dry\] banner: "CI sweep: interrupted' "$LOGS/run-sleep.log"
  check "nothing schedules a retry" no_retry_anywhere run-sleep
fi

# =============================================================================
# 8a (resume on wake) retired 4 Dec 2026 with com.seq.ci-sweep-resume: an interrupted run is the next night's carryover.

# =============================================================================
echo "=== 9. a stall with NO gap is HUNG, on awake time ==="
setup red-a1
echo sleep > "$TMP/codex-mode"
sweep run-hang CI_SWEEP_TICK_SECS=1 CI_SWEEP_HARD_KILL_MIN=1 CI_SWEEP_PROBE_RESERVE_SECS=0; rc=$?
check "the run ends as MAIN-RED-HUNG (rc=$rc)" [ "$rc" -eq 21 ]
check "no sleep gap was recorded" [ ! -f "$LOGS/run-hang.d/interrupted" ]
check "the ceiling was counted in ticks" grep -q 'ticks of 1s awake' "$LOGS/run-hang.d/hung"

echo "=== 9b. a probe still reading GitHub near the ceiling is stopped by name: MAIN-UNKNOWN, never HUNG (6-8 Dec) ==="
setup slow
sweep run-slowprobe CI_SWEEP_TICK_SECS=1 CI_SWEEP_HARD_KILL_MIN=1 CI_SWEEP_PROBE_RESERVE_SECS=55; rc=$?
check "the run writes its own verdict MAIN-UNKNOWN (rc=$rc, verdict $(last_verdict))" [ "$(last_verdict)" = "MAIN-UNKNOWN" ]
check "…naming the probe it stopped" grep -q 'NAMED STOP \[PROBE_TIMEOUT\]' "$LOGS/run-slowprobe.log"
absent "…and the sentry never had to kill it" test -f "$LOGS/run-slowprobe.d/hung"

# =============================================================================
echo "=== 10. a precondition stop is MAIN-UNKNOWN, with a banner and an issue ==="
setup green
mkdir -p "$TMP/nogh"; printf '#!/bin/bash\n[ "$1 $2" = "auth status" ] && exit 1; exit 0\n' > "$TMP/nogh/gh"; chmod +x "$TMP/nogh/gh"
sweep run-noauth PATH="$TMP/nogh:$BIN:$PATH"
check "gh unauthenticated is MAIN-UNKNOWN" [ "$(last_verdict)" = "MAIN-UNKNOWN" ]
check "…and it is filed, not silent" grep -q 'notify:dry\] issue -> seq23/west-peek-os' "$LOGS/run-noauth.log"

# =============================================================================
echo "=== 11. a run still in flight is PENDING, not red: banner, no issue ==="
setup pending
sweep run-pending CI_SWEEP_VERIFY_CAP_MIN=0; rc=$?
check "a pending run exits 2 (rc=$rc)" [ "$rc" -eq 2 ]
check "the verdict is MAIN-PENDING" [ "$(last_verdict)" = "MAIN-PENDING" ]
check "a banner went out" grep -q 'notify:dry\] banner' "$LOGS/run-pending.log"
absent "nothing is filed for a run in flight" grep -q 'notify:dry\] issue' "$LOGS/run-pending.log"

# =============================================================================
echo "=== 12. the dry run prints the plan and dispatches nothing ==="
setup red-ab
out="$(env PATH="$BIN:$PATH" CI_SWEEP_DRY_RUN=1 CI_SWEEP_LOG_DIR="$LOGS" CI_SWEEP_PROBE_BIN="$TMP/probe.sh" \
        CI_SWEEP_AI_RUN_BIN="$ROOT/ai-run" CI_SWEEP_LAND_BIN="$TMP/land" CI_SWEEP_GITHUB_DIR="$TMP/github" "$SWEEP" 2>&1)"; rc=$?
check "dry run exits 0 (rc=$rc)" [ "$rc" -eq 0 ]
check "it names the schedule and the model" grep -q 'nightly 22:00 CT through whats-broken night.*never retries itself' <<<"$out"
check "…the engine (her model plan, routine), its lanes read from chains.json" grep -qE 'engine: every round runs ai-run --role worker --routine --overnight-build, whose lanes come from boss-os chains.json: kind 2: codex wp-claude/[^ ]+ agy:' <<<"$out"
check "…and the repos round 1 would dispatch to, and whether land can land them" grep -q 'beta — build — land route: none' <<<"$out"
check "no round was run" [ "$(rounds)" -eq 0 ]
check "no lock was taken" [ ! -d "$LOGS/.lock" ]

# =============================================================================
# 13 (4 Dec 2026): the retry slot is retired; a non-green run names tomorrow night's pass, never a retry tonight.
echo "=== 13. a non-green run names tomorrow's 22:00 night pass, never a retry ==="
setup green
rm -f "$LEDGER"
sweep run-retry1 PATH="$TMP/nogh:$BIN:$PATH"
check "still MAIN-UNKNOWN (gh unauthenticated)" [ "$(last_verdict)" = "MAIN-UNKNOWN" ]
check "the log names tomorrow night's pass and no retry tonight" \
  grep -q "next run: 22:00 CT tomorrow night (launchd com.seq.whats-broken-night), briefed with this run's carryover; nothing retries tonight." \
  "$LOGS/run-retry1.log"
rm -f "$LEDGER"


# =============================================================================
# 15-19 (26 Sep 2026): DONE is a checked condition. A merged fix whose lane has not
# re-run is not green; a green fix PR nobody merged is not done; a killed run still
# leaves its ledger row; and the next run resumes what this one left.
UNV="$LOGS/state/fixed-unverified.tsv"; UPR="$LOGS/state/unfinished-prs.tsv"
rm -f "$UNV" "$UPR"
echo "=== 15. a merged fix whose lane has not re-run is FIXED-UNVERIFIED: dispatched, then proven ==="
setup ru-a100 ru-a100 green
printf 'alpha\t7\tfix/a\tFix alpha\n' > "$TMP/open-prs"; echo pass > "$TMP/checks-alpha-7"; echo "alpha 7" > "$TMP/hand-land"
sweep run-unv-dispatch; rc=$?
check "the lane was named FIXED-UNVERIFIED after the merge" grep -q 'lane(s) FIXED-UNVERIFIED' "$LOGS/run-unv-dispatch.log"
check "…and dispatched on main with gh workflow run" grep -q '^workflow run build --repo seq23/alpha --ref main' "$TMP/gh-calls.log"
check "…not re-worked: exactly one round" [ "$(rounds)" -eq 1 ]
check "green only once the lane's new run is green (rc=$rc)" [ "$(last_verdict)" = "MAIN-GREEN" ]

echo "=== 16. a FIXED-UNVERIFIED lane that cannot be dispatched ends MAIN-RED-UNFINISHED, never green ==="
setup ru-a100
printf 'alpha\t7\tfix/a\tFix alpha\n' > "$TMP/open-prs"; echo pass > "$TMP/checks-alpha-7"; : > "$TMP/no-dispatch"; echo "alpha 7" > "$TMP/hand-land"
sweep run-unv-stop; rc=$?
check "verdict is MAIN-RED-UNFINISHED (rc=$rc)" [ "$(last_verdict)" = "MAIN-RED-UNFINISHED" ]
check "…after one round: the fixed lane is not re-worked" [ "$(rounds)" -eq 1 ]
check "the log says why it was not dispatched" grep -q 'alpha / build: cannot be dispatched' "$LOGS/run-unv-stop.log"
check "the lane is carried to the next run with its failing run id" grep -qx $'alpha\tbuild\t100\t.*' "$UNV"
check "the carryover holds the exact unfinished list" grep -q '^## UNFINISHED — resume from here' "$CARRY"
check "…naming the lane" grep -q '  - alpha / build: fix #7 merged after round 1' "$CARRY"
check "an issue names it as fixed-but-unverified" grep -q 'title: \[ci-sweep\] alpha: fix merged, lane not yet re-run on main' "$LOGS/run-unv-stop.log"
check "the summary says fixed-unverified, not fixed" grep -q 'fixed-unverified (red on main until the lane re-runs): alpha' <<<"$(last_line run-unv-stop)"
setup ru-a100
sweep run-unv-carried
check "the next run reads the carried lane: no round is spent re-working it" [ "$(rounds)" -eq 0 ]
check "…and it is still not green" [ "$(last_verdict)" = "MAIN-RED-UNFINISHED" ]
setup ru-a101 green
sweep run-unv-reran
check "a lane that re-ran and failed (new run id) is plainly red and worked" [ "$(rounds)" -eq 1 ]
check "…and the carried entry lapsed once it was green" [ ! -f "$UNV" ]

echo "=== 17. a green fix PR nobody landed is NOT done: MAIN-RED-UNFINISHED, resumed next run ==="
setup red-a1 green
printf 'alpha\t7\tfix/a\tFix alpha\n' > "$TMP/open-prs"; echo pass > "$TMP/checks-alpha-7"
sweep run-open-pr; rc=$?
check "every lane green + an open green fix PR is MAIN-RED-UNFINISHED, not MAIN-GREEN (rc=$rc)" [ "$(last_verdict)" = "MAIN-RED-UNFINISHED" ]
check "…and the verdict says what it waits for" grep -q 'verdict: MAIN-RED-UNFINISHED.*a green one waits for the hand read' "$LOGS/run-open-pr.log"
check "its checks were read once more before ending, no land started" eval 'waits run-open-pr alpha 7 && [ "$(grep -c "alpha#7: checks green" "$LOGS/run-open-pr.log")" -eq 2 ] && no_merge'
check "the open PR is carried to the next run" grep -q $'^alpha\t7\t' "$UPR"
check "…and named in the carryover" grep -q '  - alpha#7 (fix/a)' "$CARRY"
setup green
printf 'alpha\t7\tfix/a\tFix alpha\n' > "$TMP/open-prs"; echo pass > "$TMP/checks-alpha-7"; echo "alpha 7" > "$TMP/hand-land"
sweep run-open-pr-resume; rc=$?
check "the next run resumes the carried PR" grep -q 'resuming 1 fix PR(s) the previous run left open: alpha#7' "$LOGS/run-open-pr-resume.log"
check "…lists it again for the hand read" grep -q 'alpha#7: checks green (gh pr checks) — waiting for the hand read' "$LOGS/run-open-pr-resume.log"
check "…and only once a person landed it is green (rc=$rc)" [ "$(last_verdict)" = "MAIN-GREEN" ]
check "nothing is carried after a green run" [ ! -f "$UPR" ]

echo "=== 18. a supervisor killed from outside still writes its ledger row and ends every child ==="
setup red-a1
echo sleep > "$TMP/codex-mode"
sweep run-killed CI_SWEEP_TICK_SECS=1 &
KPID=$!
for _ in $(seq 1 40); do [ -s "$LOGS/run-killed.d/sentry-pid" ] && grep -q 'round 1' "$LOGS/run-killed.log" 2>/dev/null && break; sleep 0.5; done
SUP="$(cat "$LOGS/.lock/pid" 2>/dev/null || echo)"
if [ -z "$SUP" ]; then
  bad "the killed-run scenario never took the lock; cannot test the trap"
else
  sleep 1; kill -TERM "$SUP"; wait "$KPID"; rc=$?
  check "the ledger has the run as MAIN-RED-KILLED (rc=$rc)" [ "$(awk -F'\t' '$4=="run-killed"{print $3}' "$LEDGER")" = "MAIN-RED-KILLED" ]
  check "the lock was released" [ ! -d "$LOGS/.lock" ]
  sleep 1
  absent "no codex round survives its supervisor" pgrep -f "$BIN/codex"
fi

echo "=== 19. a run that died without a row gets one when the next run reclaims its lock ==="
setup green
mkdir -p "$LOGS/.lock"; echo 999999 > "$LOGS/.lock/pid"; echo run-died > "$LOGS/.lock/run-id"; date +%s > "$LOGS/.lock/heartbeat"
sweep run-after-death
check "the dead run is recorded MAIN-RED-RECLAIMED" [ "$(awk -F'\t' '$4=="run-died"{print $3}' "$LEDGER")" = "MAIN-RED-RECLAIMED" ]
check "…and the new run went on to its own verdict" [ "$(last_verdict)" = "MAIN-GREEN" ]

# 13 Dec 2026: after a restart the dead run's process number can belong to another program. It is never waited on or killed.
echo "=== 19b. a lock from before a restart, its number now another program's ==="
setup green
sleep 300 & OTHER=$!
mkdir -p "$LOGS/.lock"; echo "$OTHER" > "$LOGS/.lock/pid"; echo run-before-restart > "$LOGS/.lock/run-id"; echo 1000 > "$LOGS/.lock/started"; date +%s > "$LOGS/.lock/heartbeat"
BOOT_EPOCH=2000 sweep run-after-restart
check "the sweep runs to its own verdict" [ "$(last_verdict)" = "MAIN-GREEN" ]
check "the other program is left alone" kill -0 "$OTHER"
kill "$OTHER" 2>/dev/null

# =============================================================================
# 20 (26 Sep 2026, owner's instruction — low on credits): state/pause-until pauses the
# sweep at zero cost and lets it resume itself. The date is compared in America/Chicago,
# so the fixtures are computed there too (a UTC runner at 02:00 is still "yesterday" in CT).
PAUSE="$LOGS/state/pause-until"
TODAY_CT="$(TZ=America/Chicago date +%Y-%m-%d)"
echo "=== 20. paused today (the last paused day, inclusive): PAUSED row, exit 0, nothing run ==="
setup red-a1 green
rm -f "$LEDGER"; echo "$TODAY_CT" > "$PAUSE"
sweep run-paused; rc=$?
check "a paused run exits 0 (rc=$rc)" [ "$rc" -eq 0 ]
check "the ledger records PAUSED" [ "$(last_verdict)" = "PAUSED" ]
check "…as a 4-column row for today with this run's id" grep -qE "^[0-9]+	$(date +%Y-%m-%d)	PAUSED	run-paused\$" "$LEDGER"
check "…and it is the day's only row" [ "$(grep -c . "$LEDGER")" -eq 1 ]
check "the log says so: $(last_line run-paused)" grep -q "CI sweep paused until $TODAY_CT by owner's instruction; nothing run" "$LOGS/run-paused.log"
check "no round was run" [ "$(rounds)" -eq 0 ]
check "the probe was never called" [ ! -f "$TMP/probe-n" ]
check "gh was never called" [ ! -s "$TMP/gh-calls.log" ]
check "no lock was taken" [ ! -d "$LOGS/.lock" ]
absent "no banner, no issue: nothing ran, nothing to report" grep -q 'notify:dry\]' "$LOGS/run-paused.log"
check "the pause file is kept for the next run" [ -f "$PAUSE" ]
echo "=== 20b. a future pause date pauses too; the dry run reports it and dispatches nothing ==="
setup red-a1 green
echo "2999-12-31" > "$PAUSE"
sweep run-paused-future; rc=$?
check "paused (rc=$rc)" [ "$rc" -eq 0 ]
check "…PAUSED in the ledger" [ "$(last_verdict)" = "PAUSED" ]
check "…no round" [ "$(rounds)" -eq 0 ]
out="$(env PATH="$BIN:$PATH" CI_SWEEP_DRY_RUN=1 CI_SWEEP_LOG_DIR="$LOGS" CI_SWEEP_PROBE_BIN="$TMP/probe.sh" \
        CI_SWEEP_LAND_BIN="$TMP/land" CI_SWEEP_GITHUB_DIR="$TMP/github" "$SWEEP" 2>&1)"; rc=$?
check "the dry run names the pause (rc=$rc)" grep -q '^\[dry-run\] PAUSED until 2999-12-31' <<<"$out"
check "…and still writes no ledger row" [ "$(grep -c . "$LEDGER")" -eq 2 ]
echo "=== 20c. an expired pause is deleted and the run proceeds ==="
setup green
echo "2020-01-01" > "$PAUSE"
sweep run-pause-expired; rc=$?
check "the run proceeded to its own verdict (rc=$rc)" [ "$rc" -eq 0 ]
check "…MAIN-GREEN" [ "$(last_verdict)" = "MAIN-GREEN" ]
check "the log says the pause expired" grep -q 'pause expired (2020-01-01 was the last paused day; today is .*), running' "$LOGS/run-pause-expired.log"
check "the pause file was removed — the sweep resumed itself" [ ! -f "$PAUSE" ]
check "the probe ran" [ -f "$TMP/probe-n" ]
echo "=== 20d. a malformed pause file is a warning and a normal run, never a pause ==="
setup green
echo "next week" > "$PAUSE"
sweep run-pause-malformed; rc=$?
check "the run proceeded (rc=$rc)" [ "$rc" -eq 0 ]
check "…MAIN-GREEN" [ "$(last_verdict)" = "MAIN-GREEN" ]
check "the log warns about the file" grep -q "WARNING: .*pause-until holds 'next week', not a YYYY-MM-DD date — not paused; running normally" "$LOGS/run-pause-malformed.log"
check "the malformed file is left for a person to see" [ -f "$PAUSE" ]
check "…and the warning is logged once, not by supervisor and body both" [ "$(grep -c 'WARNING: .*pause-until' "$LOGS/run-pause-malformed.log")" -eq 1 ]
setup green
echo "2026-13-45" > "$PAUSE"
sweep run-pause-impossible
check "an impossible date (2026-13-45) is malformed too, not a pause" [ "$(last_verdict)" = "MAIN-GREEN" ]
rm -f "$PAUSE" "$LEDGER"

# 26 Oct 2026, run 2026-10-26-111708-38730: sprylabs-hpc-site was green at the probe before
# round 1, turned red DURING it, and round 1 fixed it as #161 (checks green) — but scope came
# only from the probe before the round, so the PR pass never considered #161. Here delta is
# that repo; peer is another session's repo with its own fresh PR, which must stay out.
mid_round_setup() {
  setup late-d green-d; printf 'alpha 7\ndelta 161\n' > "$TMP/hand-land"
  echo now-d > "$TMP/probe-now"
  printf 'alpha\t7\tfix/a\tFix alpha\ndelta\t161\tfix/d\tFix delta (went red mid-round)\npeer\t158\tfeat/p\tA peer session feature\n' > "$TMP/open-prs"
  echo pass > "$TMP/checks-alpha-7"; echo pass > "$TMP/checks-delta-161"; echo pass > "$TMP/checks-peer-158"
}
echo "=== 20e. a repo that turned red MID-ROUND and was worked is in THAT round's PR pass ==="
mid_round_setup; echo worked-delta > "$TMP/codex-mode"
sweep run-midred; rc=$?
check "delta#161 is a candidate after round 1" grep -qE $'^delta\t161\t' "$LOGS/run-midred.d/pr-candidates-1.tsv"
check "…and listed by round 1's pass, its checks read green by the sweep" grep -q 'delta#161: checks green' "$LOGS/run-midred.log"
check "the log says why delta was admitted" grep -q 'ADMITTED delta to scope: round 1 worked it' "$LOGS/run-midred.log"
check "only the claimed repos outside scope were probed (delta, peer — not the fleet)" [ "$(cat "$TMP/worked-probes.log")" = "delta peer" ]
check "round 1's audit read delta too" grep -qw delta "$TMP/audit-repos"
absent "peer (claimed, but its main is green) is NOT admitted" grep -qE $'^peer\t' "$LOGS/run-midred.d/pr-candidates-1.tsv"
check "…and the log says so" grep -q 'not admitting peer: its main is not red now' "$LOGS/run-midred.log"
absent "peer#158, another session's PR, is never listed" grep -q 'peer#158: checks green' "$LOGS/run-midred.log"
check "green after one round (rc=$rc)" [ "$(last_verdict)" = "MAIN-GREEN" ] && check "…in 1 round" [ "$(rounds)" -eq 1 ]

echo "=== 20f. a round that names NOTHING it worked is a NAMED STOP and a fleet re-probe, not silence ==="
mid_round_setup   # codex-mode "fixed": the default fake emits no CI-SWEEP-WORKED line
sweep run-unnamed
check "the round is named SWEEP_ROUND_WORK_UNNAMED" grep -q 'NAMED STOP \[SWEEP_ROUND_WORK_UNNAMED\] round 1' "$LOGS/run-unnamed.log"
check "…and the fallback probe read the whole fleet" grep -qx '\*' "$TMP/worked-probes.log"
check "delta#161 still reaches round 1's PR pass through the fallback" grep -qE $'^delta\t161\t' "$LOGS/run-unnamed.d/pr-candidates-1.tsv"
absent "peer#158 stays out (peer's main is green)" grep -qE $'^peer\t' "$LOGS/run-unnamed.d/pr-candidates-1.tsv"

echo "=== negative proof: without admitting worked repos, delta#161 is left out of round 1's PR pass ==="
sed 's/^  admit_worked_repos "\$round" "\$ROUND_LOG"$/  : admission disabled/' "$SWEEP" > "$TMP/no-worked.sh"; chmod +x "$TMP/no-worked.sh"
if cmp -s "$SWEEP" "$TMP/no-worked.sh"; then
  bad "SETUP BROKEN — could not disable admit_worked_repos, so the negative proof is void"
else
  mid_round_setup; echo worked-delta > "$TMP/codex-mode"
  SWEEP_SAVE="$SWEEP"; SWEEP="$TMP/no-worked.sh"; sweep run-no-worked; SWEEP="$SWEEP_SAVE"
  if ! grep -qE $'^delta\t161\t' "$LOGS/run-no-worked.d/pr-candidates-1.tsv" 2>/dev/null; then
    ok "PROVEN   without it delta#161 is not a round-1 candidate (the 26 Oct defect), so section 20e reads it"
  else bad "NO TEETH — delta#161 reached round 1's PR pass without admit_worked_repos"; fi
fi

echo "=== negative proof: without the pause check, a paused-today run dispatches a round ==="
sed 's/^if \[ -f "\$PAUSE_FILE" \] && \[ -z "\${CI_SWEEP_SUPERVISED:-}" \]; then$/if false; then/' "$SWEEP" > "$TMP/no-pause.sh"; chmod +x "$TMP/no-pause.sh"
if cmp -s "$SWEEP" "$TMP/no-pause.sh"; then
  bad "SETUP BROKEN — could not remove the pause check, so the negative proof is void"
else
  setup red-a1 green; echo "$TODAY_CT" > "$PAUSE"
  SWEEP_SAVE="$SWEEP"; SWEEP="$TMP/no-pause.sh"; sweep run-no-pause; SWEEP="$SWEEP_SAVE"
  if [ "$(rounds)" -ge 1 ] && [ "$(last_verdict)" != "PAUSED" ]; then
    ok "PROVEN   without the check the paused day runs a round ($(rounds)) and ends $(last_verdict), so section 20 reads the check"
  else
    bad "NO TEETH — section 20's zero rounds did not depend on the pause check (rounds=$(rounds), verdict=$(last_verdict))"
  fi
  rm -f "$PAUSE" "$LEDGER"
fi

# =============================================================================
echo "=== negative proof: with the checks gate neutralised, the failing-check PR MUST get listed ==="
sed 's/^pr_checks_state() {$/pr_checks_state() { echo green; return; }\npr_checks_state_disabled() {/' "$SWEEP" > "$TMP/crippled.sh"
chmod +x "$TMP/crippled.sh"
if ! grep -q 'pr_checks_state_disabled' "$TMP/crippled.sh"; then
  bad "SETUP BROKEN — could not neutralise the checks gate, so the negative proof is void"
else
  setup red-a1 green
  printf 'alpha\t9\tfix/a2\tClaims green\n' > "$TMP/open-prs"; printf 'pass\nfail\n' > "$TMP/checks-alpha-9"
  SWEEP_SAVE="$SWEEP"; SWEEP="$TMP/crippled.sh"; sweep run-crippled; SWEEP="$SWEEP_SAVE"
  if waits run-crippled alpha 9; then
    ok "PROVEN   without the gate the failing PR is listed, so section 2's 'not listed' reads the gate"
  else
    bad "NO TEETH — the failing PR was not listed even with the gate removed"
  fi
fi


echo "=== 21. her model plan, routine: Codex at its limit (back 3:05 PM) and agy out -> WAIT, never Claude ==="
rm -f "$CARRY"; setup red-a1
echo limit > "$TMP/codex-mode"
sweep run-codex-limit; rc=$?
check "ai-run ran the round as routine (only --routine can WAIT_FOR_CODEX_RESET)" grep -q 'stop=WAIT_FOR_CODEX_RESET' "$TMP/ai-run.log"
check "the run ends MAIN-RED-UNFINISHED (rc=$rc, verdict $(last_verdict))" [ "$(last_verdict)" = "MAIN-RED-UNFINISHED" ]
check "…named WAIT_FOR_CODEX_RESET with the reset time" grep -q 'NAMED STOP \[WAIT_FOR_CODEX_RESET\] Codex resets 3:05 PM' "$LOGS/run-codex-limit.log"
check "her claude was never run" [ ! -s "$TMP/claude-calls.log" ]
check "West Peek's seat was asked once, right after Codex" \
  eval '[ "$(grep -c . "$TMP/claude-wp-calls.log")" -eq 1 ] && grep -q "stop=CODEX_LIMIT_TO_WP_CLAUDE" "$TMP/ai-run.log"'
check "agy at 0% was skipped, never called" [ ! -s "$TMP/agy-calls.log" ]
check "…after exactly one round" [ "$(rounds)" -eq 1 ]
check "each fall is logged by ai-run (Codex -> West Peek's seat -> agy Gemini -> agy Sonnet -> her seat)" \
  [ "$(grep -cE 'stop=(CODEX_LIMIT_TO_WP_CLAUDE|WP_CLAUDE_ERROR_TO_AGY|AGY_LIMIT_TO_AGY|AGY_LIMIT_TO_CLAUDE)' "$TMP/ai-run.log")" -eq 4 ]
check "the next run is carried the unfinished list" grep -q '^## UNFINISHED — resume from here' "$CARRY"
absent "the sweep has no hand-off of its own any more" grep -q 'handing the same brief to Claude\|(on Claude)' "$LOGS/run-codex-limit.log"
echo "=== 21-agy. Codex at its limit, agy has room: agy works the round, credits off, no Claude ==="
rm -f "$CARRY"; setup red-a1 green
echo limit > "$TMP/codex-mode"; echo fixed > "$TMP/agy-mode"
sweep run-codex-agy; rc=$?
check "the run ends MAIN-GREEN on agy (rc=$rc, verdict $(last_verdict))" [ "$(last_verdict)" = "MAIN-GREEN" ]
check "agy ran the Gemini lane first" grep -q -- '--model gemini-' "$TMP/agy-calls.log"
check "every agy call switched her Google AI credits off" \
  eval '[ -s "$TMP/agy-calls.log" ] && ! grep -v -- "--settings {\"useG1Credits\":false}" "$TMP/agy-calls.log" | grep -q .' 
check "her claude was never run" [ ! -s "$TMP/claude-calls.log" ]
check "…West Peek's seat was asked once before agy" [ "$(grep -c . "$TMP/claude-wp-calls.log")" -eq 1 ]
echo "=== 21-wp. Codex at its limit: West Peek's seat, second in the overnight order, finishes the round green ==="
rm -f "$CARRY"; setup red-a1 green
echo limit > "$TMP/codex-mode"; echo fixed > "$TMP/wp-mode"; echo fixed > "$TMP/agy-mode"
sweep run-codex-wp; rc=$?
check "the run ends MAIN-GREEN on West Peek's seat (rc=$rc, verdict $(last_verdict))" [ "$(last_verdict)" = "MAIN-GREEN" ]
check "…one call on West Peek's seat" [ "$(grep -c . "$TMP/claude-wp-calls.log")" -eq 1 ]
check "…agy and her seat were never asked" eval '[ ! -s "$TMP/agy-calls.log" ] && [ ! -s "$TMP/claude-calls.log" ]'
echo "=== 21a. Codex UNAVAILABLE (logged out, no reset to wait for) and agy out: Claude finishes the run green ==="
rm -f "$CARRY"; setup red-a1 green
echo logged-out > "$TMP/codex-mode"; echo fixed > "$TMP/claude-mode"
sweep run-codex-out; rc=$?
check "claude ran the round Codex and agy could not" [ -s "$TMP/claude-calls.log" ]
check "…on ai-run's chain (the fall to Claude is logged)" grep -q 'stop=AGY_LIMIT_TO_CLAUDE' "$TMP/ai-run.log"
check "the run ends MAIN-GREEN, not waiting for Codex (rc=$rc, verdict $(last_verdict))" [ "$(last_verdict)" = "MAIN-GREEN" ]
echo "=== 21b-claude. Codex out, agy out AND Claude at its limit: a NAMED STOP, UNFINISHED, carried over ==="
rm -f "$CARRY"; setup red-a1
echo logged-out > "$TMP/codex-mode"; echo limit > "$TMP/claude-mode"
sweep run-both-out
check "the run ends MAIN-RED-UNFINISHED ($(last_verdict))" [ "$(last_verdict)" = "MAIN-RED-UNFINISHED" ]
check "…named by ai-run's last lane" grep -qE 'NAMED STOP \[(CLAUDE_LIMIT|CREDIT_STOP)\]' "$LOGS/run-both-out.log"
check "…after exactly one Claude call" [ "$(grep -c . "$TMP/claude-calls.log")" -eq 1 ]
check "the next run is carried the unfinished list" grep -q '^## UNFINISHED — resume from here' "$CARRY"
rm -f "$CARRY"; setup red-a1
echo logged-out > "$TMP/codex-mode"
sweep run-no-claude AI_RUN_CLAUDE_BIN="$TMP/no-such-claude"
check "Codex out, agy out and no Claude CLI ends UNFINISHED with a named stop ($(last_verdict))" \
  eval '[ "$(last_verdict)" = "MAIN-RED-UNFINISHED" ] && grep -qE "NAMED STOP \[(CLAUDE_UNAVAILABLE|CREDIT_STOP)\]" "$LOGS/run-no-claude.log"' 
echo "=== 21b. Codex alone (AI_RUN_NO_CLAUDE_FALLBACK=1): a Codex limit still WAITS (UNFINISHED, named), no Claude ==="
rm -f "$CARRY"; setup red-a1
echo limit > "$TMP/codex-mode"
sweep run-codex-limit-wait AI_RUN_NO_CLAUDE_FALLBACK=1; rc=$?
check "the run ends MAIN-RED-UNFINISHED (rc=$rc)" [ "$(last_verdict)" = "MAIN-RED-UNFINISHED" ]
check "…after exactly one round (the limit stops the loop)" [ "$(rounds)" -eq 1 ]
check "the log names CODEX_LIMIT with its reset time" grep -q 'NAMED STOP \[CODEX_LIMIT\] resets 3:05 PM' "$LOGS/run-codex-limit-wait.log"
check "claude was never run, on either seat" eval '[ ! -s "$TMP/claude-calls.log" ] && [ ! -s "$TMP/claude-wp-calls.log" ]'
check "the next run is carried the unfinished list" grep -q '^## UNFINISHED — resume from here' "$CARRY"
rm -f "$CARRY"
setup red-a1; echo silent > "$TMP/codex-mode"
sweep run-codex-silent
check "a round that printed no sentinel is incomplete, even though its echoed prompt holds the template" grep -q 'NAMED STOP \[SWEEP_ROUND_DID_NOT_COMPLETE\] round 1' "$LOGS/run-codex-silent.log"
absent "…and the template's park line is not read as a park" grep -q 'PARKED <repo>\|ignoring CI-SWEEP-PARKED for <repo>' "$LOGS/run-codex-silent.log"
rm -f "$CARRY"

echo "=== negative proof: without the DONE check, the open green fix PR reads MAIN-GREEN ==="
sed 's/^    OPEN_PRS="\$(unfinished_prs)"$/    OPEN_PRS=""/' "$SWEEP" > "$TMP/no-done.sh"; chmod +x "$TMP/no-done.sh"
if cmp -s "$SWEEP" "$TMP/no-done.sh"; then
  bad "SETUP BROKEN — could not remove the DONE check, so the negative proof is void"
else
  rm -f "$UPR"; setup red-a1 green
  printf 'alpha\t7\tfix/a\tFix alpha\n' > "$TMP/open-prs"; echo pass > "$TMP/checks-alpha-7"
  SWEEP_SAVE="$SWEEP"; SWEEP="$TMP/no-done.sh"; sweep run-no-done; SWEEP="$SWEEP_SAVE"
  if [ "$(last_verdict)" = "MAIN-GREEN" ]; then ok "PROVEN   without the DONE check the open PR is called green, so section 17 reads it"
  else bad "NO TEETH — section 17 passed for a reason other than the DONE check ($(last_verdict))"; fi
  rm -f "$UPR"
fi

echo "=== negative proof: without FIXED-UNVERIFIED, the merged-but-unrun lane is re-worked ==="
sed 's/^unverified_lanes() {.*/&\n  return 0/' "$SWEEP" > "$TMP/no-unv.sh"; chmod +x "$TMP/no-unv.sh"
if cmp -s "$SWEEP" "$TMP/no-unv.sh"; then
  bad "SETUP BROKEN — could not disable unverified_lanes"
else
  rm -f "$UNV"; setup ru-a100
  printf 'alpha\t7\tfix/a\tFix alpha\n' > "$TMP/open-prs"; echo pass > "$TMP/checks-alpha-7"; echo "alpha 7" > "$TMP/hand-land"
  SWEEP_SAVE="$SWEEP"; SWEEP="$TMP/no-unv.sh"; sweep run-no-unv; SWEEP="$SWEEP_SAVE"
  if [ "$(rounds)" -gt 1 ]; then ok "PROVEN   without it the fixed lane is sent back to a round ($(rounds) rounds), so section 16 reads it"
  else bad "NO TEETH — section 16's single round did not depend on unverified_lanes"; fi
  rm -f "$UNV"
fi

echo "=== business map excludes held repos before the sweep uses its inbox or carried PRs ==="
cat > "$MAP_REPO/$MAP_FILE" <<'JSON'
{"businesses":[{"key":"group","label":"Group","status":"live","units":[
  {"key":"paused-business","label":"Paused business","status":"paused","repos":["seq23/Held-Repo"],"offers":[{"repos":["seq23/held-repo"]}]},
  {"key":"parked-business","label":"Parked business","status":"parked","offers":[{"repos":["seq23/shelved-repo"]}]}
]}]}
JSON
commit_map || exit 1
# An uncommitted edit cannot turn the held repos back on.
echo '{"businesses":[{"key":"held-repo","label":"Held repo","status":"live"}]}' > "$MAP_REPO/$MAP_FILE"
setup green
printf 'held-repo\t7\tfix/held\tHeld fix\n' > "$UPR"
printf 'seq23/Held-Repo\tpr_stale\thttps://github.com/seq23/Held-Repo/pull/7\tgrid-1\tHeld\n' > "$TMP/grid.tsv"
sweep run-map-scope CI_SWEEP_GRID_INBOX="$TMP/grid.tsv"; rc=$?
check "the remaining repos were probed and the run passed" eval '[ "$rc" -eq 0 ] && [ -s "$TMP/probe-n" ]'
check "the paused repo was logged once" [ "$(grep -c 'SKIP held-repo: Paused business is paused on the business map' "$LOGS/run-map-scope.log")" -eq 1 ]
check "repo listed in a parked offer is skipped" grep -q 'SKIP shelved-repo: Parked business is parked on the business map' "$LOGS/run-map-scope.log"
check "the scoped grid inbox is empty" eval '[ -f "$LOGS/run-map-scope.d/grid-inbox.tsv" ] && [ ! -s "$LOGS/run-map-scope.d/grid-inbox.tsv" ]'
absent "held PRs are not read by GitHub" grep -qi 'held-repo' "$TMP/gh-calls.log"
check "unfinished held PR is retained for when the business resumes" grep -q '^held-repo' "$UPR"

echo "=== unreadable business map stops the run ==="
git -C "$MAP_REPO" update-ref -d refs/remotes/origin/main || exit 1
setup red-a1
sweep run-map-unreadable; rc=$?
check "the run exits nonzero with a named stop" eval '[ "$rc" -ne 0 ] && grep -q "NAMED STOP \[BUSINESS_MAP_UNREADABLE\]" "$LOGS/run-map-unreadable.log"'
check "the stop runs no probe, worker, or GitHub command" eval '[ ! -e "$TMP/probe-n" ] && [ ! -s "$TMP/codex-args.log" ] && [ ! -s "$TMP/gh-calls.log" ]'

# --- Rule 0 ------------------------------------------------------------------
if [ "$asserts" -eq 0 ]; then
  echo "RULE 0 [ASSERTED_NOTHING] this suite executed zero assertions."; exit 2
fi
echo "=== $asserts assertion(s) executed ==="
if [ "$failed" -gt 0 ]; then
  echo "SWEEP DAILY TESTS FAILED: $failed of $asserts."
  for f in "$TMP"/*.out; do [ -s "$f" ] && { echo "--- $(basename "$f")"; tail -20 "$f"; }; done
  exit 1
fi
echo "ci-sweep.sh parks per repo, iterates while it makes progress, merges nothing and lists what it read green for the hand read, runs every round on Codex (Claude only when Codex is out), reports every morning, never retries or closes a PR, and a pause-until date stops it at zero cost until it resumes itself."
exit 0

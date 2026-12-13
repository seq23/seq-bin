#!/bin/bash
# A workflow missing from the probe's repo-wide run list is NOT a workflow that never ran.
#
# 26 Oct 2026: ci-sweep-probe.sh read `gh run list --branch main --limit 80` for the whole repo.
# On busy repos those 80 runs reached back only to the previous evening, so daily crons that had
# run green that afternoon (local-guides-generator Ingestion Sync / Rotating Refresh, p-n-p Daily
# Authority Cycle) were absent and reported SILENT|NEVER_RAN — lanes no fix could ever clear.
# This drives the probe's REAL network path against a fake `gh` (no network, no credentials):
#   window  — repo-wide list omits the cron, its own run list has a green run → GREEN, exit 0
#   never   — repo-wide list omits it and its own run list is empty → still SILENT|NEVER_RAN, exit 1
#   broken  — its own run list cannot be read → PENDING|RUNS_UNREADABLE, never SILENT, exit 2
# and, with the REAL ci-sweep-triggers.py, GitHub's late cron starts (26 Oct 2026, sprylabs-hpc-site
# Weekly Outcome Report reported SILENT under an hour after its first tick):
#   young   — new workflow, its only tick 1h ago, no run → PENDING|CRON_NOT_DUE, exit 2
#   overdue — new workflow, its only tick 10h ago (past CRON_GRACE), no run → SILENT|NEVER_RAN, exit 1
# RULE 0: zero cases examined is not a pass.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROBE="$ROOT/ci-sweep-probe.sh"
[ -x "$PROBE" ] || { echo "FAIL: $PROBE missing"; exit 1; }
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT

ago() { date -u -v-"$1"H +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d "$1 hours ago" +%Y-%m-%dT%H:%M:%SZ; }
export FAKE_RECENT; FAKE_RECENT="$(ago 1)"     # inside the window: Validate's run, the human commit
export FAKE_YESTERDAY; FAKE_YESTERDAY="$(ago 20)" # the cron's green run, outside the newest-80 list

mkdir -p "$TMP/bin" "$TMP/gh/r/.github/workflows"
git -C "$TMP/gh/r" init -q
git -C "$TMP/gh/r" remote add origin https://github.com/seq23/r.git
echo 'on: push' > "$TMP/gh/r/.github/workflows/validate.yml"
echo 'on: {schedule: [{cron: "0 17 * * *"}]}' > "$TMP/gh/r/.github/workflows/ingestion.yml"

cat > "$TMP/bin/sleep" <<'S'
#!/bin/bash
exit 0
S
cat > "$TMP/bin/triggers" <<'S'
#!/bin/bash
printf 'YES\tschedule tick inside the window\n'
S
cat > "$TMP/bin/grid" <<'S'
#!/bin/bash
exit 0
S
# The Divine 10 security lanes (ci-sweep-alert-lanes.sh, 23 Nov 2026), stubbed: FAKE_ALERT picks
# what it prints. Its own reads are tested in tests/test-alert-lanes.sh; here, what the probe does
# with them.
cat > "$TMP/bin/alerts" <<'S'
#!/bin/bash
case "${FAKE_ALERT:-}" in
  red)     printf 'RED\tr\tsecurity: code-scanning\tr|security|code-scanning|2|99\t2 open code-scanning alerts\n' ;;
  pending) printf 'PENDING\tr\tsecurity: dependabot\tr|security|dependabot|ALERTS_RATE_LIMITED\tNAMED STOP [ALERTS_RATE_LIMITED] unknown\n' ;;
  fail)    echo 'NAMED STOP [NO_SECURITY_CONFIG] gone' >&2; exit 3 ;;
esac
exit 0
S
cat > "$TMP/bin/gh" <<'S'
#!/bin/bash
# Fake gh for test-probe-window.sh. FAKE_MODE picks what the cron's OWN run list answers.
[ -z "${FAKE_CALLS:-}" ] || printf '%s\n' "$*" >> "$FAKE_CALLS"
case "$1 $2" in
  "auth status") exit 0 ;;
  "repo list") echo '[{"name":"r","isArchived":false,"defaultBranchRef":{"name":"main"}}]' ;;
  "pr view") echo 'CLOSED main' ;;
  "workflow list") # like real gh: disabled workflows are listed only with --all
    if [ -n "${FAKE_WF:-}" ]; then case " $* " in *" --all "*) echo "$FAKE_WF" ;; *) echo "$FAKE_WF" | jq -c '[.[]|select(.state=="active")]' ;; esac; exit 0; fi
    echo '[{"name":"Validate","state":"active","path":".github/workflows/validate.yml"},{"name":"Ingestion Sync","state":"active","path":".github/workflows/ingestion.yml"}]' ;;
  "run list")
    # FAKE_SLOW: every run-list read takes 1 s, as a real one does (the speed case below).
    [ -n "${FAKE_SLOW:-}" ] && /bin/sleep 1
    case " $* " in
      *" --workflow ingestion.yml "*)
        case "$FAKE_MODE" in
          window) printf '[{"workflowName":"Ingestion Sync","conclusion":"success","status":"completed","createdAt":"%s","databaseId":7}]\n' "$FAKE_YESTERDAY" ;;
          never)  echo '[]' ;;
          broken) echo 'HTTP 502' >&2; exit 1 ;;
        esac ;;
      *" --workflow "*) echo '[]' ;;
      *) printf '[{"workflowName":"Validate","conclusion":"success","status":"completed","createdAt":"%s","databaseId":9}]\n' "$FAKE_RECENT" ;;
    esac ;;
  "api "*)
    case "$*" in
      "api user/repos?affiliation=owner&per_page=100"*) echo '[{"private":false,"archived":false,"full_name":"seq23/r"}]' ;;
      *"commits?path="*) printf '[{"commit":{"committer":{"date":"%s"}}}]\n' "${FAKE_FIRST_SEEN:-2026-01-01T00:00:00Z}" ;;
      *"commits?since="*"-q length"*) echo 1 ;;
      # FAKE_HALF: gh prints its page, then exits non-zero (6 and 7 Dec 2026: the count became "1\n0").
      *"commits?since="*) [ -n "${FAKE_HALF:-}" ] && { printf '[{"sha":"abc","committer":{"type":"User"},"commit":{"committer":{"date":"%s","email":"a@b.c","name":"Person"}}}]\n' "$FAKE_RECENT"; exit 1; }
                          printf '[{"sha":"abc","committer":{"type":"User"},"commit":{"committer":{"date":"%s","email":"a@b.c","name":"Person"}}}]\n' "$FAKE_RECENT" ;;
      *"/commits/"*) echo 'README.md' ;;
      *) echo '[]' ;;
    esac ;;
  *) echo '[]' ;;
esac
S
chmod +x "$TMP/bin/"*

n=0; fails=0
case_() { # mode want_rc grep_for_line [triggers_bin]
  local mode="$1" want="$2" pat="$3" trig="${4:-$TMP/bin/triggers}" rc
  PATH="$TMP/bin:$PATH" FAKE_MODE="${FAKE_MODE_OVERRIDE:-$mode}" CI_SWEEP_GITHUB_DIR="$TMP/gh" CI_SWEEP_OWNER=seq23 \
    CI_SWEEP_TRIGGERS_BIN="$trig" CI_SWEEP_GRID_LANES_BIN="$TMP/bin/grid" \
    CI_SWEEP_ALERT_LANES_BIN="${ALERT_BIN_OVERRIDE:-$TMP/bin/alerts}" "$PROBE" >"$TMP/out" 2>"$TMP/err"; rc=$?
  n=$((n+1))
  if [ "$rc" = "$want" ] && grep -qE "$pat" "$TMP/out"; then echo "  ok   $mode → $rc ($(grep -E "$pat" "$TMP/out" | cut -f1,3,4 | tr '\t' ' '))"
  else echo "  FAIL $mode → rc $rc (want $want), wanted a line matching '$pat'; got:"; sed 's/^/         /' "$TMP/out"; fails=$((fails+1)); fi
}
case_ window 0 '^GREEN	r	Ingestion Sync	'
case_ never  1 '^SILENT	r	Ingestion Sync	.*NEVER_RAN'
case_ broken 2 '^PENDING	r	Ingestion Sync	.*RUNS_UNREADABLE'

# Late cron starts, through the real trigger model. The workflow is new (first seen 2h / 12h ago)
# so its single daily tick inside its lifetime is the only one that counts.
REAL_TRIGGERS="$ROOT/ci-sweep-triggers.py"
[ -x "$REAL_TRIGGERS" ] || { echo "FAIL: $REAL_TRIGGERS missing"; exit 1; }
mmhh() { date -u -v-"$1"H +'%-M %-H' 2>/dev/null || date -u -d "$1 hours ago" +'%-M %-H'; }
cron_for() { printf 'on:\n  schedule:\n    - cron: "%s * * *"\n' "$(mmhh "$1")" > "$TMP/gh/r/.github/workflows/ingestion.yml"; }
cron_for 1;  FAKE_FIRST_SEEN="$(ago 2)"  FAKE_MODE_OVERRIDE=never case_ young   2 '^PENDING	r	Ingestion Sync	.*CRON_NOT_DUE' "$REAL_TRIGGERS"
cron_for 10; FAKE_FIRST_SEEN="$(ago 12)" FAKE_MODE_OVERRIDE=never case_ overdue 1 '^SILENT	r	Ingestion Sync	.*NEVER_RAN' "$REAL_TRIGGERS"

# A retired repo (6 Nov 2026, mercedes-creator-dashboard): every workflow disabled by hand plus a
# clean-up commit in the window is NOCI, never SILENT. An empty list, or a repo GitHub switched
# off for inactivity, with a commit in the window is still a SILENT finding. (A fleet of only
# NOCI repos is PROBED_NOTHING, exit 3, as for a dormant one: the retired repo is not a lane.)
FAKE_WF='[{"name":"check","state":"disabled_manually","path":".github/workflows/check.yml"},{"name":"e2e","state":"disabled_manually","path":".github/workflows/e2e.yml"}]' \
  case_ retired 3 '^NOCI	r	\(none\)	r\|ALL_WORKFLOWS_DISABLED_MANUALLY'
FAKE_WF='[]' case_ deleted 1 '^SILENT	r	\(none\)	r\|NO_WORKFLOWS'
FAKE_WF='[{"name":"check","state":"disabled_manually","path":".github/workflows/check.yml"},{"name":"e2e","state":"disabled_inactivity","path":".github/workflows/e2e.yml"}]' \
  case_ inactive 1 '^SILENT	r	\(none\)	r\|NO_WORKFLOWS'

# Divine 10 security lanes reach the sweep: RED is fix work (exit 1), PENDING is unknown (exit 2,
# never green; the CI lanes here are all green, so the exit code is the alert lanes' alone), and a lanes script that failed or is missing is a named stop (exit 3), never a
# green probe that read no alerts.
FAKE_MODE_OVERRIDE=window FAKE_ALERT=red     case_ alertred  1 '^RED	r	security: code-scanning	'
FAKE_MODE_OVERRIDE=window FAKE_ALERT=pending case_ alertpend 2 '^PENDING	r	security: dependabot	.*ALERTS_RATE_LIMITED'
stop_case() { # name want_rc stop alerts_bin
  local rc
  PATH="$TMP/bin:$PATH" FAKE_MODE=window CI_SWEEP_GITHUB_DIR="$TMP/gh" CI_SWEEP_OWNER=seq23 \
    CI_SWEEP_TRIGGERS_BIN="$TMP/bin/triggers" CI_SWEEP_GRID_LANES_BIN="$TMP/bin/grid" \
    CI_SWEEP_ALERT_LANES_BIN="$4" "$PROBE" >"$TMP/out" 2>"$TMP/err"; rc=$?
  n=$((n+1))
  if [ "$rc" = "$2" ] && grep -q "$3" "$TMP/err"; then echo "  ok   $1 → $rc ($3)"
  else echo "  FAIL $1 → rc $rc (want $2 with $3); stderr:"; sed 's/^/         /' "$TMP/err"; fails=$((fails+1)); fi
}
FAKE_ALERT=fail stop_case alertfail    3 'ALERT_LANES_FAILED' "$TMP/bin/alerts"
stop_case                 alertmissing 3 'NO_ALERT_LANES'     /nonexistent/alerts

# End to end with the REAL ci-sweep-alert-lanes.sh: this fake gh answers every alert read with an
# empty list and has no CodeQL analysis, which must reach the sweep as RED NO_CODEQL_ANALYSIS
# (exit 1), never a green fleet.
echo '{"ruleset":{"rules":[{"type":"deletion"}]},"repos":[{"repo":"seq23/r","protect":false,"why_not":"test repo"}]}' > "$TMP/security.json"
FAKE_MODE_OVERRIDE=window CI_SWEEP_SECURITY_CONFIG="$TMP/security.json" ALERT_BIN_OVERRIDE="$ROOT/ci-sweep-alert-lanes.sh" \
  case_ alertreal 1 '^RED	r	security: code-scanning	r\|security\|code-scanning\|NO_CODEQL_ANALYSIS'

# A parked repo (Boss OS repos.json category "parked") gets no security lane either.
mkdir -p "$TMP/boss/src/shared/boss/maps"
echo '[{"repo":"r","category":"parked"}]' > "$TMP/boss/src/shared/boss/maps/repos.json"
n=$((n+1))
BOSS_OS_REPO="$TMP/boss" PATH="$TMP/bin:$PATH" FAKE_MODE=window FAKE_ALERT=red CI_SWEEP_GITHUB_DIR="$TMP/gh" CI_SWEEP_OWNER=seq23 \
  CI_SWEEP_TRIGGERS_BIN="$TMP/bin/triggers" CI_SWEEP_GRID_LANES_BIN="$TMP/bin/grid" CI_SWEEP_ALERT_LANES_BIN="$TMP/bin/alerts" \
  "$PROBE" >"$TMP/out" 2>"$TMP/err"
if grep -q 'security:' "$TMP/out"; then echo "  FAIL alertparked — a parked repo got a security lane"; fails=$((fails+1)); else echo "  ok   alertparked → no security lane for a parked repo"; fi

# The sweep passes the business-map exclusions to every repo reader, including the
# grid inbox and the account-wide push-protection check.
printf 'seq23/R\tpr_stale\thttps://github.com/seq23/R/pull/7\theld\tHeld PR\nseq23/live\tpr_stale\thttps://github.com/seq23/live/pull/8\tlive\tLive PR\n' > "$TMP/grid.tsv"
PATH="$TMP/bin:$PATH" FAKE_MODE=window FAKE_CALLS="$TMP/gh-calls" CI_SWEEP_GITHUB_DIR="$TMP/gh" CI_SWEEP_OWNER=seq23 \
  CI_SWEEP_TRIGGERS_BIN="$TMP/bin/triggers" CI_SWEEP_GRID_LANES_BIN="$ROOT/ci-sweep-grid-lanes.sh" \
  CI_SWEEP_ALERT_LANES_BIN="$ROOT/ci-sweep-alert-lanes.sh" CI_SWEEP_SECURITY_CONFIG="$TMP/security.json" \
  CI_SWEEP_GRID_INBOX="$TMP/grid.tsv" CI_SWEEP_EXCLUDED_REPOS=r "$PROBE" >"$TMP/out" 2>"$TMP/err"
n=$((n+1))
if grep -q $'^GREEN\tlive\tgrid: stale PR' "$TMP/out" && ! grep -qiE 'seq23/r([ /]|$)' "$TMP/gh-calls"; then
  echo "  ok   map scope → live grid PR read and excluded repo skipped before workflow, grid and security reads"
else
  echo "  FAIL map scope → expected only in-scope repo reads"; cat "$TMP/gh-calls" "$TMP/out" "$TMP/err"; fails=$((fails+1))
fi

# A probe of the fleet took 70-95 minutes (6-9 Dec 2026) and ran past the sweep's 240-minute ceiling: each
# workflow outside the newest 80 runs was read three times with `sleep 2` between (and the 2nd and 3rd were the shared
# cache's copy of the 1st). Six such workflows whose reads take 1 s each: three reads with their sleeps
# cost 7 x 7 = 49 s; one read each about 9 s.
# The sleep stub above is bypassed for this case so a real `sleep` between reads would count.
for i in 1 2 3 4 5 6; do echo 'on: {schedule: [{cron: "0 17 * * *"}]}' > "$TMP/gh/r/.github/workflows/cron$i.yml"; done
SLOW_WF='[{"name":"Validate","state":"active","path":".github/workflows/validate.yml"}'
for i in 1 2 3 4 5 6; do SLOW_WF="$SLOW_WF,{\"name\":\"Cron $i\",\"state\":\"active\",\"path\":\".github/workflows/cron$i.yml\"}"; done
SLOW_WF="$SLOW_WF]"
mv "$TMP/bin/sleep" "$TMP/sleep.stub"
START=$(date +%s)
FAKE_SLOW=1 FAKE_WF="$SLOW_WF" case_ speed 1 '^SILENT	r	Cron 1	'
SECS=$(( $(date +%s) - START )); mv "$TMP/sleep.stub" "$TMP/bin/sleep"
n=$((n+1))
if [ "$SECS" -lt 30 ]; then echo "  ok   speed → the probe read 7 slow run lists in ${SECS}s (serial reads with sleeps take 49 s)"
else echo "  FAIL speed → ${SECS}s for 7 slow run lists: the probe still reads each list more than once or sleeps between reads"; fails=$((fails+1)); fi
rm -f "$TMP/gh/r/.github/workflows/cron"*.yml

# A half-read commit list is one number, never "1\n0" and a syntax error (the probe's own stderr is read).
FAKE_MODE_OVERRIDE=window FAKE_HALF=1 case_ halfread 0 '^GREEN	r	Ingestion Sync	'
n=$((n+1))
if grep -q 'syntax error' "$TMP/err"; then echo "  FAIL halfread-stderr → the commit count broke the arithmetic:"; sed 's/^/         /' "$TMP/err" | head -3; fails=$((fails+1))
else echo "  ok   halfread-stderr → no arithmetic error on a half-read commit list"; fi

[ "$n" -gt 0 ] || { echo "FAIL: examined zero cases"; exit 1; }
[ "$fails" -eq 0 ] || { echo "test-probe-window: $fails failure(s)"; exit 1; }
echo "test-probe-window: $n cases pass"

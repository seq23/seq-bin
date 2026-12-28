#!/usr/bin/env bash
# Whether this run of security-scan.yml scans. Nothing here reads the clock hour: GitHub starts scheduled runs
# late (27 Dec 2026: both Sunday runs started an hour or more late, both skipped themselves and read green).
# The 03:00 cron and a manual run always scan. The noon cron (CHECK_CRON) looks for the 03:00 run; if it cannot
# see one it scans itself and the run goes red (missed=yes), so a dropped Sunday is visible.
# Env: CRON (github.event.schedule), CHECK_CRON, RUN_ID, GITHUB_REPOSITORY, GH_TOKEN. Writes go= and missed=.
set -uo pipefail
out="${GITHUB_OUTPUT:?}"
if [ "${CRON:-}" != "${CHECK_CRON:?}" ]; then echo "go=yes" >>"$out"; exit 0; fi
found=""
if runs="$(gh run list -R "$GITHUB_REPOSITORY" --workflow security-scan.yml --event schedule --limit 20 \
    --json databaseId,createdAt,status,conclusion)"; then
  # This week's runs only (3 days covers a check that itself starts late), never this one. A cancelled or
  # skipped run scanned nothing.
  found="$(jq -r --arg me "${RUN_ID:?}" '[.[] | select((.databaseId | tostring) != $me)
    | select((.createdAt | fromdate) > (now - 259200))
    | select(.status != "completed" or .conclusion == "success" or .conclusion == "failure")]
    | first | .databaseId // empty' <<<"$runs")" || found=""
fi
if [ -n "$found" ]; then
  echo "the 03:00 Central scan has its own run ($found): nothing to make up"
  echo "go=no" >>"$out"
else
  echo "no 03:00 Central scan run could be seen for this week: scanning now"
  { echo "go=yes"; echo "missed=yes"; } >>"$out"
fi

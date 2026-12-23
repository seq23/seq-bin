#!/bin/bash
# github-alerts.sh: reads GitHub's own security alerts for every repo of an owner, through `gh api` (read only).
# Per repo, three feature reads: secret scanning, Dependabot (critical and high only) and code scanning.
# A feature that is OFF is a finding, never a silent skip. A read that failed is UNREAD, never "clean".
# It never enables anything (turning a setting on is her yes) and never prints an alert's secret value:
# only the alert type, the file path and counts come out of the responses.
# Exit 0 nothing found, 1 findings (an OFF feature or an open alert), 3 read nothing or a read failed, 4 NOT READ (no token: only the built-in Actions token is set; never a pass).
# Usage: github-alerts.sh [--owner seq23] [--repo NAME] [--public-only] [--min-repos N] [--detail]
# Default output is COUNTS per kind only: this repo is public, so a CI summary naming a repo would be a map for attackers.
# --detail prints each finding (repo, alert type, path) and is refused when CI=true or GITHUB_ACTIONS=true (exit 3).
# Test hook: GA_FAKE_DIR=<folder> reads <folder>/<repo>.<feature>.http instead of calling GitHub.
set -u
owner="seq23"; only=""; pub=0; minrepos=10; detail=0
while [ $# -gt 0 ]; do
  case "$1" in
    --owner) owner="${2:-}"; shift 2 ;;
    --repo) only="${2:-}"; shift 2 ;;
    --public-only) pub=1; shift ;;
    --min-repos) minrepos="${2:-}"; shift 2 ;;
    --detail) detail=1; shift ;;
    *) echo "NAMED STOP [BAD_ARG] github-alerts: unknown argument $1"; exit 3 ;;
  esac
done
if [ "$detail" -eq 1 ] && { [ "${CI:-}" = "true" ] || [ "${GITHUB_ACTIONS:-}" = "true" ]; }; then echo "NAMED STOP [DETAIL_REFUSED_IN_CI] github-alerts: --detail names repos and this repo is public, so it never runs in CI"; exit 3; fi
# No token (the built-in Actions token, ghs_..., can never read other repos' alerts): say so as a "not read" cell and exit 4.
# Exit 4 is never a pass and never a finding: the weekly job does not turn red for it, the other scans still gate.
case "${GH_TOKEN:-${GITHUB_TOKEN:-}}" in
  ghs_*) echo "alerts: NOT READ (no token)"; echo "NAMED STOP [ALERTS_NOT_READ] github-alerts: only the built-in Actions token is set, which cannot read other repos' alerts, so nothing was read; this is unknown, not clean (add SECURITY_SCAN_TOKEN to read them)"; exit 4 ;;
esac
command -v jq >/dev/null || { echo "NAMED STOP [NO_JQ] github-alerts: jq is not installed"; exit 3; }

# repo list: "name<TAB>visibility"
if [ -n "${GA_FAKE_DIR:-}" ]; then
  list=$(cat "$GA_FAKE_DIR/repos.tsv" 2>/dev/null)
else
  list=$(gh repo list "$owner" --limit 300 --json name,visibility -q '.[] | [.name, .visibility] | @tsv' 2>/dev/null)
fi
[ -n "$list" ] || { echo "NAMED STOP [NO_REPO_LIST] github-alerts: could not list the repos of $owner (gh not signed in, or no access)"; exit 3; }

# call REPO FEATURE PATH: sets $status and $body from the response, never prints the body
call() {
  local raw
  if [ -n "${GA_FAKE_DIR:-}" ]; then
    raw=$(cat "$GA_FAKE_DIR/$1.$2.http" 2>/dev/null) || raw="HTTP/2.0 599 no fixture"
  else
    raw=$(gh api -i "$3" 2>/dev/null) || true
  fi
  status=$(printf '%s\n' "$raw" | head -1 | awk '{print $2}')
  body=$(printf '%s\n' "$raw" | sed '1,/^\r\{0,1\}$/d')
  [ -n "$status" ] || status=000
}
msg() { printf '%s' "$body" | jq -r '.message // empty' 2>/dev/null | head -c 100; }

found=0; unread=0; read_n=0; off=0; open_n=0
kinds=""
kindof() { local k="${1%% *}"; case "$1" in *" OFF"*) k="$k-OFF" ;; esac; printf '%s' "$k"; }
finding() { kinds="$kinds $(kindof "$2")"; if [ "$detail" -eq 1 ]; then echo "GA $1: $2"; fi; found=$((found+1)); }
unreadl() { kinds="$kinds unread-$2"; if [ "$detail" -eq 1 ]; then echo "GA $1: $2 UNREAD (HTTP $3: $4)"; fi; unread=$((unread+1)); }

while IFS=$'\t' read -r r vis; do
  [ -n "$r" ] || continue
  [ -z "$only" ] || [ "$only" = "$r" ] || continue
  [ "$pub" -eq 0 ] || [ "$vis" = "PUBLIC" ] || [ "$vis" = "public" ] || continue
  read_n=$((read_n+1))

  call "$r" secret "repos/$owner/$r/secret-scanning/alerts?state=open&per_page=100"
  case "$status" in
    200) c=$(printf '%s' "$body" | jq 'length' 2>/dev/null || echo 0)
         if [ "${c:-0}" -gt 0 ]; then
           types=$(printf '%s' "$body" | jq -r '[.[] | "\(.secret_type) in \(.first_location_detected.path // "unknown path")"] | unique | .[0:5] | join("; ")' 2>/dev/null)
           finding "$r" "secret-scanning $c open alert(s): $types"; open_n=$((open_n+c))
         fi ;;
    404|403) if msg | grep -qi 'disabled\|not enabled'; then finding "$r" "secret-scanning is OFF"; off=$((off+1)); else unreadl "$r" secret-scanning "$status" "$(msg)"; fi ;;
    *) unreadl "$r" secret-scanning "$status" "$(msg)" ;;
  esac

  call "$r" dependabot "repos/$owner/$r/dependabot/alerts?state=open&severity=critical,high&per_page=100"
  case "$status" in
    200) c=$(printf '%s' "$body" | jq 'length' 2>/dev/null || echo 0)
         if [ "${c:-0}" -gt 0 ]; then
           pk=$(printf '%s' "$body" | jq -r '[.[] | "\(.dependency.package.name // "?") \(.security_advisory.severity // "?")"] | unique | .[0:5] | join("; ")' 2>/dev/null)
           finding "$r" "dependabot $c open critical/high alert(s): $pk"; open_n=$((open_n+c))
         fi ;;
    404|403) if msg | grep -qi 'archived repositories'; then if [ "$detail" -eq 1 ]; then echo "GA $r: note: archived repo, GitHub offers no Dependabot alerts for it (not a finding, not unread)"; fi
             elif msg | grep -qi 'disabled\|not enabled'; then finding "$r" "dependabot alerts are OFF"; off=$((off+1)); else unreadl "$r" dependabot "$status" "$(msg)"; fi ;;
    *) unreadl "$r" dependabot "$status" "$(msg)" ;;
  esac

  call "$r" code "repos/$owner/$r/code-scanning/alerts?state=open&per_page=100"
  case "$status" in
    200) c=$(printf '%s' "$body" | jq '[.[] | select((.rule.security_severity_level // "") | test("critical|high"))] | length' 2>/dev/null || echo 0)
         if [ "${c:-0}" -gt 0 ]; then finding "$r" "code-scanning $c open critical/high alert(s)"; open_n=$((open_n+c)); fi ;;
    404|403) if msg | grep -qi 'no analysis found\|disabled\|not enabled\|must be enabled'; then finding "$r" "code-scanning is OFF (no analysis has ever run)"; off=$((off+1)); else unreadl "$r" code-scanning "$status" "$(msg)"; fi ;;
    *) unreadl "$r" code-scanning "$status" "$(msg)" ;;
  esac

  # push protection: only an admin token sees the setting, so a missing value is "unknown", never "on"
  if [ -z "${GA_FAKE_DIR:-}" ]; then
    pp=$(gh api "repos/$owner/$r" -q '.security_and_analysis.secret_scanning_push_protection.status // "unknown"' 2>/dev/null || echo unknown)
    [ "$pp" = "disabled" ] && { finding "$r" "secret-scanning push protection is OFF"; off=$((off+1)); }
  fi
done <<<"$list"

echo "github-alerts: $read_n repos read, $found findings ($off features OFF, $open_n open alerts), $unread reads failed"
for k in $(printf '%s\n' $kinds | sort -u); do echo "  kind $k: $(printf '%s\n' $kinds | grep -cx "$k")"; done
[ "$read_n" -eq 0 ] && { echo "NAMED STOP [READ_NOTHING] github-alerts: no repo was read, so this is not a clean result"; exit 3; }
[ -z "$only" ] && [ "$read_n" -lt "$minrepos" ] && { echo "NAMED STOP [BELOW_FLOOR] github-alerts: read $read_n repos, the floor is $minrepos"; exit 3; }
[ "$found" -gt 0 ] && exit 1
[ "$unread" -gt 0 ] && { echo "NAMED STOP [ALERTS_UNREAD] github-alerts: $unread reads failed, so those features are unknown, not clean (the token needs read access to security events, Dependabot alerts and secret scanning alerts)"; exit 3; }
exit 0

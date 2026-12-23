#!/bin/bash
# site-probe.sh: our own PASSIVE look at a live site from the outside. No third-party scanner.
# Rules it keeps: GET requests only (never POST, never a sign-in, never fuzzing), one second between requests,
# a plain User-Agent with no personal details, and no value of a key is ever printed (only its kind).
# One site per ISO week from sites.json (--all for every site, --site ID for one, --domain HOST for one host).
# Checks per domain:
#   exposed files   /.env, /.git/config, /backup.zip, /wp-admin: only a real signature in the body counts, so a
#                   single-page app that answers 200 to everything is not a false alarm
#   admin walls     /admin and /api/admin*: follow redirects; a 401, 403, a login page, a 404 or the app's own
#                   fallback is fine; content with no login is a FAIL
#   headers         CSP with script-src (or default-src), HSTS, nosniff, frame-ancestors or X-Frame-Options, Referrer-Policy (WARN)
#   source maps     *.map next to each bundle, served for real (FAIL)
#   CORS            Access-Control-Allow-Origin: * (or a reflected origin) on an API route that returns data (FAIL)
#   bundles         the site's JS searched for live-key shapes (FAIL); Stripe pk_test or pk_live is reported (INFO), never a fail
# Output: "SP <host> FAIL|WARN|INFO|UNREAD <check>: <detail>". Exit 0 no FAIL, 1 FAIL, 3 a site could not be read
# (never a pass), 2 usage.
# Usage: site-probe.sh [--all | --site ID | --domain HOST] [--week N] [--sites FILE] [--scheme https|http] [--delay SECONDS]
# Default output is COUNTS per severity and check only: this repo is public, so a CI summary naming a site host or path would be a map
# for attackers. --detail prints each line (host, path) and is refused when CI=true or GITHUB_ACTIONS=true (exit 3).
set -u
here=$(cd "$(dirname "$0")" && pwd)
sites="$here/sites.json"; mode=week; wk=""; sid=""; dom=""; scheme=https; delay=1; detail=0
while [ $# -gt 0 ]; do
  case "$1" in
    --all) mode=all; shift ;;
    --site) mode=site; sid="${2:-}"; shift 2 ;;
    --domain) mode=domain; dom="${2:-}"; shift 2 ;;
    --week) wk="${2:-}"; shift 2 ;;
    --sites) sites="${2:-}"; shift 2 ;;
    --scheme) scheme="${2:-}"; shift 2 ;;
    --delay) delay="${2:-}"; shift 2 ;;
    --detail) detail=1; shift ;;
    *) echo "NAMED STOP [BAD_ARG] site-probe: unknown argument $1"; exit 2 ;;
  esac
done
if [ "$detail" -eq 1 ] && { [ "${CI:-}" = "true" ] || [ "${GITHUB_ACTIONS:-}" = "true" ]; }; then echo "NAMED STOP [DETAIL_REFUSED_IN_CI] site-probe: --detail names site hosts and this repo is public, so it never runs in CI"; exit 3; fi
command -v jq >/dev/null || { echo "NAMED STOP [NO_JQ] site-probe: jq is not installed"; exit 3; }
command -v curl >/dev/null || { echo "NAMED STOP [NO_CURL] site-probe: curl is not installed"; exit 3; }

# ---- which domains this run
domains=""
if [ "$mode" = domain ]; then
  domains="$dom"
else
  [ -f "$sites" ] || { echo "NAMED STOP [NO_SITES] site-probe: $sites not found"; exit 3; }
  count=$(jq '.sites | length' "$sites" 2>/dev/null || echo 0)
  [ "${count:-0}" -gt 0 ] || { echo "NAMED STOP [NO_SITES] site-probe: $sites lists no site, so nothing would be probed"; exit 3; }
  case "$mode" in
    all) domains=$(jq -r '.sites[].domains[]' "$sites" | sort -u) ;;
    site) domains=$(jq -r --arg id "$sid" '.sites[] | select(.id==$id) | .domains[]' "$sites")
          [ -n "$domains" ] || { echo "NAMED STOP [NO_SUCH_SITE] site-probe: $sid is not in $sites"; exit 3; } ;;
    week) w=${wk:-$(date +%V)}; w=$((10#$w)); idx=$(( (w - 1) % count ))
          if [ "$detail" -eq 1 ]; then echo "site-probe: ISO week $w, site $((idx+1)) of $count: $(jq -r --argjson i "$idx" '.sites[$i].id' "$sites")"; else echo "site-probe: ISO week $w, site $((idx+1)) of $count"; fi
          domains=$(jq -r --argjson i "$idx" '.sites[$i].domains[]' "$sites") ;;
  esac
fi
[ -n "$domains" ] || { echo "NAMED STOP [NO_DOMAINS] site-probe: no domain chosen"; exit 3; }

W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
UA="security-scan/1.0 (passive read-only check)"
fails=0; warns=0; unread=0; read_n=0; reqs=0
kinds=""
emit() { kinds="$kinds $2-$3"; if [ "$detail" -eq 1 ]; then echo "SP $1 $2 $3: $4"; fi; case "$2" in FAIL) fails=$((fails+1)) ;; WARN) warns=$((warns+1)) ;; UNREAD) unread=$((unread+1)) ;; esac; }

# fetch URL [curl args]: GET, follows up to 3 redirects. Sets code, final; leaves $W/body and $W/hdr (last hop only)
fetch() {
  local url=$1; shift
  [ "$delay" = 0 ] || sleep "$delay"
  : >"$W/body"; : >"$W/all"
  local out
  out=$(curl -sS -L --max-redirs 3 --max-time 15 --max-filesize 5000000 -A "$UA" -D "$W/all" -o "$W/body" -w '%{http_code} %{url_effective}' "$@" "$url" 2>/dev/null)
  code=${out%% *}; final=${out#* }; [ -n "$code" ] || code=000
  tr -d '\r' <"$W/all" | awk 'BEGIN{RS="";ORS="\n\n"} {b=$0} END{print b}' >"$W/hdr"
  reqs=$((reqs+1))
}
hget() { grep -i "^$1:" "$W/hdr" | head -1 | cut -d: -f2- | sed 's/^ *//'; }
sum() { cksum <"$1" | cut -d' ' -f1; }
# a live-key shape in a file: prints the kind names, never the value
keykinds() {
  local f=$1 k=""
  grep -qE 'sk_live_[A-Za-z0-9]{10,}' "$f" && k="$k sk_live_(Stripe)"
  grep -qE 'rk_live_[A-Za-z0-9]{10,}' "$f" && k="$k rk_live_(Stripe)"
  grep -qE 'sk-ant-[A-Za-z0-9_-]{20,}' "$f" && k="$k sk-ant-(Anthropic)"
  grep -qE 'sk-proj-[A-Za-z0-9_-]{20,}' "$f" && k="$k sk-proj-(OpenAI)"
  grep -qE 'whsec_[A-Za-z0-9]{20,}' "$f" && k="$k whsec_(Stripe-webhook)"
  grep -qE 'ghp_[A-Za-z0-9]{30,}' "$f" && k="$k ghp_(GitHub)"
  grep -qE -- '-----BEGIN (RSA |EC |OPENSSH )?PRIVATE KEY-----' "$f" && k="$k private-key"
  grep -qE '(^|[^A-Za-z0-9_])re_[A-Za-z0-9]{6,12}_[A-Za-z]{0,8}[0-9][A-Za-z0-9]{14,}' "$f" && k="$k re_(Resend)"
  echo "$k" | sed 's/^ //'
}

for host in $domains; do
  base="$scheme://$host"
  fetch "$base/"
  if [ "$code" = 000 ] || [ "$code" -ge 400 ] 2>/dev/null; then emit "$host" UNREAD root "GET / answered HTTP $code, so this site was not read"; continue; fi
  read_n=$((read_n+1))
  cp "$W/body" "$W/root.body"; cp "$W/hdr" "$W/root.hdr"; rootsum=$(sum "$W/root.body")
  tr -d '\r' <"$W/root.hdr" >"$W/hdr"

  # ---- headers on the front page
  csp=$(hget content-security-policy)
  if [ -z "$csp" ]; then emit "$host" WARN headers "no Content-Security-Policy"
  else echo "$csp" | grep -qE 'script-src|default-src' || emit "$host" WARN headers "Content-Security-Policy has no script-src or default-src"; fi
  [ "$scheme" = https ] && [ -z "$(hget strict-transport-security)" ] && emit "$host" WARN headers "no Strict-Transport-Security"
  hget x-content-type-options | grep -qi nosniff || emit "$host" WARN headers "no X-Content-Type-Options: nosniff"
  { echo "$csp" | grep -q 'frame-ancestors'; } || [ -n "$(hget x-frame-options)" ] || emit "$host" WARN headers "no frame-ancestors and no X-Frame-Options (can be framed)"
  [ -n "$(hget referrer-policy)" ] || emit "$host" WARN headers "no Referrer-Policy"

  # ---- what the app answers for a path that cannot exist (single-page apps answer 200 to everything)
  fetch "$base/security-probe-no-such-page-$$"
  fbcode=$code; fbsum=$(sum "$W/body")
  isfallback() { [ "$fbcode" = 200 ] && [ "$(sum "$W/body")" = "$fbsum" ]; }

  # ---- exposed files: a real signature in the body, never just a 200
  for spec in "/.env|^[A-Z][A-Z0-9_]+=|an .env file" "/.git/config|\[core\]|a git config" "/wp-admin/|wp-login|wp-content|wp-includes|a WordPress admin" "/backup.zip|__ZIP__|a zip backup"; do
    p=${spec%%|*}; rest=${spec#*|}; sig=${rest%%|*}; what=${rest#*|}
    case "$p" in /wp-admin/) sig='wp-login|wp-content|wp-includes'; what="a WordPress admin" ;; esac
    fetch "$base$p" -r 0-4000
    [ "$code" = 200 ] || [ "$code" = 206 ] || continue
    isfallback && continue
    if [ "$sig" = "__ZIP__" ]; then [ "$(head -c 2 "$W/body")" = "PK" ] && emit "$host" FAIL exposed "$p serves $what"
    elif grep -qE "$sig" "$W/body" || echo "$final" | grep -q 'wp-login'; then emit "$host" FAIL exposed "$p serves $what"; fi
  done

  # ---- admin walls
  for p in /admin /admin/ /api/admin /api/admin/users; do
    fetch "$base$p"
    case "$code" in
      401|403) ;;
      404|410|405|000) ;;
      2*) if isfallback || [ "$(sum "$W/body")" = "$rootsum" ]; then :
          elif grep -qiE 'type=.?password|sign in|log ?in|passcode|enter.*password' "$W/body"; then :
          else emit "$host" FAIL admin "$p answered $code with content and no login wall"; fi ;;
      5*) emit "$host" WARN admin "$p answered server error $code" ;;
    esac
  done

  # ---- bundles: key shapes, source maps, API paths, Stripe key mode
  grep -oE '(src|href)="[^"]+\.m?js[^"]*"' "$W/root.body" | sed -E 's/^(src|href)="//; s/"$//' | sort -u | head -8 >"$W/bundles"
  : >"$W/apis"; modes=""
  while IFS= read -r b; do
    [ -n "$b" ] || continue
    case "$b" in
      http://*|https://*) case "$b" in "$base"/*) u=$b ;; *) continue ;; esac ;;
      //*) continue ;;
      /*) u="$base$b" ;;
      *) u="$base/$b" ;;
    esac
    fetch "$u"
    [ "$code" = 200 ] || continue
    k=$(keykinds "$W/body")
    [ -z "$k" ] || emit "$host" FAIL bundle "$(echo "$u" | sed "s#^$base##; s#?.*##") holds a live-key shape: $k"
    grep -qE 'AIza[0-9A-Za-z_-]{30,}' "$W/body" && emit "$host" INFO bundle "a Google browser key (AIza) is in $(echo "$u" | sed "s#^$base##; s#?.*##"): fine only if it is restricted to this site's referrers"
    grep -qE 'pk_live_[A-Za-z0-9]{10,}' "$W/body" && modes="$modes live"
    grep -qE 'pk_test_[A-Za-z0-9]{10,}' "$W/body" && modes="$modes test"
    grep -oE '"/api/[A-Za-z0-9_/-]+"' "$W/body" | tr -d '"' >>"$W/apis"
    mapu=$(echo "$u" | sed 's/?.*//').map
    fetch "$mapu" -r 0-100
    if { [ "$code" = 200 ] || [ "$code" = 206 ]; } && head -c 40 "$W/body" | grep -qE '^\{ *"version" *: *3'; then
      emit "$host" FAIL sourcemap "$(echo "$mapu" | sed "s#^$base##") is served, so anyone can read the original code"
    fi
  done <"$W/bundles"
  [ -z "$modes" ] || emit "$host" INFO stripe "Stripe publishable key mode in the bundles:$(echo "$modes" | tr ' ' '\n' | sort -u | tr '\n' ' ')"

  # ---- CORS on API routes that return data (GET only; verbs that could act are never requested)
  sort -u "$W/apis" | grep -viE 'send|generate|create|checkout|pay|chat|ask|email|sms|call|voice|submit|subscribe|webhook|stripe|login|logout|auth|upload|delete|remove|admin|track|event|log|unsubscribe|verify|reset|invite|book|order|signup|register|contact|message|notify|run|start|cron|sync|import|export|download' | head -4 >"$W/apis.safe"
  for p in /api/health /api/config $(cat "$W/apis.safe"); do
    fetch "$base$p" -H "Origin: https://security-probe.invalid"
    [ "$code" = 200 ] || continue
    isfallback && continue
    [ "$(wc -c <"$W/body")" -gt 2 ] || continue
    acao=$(hget access-control-allow-origin)
    if [ "$acao" = "*" ]; then emit "$host" FAIL cors "$p returns data and allows any website (Access-Control-Allow-Origin: *)"
    elif [ "$acao" = "https://security-probe.invalid" ]; then emit "$host" FAIL cors "$p returns data and reflects any Origin"; fi
  done
done

echo "site-probe: $read_n of $((read_n+unread)) domain(s) read, $reqs GET requests, $fails FAIL, $warns WARN, $unread UNREAD"
for k in $(printf '%s\n' $kinds | sort -u); do echo "  kind $k: $(printf '%s\n' $kinds | grep -cx "$k")"; done
[ "$read_n" -eq 0 ] && { echo "NAMED STOP [READ_NOTHING] site-probe: no site answered, so this is not a clean result"; exit 3; }
[ "$fails" -gt 0 ] && exit 1
[ "$unread" -gt 0 ] && { echo "NAMED STOP [SITE_UNREAD] site-probe: $unread domain(s) could not be read, so they are unknown, not clean"; exit 3; }
exit 0

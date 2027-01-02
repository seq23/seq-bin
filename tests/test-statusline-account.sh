#!/bin/bash
# The status line saves the plan's usage to one file that ai-run, night-repair and Boss OS's agents read as HER
# plan's numbers. Only a session on her own sign-in may write it, tagged; any other account leaves it alone.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
SL="$PWD/claude-statusline.sh"
D="$(mktemp -d)"; trap 'rm -rf "$D"' EXIT
F="$D/.local/state/claude-rate-limits.json"
fails=0; checks=0
ok() { checks=$((checks + 1)); echo "ok   $1"; }
bad() { checks=$((checks + 1)); fails=$((fails + 1)); echo "FAIL $1"; }

# one status line call: $1 is the weekly use it reports, the rest are settings for that session
run() {
  local used="$1"; shift
  printf '{"model":{"display_name":"TEST"},"rate_limits":{"seven_day":{"used_percentage":%s,"resets_at":4102444800}}}' "$used" |
    env -u CLAUDE_CONFIG_DIR -u CLAUDE_CODE_OAUTH_TOKEN -u ANTHROPIC_API_KEY -u ANTHROPIC_AUTH_TOKEN HOME="$D" "$@" bash "$SL" >/dev/null
}
saved() { tr -d ' ' < "$F" 2>/dev/null; }

run 11
case "$(saved)" in *'"account":"seq"'*'"used_percentage":11'*) ok "her session writes the file, tagged seq" ;; *) bad "her session writes the file, tagged seq: $(saved)" ;; esac
rm -f "$F"
run 12 CLAUDE_CONFIG_DIR="$D/.claude/"
case "$(saved)" in *'"used_percentage":12'*) ok "her default config folder named outright still writes" ;; *) bad "her default config folder named outright still writes: $(saved)" ;; esac

for other in CLAUDE_CONFIG_DIR="$D/.claude-wp" CLAUDE_CONFIG_DIR="$D/.claude-other/" CLAUDE_CODE_OAUTH_TOKEN=invented ANTHROPIC_API_KEY=invented ANTHROPIC_AUTH_TOKEN=invented; do
  name="${other%%=*}"; [ "$name" = CLAUDE_CONFIG_DIR ] && name="$name=$(basename "${other#*=}")"
  rm -f "$F"
  run 100 "$other"
  if [ ! -e "$F" ]; then ok "$name writes no file"; else bad "$name writes no file: $(saved)"; fi
  run 13
  run 100 "$other"
  case "$(saved)" in *'"used_percentage":13'*) ok "$name leaves her reading as it was" ;; *) bad "$name leaves her reading as it was: $(saved)" ;; esac
done

# the badge names the account: both West Peek sign-in folders say so, hers does not
badge() { printf '{"model":{"display_name":"TEST"}}' | env -u CLAUDE_CONFIG_DIR HOME="$D" "$@" bash "$SL"; }
for wp in .claude-wp .claude-westpeek; do
  out="$(badge CLAUDE_CONFIG_DIR="$D/$wp")"
  case "$out" in *"WEST PEEK"*) ok "$wp is badged West Peek" ;; *) bad "$wp is badged West Peek: $out" ;; esac
done
out="$(badge CLAUDE_CONFIG_DIR="$D/.claude")"
case "$out" in *"SEQ.TAYLOR"*) ok "her own folder is badged hers" ;; *) bad "her own folder is badged hers: $out" ;; esac

echo "$checks checks, $fails failed"
[ "$checks" -eq 15 ] && [ "$fails" -eq 0 ]

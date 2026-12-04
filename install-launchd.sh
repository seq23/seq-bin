#!/bin/bash
# Install every launchd job versioned in ~/bin/launchd, at the CENTRAL times written in each file.
#
# WHY (1 Nov 2026, the approved weekly schedule). Her Mac runs on Eastern and launchd reads a plist's
# Hour in the Mac's own zone. These files were copied in as written, so the CI sweep "Monday and
# Friday 08:00 CT" really fired at 07:00 Central, and every other job here an hour early. Boss OS's
# installer had already fixed this for its own jobs (26 Oct 2026): it writes Central hours and moves
# each one to the Mac's zone just before loading. This routes ~/bin through the SAME mechanism,
# boss-os scripts/ops/plist-central.mjs, so there is one rule and one implementation.
#
#   ~/bin/install-launchd.sh            # install all (copy, move to the Mac's zone, lint, reload)
#   ~/bin/install-launchd.sh <label>…   # just these (a retired one is refused)
#   Either way, every label in launchd/retired.txt is booted out and archived first.
#
# Every file is parsed by plutil before it is loaded; a file that will not parse is a NAMED STOP.
# When her Mac changes zone, tz-watch.sh (com.seq.tz-watch) runs this again for every label but its own.
# LAUNCHD_SRC / LAUNCH_AGENTS_DIR / LAUNCHCTL exist for tests/test-tz-watch.sh only.
# Boss OS's Schedule page (☰ More → Schedule) lists each job; `npm run schedule:check` in boss-os
# fails if one fires at another time.
set -euo pipefail
BIN="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="${LAUNCHD_SRC:-$BIN/launchd}"
AGENTS="${LAUNCH_AGENTS_DIR:-$HOME/Library/LaunchAgents}"
LCTL="${LAUNCHCTL:-launchctl}"
# The mover from main: Boss OS's runtime checkout (synced to main every 10 min), else her checkout.
BOSS="${BOSS_OS_REPO:-$HOME/.boss-os/runtime}"
[ -f "$BOSS/scripts/ops/plist-central.mjs" ] || BOSS="$HOME/GitHub/boss-os"
CENTRAL="$BOSS/scripts/ops/plist-central.mjs"
[ -f "$CENTRAL" ] || { echo "NAMED STOP [NO_PLIST_CENTRAL] $CENTRAL not found: the Central-time mover lives in boss-os. Nothing installed." >&2; exit 2; }
# RETIRED JOBS (4 Dec 2026, the CI sweep's three): every label in $SRC/retired.txt is booted out and its
# LaunchAgents copy moved to ~/Archive/launchagents-retired/ (never deleted) on every run, and is never installed.
RETIRED_FILE="$SRC/retired.txt"
ARCHIVE="${LAUNCHD_ARCHIVE:-$HOME/Archive/launchagents-retired}"
retired() { [ -f "$RETIRED_FILE" ] && awk -F'\t' -v l="$1" '!/^#/ && $1 == l {f = 1} END {exit !f}' "$RETIRED_FILE"; }
loaded() { "$LCTL" list 2>/dev/null | awk -v l="$1" '$3 == l {f = 1} END {exit !f}'; }
retire_all() {
  [ -f "$RETIRED_FILE" ] || return 0
  local label dst
  while IFS=$'\t' read -r label _; do
    case "$label" in ''|'#'*) continue ;; esac
    dst="$AGENTS/$label.plist"
    if [ -f "$dst" ] || loaded "$label"; then
      "$LCTL" bootout "gui/$(id -u)/$label" 2>/dev/null || true
      if [ -f "$dst" ]; then mkdir -p "$ARCHIVE" && mv "$dst" "$ARCHIVE/$label.plist.$(date +%Y%m%d)"; fi
      if loaded "$label"; then
        echo "NAMED STOP [RETIRE_FAILED] $label is still loaded after bootout" >&2; return 1
      fi
      echo "retired $label (booted out; plist archived in $ARCHIVE)"
    fi
  done < "$RETIRED_FILE"
}
labels=("$@")
if [ ${#labels[@]} -eq 0 ]; then
  for f in "$SRC"/*.plist; do labels+=("$(basename "$f" .plist)"); done
fi
for label in "${labels[@]}"; do
  retired "$label" && { echo "NAMED STOP [RETIRED_JOB] $label is retired (launchd/retired.txt); not installed" >&2; exit 2; }
done
retire_all || exit 1
[ ${#labels[@]} -gt 0 ] || { echo "NAMED STOP [NOTHING_TO_INSTALL] no plist in $SRC" >&2; exit 2; }
mkdir -p "$AGENTS"
# The reload is launchd-reload's (21 Nov 2026): a disabled (paused), running or held job keeps its pause
# and its old schedule until it can be reloaded; a failed reload puts the old schedule back.
"$BIN/launchd-reload" --seed >/dev/null
rc=0
for label in "${labels[@]}"; do
  src="$SRC/$label.plist"
  [ -f "$src" ] || { echo "NAMED STOP [NO_SUCH_JOB] $src" >&2; exit 2; }
  dst="$AGENTS/$label.plist"
  prev="$(mktemp)"; [ -f "$dst" ] && cp "$dst" "$prev"
  cp "$src" "$dst"
  # A file that cannot be moved to the Mac's zone never stays in LaunchAgents: the one there before goes back.
  if ! node "$CENTRAL" "$dst"; then
    if [ -s "$prev" ]; then cp "$prev" "$dst"; else rm -f "$dst"; fi
    echo "NAMED STOP [PLIST_TZ] $label: not moved to this Mac's zone; the previous file is back, not reloaded" >&2
    rm -f "$prev"; rc=1; continue
  fi
  rm -f "$prev"
  "$BIN/launchd-reload" "$dst" || rc=1   # it lints too: a malformed file is replaced by the last good one (PLIST_MALFORMED)
done
"$LCTL" list | grep -E "$(IFS='|'; echo "${labels[*]}")" || { echo "NAMED STOP [NOT_LOADED] none of the jobs is listed by launchctl" >&2; exit 1; }
exit $rc

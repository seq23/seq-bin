#!/bin/bash
# Twice-monthly ENCRYPTED full snapshot of what lives only on this Mac (her rulings 8 Nov 2026):
# one AES-256 disk image, uploaded to sequoialtaylor@gmail.com's Drive (rclone remote "gdrive-sl",
# scope drive.file), folder Mac-Snapshots, newest 2 kept. launchd com.seq.mac-snapshot, 1st and 15th
# at 22:05 Central (night, from 21 Nov 2026). Unlike the nightly drive-backup.sh (seq.taylor's Drive), this one carries the Boss OS
# vault AND its master key, which otherwise exists only in this Mac's login Keychain.
#
#   ~/bin/mac-snapshot.sh --now        # a run now (the scheduled run is the same thing)
#   ~/bin/mac-snapshot.sh --measure    # how big the snapshot would be: sizes only, nothing is copied or uploaded
#   ~/bin/mac-snapshot.sh --set-passphrase  # hidden pop-up (twice), saved to the Keychain item mac-snapshot/sequoia
#   ~/bin/mac-snapshot.sh --own-client # gdrive-sl uses the same own Google OAuth client as gdrive, then sign in
#   tests/test-mac-snapshot.sh         # the fixture run: tiny image, test passphrase, local "Drive"
#
# Media rule (her call 8 Nov 2026): only irreplaceable sources (recorded voice samples, reference audio,
# original footage). Never rendered videos, Python environments or downloadable models: the README inside
# the image says where the models come from. Ask The Flowers (iCloud, 2026 misc; was ~/Movies) is left out: checked 8 Nov 2026, it
# holds only rendered exports (trailer v1-v5, _review renders, contact sheets) made from the sources in
# ~/.boss-os/trailers/ask-the-flowers, which left the Mac on 26 Dec 2026 (her ask): films and sources are in
# Google Drive, "Movies - one-time backup 2026-12-26", every file checked by hash.
#
# Secrets: the vault key and the passphrase go from `security … -w` straight into a 0600 file in staging
# or a pipe into hdiutil -stdinpass. Neither is ever an argument, an environment variable or a log line.
# Rule 0: exit 0 only after an image was built, opened read-only with the passphrase, matched staging file
# for file and byte for byte, uploaded, and its size on Drive confirmed. Anything else is a NAMED STOP.
#
# Test-only overrides: MAC_SNAPSHOT_HOME (sources), MAC_SNAPSHOT_SECURITY (a stub for /usr/bin/security),
# MAC_SNAPSHOT_REMOTE, MAC_SNAPSHOT_NO_NOTIFY=1, MAC_SNAPSHOT_TEST_TAMPER=1 (adds a file after the image
# is built, so the verify step must catch it), MAC_SNAPSHOT_TEST_DIE_MOUNTED=1 (the run ends while the image
# is open for checking), MAC_SNAPSHOT_KEYCHAIN_VAULT (service name), MAC_SNAPSHOT_HDIUTIL (a stub for the
# detach), MAC_SNAPSHOT_TEST_FREE_KB (free space the Mac reports), MAC_SNAPSHOT_TEST_NO_CLONE=1 (staging
# counts as a real copy), MAC_SNAPSHOT_TEST_TAMPER=2 (changes a staged file without changing its size).
set -uo pipefail
umask 077
export PATH=/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin
BIN="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MODE="${1:---now}"
case "$MODE" in --now|--measure|--set-passphrase|--own-client) ;; *) echo "usage: mac-snapshot.sh [--now|--measure|--set-passphrase|--own-client]" >&2; exit 64 ;; esac
[ "$MODE" != --now ] || echo "OWED 1 Mac snapshots"  # the daily check reads this and the OUTPUT line at the end
H="${MAC_SNAPSHOT_HOME:-$HOME}"
SECURITY="${MAC_SNAPSHOT_SECURITY:-/usr/bin/security}"
HDIUTIL="${MAC_SNAPSHOT_HDIUTIL:-hdiutil}"
FILES="$BIN/snapshot-files.mjs"
REMOTE="${MAC_SNAPSHOT_REMOTE:-gdrive-sl}"
DEST="$REMOTE:Mac-Snapshots"
KEEP=2
VAULT_SERVICE="${MAC_SNAPSHOT_KEYCHAIN_VAULT:-west-peek-os-vault}"   # boss-os scripts/vault/vault.mjs
MAXSECS="${MAC_SNAPSHOT_MAX_SECS:-10800}"
START=$(date +%s)
D=$(date +%Y-%m-%d); NAME="mac-snapshot-$D.dmg"
LOGDIR="${MAC_SNAPSHOT_LOGDIR:-$HOME/Library/Logs/mac-snapshot}"; mkdir -p "$LOGDIR"; LOG="$LOGDIR/$D.log"
# A bare `security add-generic-password … -w` run from a `!` prompt saved a BLANK passphrase (8 Nov 2026):
# the pop-up below is the only route offered.
# shellcheck disable=SC2088  # shown to her as text, not expanded
PASS_LINE='~/bin/mac-snapshot.sh --set-passphrase'
DRIVE_LINE='rclone config create gdrive-sl drive scope drive.file'

log() { printf '%s %s\n' "$(date '+%H:%M:%S')" "$*" | tee -a "$LOG"; }

# The one channel ~/bin jobs reach her by: a Boss OS Open Loops row (open-loops.mjs, token from the vault,
# as tz-watch.sh does), plus a macOS banner. One row, stop MAC_SNAPSHOT: a failure opens it, success closes it.
notify() {  # $1 = ok|stop  $2 = one line  $3 = what to do (stop only)  $4 = owner
  local body
  if [ "$1" = ok ]; then
    body=$(node -e 'console.log(JSON.stringify({repo:"seq23/seq-bin",business:"personal",owner:"claude",stop:"MAC_SNAPSHOT",cleared:true,title:process.argv[1],finish_line:"a verified encrypted snapshot is on sequoialtaylor'"'"'s Drive"}))' "$2")
  else
    body=$(node -e 'console.log(JSON.stringify({repo:"seq23/seq-bin",business:"personal",owner:process.argv[3],stop:"MAC_SNAPSHOT",title:process.argv[1],next_step:process.argv[2].slice(0,400),finish_line:"a verified encrypted snapshot is on sequoialtaylor'"'"'s Drive"}))' "$2" "$3" "$4")
  fi
  if [ "${MAC_SNAPSHOT_NO_NOTIFY:-}" = 1 ]; then log "NOTIFY (test, not sent) $body"; return 0; fi
  osascript -e "display notification \"${2//\"/}\" with title \"Mac snapshot\"" >/dev/null 2>&1 || true
  local vr="$HOME/.boss-os/runtime"; [ -f "$vr/scripts/vault/vault.mjs" ] || vr="$HOME/GitHub/boss-os"
  if ! (cd "$vr" && npm run -s vault:run -- node "$BIN/open-loops.mjs" "$body") >>"$LOG" 2>&1; then
    log "NAMED STOP [SNAPSHOT_NOTIFY_FAILED] the Open Loops row could not be posted; the banner was shown."
  fi
}

stop() {  # $1 = code  $2 = one line  $3 = what to do  $4 = owner (default claude)  $5 = exit code
  log "NAMED STOP [$1] $2 — $3"
  notify stop "Mac snapshot stopped: $2" "[$1] $3 Log: $LOG" "${4:-claude}"
  exit "${5:-2}"
}

left() { echo $(( MAXSECS - ($(date +%s) - START) )); }
# Bounded step: perl's alarm kills the step when the run's time is up (macOS has no timeout(1)).
bounded() {
  local l; l=$(left); [ "$l" -gt 30 ] || return 142
  perl -e 'alarm shift @ARGV; exec @ARGV or exit 127' "$l" "$@"
}

STAGE=""; MNT=""
mounted() { mount | grep -F " on $1 " >/dev/null; }
# Detach, and believe the mount table, not the exit code: 0 only when the image is really closed.
close_image() {
  "$HDIUTIL" detach "$MNT" -quiet >>"$LOG" 2>&1 || "$HDIUTIL" detach "$MNT" -quiet -force >>"$LOG" 2>&1
  mounted "$MNT" && return 1
  MNT=""
}
cleanup() {
  [ -n "$STAGE" ] || return 0
  chflags -R nouchg "$STAGE/root" 2>/dev/null
  if [ -n "$MNT" ] && mounted "$MNT" && ! close_image; then
    # The plain copy goes; the folder holding the open image stays (nothing is deleted under a live mount).
    rm -rf "$STAGE/root" "$STAGE/lists"
    log "NAMED STOP [SNAPSHOT_STILL_OPEN] the image would not close: run hdiutil detach $MNT -force, then delete $STAGE"
    return 0
  fi
  rm -rf "$STAGE"
}
trap cleanup EXIT
trap 'stop SNAPSHOT_INTERRUPTED "the run was interrupted" "Run it again: ~/bin/mac-snapshot.sh --now" claude 130' INT TERM

# The passphrase never leaves a pipe. -w prints it with a trailing newline; Finder's prompt has none.
passphrase() { "$SECURITY" find-generic-password -s mac-snapshot -a sequoia -w 2>/dev/null | tr -d '\n'; }

# ─── What goes in ──────────────────────────────────────────────────────────────────────────────────────
# Rebuildable everywhere: dependency folders, caches, Python environments, compiled files.
COMMON=(--exclude node_modules/ --exclude '.venv*/' --exclude venv/ --exclude site-packages/
        --exclude __pycache__/ --exclude '*.pyc' --exclude .cache/ --exclude .next/ --exclude .turbo/
        --exclude DerivedData/ --exclude Pods/ --exclude .pytest_cache/ --exclude .mypy_cache/
        --exclude .parcel-cache/ --exclude .DS_Store)
# source (relative to home) | extra rsync excludes, ";"-separated
SOURCES=(
  ".west-peek-os/vault|"
  ".claude|*.jsonl;/sessions/;/file-history/;/paste-cache/;/cache/;/shell-snapshots/;/session-env/;/telemetry/;/chrome/;/statsig/;/todos/;/plugins/cache/"
  ".boss-os|/runtime/;/browser/;/kdp-profile/;/repo-change/;/trailers/**.mp4;/trailers/**.MP4"
  # Work holds 8raise-tools, Misc, claude-work and codex-briefs (moved there 8 Nov 2026): listed once.
  # Left out (11 Dec 2026, the 15 Dec image had grown to 7.3 GB on a 15 GB Drive): browser profiles
  # (a sign-in redone, never a source; yt-comparison's was 2 GB), and rendered Shorts batches (her
  # media rule: never rendered videos; the flow clips they are cut from stay in).
  "Work|/claude-work/tts/*.onnx;/claude-work/tts/voices-*.bin;**/chrome-profile/;/pbs-story-shorts/batch-*/**.mp4"
  "Brains|"   # hourly copy of the Boss OS brains (the live ones are in its database)
  "Notes|"
  "bin|"
  "Library/Application Support/tz-watch|"
  "Library/Application Support/drive-backup|"
  # Desktop, Documents and Downloads are left out (4 Dec 2026): macOS blocks scheduled jobs from them
  # ("Operation not permitted", run of 1 Dec), and Desktop + Documents already sync to iCloud Drive.
  "HANDOFF.md|"
  ".codex/skills|"
)
# Left out because running the thing again makes it again. source | rsync exclude | why. Nothing she wrote or
# bought goes here (1 Jan 2027: staging had grown to 12.6 GB with 8 GB free on the Mac). Work/tasks/logs
# stays whole: beside the walk screenshots it holds the before-copies of live store pictures.
REMADE=(
  "Work|/topbarz-booth/pictures-*/|the booth walk's screenshots and recordings, a folder per PR and per walk"
  "Work|/tasks/*-shots/**.png|PR and test screenshot folders"
  "Work|/spry/*-shots/**.png|PR and test screenshot folders"
  "Work|/blitz-work/**.png|builders' screenshots of their own test walks"
  "Work|/blitz-work/dw-gate-*/**.mp4|a device-gate run's downloaded recordings (a CI artifact)"
  ".boss-os|/ship-reviews/**.png|screenshots the ship review took of each PR; its verdicts stay"
)
# Clones of public GitHub repos, source | folder. Left out only while git says nothing in one is ours alone.
CLONES=(
  ".claude|plugins/marketplaces/openseo"
  ".boss-os|research-tools/last30days-skill"
)
CODEX_FILES=(config.toml AGENTS.md)   # ~/.codex config only, never its sessions

# On GitHub and nothing of ours in it: no change, no untracked or ignored file, no unpushed commit, no stash.
on_github() {  # $1 = folder
  [ -d "$1/.git" ] || return 1
  git -C "$1" remote get-url origin 2>/dev/null | grep -F 'github.com' >/dev/null || return 1
  local st ahead stash
  st=$(git -C "$1" status --porcelain --ignored 2>/dev/null) || return 1
  ahead=$(git -C "$1" rev-list --count HEAD --branches --not --remotes 2>/dev/null) || return 1
  stash=$(git -C "$1" stash list 2>/dev/null) || return 1
  [ -z "$st" ] && [ "$ahead" = 0 ] && [ -z "$stash" ]
}

# rsync's own dry run names what a source holds once the excludes are applied. Nothing is copied.
list_source() {  # $1 = source  $2 = list file  $3… = rsync excludes
  local src=$1 out=$2; shift 2
  # A file that vanishes mid-read (moved or deleted) is noted, not fatal; any other error is.
  if ! bounded rsync -an "$@" --out-format='%n' "$H/$src/" "$STAGE/nowhere/" > "$out" 2>"$STAGE/rsync.err"; then
    cat "$STAGE/rsync.err" >> "$LOG"
    grep -v 'No such file or directory' "$STAGE/rsync.err" | grep . >/dev/null && return 1
    log "$src: $(grep -c . "$STAGE/rsync.err") files vanished while being read (moved during the run)"
  fi
  return 0
}

# Lists every source and adds up its size, twice: as it was (ALL_B), and with REMADE and CLONES left out.
ALL_B=0; KEEP_N=0; KEEP_B=0; IMG_B=0; COPY_B=0; RECLONE=""
survey() {
  local spec src extra ex r x venv i=0 dev line n b img cp
  dev=$(stat -f %d "$STAGE")
  # A clone takes no room only on APFS; anywhere else, every byte of staging is a real copy.
  mount | grep -F " on $(df -P "$STAGE" | awk 'NR==2{print $6}') (apfs" >/dev/null || dev=none
  [ "${MAC_SNAPSHOT_TEST_NO_CLONE:-}" != 1 ] || dev=none
  mkdir -p "$STAGE/lists"
  for spec in "${SOURCES[@]}"; do
    src=${spec%%|*}; extra=${spec#*|}; i=$((i + 1))
    [ -e "$H/$src" ] || { log "not on this Mac, skipped: ~/$src"; continue; }
    if [ ! -d "$H/$src" ]; then
      n=1; b=$(stat -L -f %z "$H/$src") || return 1; img=$b; cp=0
      [ "$(stat -L -f %d "$H/$src")" = "$dev" ] || cp=$b
      ALL_B=$((ALL_B + b)); KEEP_N=$((KEEP_N + n)); KEEP_B=$((KEEP_B + b)); IMG_B=$((IMG_B + img)); COPY_B=$((COPY_B + cp))
      continue
    fi
    ex=("${COMMON[@]}")
    IFS=';' read -r -a xs <<< "$extra"
    for x in "${xs[@]+"${xs[@]}"}"; do [ -n "$x" ] && ex+=(--exclude "$x"); done
    # A Python environment is skipped whatever it is called (pyvenv.cfg marks one).
    while IFS= read -r venv; do ex+=(--exclude "/${venv#"$H/$src/"}/"); done < <(
      find "$H/$src" \( -name node_modules -o -name .git \) -prune -o -name pyvenv.cfg -print 2>/dev/null | sed 's#/pyvenv.cfg$##')
    list_source "$src" "$STAGE/lists/$i.all" "${ex[@]}" || return 1
    line=$(bounded node "$FILES" size "$H/$src" "$STAGE/lists/$i.all" "$dev" 2>>"$LOG") || return 1
    read -r n b img cp <<< "$line"; ALL_B=$((ALL_B + b))
    for r in "${REMADE[@]}"; do
      [ "${r%%|*}" = "$src" ] || continue
      x=${r#*|}; ex+=(--exclude "${x%%|*}")
    done
    for r in "${CLONES[@]}"; do
      [ "${r%%|*}" = "$src" ] || continue
      x=${r#*|}
      if on_github "$H/$src/$x"; then
        ex+=(--exclude "/$x/")  # with the command that brings it back (a sign-in inside the address is cut)
        RECLONE+="  git clone $(git -C "$H/$src/$x" remote get-url origin | sed 's#//[^/@]*@#//#') ~/$src/$x"$'\n'
      elif [ -e "$H/$src/$x" ]; then log "kept in the snapshot: ~/$src/$x holds something GitHub does not"; fi
    done
    list_source "$src" "$STAGE/lists/$i.list" "${ex[@]}" || return 1
    line=$(bounded node "$FILES" size "$H/$src" "$STAGE/lists/$i.list" "$dev" 2>>"$LOG") || return 1
    read -r n b img cp <<< "$line"
    KEEP_N=$((KEEP_N + n)); KEEP_B=$((KEEP_B + b)); IMG_B=$((IMG_B + img)); COPY_B=$((COPY_B + cp))
  done
}
gb() { awk -v b="$1" 'BEGIN{printf "%.2f", b/1e9}'; }

stage() {  # $1 = staging root; clones the lists survey() made
  local root=$1 spec src x i=0
  for spec in "${SOURCES[@]}"; do
    src=${spec%%|*}; i=$((i + 1))
    [ -e "$H/$src" ] || continue
    if [ -d "$H/$src" ]; then
      bounded node "$FILES" put "$H/$src" "$root/$src" "$STAGE/lists/$i.list" >>"$LOG" 2>&1 || return 1
    else
      mkdir -p "$root/$(dirname "$src")"; cp -c -p "$H/$src" "$root/$src" || return 1
    fi
  done
  mkdir -p "$root/Library/LaunchAgents" "$root/.codex"
  for x in "$H"/Library/LaunchAgents/com.seq.*.plist; do [ -f "$x" ] && cp -p "$x" "$root/Library/LaunchAgents/"; done
  for x in "${CODEX_FILES[@]}"; do [ -f "$H/.codex/$x" ] && cp -p "$H/.codex/$x" "$root/.codex/"; done
  cat > "$root/README-RESTORE.txt" <<'EOF'
Mac snapshot — how to restore (built by ~/bin/mac-snapshot.sh, seq23/seq-bin)

New Mac, step by step:
1. Download the newest mac-snapshot-YYYY-MM-DD.dmg from sequoialtaylor@gmail.com's Drive, folder
   Mac-Snapshots. Double-click it and type the snapshot passphrase (in your password manager).
2. Copy the folders back to your home folder (~). Each sits here at its own place under ~
   (.boss-os, .claude, bin, Work, Notes, Library/LaunchAgents, ...).
   Desktop and Documents come back from iCloud Drive when you sign in to iCloud.
3. Vault and key back. Copy .west-peek-os/vault to ~/.west-peek-os/vault, then run this in Terminal
   and, when it asks for the password, paste the one line in _vault-key/west-peek-os-vault.master-key:
     security add-generic-password -s west-peek-os-vault -a master-key -A -w
   Check it: cd ~/GitHub/boss-os && npm run -s vault:status
4. Sign in again: Google (rclone config reconnect gdrive: and gdrive-sl:), GitHub (gh auth login),
   Claude Code, Codex (codex login), the browser and KDP profiles, the Snapshot passphrase item
   (security add-generic-password -s mac-snapshot -a sequoia -w).
5. git clone the repos into ~/GitHub (gh repo list seq23), including seq23/boss-os, whose runtime
   checkout is ~/.boss-os/runtime. Then ~/bin/install-launchd.sh puts the scheduled jobs back.

Not in the snapshot on purpose (rebuildable or downloadable):
- Test and PR screenshot folders under Work and .boss-os/ship-reviews, and clean clones of public GitHub
  repos: mac-snapshot.sh lists each path and why (REMADE and CLONES).
- Python environments (venv, .venv): python3 -m venv venv && pip install the project's packages.
- node_modules: npm install in the project.
- ~/Work/claude-work/tts models (Kokoro TTS, used by kokoro_onnx in render.py): kokoro-v1.0.onnx and
  voices-v1.0.bin from https://github.com/thewh1teagle/kokoro-onnx/releases/tag/model-files-v1.0
- Rendered videos: the .mp4 files in ~/.boss-os/trailers (made again by its build.sh from the music,
  voice and frames kept here) and Ask The Flowers (films and sources: Google Drive, "Movies - one-time backup 2026-12-26").
- ~/.boss-os/runtime (seq23/boss-os on GitHub), ~/.boss-os/repo-change (job logs), browser and KDP
  sign-in profiles, Claude and Codex chat history.
EOF
  [ -z "$RECLONE" ] || printf '\nThe clones left out of this snapshot:\n%s' "$RECLONE" >> "$root/README-RESTORE.txt"
}

census() {  # $1 = dir -> "files bytes" (regular files only; the volume's own housekeeping is not ours)
  find "$1" \( -path "$1/.fseventsd" -o -path "$1/.Spotlight-V100" -o -path "$1/.Trashes" -o -path "$1/.TemporaryItems" \) -prune \
    -o -type f -print0 | xargs -0 stat -f %z 2>/dev/null | awk '{n++; s+=$1} END {printf "%d %.0f\n", n, s}'
}

# Hidden pop-up, asked twice; stored through `security -i` on stdin, so it is never an argument any
# process list can show. A blank or short answer is refused.
if [ "$MODE" = --set-passphrase ]; then
  ask() { osascript -e "text returned of (display dialog \"$1\" default answer \"\" with hidden answer with title \"Mac snapshot\")" 2>/dev/null; }
  p1=$(ask "Snapshot passphrase (at least 12 characters). Save it in your password manager too: without it the backup cannot be opened.") || { echo "cancelled; nothing saved" >&2; exit 1; }
  p2=$(ask "Type the same passphrase again.") || { echo "cancelled; nothing saved" >&2; exit 1; }
  [ "$p1" = "$p2" ] || { echo "NAMED STOP [SNAPSHOT_PASSPHRASE_MISMATCH] the two did not match; nothing saved. Run it again." >&2; exit 1; }
  [ ${#p1} -ge 12 ] || { echo "NAMED STOP [SNAPSHOT_PASSPHRASE_SHORT] under 12 characters; nothing saved." >&2; exit 1; }
  case "$p1" in *'"'*|*\\*) echo "NAMED STOP [SNAPSHOT_PASSPHRASE_CHARS] please avoid \" and \\ in it; nothing saved." >&2; exit 1 ;; esac
  printf 'add-generic-password -U -s mac-snapshot -a sequoia -w "%s"\n' "$p1" | "$SECURITY" -i >/dev/null 2>&1
  unset p1 p2
  n=$(passphrase | wc -c | tr -d ' ')
  [ "$n" -ge 12 ] || { echo "NAMED STOP [SNAPSHOT_PASSPHRASE_NOT_SAVED] the Keychain did not keep it; run it again." >&2; exit 1; }
  echo "Saved: the Keychain item mac-snapshot/sequoia holds a $n-character passphrase."; exit 0
fi
# rclone's shared Google client is being retired during 2026. gdrive already has her own OAuth client;
# this copies its client_id/secret into gdrive-sl (file to file, never an argument) and signs in again.
if [ "$MODE" = --own-client ]; then
  conf=$(rclone config file | tail -1)
  node - "$conf" <<'JS' || exit 1
const fs = require("fs"); const f = process.argv[2]; const t = fs.readFileSync(f, "utf8");
const sec = (n) => (t.match(new RegExp(`^\\[${n}\\]\\n([\\s\\S]*?)(?=^\\[|(?![\\s\\S]))`, "m")) || [])[1] || "";
const val = (body, k) => (body.match(new RegExp(`^${k}[ \\t]*=[ \\t]*(.*)$`, "m")) || [])[1]?.trim() || "";
const g = sec("gdrive"), id = val(g, "client_id"), secret = val(g, "client_secret");
if (!id || !secret) { console.error("NAMED STOP [NO_OWN_CLIENT] gdrive has no client_id/client_secret to copy: make one first (see ~/bin/README.md, Google OAuth client for rclone)."); process.exit(1); }
if (!/^\[gdrive-sl\]$/m.test(t)) { console.error("NAMED STOP [SNAPSHOT_DRIVE_NOT_CONNECTED] there is no gdrive-sl remote."); process.exit(1); }
let s = sec("gdrive-sl").replace(/^client_(id|secret)[ \t]*=.*\n/gm, "");
s = `client_id = ${id}\nclient_secret = ${secret}\n` + s;
fs.writeFileSync(f, t.replace(sec("gdrive-sl"), s), { mode: 0o600 });
console.log("gdrive-sl now uses your own Google OAuth client.");
JS
  echo "A browser opens: sign in as sequoialtaylor@gmail.com and allow access."
  rclone config reconnect gdrive-sl: && rclone about gdrive-sl: | head -3; exit $?
fi

log "=== mac-snapshot $MODE $(date '+%Y-%m-%d %H:%M %Z') ==="
STAGE=$(mktemp -d "${TMPDIR:-/tmp}/mac-snapshot.XXXXXX") || stop SNAPSHOT_NO_STAGING "no temp folder" "Check the disk."
# The mount table lists the real path (/private/var/…), so the cleanup's mount check needs the real one too.
STAGE=$(cd "$STAGE" && pwd -P) || stop SNAPSHOT_NO_STAGING "the temp folder cannot be read" "Check the disk."
chmod 700 "$STAGE"; mkdir -p "$STAGE/root"

if [ "$MODE" = --measure ]; then
  survey || stop SNAPSHOT_STAGE_FAILED "reading the files failed" "Read the log." claude 2
  log "size before leaving out what can be made again: $(gb "$ALL_B") GB; after: $(gb "$KEEP_B") GB"
  log "OUTPUT measure $KEEP_N files $(gb "$KEEP_B") GB to stage, image at most about $(gb "$IMG_B") GB, real copies needed $(gb "$COPY_B") GB, Mac free $(df -k "$STAGE" | awk 'NR==2{printf "%.2f", $4*1024/1e9}') GB (nothing copied or uploaded)"
  exit 0
fi

# ─── Preconditions (before any copying) ────────────────────────────────────────────────────────────────
# Present AND not blank (a blank item was saved once, 8 Nov 2026). Only the length is ever looked at.
plen=$(passphrase | wc -c | tr -d ' ')
[ "${plen:-0}" -ge 8 ] ||
  stop SNAPSHOT_PASSPHRASE_MISSING "the snapshot passphrase is not set (or is blank)" "Run this once in Terminal; a hidden pop-up asks for it twice. Save the same passphrase in your password manager: $PASS_LINE" sequoia 3
rclone listremotes 2>/dev/null | grep -qx "$REMOTE:" ||
  stop SNAPSHOT_DRIVE_NOT_CONNECTED "sequoialtaylor's Drive is not connected" "Run this once in Terminal and sign in as sequoialtaylor@gmail.com: $DRIVE_LINE" sequoia 3

# MAC_SNAPSHOT_TEST_CAP (test only): Drive holds that many bytes, so free = cap minus what is there.
drive_free() {
  if [ -n "${MAC_SNAPSHOT_TEST_CAP:-}" ]; then
    rclone size "$REMOTE:" --json 2>>"$LOG" | node -e 'let s="";process.stdin.on("data",d=>s+=d).on("end",()=>{try{console.log(Number(process.argv[1])-JSON.parse(s).bytes)}catch{console.log("")}})' "$MAC_SNAPSHOT_TEST_CAP"
  else
    rclone about "$REMOTE:" --json 2>>"$LOG" | node -e 'let s="";process.stdin.on("data",d=>s+=d).on("end",()=>{try{const j=JSON.parse(s);console.log(j.free??"")}catch{console.log("")}})'
  fi
}
# ─── Room, on the Mac and on Drive, before anything is copied ─────────────────────────────────────────
survey || stop SNAPSHOT_STAGE_FAILED "reading the files failed or ran out of time" "Read the log for the rsync error."
log "size before leaving out what can be made again: $(gb "$ALL_B") GB; after: $(gb "$KEEP_B") GB"
# Staging clones take no room (COPY_B is what cannot be cloned); the image needs its own, plus 1 GB to spare.
mac_room() {  # $1 = bytes still to be written
  local free_kb
  free_kb=${MAC_SNAPSHOT_TEST_FREE_KB:-$(df -k "$STAGE" | awk 'NR==2{print $4}')}
  [ "${free_kb:-0}" -gt $(( $1 / 1024 + 1048576 )) ] ||
    stop SNAPSHOT_DISK_LOW "the Mac has $(gb $(( ${free_kb:-0} * 1024 ))) GB free, the run needs $(gb "$1") GB plus 1 GB to spare" "Free disk space on the Mac and run ~/bin/mac-snapshot.sh --now."
}
mac_room $((IMG_B + COPY_B))
free=$(drive_free)
[ -n "$free" ] || stop SNAPSHOT_DRIVE_UNREADABLE "could not read the free space on sequoialtaylor's Drive" "If the log says token or invalid_grant, reconnect once: rclone config reconnect gdrive-sl:" sequoia
reclaim=$(rclone lsjson --files-only "$DEST" 2>>"$LOG" | node "$FILES" reclaim "$NAME")
[ $(( free + ${reclaim:-0} )) -gt "$IMG_B" ] ||
  stop SNAPSHOT_DRIVE_FULL "sequoialtaylor's Drive can take $(gb $(( free + ${reclaim:-0} ))) GB, the new image may need $(gb "$IMG_B") GB" "Nothing was copied or removed. Free space in sequoialtaylor's Drive (Gmail or Drive files, then empty the trash)." sequoia

# ─── Stage ─────────────────────────────────────────────────────────────────────────────────────────────
stage "$STAGE/root" || stop SNAPSHOT_STAGE_FAILED "copying the files into staging failed or ran out of time" "Read the log for the error."
mkdir -p "$STAGE/root/_vault-key"
( umask 077; "$SECURITY" find-generic-password -s "$VAULT_SERVICE" -a master-key -w > "$STAGE/root/_vault-key/$VAULT_SERVICE.master-key" 2>/dev/null )
[ -s "$STAGE/root/_vault-key/$VAULT_SERVICE.master-key" ] ||
  stop SNAPSHOT_VAULT_KEY_UNREADABLE "the vault master key could not be read from the Keychain" "Unlock the login Keychain (or allow the prompt) and run ~/bin/mac-snapshot.sh --now."
chmod 600 "$STAGE/root/_vault-key/$VAULT_SERVICE.master-key"
read -r SN SB < <(census "$STAGE/root")
[ "${SN:-0}" -gt 0 ] || stop SNAPSHOT_EMPTY "staging holds 0 files" "Read the log: every source was missing."
GB=$(awk -v b="$SB" 'BEGIN{printf "%.1f", b/1e9}')
log "staged $SN files, $SB bytes"

mac_room "$IMG_B"  # again: staging takes a while, and other jobs use the disk

# ─── Image ─────────────────────────────────────────────────────────────────────────────────────────────
IMG="$STAGE/$NAME"
passphrase | bounded hdiutil create -quiet -encryption AES-256 -stdinpass -format UDZO -fs HFS+ \
  -volname "Mac Snapshot $D" -srcfolder "$STAGE/root" "$IMG" >>"$LOG" 2>&1
[ -s "$IMG" ] || stop SNAPSHOT_IMAGE_FAILED "the encrypted image could not be built" "Read the log for the hdiutil error."
[ "${MAC_SNAPSHOT_TEST_TAMPER:-}" = 1 ] && echo tamper > "$STAGE/root/tamper.txt"
# One byte changed, size and count the same: only reading the contents can see it.
[ "${MAC_SNAPSHOT_TEST_TAMPER:-}" = 2 ] && printf X | dd of="$STAGE/root/README-RESTORE.txt" bs=1 conv=notrunc 2>/dev/null

# ─── Verify: open it read-only with the passphrase and compare every file with staging ───────────────
verify() {
  MNT="$STAGE/mnt"; mkdir -p "$MNT"
  passphrase | bounded hdiutil attach -stdinpass -readonly -nobrowse -noverify -mountpoint "$MNT" "$IMG" >>"$LOG" 2>&1 || return 1
  [ "${MAC_SNAPSHOT_TEST_DIE_MOUNTED:-}" = 1 ] && exit 9
  local line rc st_n st_b in_n diff
  line=$(bounded node "$FILES" same "$STAGE/root" "$MNT" 2>>"$LOG"); rc=$?
  close_image || stop SNAPSHOT_STILL_OPEN "the image was refused a detach twice and is still open" "Nothing was uploaded. Run hdiutil detach $MNT -force, then ~/bin/mac-snapshot.sh --now."
  read -r st_n st_b in_n diff <<< "$line"
  log "verify: image ${in_n:-?} files, staging ${st_n:-?} files ${st_b:-?} bytes, files that differ: ${diff:-?}"
  [ "$rc" = 0 ] || return 1
  log "VERIFIED $in_n files $st_b bytes, contents compared"
}
verify || stop SNAPSHOT_VERIFY_FAILED "the image did not open, or did not match the files" "Nothing was uploaded. Read the log and run ~/bin/mac-snapshot.sh --now."
SIZE=$(stat -f %z "$IMG"); IGB=$(awk -v b="$SIZE" 'BEGIN{printf "%.1f", b/1e9}')

# ─── Room on Drive, before anything is deleted ────────────────────────────────────────────────────────
free=$(drive_free)
[ -n "$free" ] || stop SNAPSHOT_DRIVE_UNREADABLE "could not read the free space on sequoialtaylor's Drive" "If the log says token or invalid_grant, reconnect once: rclone config reconnect gdrive-sl:" sequoia
# The same day's earlier copy is replaced, so its bytes count as free.
same=$(rclone lsjson "$DEST/$NAME" 2>/dev/null | node -e 'let s="";process.stdin.on("data",d=>s+=d).on("end",()=>{try{console.log(JSON.parse(s)[0]?.Size??0)}catch{console.log(0)}})')
# Short of room: the oldest copies go first, one at a time, but never the newest one already there,
# so a verified snapshot is on Drive at every moment (11 Dec 2026: two kept + the new one outgrew 15 GB).
while [ $(( free + same )) -le "$SIZE" ]; do
  olds=$(rclone lsf --files-only --include 'mac-snapshot-????-??-??.dmg' "$DEST" 2>>"$LOG" | grep -vx "$NAME" | sort)
  [ "$(printf '%s\n' "$olds" | grep -c .)" -ge 2 ] || break
  oldest=$(printf '%s\n' "$olds" | head -1)
  rclone deletefile "$DEST/$oldest" --drive-use-trash=false --log-file "$LOG" || break
  log "removed old snapshot $oldest early, to make room"
  free=$(drive_free); [ -n "$free" ] || free=0
done
[ $(( free + same )) -gt "$SIZE" ] ||
  stop SNAPSHOT_DRIVE_FULL "sequoialtaylor's Drive has $(awk -v b="$free" 'BEGIN{printf "%.1f", b/1e9}') GB free, the new image is $IGB GB" "Only copies older than the newest were removed. Free space in sequoialtaylor's Drive (Gmail or Drive files, then empty its trash), then run ~/bin/mac-snapshot.sh --now." sequoia

# ─── Upload and confirm ───────────────────────────────────────────────────────────────────────────────
bounded rclone copyto "$IMG" "$DEST/$NAME" --log-file "$LOG" --log-level NOTICE ||
  stop SNAPSHOT_UPLOAD_FAILED "the upload to sequoialtaylor's Drive failed or ran out of time" "Read the log; run ~/bin/mac-snapshot.sh --now. Older snapshots were not touched."
rsize=$(rclone lsjson "$DEST/$NAME" 2>>"$LOG" | node -e 'let s="";process.stdin.on("data",d=>s+=d).on("end",()=>{try{console.log(JSON.parse(s)[0]?.Size??-1)}catch{console.log(-1)}})')
[ "$rsize" = "$SIZE" ] || stop SNAPSHOT_UPLOAD_MISMATCH "Drive holds $rsize bytes, the image is $SIZE" "Run ~/bin/mac-snapshot.sh --now. Older snapshots were not touched."

# ─── Keep the newest $KEEP (names sort by date); deleted for good, so the space is really freed ──────
kept=0
while IFS= read -r f; do
  kept=$((kept + 1)); [ "$kept" -le "$KEEP" ] && continue
  rclone deletefile "$DEST/$f" --drive-use-trash=false --log-file "$LOG" && log "removed old snapshot $f"
done < <(rclone lsf --files-only --include 'mac-snapshot-????-??-??.dmg' "$DEST" 2>>"$LOG" | sort -r)
[ "$kept" -gt "$KEEP" ] && kept=$KEEP

log "OUTPUT $SN files, $GB GB staged, image $IGB GB, uploaded $NAME to $DEST, kept $kept"
echo "OUTPUT 1 Mac snapshots"
notify ok "Mac snapshot done: $IGB GB, kept $kept"
exit 0

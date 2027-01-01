#!/bin/zsh
# Nightly backup of Mac-only files to Google Drive (approved 1 Nov 2026: ~5G, no How We Know videos).
# rclone remote "gdrive" (scope drive.file: sees only what it created). Secrets never go up.
# Her split of 8 Nov 2026: the nightly stays SMALL and holds nothing private. Of ~/.boss-os only the working
# folders below go up (capital, LP, people and the rest are in the encrypted twice-monthly mac-snapshot.sh
# only); no Movies/Ask The Flowers, rendered videos, venvs, models, Desktop/Documents/Downloads or sign-ins.
# A folder this job no longer covers is moved to Drive's trash (never _old), so the space is really freed.
# Changed/deleted files are kept in Mac-Backup/_old/<date> for history.
set -u
export PATH=${DRIVE_BACKUP_TEST_BIN:+$DRIVE_BACKUP_TEST_BIN:}/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin  # the test puts a fake rclone first
STATE=~/Library/Application\ Support/drive-backup; mkdir -p "$STATE"; SKIPF="$STATE/skip-tonight.txt"; : > "$SKIPF"
MAXSECS=${DRIVE_BACKUP_MAX_SECS:-3600}; START=$(date +%s); BIG=${DRIVE_BACKUP_BIG_FOLDER:-2000}
D=$(date +%Y-%m-%d); LOG=~/Library/Logs/drive-backup/$D.log; DEST=${DRIVE_BACKUP_DEST:-gdrive:Mac-Backup}
# The run's own result, for housekeeping (27 Nov 2026): the log is named for the night the run STARTED
# (22:00, so yesterday by 03:30), which made housekeeping post "did not run" after clean runs. housekeeping
# reads this file instead: "<RUNNING|OK|FAILED|TOO_SLOW|BIG_FOLDER> <night> <epoch seconds>".
RESULT="$STATE/last-run.txt"; print -r -- "RUNNING $D $(date +%s)" > "$RESULT"
trap 'rc=$?; case $rc in 0) r=OK;; 3) r=TOO_SLOW;; 4) r=BIG_FOLDER;; *) r=FAILED;; esac; print -r -- "$r $D $(date +%s)" > "$RESULT"' EXIT
echo "OWED 1 nightly Drive backup"  # the daily check reads this and the OUTPUT line at the end
EXCL=(--exclude 'vault/**' --exclude '*token*' --exclude '*.env' --exclude '.env*' --exclude '*secret*'
      --exclude '*credential*' --exclude 't2r-test-accounts.txt' --exclude 'browser/**' --exclude 'kdp-profile/**'
      --exclude 'kdp/**' --exclude 'node_modules/**' --exclude '.git/**' --exclude '.DS_Store'
      --exclude '.venv*/**' --exclude 'venv/**' --exclude '__pycache__/**' --exclude 'site-packages/**' --exclude '*.pyc'
      --exclude-if-present pyvenv.cfg
      --exclude '/runtime/**' --exclude '/trailers/**' --exclude '/repo-change/**' --exclude '/tts/**' --exclude '/claude-work/tts/**' --exclude '/tasks/**' --exclude '.cache/**' --exclude '.next/**' --exclude '.turbo/**' --exclude 'DerivedData/**'
      --exclude 'Pods/**' --exclude 'chrome-profile/**' --exclude '.pytest_cache/**' --exclude '.mypy_cache/**' --exclude '.parcel-cache/**')
# /runtime is the Boss OS code checkout (~/.boss-os/runtime), already on GitHub. Skipped by her ruling 1 Nov:
# ~/.boss-os/trailers (1.2G generated videos), ~/.boss-os/repo-change (job logs), ~/Work/claude-work/tts (703M model + venv).
# Since 8 Nov 2026 8raise-tools, Misc, claude-work and codex-briefs live under ~/Work and go up with it.
# The rest are rebuildable caches.
# Rebuildable Python environments are skipped, whatever the folder is called (pyvenv.cfg marks one):
# 55k tiny files there took 4.5h on the first run (1 Nov). --delete-excluded removes anything already
# in Drive that a later exclude now covers, so a new exclude cleans up after itself.
fail=0
# Look before uploading: count files per folder (2 levels deep) on the Mac first. A folder that is new
# with more than $BIG files, or grew by more than $BIG since last night, is skipped tonight and flagged
# instead of uploaded for hours. Her ruling 6 Dec 2026: big folders are one-offs for an app, so it is left
# out for good (added to big-folders-skip.txt) and only noted in the log, never a question to her.
# To back one up after all: take its name out of big-folders-skip.txt and add it to big-folders-ok.txt.
flagged=(); slow=""
precheck() { local src=$1 name=$2 cur="$STATE/counts-${2//\//_}.txt" prev="$STATE/counts-${2//\//_}.prev"
  [ -f "$cur" ] && cp "$cur" "$prev"
  rclone lsf -R --files-only "$src" "${EXCL[@]}" 2>/dev/null | awk -F/ 'NF>1{k=$1; if(NF>2)k=k"/"$2; c[k]++} END{for(k in c)print c[k]"\t"k}' | sort -k2 > "$cur.new"
  if [ -f "$prev" ]; then
    while IFS=$'\t' read -r n k; do
      p=$(awk -F'\t' -v k="$k" '$2==k{print $1}' "$prev")
      grep -qxF "$name/$k" "$STATE/big-folders-ok.txt" 2>/dev/null && continue
      grep -qxF "$name/$k" "$STATE/big-folders-skip.txt" 2>/dev/null && continue
      [ -z "$p" ] && p=$(moved_count "$name" "$k"); p=${p:-0}
      if [ $((n - p)) -gt "$BIG" ]; then echo "/$k/**" >> "$SKIPF"; echo "$name/$k" >> "$STATE/big-folders-skip.txt"; flagged+=("$name/$k (+$((n - p)) files)"); fi
    done < "$cur.new"
  fi
  mv "$cur.new" "$cur"
  # Counts of a folder that moved into ~/Work are used once (above), then dropped.
  if [ "$name" = Work ]; then for m in "${MOVED[@]}"; do [ -d "$src/$m" ] && rm -f "$STATE/counts-$m.txt" "$STATE/counts-$m.prev"; done; fi; }
# Folders that moved into ~/Work on 8 Nov 2026 (were synced on their own). Last night's count for
# Work/<m>/<x> is what <m>/x* counted on its own, so the move itself is not taken for a big new folder.
MOVED=(8raise-tools Misc claude-work codex-briefs)
moved_count() { local name=$1 k=$2 top=${2%%/*} sub=${2#*/} m
  [ "$name" = Work ] && [ "$k" != "$top" ] || return 0
  for m in "${MOVED[@]}"; do [ "$m" = "$top" ] || continue
    [ -f "$STATE/counts-$m.txt" ] && awk -F'\t' -v s="$sub" '$2==s || index($2, s"/")==1 {t+=$1} END{if(NR)print t+0}' "$STATE/counts-$m.txt"
  done; }
# A folder cleared off the Mac is moved to _old as one folder before the sync. The sync alone moves its
# files one at a time: on 31 Dec 2026 cleared files under Work (20,000 and more) used the whole hour
# (DRIVE_BACKUP_TOO_SLOW). Only a folder whose parent lists cleanly and that is not there counts as gone;
# anything unsure, and any move Drive refuses, is left for the sync to handle.
move_gone() { local src=$1 name=$2 d p n=0 left out
  ls "$src" >/dev/null 2>&1 || return 0
  out=$(rclone lsf -R --dirs-only --fast-list "$DEST/$name" 2>/dev/null) || return 0
  while IFS= read -r d; do
    [ -n "$d" ] || continue
    [ -e "$src/${d%/}" ] && continue
    p=${d%/}; [[ "$p" == */* ]] && p=${p%/*} || p=""
    ls "$src/$p" >/dev/null 2>&1 || continue
    left=$(( MAXSECS - ($(date +%s) - START) )); [ $left -lt 60 ] && break
    rclone move "$DEST/$name/${d%/}" "$DEST/_old/$D/$name/${d%/}" --max-duration "${left}s" --log-file "$LOG" --log-level NOTICE && n=$((n+1))
  done < <(print -r -- "$out" | LC_ALL=C sort)
  [ $n -gt 0 ] && echo "NOTE $n folder(s) gone from $src moved to _old/$D/$name" | tee -a "$LOG"
  return 0; }
sync() { : > "$SKIPF"; precheck "$1" "$2"
  move_gone "$1" "$2"
  local left=$(( MAXSECS - ($(date +%s) - START) )); [ $left -lt 60 ] && { slow=${slow:-$2}; fail=1; return; }
  local ex=("${EXCL[@]}") del=(--delete-excluded); while read -r x; do [ -n "$x" ] && ex+=(--exclude "$x"); done < "$SKIPF"
  # Folders left out for good (big-folders-skip.txt, "<name>/<folder>"): excluded every night.
  [ -f "$STATE/big-folders-skip.txt" ] && while read -r x; do [[ "$x" == "$2/"* ]] && ex+=(--exclude "/${x#$2/}/**"); done < "$STATE/big-folders-skip.txt"
  # A skipped big folder may already be partly in Drive: never delete it, just do not add to it tonight.
  [ -s "$SKIPF" ] && del=()
  rclone sync "$1" "$DEST/$2" "${ex[@]}" "${del[@]}" --backup-dir "$DEST/_old/$D/$2" --skip-links --transfers 8 --checkers 16 --max-duration "${left}s" --log-file "$LOG" --log-level NOTICE
  local rc=$?; [ $rc -eq 10 ] && slow=${slow:-$2}; [ $rc -ne 0 ] && fail=1; }
BOSS_KEEP=(deck sourcing search-readiness asmr-voice)   # asmr-voice: the ~4 MB voice samples (its venv is skipped)
for b in "${BOSS_KEEP[@]}"; do [ -d ~/.boss-os/$b ] && sync ~/.boss-os/$b boss-os/$b; done
sync ~/bin                 bin
sync ~/.claude/skills     claude/skills
sync ~/.claude/skills-archive claude/skills-archive
sync ~/.claude/memory-archive claude/memory-archive
for f in CLAUDE.md rules-history.md; do rclone copyto ~/.claude/$f "$DEST/claude/$f" --log-file "$LOG" || fail=1; done
# Only the latest handoff is kept (her call 1 Nov: no pile of dated copies).
# Claude memory files (no chat history: only the memory/ folders under projects).
rclone copy ~/.claude/projects "$DEST/claude/memory" --include '*/memory/**' --log-file "$LOG" || fail=1
# Only her job definitions (they hold no secrets: every plist reads keys from the vault at run time). An
# --include list mixed with the --exclude list is applied in an order rclone calls "indeterminate" (warned
# in launchd.err every night to 19 Nov 2026), so this copy uses the include alone.
rclone copy ~/Library/LaunchAgents "$DEST/LaunchAgents" --include 'com.seq.*.plist' --log-file "$LOG" || fail=1
rclone copyto ~/HANDOFF.md "$DEST/handoff/HANDOFF.md" --log-file "$LOG" || fail=1
rclone delete "$DEST/handoff" --include 'HANDOFF-*.md' --log-file "$LOG" 2>/dev/null || true
[ -d ~/Notes ] && sync ~/Notes Notes
# Work is the biggest and goes last, so a slow night there never costs the small folders above.
[ -d ~/Work ] && sync ~/Work Work
# A purge Drive answers with an error can still have done its job. On 3 Dec 2026 Drive trashed
# _old/2026-11-02 and then refused one child it said this app never made (403 appNotAuthorizedToChild:
# the remote's scope is drive.file, so rclone may delete only what it made itself), and the whole backup
# ended DRIVE_BACKUP_FAILED, night after night (5-9 Dec). So a refused purge falls back to deleting only
# what this backup made (every file rclone can see, then the emptied folders) and the result is judged by a
# fresh listing: the folder gone = done; still there but holding nothing of ours = a named NOTE (an item
# another app made keeps it, and that item is not ours to delete), never a failed night; a file of ours
# still there, or a listing that cannot be read = a failure, as before.
clear_own() { # $1 parent, $2 folder name, rest = extra purge flags -> rc 0 when nothing of ours is left
  local p=$1 n=$2 l left; shift 2
  rclone purge "$p/$n" "$@" --log-file "$LOG" && { echo "removed $p/$n" >> "$LOG"; return 0; }
  rclone delete "$p/$n" --rmdirs "$@" --log-file "$LOG" 2>/dev/null; rclone rmdir "$p/$n" --log-file "$LOG" 2>/dev/null
  l=$(rclone lsf --dirs-only "$p" 2>/dev/null) || return 1
  if ! print -r -- "$l" | grep -qxF "$n/"; then
    echo "NOTE purge of $p/$n reported an error, but the folder is gone (a fresh listing of $p no longer holds it)" >> "$LOG"; return 0; fi
  left=$(rclone lsf -R --files-only "$p/$n" 2>/dev/null) || return 1
  [ -n "$left" ] && return 1
  print -r -- "NOTE DRIVE_OLD_NOT_OURS: $p/$n is emptied of everything this backup made, but Drive keeps the folder because it holds an item another app made (403 appNotAuthorizedToChild); left in place, never a failed night" | tee -a "$LOG"; }
# Anything in Drive this job no longer covers goes to Drive's trash, never _old (her call 8 Nov 2026).
TOP_KEEP=(boss-os bin Work claude handoff Notes LaunchAgents _old)
prune() {  # $1 = Drive folder; the rest = the folder names kept there
  local dir=$1 n k keep; shift
  rclone lsf --dirs-only "$dir" 2>/dev/null | tr -d / | while read -r n; do
    keep=0; for k in "$@"; do [ "$n" = "$k" ] && keep=1; done
    [ $keep -eq 0 ] && { clear_own "$dir" "$n" --drive-use-trash=true || fail=1; }
  done; }
prune "$DEST" "${TOP_KEEP[@]}"
prune "$DEST/boss-os" "${BOSS_KEEP[@]}"
rclone lsf --dirs-only "$DEST/_old" 2>/dev/null | tr -d / | while read -r d; do
  prune "$DEST/_old/$d" "${TOP_KEEP[@]}"; prune "$DEST/_old/$d/boss-os" "${BOSS_KEEP[@]}"
done
# Old copies (_old/<date>) are kept 30 days, then removed so Drive does not fill up.
cut=$(date -v-30d +%Y-%m-%d)
rclone lsf --dirs-only "$DEST/_old" 2>/dev/null | tr -d / | while read -r d; do
  [[ "$d" == 20??-??-?? && "$d" < "$cut" ]] && { clear_own "$DEST/_old" "$d" || fail=1; }
done
find ~/Library/Logs/drive-backup -name '*.log' -mtime +30 -delete
# Each stop also goes into the dated log, where housekeeping.sh reads it at 03:30 CT and opens an Open Loops row.
stop(){ print -r -- "$1" | tee -a "$LOG"; }
if [ -n "$slow" ]; then stop "NAMED STOP: DRIVE_BACKUP_TOO_SLOW — the run hit its $((MAXSECS/60))-minute limit at $slow; see $LOG"; exit 3; fi
rm -f "$STATE/needs-decision.txt"
[ ${#flagged[@]} -gt 0 ] && print -r -- "NOTE big folders left out of the backup for good (one-offs, her ruling 6 Dec 2026): ${flagged[*]}. Listed in $STATE/big-folders-skip.txt" | tee -a "$LOG"
if [ $fail -ne 0 ]; then stop "NAMED STOP: DRIVE_BACKUP_FAILED — see $LOG (if 'token' or 'client_id' errors: reconnect with: rclone config reconnect gdrive:)"; exit 2; fi
echo "OUTPUT 1 nightly Drive backup"
echo "drive-backup OK $D"

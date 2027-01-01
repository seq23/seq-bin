#!/bin/bash
# MONTHLY RESTORE DRILL (owner, 19 Nov 2026, phase 1 of the veteran quality bar: "restore one real backup
# into a scratch location and prove it reads"). launchd com.seq.restore-drill, the 2nd at 22:05 Central
# (the night after the 1st's 22:05 snapshot; heavy work runs at night from 21 Nov 2026; a missed run fires on wake).
#
# A backup nobody has restored is a hope. Four drills, each on the newest REAL copy, in a private scratch
# folder that is deleted at the end, whatever happens:
#   drive     the nightly Drive backup (gdrive:Mac-Backup, drive-backup.sh): ~/bin's copy comes back, rclone
#             checks every file's MD5 against Drive on the way down, and every file the Mac has not changed
#             since that backup matches the Mac byte for byte (at least DRILL_MIN_SAME files compared).
#   snapshot  the encrypted Mac snapshot (gdrive-sl:Mac-Snapshots, mac-snapshot.sh): the newest image comes
#             back at the size Drive lists, is no older than 20 days, opens read-only with its passphrase
#             (Keychain item mac-snapshot, one read, piped, never printed), and holds README-RESTORE.txt.
#             An image that is not encrypted is refused before it is opened. boss-os `npm run vault:drill`
#             then opens the COPY's vault with the copy's own key (never the live vault) and counts its
#             entries; a check that could not run is "not proven", never a pass.
#   d1        the Boss OS database: a fresh `wrangler d1 export` of production loads into SQLite, passes
#             PRAGMA integrity_check, has at least DRILL_MIN_TABLES tables, and its standing_duties count
#             equals the live database's.
#   vault     the Boss OS NIGHTLY COPY (added 4 Dec 2026: it failed every night 6 Nov-3 Dec while this drill
#             said "3 of 3 proven", because no drill looked at it). boss-os scripts/backup/vault-drill.mjs takes
#             the newest complete copy from R2: no older than 2 days, the recorded size and SHA-256, restored
#             into a scratch SQLite with every table counted back, five key tables against production.
#
#   ~/bin/restore-drill.sh            # all four (launchd)
#   ~/bin/restore-drill.sh drive d1   # just these (vault: the Boss OS nightly copy)
#
# Rule 0: prints `OUTPUT <n> backups restored and proven`; exit 0 only when every drill asked for passed.
# A failed drill is NAMED STOP [RESTORE_DRILL_FAILED], one that could not be checked is NAMED STOP
# [RESTORE_DRILL_NOT_PROVEN] (both exit 1), with an Open Loops row (stop RESTORE_DRILL, owner claude) and a
# banner; a clean run of all four closes the row. Nothing here writes to a backup, the Mac's files or the
# live database (the export is a read). wrangler prints a one-hour signed download link; it never reaches
# the log.
#
# Test-only overrides: DRILL_HOME, DRILL_DRIVE_REMOTE, DRILL_SNAPSHOT_REMOTE, DRILL_SECURITY, DRILL_HDIUTIL,
# DRILL_D1_EXPORT (a command that writes the SQL to $1), DRILL_D1_LIVE_COUNT (prints the live count),
# DRILL_VAULT_CMD (stands in for vault-drill.mjs; given the scratch folder), DRILL_BOSS (the boss-os
# folder whose scripts are run),
# DRILL_NO_NOTIFY=1, DRILL_TODAY (YYYY-MM-DD).
set -uo pipefail
umask 077
export PATH=/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin
BIN="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
H="${DRILL_HOME:-$HOME}"
DRIVE="${DRILL_DRIVE_REMOTE:-gdrive:Mac-Backup}"
SNAP="${DRILL_SNAPSHOT_REMOTE:-gdrive-sl:Mac-Snapshots}"
SECURITY="${DRILL_SECURITY:-/usr/bin/security}"
HDIUTIL="${DRILL_HDIUTIL:-hdiutil}"
MIN_SAME="${DRILL_MIN_SAME:-10}"
MIN_TABLES="${DRILL_MIN_TABLES:-50}"
TODAY="${DRILL_TODAY:-$(date +%Y-%m-%d)}"
LOGDIR="${DRILL_LOGDIR:-$HOME/Library/Logs/restore-drill}"; mkdir -p "$LOGDIR"; LOG="$LOGDIR/$TODAY.log"
VR="$HOME/.boss-os/runtime"; [ -f "$VR/scripts/vault/vault.mjs" ] || VR="$HOME/GitHub/boss-os"
VR="${DRILL_BOSS:-$VR}"

log() { printf '%s %s\n' "$(date '+%H:%M:%S')" "$*" | tee -a "$LOG"; }

S=$(mktemp -d "${TMPDIR:-/tmp}/restore-drill.XXXXXX") || { echo "NAMED STOP [NO_SCRATCH] could not make a scratch folder" >&2; exit 2; }
# The real path: `mount` lists /private/var/..., and TMPDIR is /var/..., so the guard below saw no mount.
S=$(cd "$S" && pwd -P) || { echo "NAMED STOP [NO_SCRATCH] could not enter the scratch folder" >&2; exit 2; }
MNT="$S/mnt"
mounted() { mount | grep -qF " on $MNT "; }
cleanup() {
  if mounted; then "$HDIUTIL" detach "$MNT" -quiet -force >/dev/null 2>&1 || true; fi
  rm -rf "$S"
}
trap cleanup EXIT

# One Open Loops row, stop RESTORE_DRILL: a failure opens it (owner claude), a clean run closes it.
notify() {  # $1 = ok|stop  $2 = one line
  local body
  # shellcheck disable=SC2016  # a JavaScript template literal, not a shell expansion
  body=$(node -e 'const [s,l]=process.argv.slice(1);const b={repo:"seq23/seq-bin",business:"personal",owner:"claude",stop:"RESTORE_DRILL",title:l,finish_line:"every backup restores and reads (~/bin/restore-drill.sh exits 0)"};if(s==="ok")b.cleared=true;else b.next_step=`Read ${process.argv[3]}, fix the backup or the drill at the root, then run ~/bin/restore-drill.sh`;console.log(JSON.stringify(b))' "$1" "$2" "$LOG")
  if [ "${DRILL_NO_NOTIFY:-}" = 1 ]; then log "NOTIFY (test, not sent) $body"; return 0; fi
  osascript -e "display notification \"${2//\"/}\" with title \"Restore drill\"" >/dev/null 2>&1 || true
  (cd "$VR" && npm run -s vault:run -- node "$BIN/open-loops.mjs" "$body") >>"$LOG" 2>&1 \
    || log "NAMED STOP [DRILL_NOTIFY_FAILED] the Open Loops row could not be posted; the banner was shown."
}

# ─── Drill 1: the nightly Drive backup ──────────────────────────────────────────────────────────────
drill_drive() {
  local dest="$S/drive/bin" same=0 diff=0 f rel
  rclone copy "$DRIVE/bin" "$dest" --transfers 8 --log-file "$LOG" --log-level ERROR || { log "drive: the copy back from $DRIVE/bin failed"; return 1; }
  local n; n=$(find "$dest" -type f | wc -l | tr -d ' ')
  [ "$n" -ge 20 ] || { log "drive: only $n files came back from $DRIVE/bin (fewer than 20)"; return 1; }
  # Files the Mac has not touched in 26 h were in the 22:00 backup as they are now.
  while IFS= read -r f; do
    rel=${f#"$dest/"}
    [ -f "$H/bin/$rel" ] || continue
    [ -n "$(find "$H/bin/$rel" -mmin -1560 2>/dev/null)" ] && continue
    if cmp -s "$f" "$H/bin/$rel"; then same=$((same + 1)); else diff=$((diff + 1)); log "drive: $rel differs from the Mac"; fi
  done < <(find "$dest" -type f)
  [ "$diff" -eq 0 ] || { log "drive: $diff unchanged file(s) came back different"; return 1; }
  [ "$same" -ge "$MIN_SAME" ] || { log "drive: only $same file(s) could be compared with the Mac (fewer than $MIN_SAME)"; return 1; }
  log "drive: $n files restored from $DRIVE/bin, MD5-checked against Drive, $same match the Mac byte for byte"
}

# ─── Drill 2: the encrypted Mac snapshot ────────────────────────────────────────────────────────────
# The copy's own key must open the copy's vault (boss-os scripts/backup/secrets-drill.mjs, on the mount).
# Only its stop code and its entry count are kept: anything else it prints could hold a secret.
# Sets VAULT_SAYS; returns 0 opened, 1 the copy's vault is broken, 3 not proven.
vault_opens() {
  local p out rc line code
  # A link inside the copy could lead to the live vault, and prove nothing about the copy.
  for p in .west-peek-os .west-peek-os/vault .west-peek-os/vault/secrets.vault _vault-key _vault-key/west-peek-os-vault.master-key; do
    [ ! -L "$MNT/$p" ] || { VAULT_SAYS="VAULT_COPY_IS_A_LINK: $p in the copy is a link, not a file"; return 3; }
  done
  out=$(cd "$VR" 2>/dev/null && npm run -s vault:drill -- "$MNT" 2>&1); rc=$?
  line=$(printf '%s\n' "$out" | grep -m1 -E '^OUTPUT vault restore: [1-9][0-9]* entries$')
  if [ "$rc" -eq 0 ] && [ -n "$line" ]; then VAULT_SAYS="the copy's own key opens the copy's vault (${line##*: })"; return 0; fi
  code=$(printf '%s\n' "$out" | sed -n 's/^NAMED STOP \[\([A-Z_]*\)\].*/\1/p' | head -1)
  VAULT_SAYS="${code:-the check did not run, exit $rc from npm run vault:drill in $VR}"
  case "$code" in VAULT_COPY_NOT_ENCRYPTED|VAULT_COPY_UNREADABLE|VAULT_COPY_EMPTY) return 1 ;; *) return 3 ;; esac
}

drill_snapshot() {
  local name size got age n
  name=$(rclone lsf "$SNAP" --files-only 2>>"$LOG" | grep -E '^mac-snapshot-[0-9]{4}-[0-9]{2}-[0-9]{2}\.dmg$' | sort | tail -1)
  [ -n "$name" ] || { log "snapshot: no mac-snapshot-*.dmg in $SNAP"; return 1; }
  age=$(( ( $(date -j -f %Y-%m-%d "$TODAY" +%s) - $(date -j -f %Y-%m-%d "${name:13:10}" +%s) ) / 86400 ))
  [ "$age" -le 20 ] || { log "snapshot: the newest, $name, is $age days old (the 1st/15th job is not running)"; return 1; }
  size=$(rclone lsl "$SNAP/$name" 2>>"$LOG" | awk '{print $1}')
  mkdir -p "$S/snap" "$MNT"
  rclone copy "$SNAP/$name" "$S/snap" --log-file "$LOG" --log-level ERROR || { log "snapshot: $name could not be copied back"; return 1; }
  got=$(stat -f %z "$S/snap/$name" 2>/dev/null || echo 0)
  [ -n "$size" ] && [ "$got" = "$size" ] || { log "snapshot: $name came back at $got bytes, Drive lists $size"; return 1; }
  # An image anyone can open is refused before it is opened: attaching one ignores the passphrase.
  case "$("$HDIUTIL" isencrypted "$S/snap/$name" </dev/null 2>/dev/null)" in
    "encrypted: YES"*) ;;
    "encrypted: NO"*) log "snapshot: NAMED STOP [SNAPSHOT_NOT_ENCRYPTED] $name is not an encrypted image, so it was not opened. Run ~/bin/mac-snapshot.sh --now and take this copy off Drive."; return 1 ;;
    *) log "snapshot: NAMED STOP [SNAPSHOT_ENCRYPTION_UNKNOWN] not proven: hdiutil could not say whether $name is encrypted, so it was not opened."; return 3 ;;
  esac
  "$SECURITY" find-generic-password -s mac-snapshot -a sequoia -w 2>/dev/null | tr -d '\n' \
    | "$HDIUTIL" attach -stdinpass -readonly -nobrowse -noverify -mountpoint "$MNT" "$S/snap/$name" >>"$LOG" 2>&1 \
    || { log "snapshot: $name would not open with the passphrase in the Keychain (item mac-snapshot)"; return 1; }
  n=$(find "$MNT" -type f 2>/dev/null | wc -l | tr -d ' ')
  local ok=1 vault=0
  [ -s "$MNT/README-RESTORE.txt" ] || { log "snapshot: README-RESTORE.txt is missing"; ok=0; }
  [ "$n" -ge 100 ] || { log "snapshot: only $n files inside (fewer than 100)"; ok=0; }
  vault_opens || vault=$?
  "$HDIUTIL" detach "$MNT" -quiet >>"$LOG" 2>&1 || "$HDIUTIL" detach "$MNT" -quiet -force >>"$LOG" 2>&1 || true
  if mounted; then log "snapshot: NAMED STOP [SNAPSHOT_STILL_MOUNTED] the copy would not detach. Run: hdiutil detach -force $MNT"; ok=0; fi
  case "$vault" in
    0) ;;
    1) log "snapshot: NAMED STOP [SNAPSHOT_VAULT_BROKEN] the vault in the copy does not restore: $VAULT_SAYS"; ok=0 ;;
    *) log "snapshot: NAMED STOP [SNAPSHOT_VAULT_NOT_PROVEN] the vault in the copy is not proven to open: $VAULT_SAYS" ;;
  esac
  [ "$ok" = 1 ] || return 1
  [ "$vault" = 0 ] || return 3
  log "snapshot: $name ($age days old, $got bytes) is encrypted and opened with its passphrase; $n files and README-RESTORE.txt inside; $VAULT_SAYS"
}

# ─── Drill 3: the Boss OS database ──────────────────────────────────────────────────────────────────
d1_export() {  # $1 = output file. The signed link wrangler prints is dropped before the log.
  {
    if [ -n "${DRILL_D1_EXPORT:-}" ]; then "$DRILL_D1_EXPORT" "$1"
    else (cd "$VR" && npm run -s vault:run -- npx wrangler d1 export WP_OS_DB --env production --remote --output "$1"); fi
  } 2>&1 | grep -v -i -E 'r2\.cloudflarestorage\.com|X-Amz-' >>"$LOG"
  return "${PIPESTATUS[0]}"
}
d1_live_count() {
  if [ -n "${DRILL_D1_LIVE_COUNT:-}" ]; then "$DRILL_D1_LIVE_COUNT"; return; fi
  (cd "$VR" && npm run -s vault:run -- npx wrangler d1 execute WP_OS_DB --env production --remote --json \
    --command "SELECT COUNT(*) AS n FROM standing_duties") 2>>"$LOG" | node -e 'let s="";process.stdin.on("data",d=>s+=d).on("end",()=>{try{console.log(JSON.parse(s.slice(s.indexOf("[")))[0].results[0].n)}catch{process.exit(1)}})'
}
drill_d1() {
  local sql="$S/d1/boss.sql" db="$S/d1/boss.db" check tables mine live
  mkdir -p "$S/d1"
  d1_export "$sql" || { log "d1: wrangler d1 export of production failed"; return 1; }
  [ -s "$sql" ] || { log "d1: the export is empty"; return 1; }
  # One transaction: the 88 MB export loads in seconds instead of minutes.
  { echo "PRAGMA journal_mode=OFF; PRAGMA synchronous=OFF; BEGIN;"; cat "$sql"; echo "COMMIT;"; } | sqlite3 "$db" 2>>"$LOG" \
    || { log "d1: the export would not load into SQLite"; return 1; }
  check=$(sqlite3 "$db" "PRAGMA integrity_check;" 2>>"$LOG")
  [ "$check" = ok ] || { log "d1: integrity_check said: ${check:0:200}"; return 1; }
  tables=$(sqlite3 "$db" "SELECT COUNT(*) FROM sqlite_master WHERE type='table';")
  [ "$tables" -ge "$MIN_TABLES" ] || { log "d1: only $tables tables restored (fewer than $MIN_TABLES)"; return 1; }
  mine=$(sqlite3 "$db" "SELECT COUNT(*) FROM standing_duties;" 2>>"$LOG")
  live=$(d1_live_count) || { log "d1: the live standing_duties count could not be read"; return 1; }
  [ -n "$mine" ] && [ "$mine" -gt 0 ] && [ "$mine" = "$live" ] || { log "d1: restored standing_duties has ${mine:-no} rows, live has ${live:-?}"; return 1; }
  log "d1: production exported ($(( $(stat -f %z "$sql") / 1000000 )) MB) and restored: integrity ok, $tables tables, standing_duties $mine rows = live"
}

# ─── Drill 4: the Boss OS nightly copy (R2) ─────────────────────────────────────────────────────────
drill_vault() {
  local out rc
  mkdir -p "$S/vault"
  if [ -n "${DRILL_VAULT_CMD:-}" ]; then out=$("$DRILL_VAULT_CMD" "$S/vault" 2>&1); rc=$?
  else out=$(cd "$VR" && npm run -s vault:run -- node scripts/backup/vault-drill.mjs --scratch "$S/vault" 2>&1); rc=$?; fi
  printf '%s\n' "$out" | grep -v -i -E 'r2\.cloudflarestorage\.com|X-Amz-' >>"$LOG"
  # Rule 0: a pass is exit 0 AND its OUTPUT line; anything else is a failed drill, never a quiet one.
  [ "$rc" -eq 0 ] && printf '%s\n' "$out" | grep -q '^OUTPUT vault copy ' || { log "vault: the nightly copy did not restore (exit $rc): $(printf '%s\n' "$out" | grep -m1 'NAMED STOP')"; return 1; }
  log "vault: $(printf '%s\n' "$out" | grep -m1 '^OUTPUT vault copy ' | sed 's/^OUTPUT //')"
}

# ─── The run ────────────────────────────────────────────────────────────────────────────────────────
drills=("$@"); [ ${#drills[@]} -gt 0 ] || drills=(drive snapshot d1 vault)
log "=== restore drill $TODAY: ${drills[*]} (scratch $S) ==="
passed=0; failed=(); unproven=()
echo "OWED ${#drills[@]} backups restored and proven" | tee -a "$LOG"
for d in "${drills[@]}"; do
  case "$d" in drive|snapshot|d1|vault) ;; *) echo "usage: restore-drill.sh [drive] [snapshot] [d1] [vault]" >&2; exit 64 ;; esac
  rc=0; "drill_$d" || rc=$?
  case "$rc" in 0) passed=$((passed + 1)) ;; 3) unproven+=("$d") ;; *) failed+=("$d") ;; esac
done
echo "OUTPUT $passed backups restored and proven" | tee -a "$LOG"
# bash 3.2 with set -u: an empty array is only ever counted, never expanded.
said=""
if [ ${#failed[@]} -gt 0 ]; then
  said="${failed[*]} did not restore and read"
  log "NAMED STOP [RESTORE_DRILL_FAILED] $said; the lines above say why. Log: $LOG"
fi
if [ ${#unproven[@]} -gt 0 ]; then
  log "NAMED STOP [RESTORE_DRILL_NOT_PROVEN] ${unproven[*]} not proven: the check could not run; the lines above say why. Log: $LOG"
  said="${said:+$said; }${unproven[*]} not proven"
fi
if [ -n "$said" ]; then notify stop "Restore drill: $said"; exit 1; fi
[ "$passed" -gt 0 ] || { log "NAMED STOP [RESTORE_DRILL_NOTHING] no drill ran"; exit 2; }
# A run of only some drills says nothing about the others, so it never closes their row.
all=1
for d in drive snapshot d1 vault; do case " ${drills[*]} " in *" $d "*) ;; *) all=0 ;; esac; done
[ "$all" = 0 ] || notify ok "Restore drill passed: ${drills[*]} restored and read"
log "restore drill: $passed of ${#drills[@]} backups restored and proven; scratch removed."

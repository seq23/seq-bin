#!/bin/bash
# Behaviour test for restore-drill.sh against local folders standing in for Drive, a stub Keychain, a stub
# D1 export, a stub nightly-copy drill and a stand-in boss-os folder whose `vault:drill` opens a made-up
# vault. The disk images are real and made here (no network, no real vault, no real backup). macOS only
# (hdiutil, stat -f, date -j).
# Proves: three good backups pass with OUTPUT 3 and close the row; a backup file that differs from the Mac,
# a wrong passphrase, a stale snapshot, a corrupt export and a restored count that differs from live each
# fail by name with exit 1 and open the row; wrangler's signed download link never reaches the log; the
# scratch folder is gone afterwards. The snapshot: an unencrypted image is refused unopened; the vault
# check runs on the mounted copy, never the live vault; a check that could not run is "not proven"; nothing
# it prints but its code reaches the log; no mount is left, also after an interrupted run.
set -u
S="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/restore-drill.sh"
T=$(mktemp -d); T=$(cd "$T" && pwd -P)
ours() { mount | grep -F " on $T/" | sed 's/^.* on //; s/ (.*$//'; }
trap 'ours | while IFS= read -r m; do hdiutil detach "$m" -quiet -force; done; rm -rf "$T"' EXIT
fail=0; bad(){ echo "FAIL: $1"; fail=1; }

# The Mac's ~/bin (old files: unchanged since last night's backup) and its Drive copy.
mkdir -p "$T/home/bin" "$T/drive/bin" "$T/snap" "$T/tmp"
# The drill gets its temp folder through a link, as macOS hands it /var for /private/var.
ln -s tmp "$T/tmp-link"
for i in $(seq 1 25); do echo "script $i" > "$T/home/bin/f$i.sh"; done
cp "$T/home/bin/"*.sh "$T/drive/bin/"
touch -t 202001010000 "$T/home/bin/"*.sh
echo "edited today" > "$T/home/bin/f1.sh"   # changed since the backup: never compared
# The newest snapshot (an older one beside it) and the stubs.
echo old > "$T/snap/mac-snapshot-2026-10-15.dmg"
cat > "$T/security" <<'SH'
#!/bin/bash
cat "$(dirname "$0")/pass"
SH
printf 'right-pass\n' > "$T/pass"
# Made-up images: a good one, and one per way the copy can be wrong.
mkdir -p "$T/src/.west-peek-os/vault" "$T/src/_vault-key" "$T/img"
echo "restore steps" > "$T/src/README-RESTORE.txt"
for i in $(seq 1 120); do echo x > "$T/src/f$i"; done
echo made-up-key > "$T/src/_vault-key/west-peek-os-vault.master-key"
echo SEALED:made-up-key > "$T/src/.west-peek-os/vault/secrets.vault"
image() {  # $1 name, $2 folder, $3 = plain for no encryption
  if [ "${3:-}" = plain ]; then hdiutil create -quiet -format UDZO -fs HFS+ -srcfolder "$2" "$T/img/$1.dmg"
  else printf right-pass | hdiutil create -quiet -encryption AES-256 -stdinpass -format UDZO -fs HFS+ -srcfolder "$2" "$T/img/$1.dmg"; fi
  [ -s "$T/img/$1.dmg" ] || { echo "FAIL: the made-up image $1 was not built"; exit 1; }
}
variant() { rm -rf "$T/v"; cp -R "$T/src" "$T/v"; }
image good "$T/src"
image plain "$T/src" plain
variant; rm "$T/v/.west-peek-os/vault/secrets.vault"; image novault "$T/v"
variant; rm "$T/v/_vault-key/west-peek-os-vault.master-key"; image nokey "$T/v"
variant; echo another-key > "$T/v/_vault-key/west-peek-os-vault.master-key"; image badkey "$T/v"
# The live vault, and a copy whose vault file is only a link to it.
mkdir -p "$T/home/.west-peek-os/vault"; echo SEALED:made-up-key > "$T/home/.west-peek-os/vault/secrets.vault"
variant; ln -sf "$T/home/.west-peek-os/vault/secrets.vault" "$T/v/.west-peek-os/vault/secrets.vault"; image link "$T/v"
use() { cp "$T/img/$1.dmg" "$T/snap/mac-snapshot-2026-11-15.dmg"; }
use good
# The stand-in boss-os folder: the same lines as scripts/backup/secrets-drill.mjs, over a made-up format.
# It notes which folder it was given, and prints a made-up secret that must never reach a log.
mkdir -p "$T/boss"
echo '{"private":true,"scripts":{"vault:drill":"node drill.mjs"}}' > "$T/boss/package.json"
cat > "$T/boss/drill.mjs" <<'JS'
import { appendFileSync, existsSync, readFileSync } from "node:fs";
const dir = process.argv[2];
const here = new URL(".", import.meta.url).pathname;
appendFileSync(here + "asked", dir + "\n");
console.error("Error near SECRET-VALUE-NEVER-LOGGED");
const mode = existsSync(here + "mode") ? readFileSync(here + "mode", "utf8").trim() : "";
const stop = (code) => { console.log(`NAMED STOP [${code}] SECRET-VALUE-NEVER-LOGGED`); process.exit(1); };
if (mode === "silent") process.exit(0);
if (mode === "crash") process.exit(7);
if (mode === "half") { console.log("OUTPUT vault restore: 3 entries"); process.exit(1); }
if (mode === "slow") { appendFileSync(here + "waiting", "x"); await new Promise((r) => setTimeout(r, 20000)); }
const vault = `${dir}/.west-peek-os/vault/secrets.vault`, key = `${dir}/_vault-key/west-peek-os-vault.master-key`;
if (!existsSync(vault)) stop("VAULT_COPY_MISSING");
if (!existsSync(key)) stop("VAULT_KEY_MISSING");
if (readFileSync(vault, "utf8").trim() !== `SEALED:${readFileSync(key, "utf8").trim()}`) stop("VAULT_COPY_UNREADABLE");
console.log("OUTPUT vault restore: 3 entries");
JS
# The real hdiutil, with two faults to switch on.
cat > "$T/hdiutil" <<'SH'
#!/bin/bash
d=$(dirname "$0")
[ "$1" = isencrypted ] && [ -f "$d/no-answer" ] && { echo "hdiutil: isencrypted failed" >&2; exit 1; }
[ "$1" = detach ] && [ -f "$d/stuck" ] && exit 1
exec hdiutil "$@"
SH
cat > "$T/export" <<'SH'
#!/bin/bash
echo "You can also download your export from https://abc.r2.cloudflarestorage.com/x.sql?X-Amz-Signature=SIGNED-LINK-NEVER-LOGGED"
if [ -f "$(dirname "$0")/corrupt" ]; then echo "this is not SQL" > "$1"; exit 0; fi
{ for i in $(seq 1 60); do echo "CREATE TABLE t$i (a INTEGER);"; done
  echo "CREATE TABLE standing_duties (id TEXT);"; for i in 1 2 3; do echo "INSERT INTO standing_duties VALUES ('d$i');"; done; } > "$1"
SH
printf '#!/bin/bash\ncat "$(dirname "$0")/live"\n' > "$T/live-count"; echo 3 > "$T/live"
# The nightly-copy drill (boss-os vault-drill.mjs): its state file says what it reports.
cat > "$T/vault" <<'SH'
#!/bin/bash
[ -d "$1" ] || { echo "no scratch folder given"; exit 2; }
case "$(cat "$(dirname "$0")/vault-state")" in
  good)   echo "  tasks: 30 restored, 31 in production"; echo "OUTPUT vault copy 2026-12-01 restored: 222 tables, 70000 rows, 140.0 MB" ;;
  zero)   echo "NAMED STOP [VAULT_DRILL_FAILED] copy of 2026-11-05: the file is 0 bytes"; exit 1 ;;
  silent) exit 0 ;;
esac
SH
echo good > "$T/vault-state"
chmod +x "$T/security" "$T/hdiutil" "$T/export" "$T/live-count" "$T/vault"

run() {  # extra env as args; prints the exit code
  env TMPDIR="$T/tmp-link" DRILL_HOME="$T/home" DRILL_DRIVE_REMOTE="$T/drive" DRILL_SNAPSHOT_REMOTE="$T/snap" \
    DRILL_SECURITY="$T/security" DRILL_HDIUTIL="$T/hdiutil" DRILL_D1_EXPORT="$T/export" DRILL_D1_LIVE_COUNT="$T/live-count" DRILL_VAULT_CMD="$T/vault" DRILL_BOSS="$T/boss" HOME="$T/home" \
    DRILL_NO_NOTIFY=1 DRILL_TODAY=2026-12-01 DRILL_LOGDIR="$T/logs" DRILL_MIN_TABLES=50 "$@" "$S" >"$T/out" 2>&1
  echo $?
}
only() {  # the same, for the named drills only
  printf '#!/bin/bash\nexec "%s" %s\n' "$S" "$*" > "$T/only"; chmod +x "$T/only"
  S="$T/only" run
}
# The drill's own scratch folders (npm leaves its compile cache in TMPDIR too, which is not ours).
scratch() { compgen -G "$T/tmp/restore-drill.*"; }
no_mount() { [ -z "$(ours)" ] || bad "$1 left a copy mounted: $(ours)"; [ -z "$(scratch)" ] || bad "$1 left the scratch folder behind"; }

[ "$(run)" = 0 ] || { bad "four good backups did not pass"; cat "$T/out"; }
grep -q '^OUTPUT 4 backups restored and proven' "$T/out" || bad "no OUTPUT 4 line"
grep -q '^OWED 4 backups restored and proven' "$T/out" || bad "no OWED 4 line"
grep -q 'vault: vault copy 2026-12-01 restored: 222 tables' "$T/out" || bad "the vault drill did not report its restore"
grep -q '"cleared":true' "$T/out" || bad "a clean run did not close the row"
grep -q 'drive: 25 files restored.*24 match the Mac' "$T/out" || bad "drive drill did not compare the unchanged files (and skip the edited one)"
grep -q 'snapshot: mac-snapshot-2026-11-15.dmg' "$T/out" || bad "the snapshot drill did not take the newest image"
grep -q 'standing_duties 3 rows = live' "$T/out" || bad "the d1 drill did not match live"
grep -rq 'SIGNED-LINK-NEVER-LOGGED\|r2.cloudflarestorage' "$T/logs" "$T/out" && bad "the signed download link reached the log"
[ -z "$(scratch)" ] || bad "the scratch folder was left behind"

echo "tampered" > "$T/drive/bin/f5.sh"
[ "$(run)" = 1 ] || bad "a backup file that differs from the Mac passed"
grep -q 'NAMED STOP \[RESTORE_DRILL_FAILED\] drive' "$T/out" || bad "the drive failure was not named"
grep -q '^OWED 4 backups' "$T/out" && grep -q '^OUTPUT 3 backups' "$T/out" || bad "a failed drill was not OWED 4, OUTPUT 3"
grep -q '"stop":"RESTORE_DRILL"' "$T/out" && ! grep -q '"cleared":true' "$T/out" || bad "a failed drill did not open the row"
cp "$T/home/bin/f5.sh" "$T/drive/bin/f5.sh"

# ── the snapshot's encryption and vault ─────────────────────────────────────────────────────────────
use good; : > "$T/boss/asked"
[ "$(only snapshot)" = 0 ] || { bad "a good encrypted image did not pass"; cat "$T/out"; }
grep -q "is encrypted and opened with its passphrase.*the copy's own key opens the copy's vault (3 entries)" "$T/out" || bad "the pass line does not say the vault opened"
grep -qx "$T/tmp/restore-drill\..*/mnt" "$T/boss/asked" || bad "the vault check was not given the mounted copy: $(cat "$T/boss/asked")"
grep -q '"cleared":true' "$T/out" && bad "a run of one drill closed the row for all four"
grep -rq 'SECRET-VALUE-NEVER-LOGGED' "$T/logs" "$T/out" && bad "what the vault check printed reached the log"
no_mount "a passing run"

use plain; : > "$T/boss/asked"
[ "$(run)" = 1 ] && grep -q 'NAMED STOP \[SNAPSHOT_NOT_ENCRYPTED\]' "$T/out" || bad "an unencrypted image was not refused"
grep -q 'RESTORE_DRILL_FAILED\] snapshot' "$T/out" || bad "an unencrypted image was not a failed drill"
[ ! -s "$T/boss/asked" ] || bad "an unencrypted image was opened"
no_mount "a refused image"

use good; touch "$T/no-answer"
[ "$(run)" = 1 ] && grep -q 'SNAPSHOT_ENCRYPTION_UNKNOWN\] not proven' "$T/out" && grep -q 'RESTORE_DRILL_NOT_PROVEN\] snapshot not proven' "$T/out" || bad "an unread encryption answer was not 'not proven'"
rm "$T/no-answer"

not_proven() {  # $1 = what it is, $2 = the words the stop must carry
  [ "$(run)" = 1 ] || bad "$1 passed"
  grep -q "NAMED STOP \[SNAPSHOT_VAULT_NOT_PROVEN\].*$2" "$T/out" || bad "$1 was not named not proven ($2)"
  grep -q '^NOTIFY.*"title":"Restore drill: snapshot not proven"' <(sed 's/^[0-9:]* //' "$T/out") || bad "$1: the report line does not say not proven"
  grep -q 'RESTORE_DRILL_FAILED' "$T/out" && bad "$1 was reported as tested and broken"
  grep -q '^OUTPUT 3 backups' "$T/out" || bad "$1 was counted as proven"
  grep -q '"cleared":true' "$T/out" && bad "$1 closed the row"
  grep -rq 'SECRET-VALUE-NEVER-LOGGED' "$T/logs" "$T/out" && bad "$1: what the vault check printed reached the log"
  no_mount "$1"
}
use novault; not_proven "a copy with no vault" VAULT_COPY_MISSING
use nokey; not_proven "a copy with no key" VAULT_KEY_MISSING
use link; : > "$T/boss/asked"; not_proven "a vault that is a link to the live one" VAULT_COPY_IS_A_LINK
[ ! -s "$T/boss/asked" ] || bad "a linked vault was still read"
use good
echo silent > "$T/boss/mode"; not_proven "a vault check that said nothing" "did not run, exit 0"
echo crash > "$T/boss/mode"; not_proven "a vault check that crashed" "did not run, exit 7"
echo half > "$T/boss/mode"; not_proven "a vault check that printed a count and then failed" "did not run, exit 1"
rm "$T/boss/mode"
mv "$T/boss/package.json" "$T/boss/package.off"; echo '{"private":true}' > "$T/boss/package.json"
not_proven "a boss-os without the vault check" "did not run"
mv "$T/boss/package.off" "$T/boss/package.json"
mv "$T/boss" "$T/boss.off"
[ "$(run)" = 1 ] && grep -q 'SNAPSHOT_VAULT_NOT_PROVEN' "$T/out" || bad "a missing boss-os folder was not 'not proven'"
no_mount "a missing boss-os folder"
mv "$T/boss.off" "$T/boss"

use badkey
[ "$(run)" = 1 ] && grep -q 'SNAPSHOT_VAULT_BROKEN\].*VAULT_COPY_UNREADABLE' "$T/out" && grep -q 'RESTORE_DRILL_FAILED\] snapshot' "$T/out" || bad "a key that does not open the copy's vault was not a failed drill"
no_mount "a wrong key"

use good; touch "$T/stuck"
[ "$(run)" = 1 ] && grep -q 'NAMED STOP \[SNAPSHOT_STILL_MOUNTED\]' "$T/out" || bad "a copy that would not detach passed"
rm "$T/stuck"
ours | while IFS= read -r m; do hdiutil detach "$m" -quiet -force; done; rm -rf "$T"/tmp/*

# Killed while the copy is open: the trap detaches it (the mount is listed under its real path).
echo slow > "$T/boss/mode"; rm -f "$T/boss/waiting"
run >"$T/killed-rc" & bg=$!
for i in $(seq 1 120); do [ -f "$T/boss/waiting" ] && break; sleep 0.5; done
[ -n "$(ours)" ] || bad "the interrupt test never saw the copy mounted"
pkill -TERM -f "^/bin/bash $S" || bad "no running drill to interrupt"
wait "$bg" 2>/dev/null
for i in $(seq 1 60); do [ -z "$(ours)" ] && [ -z "$(scratch)" ] && break; sleep 0.5; done
no_mount "an interrupted run"
rm "$T/boss/mode"

printf 'wrong\n' > "$T/pass"
[ "$(run)" = 1 ] && grep -q 'would not open with the passphrase' "$T/out" || bad "a wrong passphrase passed"
printf 'right-pass\n' > "$T/pass"
[ "$(run env DRILL_TODAY=2027-01-20)" = 1 ] && grep -q 'days old' "$T/out" || bad "a stale snapshot passed"

touch "$T/corrupt"
[ "$(run)" = 1 ] && grep -q 'NAMED STOP \[RESTORE_DRILL_FAILED\] d1' "$T/out" || bad "a corrupt export passed"
rm "$T/corrupt"
echo 4 > "$T/live"
[ "$(run)" = 1 ] && grep -q 'live has 4' "$T/out" || bad "a restored count that differs from live passed"
echo 3 > "$T/live"

echo zero > "$T/vault-state"
[ "$(run)" = 1 ] && grep -q 'NAMED STOP \[RESTORE_DRILL_FAILED\] vault' "$T/out" && grep -q 'the file is 0 bytes' "$T/out" || bad "a 0-byte nightly copy passed"
echo silent > "$T/vault-state"
[ "$(run)" = 1 ] && grep -q 'NAMED STOP \[RESTORE_DRILL_FAILED\] vault' "$T/out" || bad "a vault drill that said nothing passed (rule 0)"
echo good > "$T/vault-state"

[ "$(run env DRILL_MIN_SAME=100)" = 1 ] && grep -q 'fewer than 100' "$T/out" || bad "too few compared files passed (rule 0)"
[ "$(run)" = 0 ] || bad "the good state did not pass again"
[ -z "$(scratch)" ] || bad "the scratch folder was left behind after failures"

[ $fail -eq 0 ] && echo "restore-drill: ok"
exit $fail

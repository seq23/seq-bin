#!/bin/bash
# The fixture run of mac-snapshot.sh (macOS only: it needs hdiutil). A fake home, a stub Keychain holding a
# test passphrase and a fake vault key, and a local folder standing in for sequoialtaylor's Drive.
# Proves: the two one-time stops name her exact line; a tampered staging is caught by the verify step and
# nothing is uploaded (so removing the verify step fails this test); the image does not open with a wrong
# passphrase and restores byte-identical with the right one; the upload is confirmed and only the newest 2
# are kept; the key and the passphrase never appear in the log or stdout. Room is checked on the Mac and on
# Drive before anything is copied, one changed byte of the same size is caught, an image that will not close
# never reads as verified, and only what can be made again is left out.
set -uo pipefail
S="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/mac-snapshot.sh"
command -v hdiutil >/dev/null || { echo "NAMED STOP [NO_HDIUTIL] this test needs macOS"; exit 3; }
command -v rclone >/dev/null || { echo "NAMED STOP [NO_RCLONE] rclone is not installed"; exit 3; }
T=$(mktemp -d); MNT=""
trap '[ -n "$MNT" ] && hdiutil detach "$MNT" -quiet -force >/dev/null 2>&1; rm -rf "$T"' EXIT
ok=0; bad() { echo "FAIL: $1"; ok=1; }
PASS="test-pass-$RANDOM-Zq7"; KEY="vaultkey-$RANDOM$RANDOM-base64=="
F=$T/home; mkdir -p "$F"/.west-peek-os/vault "$F"/.claude/projects/p/memory "$F"/.claude/skills/s "$F"/.boss-os/deck \
  "$F"/.boss-os/trailers/x/music "$F"/.boss-os/asmr-voice/venv "$F"/.boss-os/runtime "$F"/bin/launchd "$F"/Library/LaunchAgents \
  "$F/Notes/My Folder" "$F"/.codex/sessions "$F"/Work/claude-work/tts "$F"/Work/Misc/node_modules/m "$F"/Work/kit/.venv "$F"/Work/kit/env
echo enc > "$F"/.west-peek-os/vault/OPENAI.enc; echo rule > "$F"/.claude/CLAUDE.md; echo mem > "$F"/.claude/projects/p/memory/m.md
echo chat > "$F"/.claude/projects/p/chat.jsonl; echo skill > "$F"/.claude/skills/s/SKILL.md; echo deck > "$F"/.boss-os/deck/d.md
head -c 2000000 /dev/urandom > "$F"/.boss-os/trailers/x/music/score.mp3; echo render > "$F"/.boss-os/trailers/x/out.mp4
head -c 20000 /dev/urandom > "$F"/.boss-os/asmr-voice/whisper-sample.m4a; touch "$F"/.boss-os/asmr-voice/venv/pyvenv.cfg "$F"/.boss-os/asmr-voice/venv/lib.so
echo code > "$F"/.boss-os/runtime/x.ts; echo '#!/bin/sh' > "$F"/bin/job.sh; echo '<plist/>' > "$F"/Library/LaunchAgents/com.seq.job.plist
echo '<plist/>' > "$F"/Library/LaunchAgents/com.other.plist; echo doc > "$F/Notes/My Folder/a b.txt"
echo 'model = "x"' > "$F"/.codex/config.toml; echo sess > "$F"/.codex/sessions/s.jsonl
echo model > "$F"/Work/claude-work/tts/kokoro-v1.0.onnx; echo voices > "$F"/Work/claude-work/tts/voices-v1.0.bin; echo py > "$F"/Work/claude-work/tts/render.py; echo dep > "$F"/Work/Misc/node_modules/m/i.js
mkdir -p "$F"/claude-work; echo stale > "$F"/claude-work/left-behind.txt   # an old top-level copy is not a source
mkdir -p "$F"/Work/yt/chrome-profile/Default "$F"/Work/pbs-story-shorts/batch-01 "$F"/Work/pbs-story-shorts/flow-batch/clips
echo cookie > "$F"/Work/yt/chrome-profile/Default/Cookies; echo render > "$F"/Work/pbs-story-shorts/batch-01/s.mp4
echo clip > "$F"/Work/pbs-story-shorts/flow-batch/clips/c.mp4
echo h > "$F"/HANDOFF.md; echo w > "$F"/Work/kit/notes.md; touch "$F"/Work/kit/.venv/x.so "$F"/Work/kit/env/pyvenv.cfg "$F"/Work/kit/env/y.so
# Names rsync writes in an escaped form, and a link: each has to arrive as itself.
ODD=("Notes/My Folder/café 😀.txt" "Notes/My Folder/lit\\#101x" "Notes/My Folder/tab	here" "Notes/My Folder/new
line")
for f in "${ODD[@]}"; do echo "odd $f" > "$F/$f"; done
ln -s 'a b.txt' "$F/Notes/My Folder/link"
# What can be made again (left out) beside what cannot (kept).
REMADE=(Work/topbarz-booth/pictures-pr1/a.png Work/tasks/pr9-shots/s.png
        Work/spry/x-shots/s.png Work/blitz-work/w/walk.png Work/blitz-work/dw-gate-1/run.mp4 .boss-os/ship-reviews/p/s.png)
KEPT=(Work/topbarz-booth/notes.md Work/tasks/logs/job/job.log Work/tasks/logs/job/shot.png Work/tasks/logs/stores-before-x/before/a.png Work/blitz-work/w/notes.md Work/photos/hers.png
      .boss-os/ship-reviews/p/verdict.md)
for f in "${REMADE[@]}" "${KEPT[@]}"; do mkdir -p "$F/$(dirname "$f")"; echo "made $f" > "$F/$f"; done
# Two clones of GitHub repos: one holds nothing of ours, one has a file GitHub does not.
CLEAN=.claude/plugins/marketplaces/openseo; DIRTY=.boss-os/research-tools/last30days-skill
for d in "$F/$CLEAN" "$F/$DIRTY"; do
  mkdir -p "$d"; git -C "$d" init -q; echo code > "$d/code.txt"; git -C "$d" add code.txt
  git -C "$d" -c user.email=t@example.com -c user.name=t -c commit.gpgsign=false commit -qm x
  git -C "$d" remote add origin https://user:not-a-secret@github.com/example/example.git
  git -C "$d" update-ref refs/remotes/origin/main HEAD
done
echo mine > "$F/$DIRTY/my-notes.txt"
# The stub Keychain. The secrets live in files, never in its arguments.
printf '%s\n' "$PASS" > "$T/pass"; printf '%s\n' "$KEY" > "$T/key"
cat > "$T/security" <<EOF
#!/bin/bash
svc=""; w=0; while [ \$# -gt 0 ]; do case "\$1" in -s) svc=\$2; shift ;; -w) w=1 ;; esac; shift; done
case "\$svc" in
  mac-snapshot) [ -f "$T/no-pass" ] && exit 44; [ \$w = 1 ] && cat "$T/pass"; exit 0 ;;
  test-vault) [ \$w = 1 ] && cat "$T/key"; exit 0 ;;
esac; exit 44
EOF
chmod +x "$T/security"
mkdir -p "$T/drive/Mac-Snapshots" "$T/tmp"
printf '[gdrive-sl]\ntype = alias\nremote = %s/drive\n' "$T" > "$T/rclone.conf"
export MAC_SNAPSHOT_HOME=$F MAC_SNAPSHOT_SECURITY=$T/security MAC_SNAPSHOT_KEYCHAIN_VAULT=test-vault \
  MAC_SNAPSHOT_NO_NOTIFY=1 MAC_SNAPSHOT_LOGDIR=$T/logs RCLONE_CONFIG=$T/rclone.conf TMPDIR=$T/tmp
run() { bash "$S" --now >> "$T/stdout" 2>&1; }
staged() { grep -q ' staged [0-9]* files' "$T/stdout"; }   # the line that says copying happened
stopped() { grep -o 'NAMED STOP.*' "$T/stdout" | head -1; }
D=$(date +%Y-%m-%d); IMG=$T/drive/Mac-Snapshots/mac-snapshot-$D.dmg

# 1. No passphrase in the Keychain: her one-time line, nothing built.
touch "$T/no-pass"; run; rc=$?; rm "$T/no-pass"
[ $rc -eq 3 ] || bad "missing passphrase exit $rc (want 3)"
grep -q 'SNAPSHOT_PASSPHRASE_MISSING.*mac-snapshot.sh --set-passphrase' "$T/stdout" || bad "no passphrase stop with her pop-up line"
grep -q '^OWED 1 Mac snapshots$' "$T/stdout" || bad "a stopped snapshot did not say it owed one"
# 1b. A BLANK passphrase item (what a bare `security … -w` saved on 8 Nov 2026) is the same stop.
: > "$T/stdout"; printf '\n' > "$T/pass"; run; rc=$?; printf '%s\n' "$PASS" > "$T/pass"
[ $rc -eq 3 ] || bad "blank passphrase exit $rc (want 3)"
grep -q 'SNAPSHOT_PASSPHRASE_MISSING' "$T/stdout" || bad "blank passphrase not stopped"
# 2. Drive not connected: her one-time line.
RCLONE_CONFIG=$T/none.conf bash "$S" --now >> "$T/stdout" 2>&1; rc=$?
[ $rc -eq 3 ] || bad "missing remote exit $rc (want 3)"
grep -q 'SNAPSHOT_DRIVE_NOT_CONNECTED.*rclone config create gdrive-sl drive scope drive.file' "$T/stdout" || bad "no drive stop with her line"
# 3. Staging changed after the image was built: the verify step must refuse it, and nothing goes up.
MAC_SNAPSHOT_TEST_TAMPER=1 run; rc=$?
[ $rc -ne 0 ] || bad "tampered image passed (is the verify step still there?)"
grep -q SNAPSHOT_VERIFY_FAILED "$T/stdout" || bad "no SNAPSHOT_VERIFY_FAILED stop"
[ -e "$IMG" ] && bad "a tampered image was uploaded"
grep -q '^OUTPUT [0-9]* Mac snapshots' "$T/stdout" && bad "a stopped snapshot was reported done"
# 3b. A run that ends while the image is open for checking leaves nothing mounted. TMPDIR goes through a
# symlink, as the Mac's /var does, and the mount table lists the real path.
ln -s tmp "$T/tmp-link"; REAL=$(cd "$T/tmp" && pwd -P)
TMPDIR=$T/tmp-link MAC_SNAPSHOT_TEST_DIE_MOUNTED=1 run; rc=$?
[ $rc -eq 9 ] || bad "the run that was to end with the image open exited $rc (want 9)"
left=$(mount | grep -F " on $REAL/" | sed 's/^.* on //; s/ (.*$//')
if [ -n "$left" ]; then bad "a failed run left the backup mounted: $left"; hdiutil detach "$left" -quiet -force; fi
compgen -G "$REAL/mac-snapshot.*" >/dev/null && bad "a failed run left its staging folder behind"
# 3c. One byte of a staged file changed, size and count the same: only comparing contents sees it.
: > "$T/stdout"; MAC_SNAPSHOT_TEST_TAMPER=2 run; rc=$?
[ $rc -ne 0 ] || bad "a changed byte passed the verify step"
grep -q 'files that differ: 1$' "$T/stdout" || bad "the changed byte was not counted: $(grep -o 'verify:.*' "$T/stdout")"
[ -e "$IMG" ] && bad "an image with a changed byte was uploaded"
# 3d. Not enough room on the Mac: a named stop before anything is copied.
: > "$T/stdout"; MAC_SNAPSHOT_TEST_FREE_KB=1000000 run; rc=$?
[ $rc -ne 0 ] || bad "a full Mac passed"
grep -q SNAPSHOT_DISK_LOW "$T/stdout" || bad "no SNAPSHOT_DISK_LOW stop (got: $(stopped))"
staged && bad "a full Mac was found only after copying"
# 3e. Room for the image but not for real copies too: clones go on, a disk that cannot clone stops first.
: > "$T/stdout"; MAC_SNAPSHOT_TEST_NO_CLONE=1 MAC_SNAPSHOT_TEST_FREE_KB=$((1048576 + 3000)) run
grep -q SNAPSHOT_DISK_LOW "$T/stdout" || bad "real copies were not counted against the room (got: $(stopped))"
staged && bad "no room for real copies was found only after copying"
: > "$T/stdout"; MAC_SNAPSHOT_TEST_TAMPER=1 MAC_SNAPSHOT_TEST_FREE_KB=$((1048576 + 3000)) run
grep -q SNAPSHOT_DISK_LOW "$T/stdout" && bad "clones were counted as if they took room"
staged || bad "the run with room for a clone did not stage (got: $(stopped))"
# 3f. Drive cannot say what is free: unknown is a stop, and it comes before any copying.
printf '[gdrive-sl]\ntype = memory\n' > "$T/noabout.conf"
: > "$T/stdout"; RCLONE_CONFIG=$T/noabout.conf run; rc=$?
[ $rc -ne 0 ] || bad "an unreadable Drive passed"
grep -q SNAPSHOT_DRIVE_UNREADABLE "$T/stdout" || bad "no SNAPSHOT_DRIVE_UNREADABLE stop (got: $(stopped))"
staged && bad "an unreadable Drive was found only after copying"
# 3g. The image is refused a detach twice: never VERIFIED, never uploaded, never exit 0.
cat > "$T/hdiutil-stuck" <<'EOF'
#!/bin/bash
[ "$1" = detach ] && { echo "hdiutil: couldn't eject - Resource busy" >&2; exit 16; }
exec /usr/bin/hdiutil "$@"
EOF
chmod +x "$T/hdiutil-stuck"
: > "$T/stdout"; MAC_SNAPSHOT_HDIUTIL=$T/hdiutil-stuck run; rc=$?
[ $rc -ne 0 ] || bad "a run whose image would not close exited 0"
grep -q 'NAMED STOP \[SNAPSHOT_STILL_OPEN\]' "$T/stdout" || bad "no SNAPSHOT_STILL_OPEN stop (got: $(stopped))"
grep -q ' VERIFIED ' "$T/stdout" && bad "an image that would not close read as VERIFIED"
[ -e "$IMG" ] && bad "an image that would not close was uploaded"
compgen -G "$REAL/mac-snapshot.*/root" >/dev/null && bad "the plain copy stayed beside the open image"
mount | grep -F " on $REAL/" | sed 's/^.* on //; s/ (.*$//' | while IFS= read -r m; do hdiutil detach "$m" -quiet -force; done
rm -rf "$REAL"/mac-snapshot.*
# 3h. --measure sizes and copies nothing: the run's own command trace holds the sizing step and no copy command.
: > "$T/stdout"; bash -x "$S" --measure >> "$T/stdout" 2>&1; rc=$?
[ $rc -eq 0 ] || bad "--measure exit $rc: $(stopped)"
grep -q 'snapshot-files\.mjs size ' "$T/stdout" || bad "the trace shows no sizing step, so it proves nothing about copying"
grep -qE 'snapshot-files\.mjs put |^\++ cp ' "$T/stdout" && bad "--measure copied files"
grep -q 'size before leaving out what can be made again: [0-9.]* GB; after: [0-9.]* GB' "$T/stdout" || bad "no before and after size"
grep -q 'OUTPUT measure [0-9]* files .* (nothing copied or uploaded)' "$T/stdout" || bad "no measure line"
# 4. The real run, with two older snapshots on "Drive": newest 2 kept.
echo old > "$T/drive/Mac-Snapshots/mac-snapshot-2001-01-01.dmg"; echo old > "$T/drive/Mac-Snapshots/mac-snapshot-2001-02-01.dmg"
: > "$T/stdout"; run; rc=$?
[ $rc -eq 0 ] || bad "fixture run exit $rc"
grep -q "OUTPUT .* files, .* GB staged, image .* GB, uploaded mac-snapshot-$D.dmg" "$T/stdout" || bad "no OUTPUT census line"
[ "$(grep -E '^(OWED|OUTPUT [0-9]+ Mac)' "$T/stdout" | tr '\n' '|')" = "OWED 1 Mac snapshots|OUTPUT 1 Mac snapshots|" ] || bad "a good snapshot did not say owed 1, done 1"
grep -q "^.* VERIFIED " "$T/logs/$D.log" || bad "verify step did not run"
[ -s "$IMG" ] || bad "image not uploaded"
[ -e "$T/drive/Mac-Snapshots/mac-snapshot-2001-01-01.dmg" ] && bad "third-newest snapshot kept"
[ -e "$T/drive/Mac-Snapshots/mac-snapshot-2001-02-01.dmg" ] || bad "second-newest snapshot deleted"
grep -q 'NOTIFY .*Mac snapshot done: .* GB, kept 2' "$T/stdout" || bad "no success line for her"
# 4b. Drive too small for two kept copies plus the new one: the oldest goes first, never the newest one there.
SZ=$(stat -f %z "$IMG"); mv "$IMG" "$T/drive/Mac-Snapshots/mac-snapshot-2001-03-01.dmg"
cp "$T/drive/Mac-Snapshots/mac-snapshot-2001-03-01.dmg" "$T/drive/Mac-Snapshots/mac-snapshot-2001-02-01.dmg"
: > "$T/stdout"; MAC_SNAPSHOT_TEST_CAP=$(( SZ * 5 / 2 )) run; rc=$?
[ $rc -eq 0 ] || bad "room run exit $rc: $(grep -o 'NAMED STOP.*' "$T/stdout" | head -1)"
[ -e "$T/drive/Mac-Snapshots/mac-snapshot-2001-02-01.dmg" ] && bad "oldest copy not removed to make room"
[ -e "$T/drive/Mac-Snapshots/mac-snapshot-2001-03-01.dmg" ] || bad "the newest copy already there was removed"
[ -s "$IMG" ] || bad "room run did not upload"
grep -q "removed old snapshot mac-snapshot-2001-02-01.dmg early" "$T/logs/$D.log" || bad "no early-removal log line"
# 4c. Not even room beside the newest copy: a named stop, the newest copy untouched.
rm -f "$IMG"; : > "$T/stdout"; MAC_SNAPSHOT_TEST_CAP=$(( SZ * 3 / 2 )) run; rc=$?
[ $rc -ne 0 ] || bad "full Drive passed"
staged && bad "a full Drive was found only after copying"
grep -q SNAPSHOT_DRIVE_FULL "$T/stdout" || bad "no SNAPSHOT_DRIVE_FULL stop (exit $rc; got: $(grep -o 'NAMED STOP.*' "$T/stdout" | head -1); drive held: $(ls -l "$T/drive/Mac-Snapshots" | tail -n +2 | awk '{print $5, $9}' | tr '\n' ' '); first image $SZ bytes)"
[ -e "$T/drive/Mac-Snapshots/mac-snapshot-2001-03-01.dmg" ] || bad "the only copy was deleted on a full Drive"
: > "$T/stdout"; run || bad "rerun after 4c failed"
# 5. Without the passphrase the image does not open.
mkdir -p "$T/m1" "$T/m2"
if printf '%s' "wrong-$PASS" | hdiutil attach -stdinpass -readonly -nobrowse -mountpoint "$T/m1" "$IMG" >/dev/null 2>&1; then
  MNT=$T/m1; bad "image opened with a wrong passphrase"; hdiutil detach "$T/m1" -quiet -force; MNT=""
fi
# 6. With it (typed as in Finder: no newline) it restores byte-identical.
if printf '%s' "$PASS" | hdiutil attach -stdinpass -readonly -nobrowse -mountpoint "$T/m2" "$IMG" >/dev/null 2>&1; then
  MNT=$T/m2; R=$T/m2
  for f in .west-peek-os/vault/OPENAI.enc .claude/CLAUDE.md .claude/projects/p/memory/m.md .claude/skills/s/SKILL.md .boss-os/deck/d.md \
           .boss-os/trailers/x/music/score.mp3 .boss-os/asmr-voice/whisper-sample.m4a bin/job.sh Library/LaunchAgents/com.seq.job.plist \
           "Notes/My Folder/a b.txt" .codex/config.toml Work/claude-work/tts/render.py HANDOFF.md Work/kit/notes.md Work/pbs-story-shorts/flow-batch/clips/c.mp4; do
    cmp -s "$F/$f" "$R/$f" || bad "not restored byte-identical: $f"
  done
  for f in .claude/projects/p/chat.jsonl .boss-os/trailers/x/out.mp4 .boss-os/asmr-voice/venv/lib.so .boss-os/runtime/x.ts \
           Library/LaunchAgents/com.other.plist .codex/sessions/s.jsonl Work/claude-work/tts/kokoro-v1.0.onnx Work/claude-work/tts/voices-v1.0.bin Work/Misc/node_modules/m/i.js Work/kit/.venv/x.so Work/kit/env/y.so Work/yt/chrome-profile/Default/Cookies Work/pbs-story-shorts/batch-01/s.mp4; do
    [ -e "$R/$f" ] && bad "should not be in the snapshot: $f"
  done
  # Work is copied once: the moved folders never also appear at the top of the image.
  for f in claude-work Misc 8raise-tools codex-briefs; do [ -e "$R/$f" ] && bad "copied twice (also at the top): $f"; done
  for f in "${KEPT[@]}" "${ODD[@]}" "$DIRTY/code.txt" "$DIRTY/my-notes.txt"; do
    cmp -s "$F/$f" "$R/$f" || bad "not restored byte-identical: $f"
  done
  for f in "${REMADE[@]}" "$CLEAN/code.txt"; do [ -e "$R/$f" ] && bad "can be made again, should be left out: $f"; done
  [ "$(readlink "$R/Notes/My Folder/link")" = 'a b.txt' ] || bad "the link did not arrive as a link"
  [ "$(cat "$R/_vault-key/test-vault.master-key")" = "$KEY" ] || bad "vault key not in the image"
  [ "$(stat -f %Lp "$R/_vault-key/test-vault.master-key")" = 600 ] || bad "vault key file is not 0600"
  grep -q 'kokoro-onnx/releases' "$R/README-RESTORE.txt" || bad "README has no model source"
  grep -qF "git clone https://github.com/example/example.git ~/$CLEAN" "$R/README-RESTORE.txt" || bad "README does not say how to bring the clone back"
  hdiutil detach "$T/m2" -quiet -force; MNT=""
else bad "image did not open with the passphrase"; fi
# 7. No secret in the log or stdout.
grep -rqF "$PASS" "$T/logs" "$T/stdout" && bad "passphrase appears in the log or stdout"
grep -rqF "$KEY" "$T/logs" "$T/stdout" && bad "vault key appears in the log or stdout"
# macOS blocks scheduled jobs from these folders (run of 1 Dec 2026 stopped on Desktop): never a source.
src=$(sed -n '/^SOURCES=(/,/^)/p' "$(dirname "$0")/../mac-snapshot.sh")
if grep -qE '"(Desktop|Documents|Downloads)\|' <<<"$src"; then bad "a macOS-protected folder is a snapshot source"; fi
[ $ok -eq 0 ] && echo "test-mac-snapshot: ok"; exit $ok

#!/bin/zsh
# Behaviour test for drive-backup.sh guards, against a fake HOME and a local destination (no Drive).
set -u
S=$(cd "$(dirname "$0")/.." && pwd)/drive-backup.sh
T=$(mktemp -d); export HOME=$T DRIVE_BACKUP_DEST=$T/dest DRIVE_BACKUP_BIG_FOLDER=20
mkdir -p $T/Work/8raise-tools "$T/Movies/Ask The Flowers" $T/Work/codex-briefs $T/.claude/skills-archive $T/.claude/memory-archive $T/.boss-os/deck $T/.boss-os/capital $T/.boss-os/asmr-voice/venv $T/.boss-os/runtime $T/Library/LaunchAgents $T/.claude/projects/p1/memory $T/Work/proj/node_modules/m $T/Work/proj/venv $T/.boss-os/trailers $T/bin $T/Work/Misc/proj/lib $T/Work/claude-work/tts $T/.claude/skills $T/Library/Logs/drive-backup
touch $T/.boss-os/deck/a.txt $T/.boss-os/capital/private.txt $T/.boss-os/asmr-voice/whisper-sample.m4a $T/.boss-os/asmr-voice/venv/pyvenv.cfg $T/.boss-os/asmr-voice/venv/big.so "$T/Movies/Ask The Flowers/v1.mp4" $T/Library/LaunchAgents/com.seq.x.plist $T/.claude/projects/p1/memory/m.md $T/.claude/projects/p1/chat.jsonl $T/.boss-os/runtime/code.ts $T/.boss-os/trailers/t.mp4 $T/Work/claude-work/tts/v.wav $T/Work/claude-work/notes.md $T/Work/Misc/proj/keep.txt $T/HANDOFF.md
touch $T/Work/proj/a.txt $T/Work/proj/node_modules/m/i.js $T/Work/proj/venv/pyvenv.cfg $T/Work/proj/venv/lib.so
touch $T/Work/Misc/proj/lib/pyvenv.cfg $T/Work/Misc/proj/lib/x.py
for f in CLAUDE.md rules-history.md; do touch $T/.claude/$f; done
ok=0; bad(){ echo "FAIL: $1"; ok=1; }
# Folders an earlier version uploaded, which the 8 Nov split no longer covers: they must leave Drive.
mkdir -p $T/dest/boss-os/capital $T/dest/ask-the-flowers $T/dest/_old/2099-01-01/boss-os/capital $T/dest/claude-work $T/dest/Misc $T/dest/8raise-tools $T/dest/codex-briefs
touch $T/dest/claude-work/o $T/dest/Misc/o $T/dest/8raise-tools/o $T/dest/codex-briefs/o
touch $T/dest/boss-os/capital/old.txt $T/dest/ask-the-flowers/v0.mp4 $T/dest/_old/2099-01-01/boss-os/capital/old.txt
zsh "$S" >/dev/null 2>&1; rc=$?
[ $rc -eq 0 ] || bad "baseline run exit $rc"
[ -f $T/dest/boss-os/deck/a.txt ] || bad "Boss OS working file not backed up"
[ -f $T/dest/boss-os/asmr-voice/whisper-sample.m4a ] || bad "voice sample not backed up"
[ -e $T/dest/boss-os/asmr-voice/venv/big.so ] && bad "asmr-voice venv backed up"
[ -e $T/dest/boss-os/capital/private.txt ] && bad "capital (private) backed up"
[ -e $T/dest/boss-os/capital ] && bad "capital left on Drive"
[ -e $T/dest/_old/2099-01-01/boss-os/capital ] && bad "capital left in _old"
[ -e $T/dest/ask-the-flowers ] && bad "Ask The Flowers left on Drive"
[ -f $T/dest/Work/proj/a.txt ] || bad "Work not backed up"
[ -e $T/dest/Work/proj/node_modules/m/i.js ] && bad "Work node_modules backed up"
[ -e $T/dest/Work/proj/venv/lib.so ] && bad "Work venv backed up"
[ -f $T/dest/LaunchAgents/com.seq.x.plist ] || bad "launchd plist not backed up"
[ -f $T/dest/claude/memory/p1/memory/m.md ] || bad "Claude memory file not backed up"
[ -e $T/dest/claude/memory/p1/chat.jsonl ] && bad "chat history backed up"
[ -e $T/dest/boss-os/runtime/code.ts ] && bad "runtime backed up"
[ -e $T/dest/boss-os/trailers/t.mp4 ] && bad "trailers backed up"
[ -e $T/dest/Work/claude-work/tts/v.wav ] && bad "tts backed up"
[ -e $T/dest/Work/claude-work/tts ] && bad "tts folder on Drive"
[ -f $T/dest/Work/claude-work/notes.md ] || bad "claude-work (now under Work) not backed up"
[ -f $T/dest/Work/Misc/proj/keep.txt ] || bad "Misc (now under Work) not backed up"
[ -e $T/dest/Work/Misc/proj/lib/x.py ] && bad "python env (pyvenv.cfg) backed up"
for d in claude-work Misc 8raise-tools codex-briefs; do [ -e $T/dest/$d ] && bad "old top-level $d left on Drive"; done
# a new folder with 30 files appears: left out for good and noted, no question (her ruling 6 Dec 2026)
mkdir -p $T/Work/Misc/dump/stuff; for i in $(seq 1 30); do touch $T/Work/Misc/dump/stuff/f$i; done
out=$(zsh "$S" 2>&1); rc=$?
[ $rc -eq 0 ] || bad "big new folder exit $rc (want 0)"
print -r -- "$out" | grep -q "NOTE big folders left out" || bad "no note for big folder"
print -r -- "$out" | grep -q "NAMED STOP" && bad "big folder still raises a named stop"
grep -qxF "Work/Misc/dump" "$T/Library/Application Support/drive-backup/big-folders-skip.txt" || bad "big folder not added to the skip list"
[ -e "$T/Library/Application Support/drive-backup/needs-decision.txt" ] && bad "big folder still asks her (needs-decision.txt)"
[ -e $T/dest/Work/Misc/dump/stuff/f1 ] && bad "big folder uploaded"
[ -f $T/dest/Work/Misc/proj/keep.txt ] || bad "existing file deleted while a folder was skipped"
# the next night it stays out, quietly, and more files in it change nothing
for i in $(seq 31 70); do touch $T/Work/Misc/dump/stuff/f$i; done
out=$(zsh "$S" 2>&1); rc=$?
[ $rc -eq 0 ] || bad "skipped folder second night exit $rc"
[ -e $T/dest/Work/Misc/dump/stuff/f1 ] && bad "skipped folder uploaded on the second night"
print -r -- "$out" | grep -q "NOTE big folders left out" && bad "skipped folder noted again on the second night"
# a browser profile is never backed up
mkdir -p $T/Work/yt/chrome-profile/Default; touch $T/Work/yt/chrome-profile/Default/Cookies $T/Work/yt/notes.txt
zsh "$S" >/dev/null 2>&1
[ -e $T/dest/Work/yt/chrome-profile/Default/Cookies ] && bad "chrome-profile backed up"
[ -f $T/dest/Work/yt/notes.txt ] || bad "file beside chrome-profile not backed up"
# to back it up after all: out of the skip list, into the ok list
: > "$T/Library/Application Support/drive-backup/big-folders-skip.txt"
echo "Work/Misc/dump" > "$T/Library/Application Support/drive-backup/big-folders-ok.txt"
zsh "$S" >/dev/null 2>&1; rc=$?
[ $rc -eq 0 ] || bad "approved folder run exit $rc"
[ -f $T/dest/Work/Misc/dump/stuff/f1 ] || bad "approved folder not uploaded"
# The move into ~/Work: a folder that was already backed up on its own (last count 25 files as
# codex-briefs/archive) is not a big new folder; its old count is used once, then dropped.
ST="$T/Library/Application Support/drive-backup"
printf '25\tarchive\n' > "$ST/counts-codex-briefs.txt"
mkdir -p $T/Work/codex-briefs/archive; for i in $(seq 1 25); do touch $T/Work/codex-briefs/archive/b$i; done
zsh "$S" >/dev/null 2>&1; rc=$?
[ $rc -eq 0 ] || bad "moved folder taken for a big new folder (exit $rc)"
[ -f $T/dest/Work/codex-briefs/archive/b1 ] || bad "moved folder not uploaded"
[ -e "$ST/counts-codex-briefs.txt" ] && bad "old count of a moved folder kept"
# ...but a big folder that is really new under a moved one is still held back
mkdir -p $T/Work/claude-work/new/x; for i in $(seq 1 30); do touch $T/Work/claude-work/new/x/n$i; done
zsh "$S" >/dev/null 2>&1; rc=$?
[ $rc -eq 0 ] || bad "big new folder under a moved one exit $rc (want 0)"
[ -e $T/dest/Work/claude-work/new/x/n1 ] && bad "big new folder under a moved one uploaded"
rm -rf $T/Work/claude-work/new
# time limit: no time left -> named stop
out=$(DRIVE_BACKUP_MAX_SECS=0 zsh "$S" 2>&1); rc=$?
grep -q '^OWED 1 nightly Drive backup' <<<"$out" && ! grep -q '^OUTPUT ' <<<"$out" || bad "a run stopped by its time limit claimed the backup: $out"
[ $rc -eq 3 ] || bad "time limit exit $rc (want 3)"
print -r -- "$out" | grep -q DRIVE_BACKUP_TOO_SLOW || bad "no named stop for time limit"
# the run leaves its own result for housekeeping (27 Nov 2026), not just a log named for its start day
grep -q "^TOO_SLOW $(date +%Y-%m-%d) [0-9]" "$T/Library/Application Support/drive-backup/last-run.txt" || bad "time-limit run left no TOO_SLOW result: $(cat "$T/Library/Application Support/drive-backup/last-run.txt" 2>&1)"
out=$(zsh "$S" 2>&1); rc=$?
[ $rc -eq 0 ] || bad "clean rerun exit $rc"
grep -q '^OWED 1 nightly Drive backup' <<<"$out" && grep -q '^OUTPUT 1 nightly Drive backup' <<<"$out" || bad "a clean run was not OWED 1, OUTPUT 1: $out"
grep -q "^OK $(date +%Y-%m-%d) [0-9]" "$T/Library/Application Support/drive-backup/last-run.txt" || bad "clean run left no OK result"
# An old copy whose purge Drive answers with an error (3 Dec 2026: 403 appNotAuthorizedToChild; 5-9 Dec
# every night failed on it). A fake rclone fails `purge` on _old/2000-01-01: FAKE_PURGE=did removes it first
# (Drive did the job); FAKE_PURGE=foreign leaves it and its `rmdir` fails too (an item another app made keeps
# the folder, unseen by rclone); FAKE_PURGE=stuck also refuses to delete our own file; FAKE_PURGE=blind
# fails every listing after the purge.
REAL=$(command -v rclone); FB=$T/fakebin; mkdir -p $FB
cat > $FB/rclone <<FAKE
#!/bin/zsh
if [[ "\$2" == */_old/2000-01-01 ]]; then
  if [ "\$1" = purge ]; then
    [ "\$FAKE_PURGE" = did ] && rm -rf "\$2"; touch $T/purged-once
    echo "googleapi: Error 403: appNotAuthorizedToChild" >&2; exit 1
  fi
  [ "\$1" = rmdir ] && [ "\$FAKE_PURGE" != did ] && { echo "googleapi: Error 403: appNotAuthorizedToChild" >&2; exit 1; }
  [ "\$1" = delete ] && [ "\$FAKE_PURGE" = stuck ] && { echo "googleapi: Error 403" >&2; exit 1; }
fi
[ "\$1" = lsf ] && [ "\$FAKE_PURGE" = blind ] && [ -e $T/purged-once ] && exit 1
exec $REAL "\$@"
FAKE
chmod +x $FB/rclone
LOGF=$T/Library/Logs/drive-backup/$(date +%Y-%m-%d).log
old_copy(){ rm -f $T/purged-once; rm -rf $T/dest/_old/2000-01-01; mkdir -p $T/dest/_old/2000-01-01/Work; touch $T/dest/_old/2000-01-01/Work/x; }
old_copy; out=$(FAKE_PURGE=did DRIVE_BACKUP_TEST_BIN=$FB zsh "$S" 2>&1); rc=$?
[ $rc -eq 0 ] || bad "purge error on a folder that is gone: exit $rc (want 0): $out"
[ -e $T/dest/_old/2000-01-01 ] && bad "old copy still there after the 'did' purge"
grep -q "NOTE purge of .*_old/2000-01-01 reported an error, but the folder is gone" $LOGF || bad "no NOTE line for the purge that erred but removed the folder"
old_copy; out=$(FAKE_PURGE=foreign DRIVE_BACKUP_TEST_BIN=$FB zsh "$S" 2>&1); rc=$?
[ $rc -eq 0 ] || bad "old copy kept only by another app's item failed the night: exit $rc (want 0): $out"
[ -e $T/dest/_old/2000-01-01/Work/x ] && bad "our own file in the refused old copy was not deleted"
print -r -- "$out" | grep -q "NOTE DRIVE_OLD_NOT_OURS: .*_old/2000-01-01" || bad "no named DRIVE_OLD_NOT_OURS note for the old copy left in place"
print -r -- "$out" | grep -q DRIVE_BACKUP_FAILED && bad "DRIVE_BACKUP_FAILED for an old copy that holds nothing of ours"
old_copy; out=$(FAKE_PURGE=stuck DRIVE_BACKUP_TEST_BIN=$FB zsh "$S" 2>&1); rc=$?
[ $rc -eq 2 ] || bad "our own file could not be deleted from the old copy: exit $rc (want 2)"
print -r -- "$out" | grep -q DRIVE_BACKUP_FAILED || bad "no DRIVE_BACKUP_FAILED when our own old file is still there"
old_copy; out=$(FAKE_PURGE=blind DRIVE_BACKUP_TEST_BIN=$FB zsh "$S" 2>&1); rc=$?
[ $rc -eq 2 ] || bad "purge error and a listing that cannot be read: exit $rc (want 2, never 'gone')"
rm -rf $T/dest/_old/2000-01-01
# A folder cleared off the Mac leaves as ONE move, not file by file (31 Dec 2026: 20,000+ cleared files
# used the whole hour). A second fake rclone records every move, and can make the Work sync run out of time.
MB=$T/movebin; mkdir -p $MB
cat > $MB/rclone <<FAKE
#!/bin/zsh
[ "\$1" = move ] && print -r -- "\$2" >> $T/moves.log
[ "\$SLOW_WORK" = 1 ] && [ "\$1" = sync ] && [[ "\$2" == */Work ]] && { sleep 25; exit 10; }
exec $REAL "\$@"
FAKE
chmod +x $MB/rclone
D=$(date +%Y-%m-%d)
mkdir -p $T/Work/gone/sub $T/Work/gone-b $T/Work/stays "$T/Work/gone too"; touch $T/Work/gone/a $T/Work/gone/sub/f $T/Work/gone-b/g $T/Work/stays/s "$T/Work/gone too/h"
zsh "$S" >/dev/null 2>&1
rm -rf $T/Work/gone $T/Work/gone-b "$T/Work/gone too"; : > $T/moves.log
out=$(DRIVE_BACKUP_TEST_BIN=$MB zsh "$S" 2>&1); rc=$?
[ $rc -eq 0 ] || bad "run after folders were cleared: exit $rc"
got=$(sed "s|^$T/dest/||" $T/moves.log | LC_ALL=C sort | tr '\n' ',')
[ "$got" = "Work/gone,Work/gone too,Work/gone-b," ] || bad "cleared folders not moved whole (moves: $got)"
[ -f $T/dest/_old/$D/Work/gone/sub/f ] && [ -f $T/dest/_old/$D/Work/gone-b/g ] || bad "cleared folder not kept in _old"
[ -e $T/dest/Work/gone ] && bad "cleared folder still in the live copy"
[ -f $T/dest/Work/stays/s ] || bad "folder still on the Mac was moved"
print -r -- "$out" | grep -q "NOTE 3 folder(s) gone from .*/Work moved to _old" || bad "no note of the folders moved"
# a folder that cannot be read is unknown, never gone: Drive keeps it where it is
mkdir -p $T/Work/locked/inner; touch $T/Work/locked/inner/k
zsh "$S" >/dev/null 2>&1; [ -f $T/dest/Work/locked/inner/k ] || bad "locked folder not backed up before the lock"
chmod 000 $T/Work/locked; : > $T/moves.log
DRIVE_BACKUP_TEST_BIN=$MB zsh "$S" >/dev/null 2>&1; rc=$?
chmod 755 $T/Work/locked
[ -f $T/dest/Work/locked/inner/k ] || bad "a folder that could not be read was taken for cleared"
[ $rc -ne 0 ] || bad "a folder that could not be read ended as a good backup"
rm -rf $T/Work/locked
# Work goes last: when it runs out of time the small folders are already up, and the night is not OK
mkdir -p $T/.claude/skills; touch $T/.claude/skills/late.md
out=$(SLOW_WORK=1 DRIVE_BACKUP_MAX_SECS=80 DRIVE_BACKUP_TEST_BIN=$MB zsh "$S" 2>&1); rc=$?
[ -f $T/dest/claude/skills/late.md ] || bad "a slow Work cost the skills backup"
[ $rc -eq 3 ] || bad "slow Work: exit $rc (want 3)"
print -r -- "$out" | grep -q "DRIVE_BACKUP_TOO_SLOW.*at Work" || bad "slow Work not named"
rm -rf "$T"; [ $ok -eq 0 ] && echo "test-drive-backup-guards: ok"; exit $ok

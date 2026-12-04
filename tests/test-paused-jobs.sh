#!/bin/bash
# The one paused list makes a pause real (her order 4 Dec 2026). A fake launchd that, like the real
# one at login, loads EVERY file in LaunchAgents on a "reboot". Proves:
#   1. apply-pauses unloads held jobs and moves their files out; after a simulated reboot they stay off
#      and every other job is back;
#   2. an installer writing a held job's file again (boss-os runtime-sync) gets it moved back out by
#      launchd-reload, never loaded, so the next reboot still cannot load it;
#   3. mac-window never runs a held job (the command is not executed) and drops what catch-up owed it;
#   4. resume-paused brings a dated job back on its date, takes its line off, and leaves manual and
#      retired jobs alone; nothing due is a quiet exit 0;
#   5. a list that cannot be read is refused everywhere (not loaded, not run), never "not paused".
set -u
HERE="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
export LAUNCH_AGENTS_DIR="$T/LaunchAgents" LAUNCHD_RELOAD_STATE="$T/state" LAUNCHCTL="$T/launchctl" \
  PAUSED_JOBS_FILE="$T/paused-jobs.tsv" PAUSED_JOBS_LOG="$T/paused.log" PAUSED_JOBS_TODAY=2026-12-04 \
  PBS_FILL_FILE="$T/nofill" MAC_WINDOW_STATE="$T/mw" MAC_WINDOW_NOW=12:00 MAC_WINDOW_AGENTS="$T/LaunchAgents"
mkdir -p "$T/LaunchAgents/paused-2026-12-04" "$T/ld/loaded"
cat > "$T/launchctl" <<FAKE
#!/bin/bash
L="$T/ld"
case "\$1" in
  print) [ -f "\$L/loaded/\${2##*/}" ] ;;
  print-disabled) echo 'disabled services = {'; echo '}' ;;
  list) for f in "\$L"/loaded/*; do [ -f "\$f" ] && echo "- 0 \$(basename "\$f")"; done; true ;;
  bootout) rm -f "\$L/loaded/\${2##*/}" ;;
  bootstrap) cp "\$3" "\$L/loaded/\$(basename "\$3" .plist)" ;;
  enable|disable|kickstart) echo "\$*" >> "$T/calls.log" ;;
esac
FAKE
chmod +x "$T/launchctl"
reboot() { rm -f "$T"/ld/loaded/*; for f in "$T"/LaunchAgents/*.plist; do [ -f "$f" ] && cp "$f" "$T/ld/loaded/$(basename "$f" .plist)"; done; }
loaded() { [ -f "$T/ld/loaded/$1" ]; }
mk() { printf '<?xml version="1.0"?><plist version="1.0"><dict><key>Label</key><string>%s</string></dict></plist>\n' "$1" > "$2"; }
pass=0; fail=0
ok() { pass=$((pass+1)); }
no() { fail=$((fail+1)); echo "FAIL: $*"; }

printf 'com.t.dated\t2026-12-11\ther 28 Nov pause\ncom.t.manual\tmanual\tbrokerage\ncom.t.gone\tretired\tone-shot ran\ncom.t.oldfolder\tmanual\tHWK\n# a comment\n' > "$PAUSED_JOBS_FILE"
for l in com.t.dated com.t.manual com.t.gone com.t.keep; do mk "$l" "$T/LaunchAgents/$l.plist"; done
mk com.t.oldfolder "$T/LaunchAgents/paused-2026-12-04/com.t.oldfolder.plist"
reboot   # all four top-level jobs loaded, like the 4 Dec 12:29 reboot

# 1. apply-pauses, then a reboot
out="$("$HERE/apply-pauses")"; rc=$?
[ $rc -eq 0 ] && ok || no "apply-pauses exit $rc: $out"
grep -q 'OUTPUT apply-pauses: 4 held' <<<"$out" && ok || no "apply-pauses summary: $out"
reboot
for l in com.t.dated com.t.manual com.t.gone com.t.oldfolder; do loaded "$l" && no "$l loaded after reboot" || ok; done
loaded com.t.keep && ok || no "com.t.keep (not paused) lost after reboot"
grep -q "^.* PAUSES_REAL applied: 4 held" "$PAUSED_JOBS_LOG" && ok || no "no PAUSES_REAL log line"
[ -f "$T/LaunchAgents.paused/com.t.dated.plist" ] && ok || no "dated file not in LaunchAgents.paused"
[ -f "$T/LaunchAgents.retired/com.t.gone.plist" ] && ok || no "retired file not in LaunchAgents.retired"
[ -f "$T/LaunchAgents.paused/com.t.oldfolder.plist" ] && ok || no "old pause folder file not moved to the one place"
"$HERE/apply-pauses" >/dev/null && ok || no "apply-pauses not idempotent"

# 2. an installer writes a held job's file again, then reboot
mk com.t.manual "$T/LaunchAgents/com.t.manual.plist"
out="$("$HERE/launchd-reload" "$T/LaunchAgents/com.t.manual.plist")"
grep -q 'HELD_PAUSED com.t.manual' <<<"$out" && ok || no "launchd-reload loaded or kept a held job: $out"
[ -f "$T/LaunchAgents/com.t.manual.plist" ] && no "held file left in LaunchAgents" || ok
reboot; loaded com.t.manual && no "reinstalled held job loaded after reboot" || ok
mk com.t.keep "$T/LaunchAgents/com.t.keep.plist"
"$HERE/launchd-reload" "$T/LaunchAgents/com.t.keep.plist" | grep -qE 'RELOADED|UNCHANGED|LOADED' && ok || no "launchd-reload broke an unpaused job"

# 3. mac-window never runs a held job; catch-up drops what it owed
rm -f "$T/ran"
out="$("$HERE/mac-window" run LIGHT com.t.manual -- /bin/bash -c "touch $T/ran")"; rc=$?
[ ! -e "$T/ran" ] && ok || no "mac-window ran a held job"
[ $rc -eq 0 ] && grep -q 'SKIPPED \[PAUSED\] com.t.manual' <<<"$out" && ok || no "mac-window held line/exit: $rc $out"
"$HERE/mac-window" run LIGHT com.t.keep -- /bin/bash -c "touch $T/ran" >/dev/null
[ -e "$T/ran" ] && ok || no "mac-window refused an unpaused job"
mkdir -p "$T/mw/pending"; echo '{"class":"LIGHT"}' > "$T/mw/pending/com.t.dated"
out="$("$HERE/mac-window" catch-up)"
[ ! -e "$T/mw/pending/com.t.dated" ] && grep -q 'PENDING_PAUSED com.t.dated' <<<"$out" && ok || no "catch-up woke or kept a held job: $out"

# 4. resume-paused: quiet day, then the date comes
out="$("$HERE/resume-paused")"; rc=$?
[ $rc -eq 0 ] && grep -q '0 jobs due' <<<"$out" && ok || no "quiet day not exit 0: $rc $out"
out="$(PAUSED_JOBS_TODAY=2026-12-11 "$HERE/resume-paused")"; rc=$?
[ $rc -eq 0 ] && loaded com.t.dated && [ -f "$T/LaunchAgents/com.t.dated.plist" ] && ok || no "dated job not back on its date: $rc $out"
grep -q '^com.t.dated' "$PAUSED_JOBS_FILE" && no "resumed line still on the list" || ok
grep -qE '^com.t.manual	' "$PAUSED_JOBS_FILE" && ! loaded com.t.manual && ! loaded com.t.gone && ok || no "resume touched a manual or retired job"
reboot; loaded com.t.dated && ok || no "resumed job did not survive a reboot"
printf 'com.t.lost\t2026-12-01\tx\n' >> "$PAUSED_JOBS_FILE"
out="$("$HERE/resume-paused")"; rc=$?
[ $rc -eq 1 ] && grep -q 'RESUME_NO_FILE' <<<"$out" && ok || no "a due job with no file passed: $rc $out"

# 5. unreadable / malformed list is refused, never read as "nothing paused"
printf 'com.t.keep\tsoon\tbad date\n' > "$PAUSED_JOBS_FILE"
"$HERE/paused-jobs" held com.t.keep 2>/dev/null; [ $? -eq 3 ] && ok || no "malformed list not exit 3"
rm -f "$T/ran"
out="$("$HERE/mac-window" run LIGHT com.t.keep -- /bin/bash -c "touch $T/ran")"; rc=$?
[ ! -e "$T/ran" ] && [ $rc -ne 0 ] && grep -q PAUSED_LIST_UNREADABLE <<<"$out" && ok || no "mac-window ran with an unreadable list: $rc $out"
out="$("$HERE/launchd-reload" "$T/LaunchAgents/com.t.keep.plist")"
grep -q PAUSED_LIST_UNREADABLE <<<"$out" && ok || no "launchd-reload loaded with an unreadable list: $out"
"$HERE/apply-pauses" >/dev/null 2>&1 && no "apply-pauses exit 0 on an unreadable list" || ok

echo "test-paused-jobs: $pass passed, $fail failed"
[ $fail -eq 0 ]

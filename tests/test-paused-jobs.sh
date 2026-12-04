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
#   5. a list that cannot be read is refused everywhere (not loaded, not run), never "not paused";
#   6. post-land-check is never paused: a line naming it is refused, and neither a bad line nor an
#      unreadable list stops it; a bad line refuses only the job it names;
#   7. apply-pauses loads the daily resumer first and never says PAUSES_REAL without it, keeping the old
#      one-time resumer and the dated jobs' files until it is loaded;
#   8. a held job caught mid-run is not killed, and is unloaded by the first launchd-reload after it ends.
set -u
HERE="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
export LAUNCH_AGENTS_DIR="$T/LaunchAgents" LAUNCHD_RELOAD_STATE="$T/state" LAUNCHCTL="$T/launchctl" \
  PAUSED_JOBS_FILE="$T/paused-jobs.tsv" PAUSED_JOBS_LOG="$T/paused.log" PAUSED_JOBS_TODAY=2026-12-04 \
  INSTALL_LAUNCHD="$T/install" PBS_FILL_FILE="$T/nofill" MAC_WINDOW_STATE="$T/mw" MAC_WINDOW_NOW=12:00 MAC_WINDOW_AGENTS="$T/LaunchAgents"
mkdir -p "$T/LaunchAgents/paused-2026-12-04" "$T/ld/loaded"
cat > "$T/launchctl" <<FAKE
#!/bin/bash
L="$T/ld"
case "\$1" in
  print) [ -f "\$L/loaded/\${2##*/}" ] ;;
  print-disabled) echo 'disabled services = {'; echo '}' ;;
  list) for f in "\$L"/loaded/*; do [ -f "\$f" ] || continue; b="\$(basename "\$f")"; [ -e "\$L/running/\$b" ] && echo "123 0 \$b" || echo "- 0 \$b"; done; true ;;
  bootout) rm -f "\$L/loaded/\${2##*/}" ;;
  bootstrap) cp "\$3" "\$L/loaded/\$(basename "\$3" .plist)" ;;
  enable|disable|kickstart) echo "\$*" >> "$T/calls.log" ;;
esac
FAKE
chmod +x "$T/launchctl"
# The resumer's installer is a fake that installs into the scratch LaunchAgents only (never the real one).
printf '#!/bin/bash\nmk() { printf "<plist><dict><key>Label</key><string>%%s</string></dict></plist>\\n" "$1" > "$2"; }\nfor l; do mk "$l" "%s/LaunchAgents/$l.plist"; cp "%s/LaunchAgents/$l.plist" "%s/ld/loaded/$l"; done\n' "$T" "$T" "$T" > "$T/install"
chmod +x "$T/install"
[ "$INSTALL_LAUNCHD" = "$T/install" ] && [ "$LAUNCH_AGENTS_DIR" = "$T/LaunchAgents" ] || { echo "FAIL: test overrides not applied; refusing to run against the real Mac"; exit 1; }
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
grep -q 'OUTPUT apply-pauses: 4 held.*com.seq.resume-paused loaded' <<<"$out" && ok || no "apply-pauses summary: $out"
loaded com.seq.resume-paused && ok || no "apply-pauses did not load the daily resumer"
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

# 6. post-land-check is never paused
PLC=com.seq.post-land-check
mk $PLC "$T/LaunchAgents/$PLC.plist"; mk com.t.noelle "$T/LaunchAgents/com.t.noelle.plist"
printf 'com.t.noelle manual Noelle off\ncom.t.manual\tmanual\tbrokerage\n' > "$PAUSED_JOBS_FILE"   # line 1: spaces, not TABs
"$HERE/paused-jobs" held $PLC 2>/dev/null; [ $? -eq 1 ] && ok || no "a bad line made post-land-check unknown"
"$HERE/paused-jobs" held com.t.keep 2>/dev/null; [ $? -eq 1 ] && ok || no "a bad line about another job stopped com.t.keep"
"$HERE/paused-jobs" held com.t.noelle 2>/dev/null; [ $? -eq 3 ] && ok || no "the job a bad line names was read as not paused"
"$HERE/paused-jobs" held com.t.manual 2>/dev/null; [ $? -eq 0 ] && ok || no "a bad line dropped the good lines after it"
"$HERE/paused-jobs" list 2>&1 | grep -q 'WARN \[PAUSED_LIST_BAD_LINE\].*line 1' && ok || no "bad line skipped without a warning"
for l in $PLC com.t.keep; do
  rm -f "$T/ran"; out="$("$HERE/mac-window" run LIGHT $l -- /bin/bash -c "touch $T/ran")"; rc=$?
  [ -e "$T/ran" ] && [ $rc -eq 0 ] && ok || no "mac-window did not run $l beside a bad line: $rc $out"
done
grep -q 'PAUSED_LIST_BAD_LINE' <<<"$out" && ok || no "mac-window ran without saying the list has a bad line: $out"
out="$("$HERE/launchd-reload" "$T/LaunchAgents/$PLC.plist")"; rc=$?
[ $rc -eq 0 ] && loaded $PLC && ok || no "launchd-reload refused post-land-check beside a bad line: $rc $out"
out="$("$HERE/apply-pauses")"; rc=$?
[ $rc -eq 1 ] && grep -q 'com.t.noelle(bad-line)' <<<"$out" && ! loaded com.t.manual && ok || no "apply-pauses with a bad line: $rc $out"
printf '%s\tmanual\tpaused by mistake\n' $PLC > "$PAUSED_JOBS_FILE"
"$HERE/paused-jobs" held $PLC 2>/dev/null; [ $? -eq 1 ] && ok || no "a line naming post-land-check paused it"
"$HERE/paused-jobs" list 2>&1 >/dev/null | grep -q "NAMED STOP \[NEVER_PAUSE\].*$PLC" && ok || no "a line naming post-land-check was not refused"
out="$("$HERE/apply-pauses")"; rc=$?
[ $rc -eq 1 ] && grep -q "$PLC(never-paused" <<<"$out" && loaded $PLC && [ -f "$T/LaunchAgents/$PLC.plist" ] && ok || no "apply-pauses paused post-land-check or passed: $rc $out"
chmod 000 "$PAUSED_JOBS_FILE"
"$HERE/paused-jobs" held $PLC 2>/dev/null; [ $? -eq 1 ] && ok || no "an unreadable list stopped post-land-check"
rm -f "$T/ran"; "$HERE/mac-window" run LIGHT $PLC -- /bin/bash -c "touch $T/ran" >/dev/null; [ -e "$T/ran" ] && ok || no "mac-window did not run post-land-check with an unreadable list"
chmod 644 "$PAUSED_JOBS_FILE"

# 7. no PAUSES_REAL without the daily resumer; until then dated jobs and the old resumer stay
"$LAUNCHCTL" bootout "gui/$(id -u)/com.seq.resume-paused"; rm -f "$T/LaunchAgents/com.seq.resume-paused.plist"
for l in com.t.dated2 com.seq.resume-2026-12-11 com.t.manual; do mk $l "$T/LaunchAgents/$l.plist"; done; reboot
printf 'com.t.dated2\t2026-12-11\t28 Nov\ncom.seq.resume-2026-12-11\tretired\told\ncom.t.manual\tmanual\tbrokerage\n' > "$PAUSED_JOBS_FILE"
: > "$PAUSED_JOBS_LOG"
out="$(INSTALL_LAUNCHD=/usr/bin/false "$HERE/apply-pauses")"; rc=$?
[ $rc -eq 1 ] && grep -q 'com.seq.resume-paused(not-loaded)' <<<"$out" && ok || no "apply-pauses passed with no resumer: $rc $out"
grep -q 'NOT_PAUSES_REAL' "$PAUSED_JOBS_LOG" && ! grep -q ' PAUSES_REAL' "$PAUSED_JOBS_LOG" && ok || no "PAUSES_REAL logged with no resumer"
loaded com.seq.resume-2026-12-11 && [ -f "$T/LaunchAgents/com.t.dated2.plist" ] && ok || no "old resumer or a dated file removed with no new resumer"
! loaded com.t.manual && ok || no "manual hold not applied while the resumer was down"
out="$("$HERE/apply-pauses")"; rc=$?
[ $rc -eq 0 ] && loaded com.seq.resume-paused && ! loaded com.seq.resume-2026-12-11 && ! loaded com.t.dated2 && ok || no "apply-pauses with the resumer installable: $rc $out"

# 8. a held job caught mid-run: not killed now, unloaded by the next launchd-reload once it ends
mk com.t.busy "$T/LaunchAgents/com.t.busy.plist"; reboot; mkdir -p "$T/ld/running"; : > "$T/ld/running/com.t.busy"
printf 'com.t.busy\tmanual\tpaused mid-run\n' > "$PAUSED_JOBS_FILE"
out="$("$HERE/launchd-reload" "$T/LaunchAgents/com.t.busy.plist")"
loaded com.t.busy && grep -q 'after its current run ends' <<<"$out" && ok || no "a running held job was killed or not marked: $out"
"$HERE/launchd-reload" --pending >/dev/null; loaded com.t.busy && ok || no "unloaded while still running"
rm -f "$T/ld/running/com.t.busy"
out="$("$HERE/launchd-reload" --pending)"
! loaded com.t.busy && grep -q 'HELD_UNLOADED com.t.busy' <<<"$out" && ok || no "held job stayed loaded after its run ended: $out"

echo "test-paused-jobs: $pass passed, $fail failed"
[ $fail -eq 0 ]

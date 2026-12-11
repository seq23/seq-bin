#!/bin/bash
# pause-job (11 Dec 2026, her ask: agents pause a job on her command). A fake launchd (the same shape as
# tests/test-paused-jobs.sh) and a stand-in for the vault + duty-pause.mjs call. Proves:
#   1. a Mac job: one line on the list, unloaded, its file out of LaunchAgents; a second pause replaces the line;
#   2. refused with nothing written: an unknown job, a never-paused job, a retired job, a date not ahead, no why;
#   3. a job that will not unload is PAUSE_NOT_REAL (exit 1), never "paused";
#   4. a duty: the list line and Boss OS agree; a refused or unreachable Boss OS puts the list back byte for byte;
#   5. --resume: a Mac job is loaded again and off the list; a duty is resumed in Boss OS and off the list;
#   6. resume-paused (06:40 daily) brings a dated duty back through pause-job, and names one it could not.
set -u
HERE="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
export LAUNCH_AGENTS_DIR="$T/LaunchAgents" LAUNCHD_RELOAD_STATE="$T/state" LAUNCHCTL="$T/launchctl" \
  PAUSED_JOBS_FILE="$T/paused-jobs.tsv" PAUSED_JOBS_LOG="$T/paused.log" PAUSED_JOBS_TODAY=2026-12-11 \
  INSTALL_LAUNCHD="$T/install" OLD_RESUMER_INPUT="$T/old-input.txt" PAUSED_ARCHIVE_DIR="$T/archive" \
  PAUSE_JOB_DUTY="$T/duty" PAUSE_JOB_VAULT_REPO="$T/no-vault"
mkdir -p "$T/LaunchAgents" "$T/ld/loaded"
cat > "$T/launchctl" <<FAKE
#!/bin/bash
L="$T/ld"
case "\$1" in
  print) [ -f "\$L/loaded/\${2##*/}" ] ;;
  print-disabled) echo 'disabled services = {'; echo '}' ;;
  list) for f in "\$L"/loaded/*; do [ -f "\$f" ] && echo "- 0 \$(basename "\$f")"; done; true ;;
  bootout) [ -e "\$L/stuck/\${2##*/}" ] && exit 5; rm -f "\$L/loaded/\${2##*/}" ;;
  bootstrap) cp "\$3" "\$L/loaded/\$(basename "\$3" .plist)" ;;
  enable|disable|kickstart) echo "\$*" >> "$T/calls.log" ;;
esac
FAKE
chmod +x "$T/launchctl"
printf '#!/bin/bash\nmk() { printf "<plist><dict><key>Label</key><string>%%s</string></dict></plist>\\n" "$1" > "$2"; }\nfor l; do mk "$l" "%s/LaunchAgents/$l.plist"; cp "%s/LaunchAgents/$l.plist" "%s/ld/loaded/$l"; done\n' "$T" "$T" "$T" > "$T/install"
chmod +x "$T/install"
# The duty stand-in: records each call; DUTY_MODE=ok|refused answers like duty-pause.mjs.
cat > "$T/duty" <<DUTY
#!/bin/bash
echo "\$1 \$2" >> "$T/duty-calls.log"
case "\${DUTY_MODE:-ok}" in
  ok) echo "OUTPUT duty-pause \$1 \$([ "\$2" = pause ] && echo paused || echo running) (read back from Boss OS): stand-in"; exit 0 ;;
  *) echo "NAMED STOP [BOSS_UNREACHABLE] Boss OS could not be reached (ECONNREFUSED); \$1 was not changed"; exit 1 ;;
esac
DUTY
chmod +x "$T/duty"
[ "$LAUNCH_AGENTS_DIR" = "$T/LaunchAgents" ] && [ "$PAUSED_JOBS_FILE" = "$T/paused-jobs.tsv" ] && [ "$PAUSE_JOB_DUTY" = "$T/duty" ] ||
  { echo "FAIL: test overrides not applied; refusing to run against the real Mac"; exit 1; }
mk() { printf '<?xml version="1.0"?><plist version="1.0"><dict><key>Label</key><string>%s</string></dict></plist>\n' "$1" > "$T/LaunchAgents/$1.plist"; cp "$T/LaunchAgents/$1.plist" "$T/ld/loaded/$1"; }
loaded() { [ -f "$T/ld/loaded/$1" ]; }
lines() { grep -c "^$1"$'\t' "$PAUSED_JOBS_FILE" 2>/dev/null || true; }
PJ="$HERE/pause-job"
pass=0; fail=0
check() { local w="$1"; shift; if "$@" >/dev/null 2>&1; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $w"; fi; }

mk com.seq.ci-sweep; mk com.seq.post-land-check; mk com.seq.resume-paused
printf '# the one list\ncom.seq.gone\tretired\tone-shot ran\n' > "$PAUSED_JOBS_FILE"

echo "=== 1. a Mac job: on the list, unloaded, its file out of LaunchAgents ==="
out="$("$PJ" com.seq.ci-sweep 2026-12-20 "her words: pause the sweep")"; rc=$?
check "exit 0 and an OUTPUT line (rc=$rc: $out)" eval '[ $rc -eq 0 ] && grep -q "^OUTPUT pause-job: com.seq.ci-sweep paused until 2026-12-20" <<<"$out"'
check "one line: label, date, her words, TAB separated" grep -qx $'com.seq.ci-sweep\t2026-12-20\ther words: pause the sweep' "$PAUSED_JOBS_FILE"
check "…not loaded, and its file moved to LaunchAgents.paused" eval '! loaded com.seq.ci-sweep && [ ! -f "$T/LaunchAgents/com.seq.ci-sweep.plist" ] && [ -f "$T/LaunchAgents.paused/com.seq.ci-sweep.plist" ]'
check "…the comment and the retired line are kept" eval 'grep -q "^# the one list" "$PAUSED_JOBS_FILE" && grep -q "^com.seq.gone" "$PAUSED_JOBS_FILE"'
out="$("$PJ" com.seq.ci-sweep manual "until I say")"; rc=$?
check "a second pause of the same job replaces its line, never a second one (rc=$rc)" eval '[ $rc -eq 0 ] && [ "$(lines com.seq.ci-sweep)" = 1 ] && grep -qx $'"'"'com.seq.ci-sweep\tmanual\tuntil I say'"'"' "$PAUSED_JOBS_FILE"'
check "…a TAB or newline in the why never breaks the list" eval '"$PJ" com.seq.ci-sweep manual "$(printf "a\tb\nc")" >/dev/null && grep -qx $'"'"'com.seq.ci-sweep\tmanual\ta b c'"'"' "$PAUSED_JOBS_FILE"'

echo "=== 2. refused, nothing written ==="
cp "$PAUSED_JOBS_FILE" "$T/before"
same() { cmp -s "$T/before" "$PAUSED_JOBS_FILE"; }
out="$("$PJ" com.seq.no-such-job manual "x y z")"; rc=$?
check "an unknown job: exit 2 JOB_UNKNOWN, list unchanged (rc=$rc)" eval '[ $rc -eq 2 ] && grep -q "JOB_UNKNOWN" <<<"$out" && same'
out="$("$PJ" com.seq.post-land-check manual "x y z")"; rc=$?
check "post-land-check is never paused: exit 2 NEVER_PAUSE, still loaded (rc=$rc)" eval '[ $rc -eq 2 ] && grep -q "NEVER_PAUSE" <<<"$out" && loaded com.seq.post-land-check && same'
out="$("$PJ" com.seq.resume-paused 2026-12-30 "x y z")"; rc=$?
check "resume-paused is never paused either (rc=$rc)" eval '[ $rc -eq 2 ] && loaded com.seq.resume-paused && same'
mkdir -p "$T/LaunchAgents.retired"; printf 'x' > "$T/LaunchAgents.retired/com.seq.gone.plist"; mk com.seq.gone; rm -f "$T/ld/loaded/com.seq.gone"
out="$("$PJ" com.seq.gone 2026-12-20 "bring it back")"; rc=$?
check "a retired job's line is never changed (rc=$rc)" eval '[ $rc -eq 2 ] && grep -q JOB_RETIRED <<<"$out" && same'
rm -f "$T/LaunchAgents/com.seq.gone.plist"
for d in 2026-12-11 2026-12-01 2026-02-30 tomorrow; do
  out="$("$PJ" com.seq.ci-sweep "$d" "x y z")"; rc=$?
  check "until '$d' (today is 2026-12-11) is refused: exit 2 PAUSE_BAD_DATE (rc=$rc)" eval '[ $rc -eq 2 ] && grep -q PAUSE_BAD_DATE <<<"$out" && same'
done
out="$("$PJ" com.seq.ci-sweep manual " ")"; rc=$?
check "no why: exit 2 PAUSE_NO_WHY (rc=$rc)" eval '[ $rc -eq 2 ] && grep -q PAUSE_NO_WHY <<<"$out" && same'
out="$("$PJ" com.seq.ci-sweep manual)"; rc=$?
check "a missing argument is usage, exit 2 (rc=$rc)" eval '[ $rc -eq 2 ] && same'

echo "=== 3. a job that will not unload is never called paused ==="
mk com.seq.stuck; mkdir -p "$T/ld/stuck"; : > "$T/ld/stuck/com.seq.stuck"
out="$("$PJ" com.seq.stuck manual "her words")"; rc=$?
check "exit 1 NAMED STOP [PAUSE_NOT_REAL] (rc=$rc)" eval '[ $rc -eq 1 ] && grep -q "PAUSE_NOT_REAL\] com.seq.stuck" <<<"$out" && ! grep -q "^OUTPUT" <<<"$out"'
rm -f "$T/ld/stuck/com.seq.stuck"

echo "=== 4. a Boss OS duty ==="
cp "$PAUSED_JOBS_FILE" "$T/before"; rm -f "$T/duty-calls.log"
out="$("$PJ" duty_kdp_publish 2026-12-18 "her words: pause KDP")"; rc=$?
check "paused in Boss OS (the stand-in was asked to pause) and on the list (rc=$rc)" eval '[ $rc -eq 0 ] && grep -qx "duty_kdp_publish pause" "$T/duty-calls.log" && grep -qx $'"'"'duty_kdp_publish\t2026-12-18\ther words: pause KDP'"'"' "$PAUSED_JOBS_FILE"'
check "…its OUTPUT says the read-back held" grep -q '^OUTPUT pause-job: duty_kdp_publish paused until 2026-12-18 (Boss OS read back' <<<"$out"
cp "$PAUSED_JOBS_FILE" "$T/before"
out="$(DUTY_MODE=down "$PJ" duty_inbox_tidy manual "her words")"; rc=$?
check "Boss OS down: exit 1, its stop passed on, never paused (rc=$rc)" eval '[ $rc -eq 1 ] && grep -q "BOSS_UNREACHABLE" <<<"$out" && grep -q "PAUSE_NOT_REAL\] duty_inbox_tidy" <<<"$out" && ! grep -q "^OUTPUT" <<<"$out"'
check "…and the list is put back byte for byte" same
rm -f "$T/p2"; PAUSED_JOBS_FILE="$T/p2" DUTY_MODE=down "$PJ" duty_inbox_tidy manual "her words" >/dev/null
check "…a list that did not exist before is not left behind" [ ! -e "$T/p2" ]
check "a duty id must read duty_<letters, digits, _>" eval '"$PJ" "duty_x;rm" manual "x y z" >/dev/null; [ $? -eq 2 ]'

echo "=== 5. --resume ==="
rm -f "$T/duty-calls.log"
out="$("$PJ" --resume duty_kdp_publish)"; rc=$?
check "a duty: resumed in Boss OS and its line taken off (rc=$rc)" eval '[ $rc -eq 0 ] && grep -qx "duty_kdp_publish resume" "$T/duty-calls.log" && [ "$(lines duty_kdp_publish)" = 0 ]'
check "…the other lines are kept" eval 'grep -q "^com.seq.ci-sweep" "$PAUSED_JOBS_FILE" && grep -q "^com.seq.gone" "$PAUSED_JOBS_FILE"'
"$PJ" duty_kdp_publish manual "again" >/dev/null
out="$(DUTY_MODE=down "$PJ" --resume duty_kdp_publish)"; rc=$?
check "a duty Boss OS could not resume keeps its line, exit 1 (rc=$rc)" eval '[ $rc -eq 1 ] && [ "$(lines duty_kdp_publish)" = 1 ]'
export LAUNCHD_RELOAD="$HERE/launchd-reload"
out="$("$PJ" --resume com.seq.ci-sweep)"; rc=$?
check "a Mac job: loaded again, its file back, off the list (rc=$rc: $(tail -1 <<<"$out"))" eval '[ $rc -eq 0 ] && loaded com.seq.ci-sweep && [ -f "$T/LaunchAgents/com.seq.ci-sweep.plist" ] && [ "$(lines com.seq.ci-sweep)" = 0 ]'
out="$("$PJ" --resume com.seq.gone)"; rc=$?
check "a retired job is not brought back here (rc=$rc)" eval '[ $rc -eq 2 ] && grep -q JOB_RETIRED <<<"$out"'

echo "=== 6. resume-paused brings a dated duty back on its day ==="
printf 'duty_kdp_publish\t2026-12-12\ther words\nduty_inbox_tidy\t2026-12-12\ther words\nduty_later\t2026-12-30\ther words\n' > "$PAUSED_JOBS_FILE"
rm -f "$T/duty-calls.log"
out="$(PAUSED_JOBS_TODAY=2026-12-12 "$HERE/resume-paused")"; rc=$?
check "both due duties resumed through pause-job, the later one untouched (rc=$rc)" eval '[ $rc -eq 0 ] && grep -qx "duty_kdp_publish resume" "$T/duty-calls.log" && grep -qx "duty_inbox_tidy resume" "$T/duty-calls.log" && ! grep -q duty_later "$T/duty-calls.log"'
check "…their lines are off; the later one stays" eval '[ "$(lines duty_kdp_publish)$(lines duty_inbox_tidy)$(lines duty_later)" = 001 ]'
printf 'duty_kdp_publish\t2026-12-12\ther words\n' > "$PAUSED_JOBS_FILE"
out="$(PAUSED_JOBS_TODAY=2026-12-12 DUTY_MODE=down "$HERE/resume-paused")"; rc=$?
check "Boss OS down on the day: exit 1 NAMED STOP [RESUME_DUTY_FAILED], the line kept for tomorrow (rc=$rc)" eval '[ $rc -eq 1 ] && grep -q "RESUME_DUTY_FAILED\] duty_kdp_publish: NAMED STOP \[BOSS_UNREACHABLE\]" <<<"$out" && [ "$(lines duty_kdp_publish)" = 1 ]'

echo "test-pause-job: $pass passed, $fail failed"
[ $fail -eq 0 ]

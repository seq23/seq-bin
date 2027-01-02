#!/bin/bash
# mac-window (the Mac's day, her ruling 21 Nov 2026): each class at the boundary minutes, "wait instead
# of running" (woken outside -> one pending record -> catch-up starts it once when the window opens),
# the no-double-run case (the job's own slot is still to come in the open window), paused jobs never
# woken, the heavy-slot cap, and the 06:55 stop path (TERM, the job saves its place, exits clean).
# Everything runs against a temp state dir, fake LaunchAgents and a fake launchctl.
set -u
HERE="$(cd "$(dirname "$0")/.." && pwd)"
MW="$HERE/mac-window"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
export PAUSED_JOBS_FILE="$T/no-paused-list"   # never the Mac's real list (tests/test-paused-jobs.sh covers it)
export MAC_WINDOW_LOCAL_TZ=America/Chicago   # her Mac's zone; a CI runner is on UTC (the Eastern case overrides it)
export MAC_WINDOW_STATE="$T/state" MAC_WINDOW_AGENTS="$T/agents" LAUNCHCTL="$T/launchctl" PBS_FILL_FILE="$T/no-fill"
mkdir -p "$T/agents"
cat > "$T/launchctl" <<EOF
#!/bin/bash
echo "\$*" >> "$T/lctl.log"
[ "\$1" = print-disabled ] && { echo 'disabled services = {'; cat "$T/disabled" 2>/dev/null; echo '}'; }
exit 0
EOF
chmod +x "$T/launchctl"
fail=0; pass=0
ok() { pass=$((pass+1)); }
no() { fail=$((fail+1)); echo "FAIL: $*"; }
# Wait for a state, never a fixed time: a slow runner passes any fixed sleep. Polls up to 10 s; rc 1 if never.
until_true() { local i=0; until "$@"; do [ $i -ge 100 ] && return 1; sleep 0.1; i=$((i + 1)); done; }
# A job that holds its slot until the test lets it go ($T/release-<name>), not for a fixed time.
held() { echo "until [ -e '$T/release-$1' ]; do sleep 0.1; done"; }
plist() {  # label hour minute
  cat > "$T/agents/$1.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>Label</key><string>$1</string><key>ProgramArguments</key><array><string>/usr/bin/true</string></array>
<key>StartCalendarInterval</key><dict><key>Hour</key><integer>$2</integer><key>Minute</key><integer>$3</integer></dict></dict></plist>
EOF
}

# 1. Boundaries: class time expected(0 inside / 1 outside)
while read -r cls at want; do
  MAC_WINDOW_NOW=$at "$MW" check "$cls" >/dev/null; got=$?
  [ "$got" = "$want" ] && ok || no "check $cls $at gave $got, want $want"
done <<'EOF'
HEAVY 06:30 0
HEAVY 06:31 1
HEAVY 06:59 1
HEAVY 07:00 1
HEAVY 09:59 1
HEAVY 10:00 1
HEAVY 21:59 1
HEAVY 22:00 0
MORNING 06:59 0
MORNING 07:00 1
MORNING 09:59 1
MORNING 10:00 0
MORNING 21:59 0
MORNING 22:00 0
LIGHT 06:59 1
LIGHT 07:00 1
LIGHT 09:59 1
LIGHT 10:00 0
LIGHT 21:59 0
LIGHT 22:00 1
ANY 06:59 0
ANY 07:00 1
ANY 09:59 1
ANY 10:00 0
ANY 21:59 0
ANY 22:00 0
EOF
"$MW" --self-test >/dev/null && ok || no "self-test"

# 1b. The watch on Scooter's mail runs at any hour (her words 14 Dec 2026); it leaves nothing pending.
for hhmm in 03:00 07:28 23:30; do MAC_WINDOW_NOW=$hhmm "$MW" run LIGHT com.seq.scooter-watch --no-wait -- touch "$T/tail-$hhmm" >/dev/null; [ -e "$T/tail-$hhmm" ] && ok || no "the tail did not run at $hhmm"; done
[ ! -e "$T/state/pending/com.seq.scooter-watch" ] && ok || no "the tail left a pending record"

# 1c. So does West Peek OS's own job claimer (her words 14 Dec 2026).
for hhmm in 02:00 08:30 22:30; do MAC_WINDOW_NOW=$hhmm "$MW" run LIGHT ventures.westpeek.os.local-jobs -- touch "$T/porter-$hhmm" >/dev/null; [ -e "$T/porter-$hhmm" ] && ok || no "West Peek OS jobs did not run at $hhmm"; done

# 1d. So does Simone (her words 27 Dec 2026: "take the rest hours away"), while any other ANY job still rests.
for hhmm in 03:00 07:10 09:50; do MAC_WINDOW_NOW=$hhmm "$MW" run ANY com.seq.boss-simone-commands -- touch "$T/simone-$hhmm" >/dev/null; [ -e "$T/simone-$hhmm" ] && ok || no "Simone did not run at $hhmm"; done
for hhmm in 03:00 07:05 09:50; do MAC_WINDOW_NOW=$hhmm "$MW" run ANY com.seq.boss-switch-report --no-wait -- touch "$T/switch-$hhmm" >/dev/null; [ -e "$T/switch-$hhmm" ] && ok || no "the On and off reporter did not run at $hhmm"; done
[ ! -e "$T/state/pending/com.seq.boss-simone-commands" ] && ok || no "Simone left a pending record"
# The repo-change lane lands finished work at any hour (1 Jan 2027), on the class its plist carries today and after.
for c in LIGHT ANY; do for hhmm in 03:00 07:10 09:30 23:40; do MAC_WINDOW_NOW=$hhmm "$MW" run $c com.seq.boss-repo-change -- touch "$T/rc-$c-$hhmm" >/dev/null; [ -e "$T/rc-$c-$hhmm" ] && ok || no "the repo-change lane did not run at $hhmm as $c"; done; done

# 2. Woken outside: never runs, one named line, one pending record (a second wake does not add one).
out=$(MAC_WINDOW_NOW=06:40 "$MW" run LIGHT com.seq.t-light -- touch "$T/ran-light")
[ ! -e "$T/ran-light" ] && ok || no "LIGHT ran at 06:40"
echo "$out" | grep -q "^.*OUTSIDE_WINDOW com.seq.t-light LIGHT " && grep -q '"class": "LIGHT"' "$T/state/pending/com.seq.t-light" && ok || no "named line and pending record: $out"
MAC_WINDOW_NOW=06:45 "$MW" run LIGHT com.seq.t-light -- touch "$T/ran-light" | grep -q "already pending" && ok || no "second wake"
[ "$(ls "$T/state/pending" | wc -l | tr -d ' ')" = 1 ] && ok || no "one pending record"
out=$(MAC_WINDOW_NOW=08:00 "$MW" run HEAVY com.seq.t-heavy -- touch "$T/ran-heavy")
[ ! -e "$T/ran-heavy" ] && ok || no "HEAVY ran at 08:00"
echo "$out" | grep -q "opens at 22:00" && ok || no "heavy waits for 22:00: $out"

# 3. Catch-up before the window opens: waits. At 10:00 (job's own slot was 07:15, past): started once.
plist com.seq.t-light 7 15
MAC_WINDOW_NOW=09:50 "$MW" catch-up | grep -q "PENDING_WAITS com.seq.t-light" && ok || no "catch-up waits before 10:00"
grep -q kickstart "$T/lctl.log" 2>/dev/null && no "kickstarted before the window" || ok
MAC_WINDOW_NOW=10:00 "$MW" catch-up | grep -q "CAUGHT_UP com.seq.t-light" && ok || no "catch-up at 10:00"
[ "$(grep -c "kickstart gui/$(id -u)/com.seq.t-light" "$T/lctl.log")" = 1 ] && ok || no "kickstarted once"
# the kickstarted run comes back through the guard, inside now: it runs and clears the record
MAC_WINDOW_NOW=10:01 "$MW" run LIGHT com.seq.t-light -- touch "$T/ran-light" | grep -q PENDING_CLEARED && ok || no "run clears pending"
[ -e "$T/ran-light" ] && ok || no "LIGHT ran at 10:01"
[ ! -e "$T/state/pending/com.seq.t-light" ] && ok || no "record gone"
MAC_WINDOW_NOW=10:30 "$MW" catch-up >/dev/null
[ "$(grep -c "kickstart gui/$(id -u)/com.seq.t-light" "$T/lctl.log")" = 1 ] && ok || no "ran once only (second catch-up started it again)"

# 4. NO DOUBLE RUN: the heavy job's own 23:00 slot comes inside the window open at 22:00 -> left to it.
plist com.seq.t-heavy 23 0
MAC_WINDOW_NOW=22:00 "$MW" catch-up | grep -q "PENDING_LEFT com.seq.t-heavy" && ok || no "own slot left to run it"
grep -q "kickstart gui/$(id -u)/com.seq.t-heavy" "$T/lctl.log" && no "heavy double-started" || ok
MAC_WINDOW_NOW=23:00 MAC_WINDOW_STOP_IN=30 "$MW" run HEAVY com.seq.t-heavy -- touch "$T/ran-heavy" >/dev/null
[ -e "$T/ran-heavy" ] && [ ! -e "$T/state/pending/com.seq.t-heavy" ] && ok || no "own slot ran it and cleared the record"
# ...and a job whose own slot already passed today is started by the catch-up instead
plist com.seq.t-light2 10 5
MAC_WINDOW_NOW=06:50 "$MW" run LIGHT com.seq.t-light2 -- true >/dev/null
MAC_WINDOW_NOW=10:00 "$MW" catch-up | grep -q "PENDING_LEFT com.seq.t-light2" && ok || no "10:05 slot owns the run"
MAC_WINDOW_NOW=10:30 "$MW" catch-up | grep -q "CAUGHT_UP com.seq.t-light2" && ok || no "missed 10:05 (Mac booted late) -> caught up"

# 5. Paused jobs are never woken: a disabled label, a YouTube job while the PBS fill holds the channels.
MAC_WINDOW_NOW=08:00 "$MW" run LIGHT com.seq.t-paused -- true >/dev/null
echo '		"com.seq.t-paused" => disabled' > "$T/disabled"
MAC_WINDOW_NOW=10:00 "$MW" catch-up | grep -q "PENDING_PAUSED com.seq.t-paused: disabled" && ok || no "disabled not woken"
if grep "kickstart" "$T/lctl.log" | grep -q "com.seq.t-paused"; then no "kickstarted a disabled job"; else ok; fi
touch "$T/fill"; MAC_WINDOW_NOW=08:00 "$MW" run LIGHT com.howweknow.backfill -- true >/dev/null
PBS_FILL_FILE="$T/fill" MAC_WINDOW_NOW=10:30 "$MW" catch-up | grep -q "PENDING_PAUSED com.howweknow.backfill: YouTube" && ok || no "YouTube held"
if grep "kickstart" "$T/lctl.log" | grep -qE "t-paused|howweknow"; then no "a paused job was kickstarted"; else ok; fi
# launchd unreadable: catch-up fails closed (starts nothing, named stop, exit 1)
printf '#!/bin/bash\necho "$*" >> "%s/lctl.log"\n[ "$1" = print-disabled ] && exit 5\nexit 0\n' "$T" > "$T/launchctl-broken"; chmod +x "$T/launchctl-broken"
: > "$T/lctl.log"; rm -f "$T/disabled"
out=$(LAUNCHCTL="$T/launchctl-broken" MAC_WINDOW_NOW=10:30 "$MW" catch-up); rc=$?
echo "$out" | grep -q "DISABLED_UNREADABLE" && [ "$rc" = 1 ] && ! grep -q kickstart "$T/lctl.log" && ok || no "fails closed when launchd is unreadable: rc=$rc $out"
echo '		"com.seq.t-paused" => disabled' > "$T/disabled"
# a pending job that is running right now is not started a second time
cat > "$T/launchctl-running" <<EOF2
#!/bin/bash
echo "\$*" >> "$T/lctl.log"
[ "\$1" = print-disabled ] && { echo 'disabled services = {'; echo '}'; exit 0; }
[ "\$1" = list ] && [ "\$2" = com.seq.t-busy ] && { echo '{'; echo '	"PID" = 4242;'; echo '};'; exit 0; }
exit 0
EOF2
chmod +x "$T/launchctl-running"
MAC_WINDOW_NOW=08:00 "$MW" run LIGHT com.seq.t-busy -- true >/dev/null
LAUNCHCTL="$T/launchctl-running" MAC_WINDOW_NOW=10:30 "$MW" catch-up | grep -q "PENDING_RUNNING com.seq.t-busy" && ! grep "kickstart" "$T/lctl.log" | grep -q t-busy && ok || no "running pending job started twice"
rm -f "$T/state/pending/com.seq.t-busy"
# an Eastern Mac: the plist says 07:20 local = 06:20 Central, so a 06:00 CT catch-up leaves it to its own slot
plist com.seq.t-east 7 20
MAC_WINDOW_NOW=05:00 "$MW" run LIGHT com.seq.t-east -- true >/dev/null
sed -i '' 's/"class": "LIGHT"/"class": "MORNING"/' "$T/state/pending/com.seq.t-east"
MAC_WINDOW_LOCAL_TZ=America/New_York MAC_WINDOW_NOW=06:00 "$MW" catch-up | grep -q "PENDING_LEFT com.seq.t-east" && ok || no "Eastern plist hour read as Central (double run)"
MAC_WINDOW_LOCAL_TZ=America/Chicago MAC_WINDOW_NOW=06:00 "$MW" catch-up --dry-run | grep -q "WOULD_START com.seq.t-east" && ok || no "NEGATIVE: on a Central Mac 07:20 is after the window, so it is started"
rm -f "$T/state/pending/com.seq.t-east"

# 6. Heavy slots: two 1-slot jobs run; a third interval tick is told the slots are busy and runs nothing.
MAC_WINDOW_NOW=23:00 MAC_WINDOW_STOP_IN=20 "$MW" run HEAVY com.seq.h1 -- sh -c "$(held h12)" & p1=$!
MAC_WINDOW_NOW=23:00 MAC_WINDOW_STOP_IN=20 MAC_WINDOW_SLOTS=1 "$MW" run HEAVY com.seq.h2 -- sh -c "$(held h12)" & p2=$!
until_true test -e "$T/state/heavy/com.seq.h1" -a -e "$T/state/heavy/com.seq.h2" || no "the two heavy jobs never took their slots"
out=$(MAC_WINDOW_NOW=23:00 "$MW" run HEAVY com.seq.pbs-library-fill --no-wait -- touch "$T/ran-pbs")
echo "$out" | grep -q "HEAVY_SLOTS_BUSY com.seq.pbs-library-fill" && [ ! -e "$T/ran-pbs" ] && ok || no "third heavy ran: $out"
# a calendar heavy job waits for a slot instead, then runs (the slots free while it waits)
MAC_WINDOW_NOW=23:00 MAC_WINDOW_WAIT_POLL=0.1 MAC_WINDOW_STOP_IN=20 "$MW" run HEAVY com.seq.h3 -- touch "$T/ran-h3" > "$T/h3.out" & p4=$!
until_true grep -q "HEAVY_WAITING com.seq.h3" "$T/h3.out" && [ ! -e "$T/ran-h3" ] && ok || no "a heavy job ran (or never waited) while both slots were held: $(cat "$T/h3.out")"
touch "$T/release-h12"; wait $p1 $p2 $p4
[ -e "$T/ran-h3" ] && ok || no "waiting heavy job never ran once the slots freed"
# a 2-slot run (the PBS fill's two lanes) takes both slots: nothing else heavy starts beside it
MAC_WINDOW_NOW=23:00 MAC_WINDOW_STOP_IN=20 MAC_WINDOW_SLOTS=2 "$MW" run HEAVY com.seq.pbs-library-fill --no-wait -- sh -c "$(held fill)" & p3=$!
until_true test -e "$T/state/heavy/com.seq.pbs-library-fill" || no "the 2-slot fill never took its slots"
MAC_WINDOW_NOW=23:00 "$MW" run HEAVY com.seq.h4 --no-wait -- touch "$T/ran-h4" | grep -q HEAVY_SLOTS_BUSY && [ ! -e "$T/ran-h4" ] && ok || no "ran beside a 2-slot fill"
touch "$T/release-fill"; wait $p3

# 7. The 06:55 stop path: TERM reaches the job's process group, it saves its place and exits; the
#    guard reports a clean stop, frees the slot, and the next night's run resumes from the checkpoint.
# Every stop below uses the ready-file handshake (MAC_WINDOW_STOP_WHEN): a job writes its ready file only
# after its TERM trap is set, so a slow start (MW_TEST_START_DELAY) can never let the stop land first.
start_delay="sleep ${MW_TEST_START_DELAY:-0}"
cat > "$T/job.sh" <<EOF
#!/bin/bash
$start_delay
n=\$(cat "$T/ckpt" 2>/dev/null || echo 0)
trap 'echo \$n > "$T/ckpt"; echo saved > "$T/saved"; exit 0' TERM
while :; do n=\$((n+1)); [ -e "$T/job-ready" ] || touch "$T/job-ready"; sleep 0.2; done
EOF
chmod +x "$T/job.sh"
out=$(MAC_WINDOW_NOW=06:30 MAC_WINDOW_STOP_IN=0 MAC_WINDOW_STOP_WHEN="$T/job-ready" "$MW" run HEAVY com.seq.t-stop -- "$T/job.sh"); rc=$?
echo "$out" | grep -q "STOPPING_AT_0655 com.seq.t-stop" && echo "$out" | grep -q "stopped cleanly" && [ "$rc" = 0 ] && ok || no "stop path: rc=$rc $out"
[ -e "$T/saved" ] && [ "$(cat "$T/ckpt")" -gt 0 ] && ok || no "job did not save its place"
[ ! -e "$T/state/heavy/com.seq.t-stop" ] && ok || no "slot not freed"
first=$(cat "$T/ckpt"); rm -f "$T/job-ready"; MAC_WINDOW_NOW=22:30 MAC_WINDOW_STOP_IN=0 MAC_WINDOW_STOP_WHEN="$T/job-ready" "$MW" run HEAVY com.seq.t-stop -- "$T/job.sh" >/dev/null
[ "$(cat "$T/ckpt")" -gt "$first" ] && ok || no "next night did not resume from the checkpoint"
# the whole group: a backgrounded grandchild (a voice model the job started) gets TERM too, and is given the
# same grace to save its place even after the job's own process has exited (it is never KILLed mid-save).
# Handshake: the grandchild installs its trap FIRST, then writes gc-ready; the stop waits for that file
# (MAC_WINDOW_STOP_WHEN), so it never lands before the trap exists. The save takes 0.5 s on purpose.
cat > "$T/parent.sh" <<EOF
#!/bin/bash
$start_delay
echo \$PPID > "$T/guard.pid"
bash -c 'trap "sleep 0.5; echo gone > $T/grandchild-term; exit 0" TERM; ps -o pgid= -p \$\$ | tr -d " " > $T/gc.pgid; touch $T/gc-ready; while :; do sleep 0.2; done' &
wait
EOF
chmod +x "$T/parent.sh"
MAC_WINDOW_NOW=06:30 MAC_WINDOW_STOP_IN=0 MAC_WINDOW_STOP_WHEN="$T/gc-ready" MAC_WINDOW_KILL_AFTER=5 "$MW" run HEAVY com.seq.t-group -- "$T/parent.sh" >/dev/null
[ -s "$T/gc.pgid" ] && [ "$(cat "$T/gc.pgid")" = "$(cat "$T/guard.pid")" ] && ok || no "the grandchild is not in the guard's process group (pgid $(cat "$T/gc.pgid" 2>/dev/null) vs guard $(cat "$T/guard.pid" 2>/dev/null))"
[ -e "$T/grandchild-term" ] && ok || no "grandchild never got TERM, or was KILLed while saving (the guard returned first)"
# a grandchild that IGNORES TERM, under a parent that exits on it: the guard still ends it (KILL),
# so nothing of the job runs past 06:55 (a TERM to the child alone would leave it running), and says so:
# part of the job was KILLed, so it is KILLED_AT_WINDOW_END (75), never "stopped cleanly"
cat > "$T/parent2.sh" <<EOF
#!/bin/bash
$start_delay
trap 'exit 0' TERM
bash -c 'trap "" TERM; echo \$\$ > $T/gc2.pid; touch $T/gc2-ready; while :; do sleep 0.2; done' &
wait
EOF
chmod +x "$T/parent2.sh"
out=$(MAC_WINDOW_NOW=06:30 MAC_WINDOW_STOP_IN=0 MAC_WINDOW_STOP_WHEN="$T/gc2-ready" MAC_WINDOW_KILL_AFTER=1 "$MW" run HEAVY com.seq.t-group2 -- "$T/parent2.sh"); rc=$?
echo "$out" | grep -q "NAMED STOP \[KILLED_AT_WINDOW_END\] com.seq.t-group2" && ! echo "$out" | grep -q "stopped cleanly" && [ "$rc" = 75 ] && ok || no "a grandchild KILLed after the grace was reported as a clean stop: rc=$rc $out"
gc=$(cat "$T/gc2.pid" 2>/dev/null); gone() { ! kill -0 "$gc" 2>/dev/null; }; if [ -n "$gc" ] && until_true gone; then ok; else no "a TERM-ignoring grandchild outlived the stop"; [ -n "$gc" ] && kill -9 "$gc"; fi
# a deploy is never cut: the stop waits for it, and so does the KILL after the grace (under the job, and left
# behind by a job that has already exited). The stand-in says it has begun, then takes longer than the grace.
mkdir -p "$T/dep"; printf '%s\n' ': >"$3.began"; sleep 2; : >"$3.done"' > "$T/dep/wrangler"
ship() { # name, the file the stop waits for, job script body
  printf '#!/bin/bash\n%s\nD=%s\nship() { bash %s pages deploy "$D"; }\n%s\n' "$start_delay" "$T/$1" "$T/dep/wrangler" "$3" > "$T/$1.sh"; chmod +x "$T/$1.sh"
  out=$(MAC_WINDOW_NOW=06:30 MAC_WINDOW_STOP_IN=0 MAC_WINDOW_STOP_WHEN="$T/$1.$2" MAC_WINDOW_KILL_AFTER=1 "$MW" run HEAVY "com.seq.$1" -- "$T/$1.sh"); rc=$?
}
ship t-ship began 'ship; sleep 30'
[ -e "$T/t-ship.done" ] && echo "$out" | grep -q "DEPLOY_HOLDS_THE_STOP com.seq.t-ship" && echo "$out" | grep -q "STOPPING_AT_0655" && ok || no "the window stop cut a deploy off, or never landed: rc=$rc $out"
ship t-late up 'trap "" TERM; : >"$D.up"; sleep 0.5; ship'
[ -e "$T/t-late.done" ] && ok || no "the KILL after the grace cut a deploy off: rc=$rc $out"
ship t-behind up 'trap "exit 0" TERM; bash -c "trap \"\" TERM; : >$D.up; sleep 0.5; bash '"$T"'/dep/wrangler pages deploy $D" & wait'
[ -e "$T/t-behind.done" ] && ok || no "a deploy left behind by an exited job was cut off: rc=$rc $out"
# the 06:55 maths itself (no STOP_IN): 06:30:00 stops in 1500 s, 23:00:30 in 28470 s
MAC_WINDOW_NOW=06:30:00 "$MW" run HEAVY com.seq.t-maths -- true | grep -q "stops at 06:55 (in 1500 s)" && ok || no "06:30 stop maths"
MAC_WINDOW_NOW=23:00:30 "$MW" run HEAVY com.seq.t-maths -- true | grep -q "stops at 06:55 (in 28470 s)" && ok || no "23:00 stop maths"
# a job that ignores TERM is killed and named, never left running into the power-off
cat > "$T/stubborn.sh" <<EOF
#!/bin/bash
$start_delay
trap '' TERM; touch "$T/stub-ready"; while :; do sleep 0.2; done
EOF
chmod +x "$T/stubborn.sh"
out=$(MAC_WINDOW_NOW=06:30 MAC_WINDOW_STOP_IN=0 MAC_WINDOW_STOP_WHEN="$T/stub-ready" MAC_WINDOW_KILL_AFTER=1 "$MW" run HEAVY com.seq.t-stub -- "$T/stubborn.sh"); rc=$?
echo "$out" | grep -q "KILLED_AT_WINDOW_END" && [ "$rc" = 75 ] && ok || no "stubborn job: rc=$rc $out"

# 8. The morning block: the first morning job before 07:00 raises the flag, it stays between morning jobs,
#    the last one (finishing at/after 06:14) clears it, and a flag left behind is swept from 06:55.
export MAC_WINDOW_MORNING_FLAG="$T/boss/morning-window.active"
MAC_WINDOW_NOW=03:40 "$MW" run MORNING com.seq.boss-credentials -- true | grep -q MORNING_BLOCK_ON && [ -e "$MAC_WINDOW_MORNING_FLAG" ] && ok || no "first morning job raises the flag"
MAC_WINDOW_NOW=04:05 "$MW" run MORNING com.seq.boss-agent -- sh -c "test -e '$MAC_WINDOW_MORNING_FLAG'" && [ -e "$MAC_WINDOW_MORNING_FLAG" ] && ok || no "flag held while a morning job runs and after it (more to come)"
MAC_WINDOW_NOW=10:30 "$MW" run MORNING com.seq.boss-morning-catchup -- true | grep -q MORNING_BLOCK_SWEPT && [ ! -e "$MAC_WINDOW_MORNING_FLAG" ] && ok || no "a flag left past 06:55 is swept by the next run"
MAC_WINDOW_NOW=06:14 "$MW" run MORNING com.seq.boss-morning-catchup -- true >/dev/null; touch "$MAC_WINDOW_MORNING_FLAG"
MAC_WINDOW_NOW=06:14 "$MW" run MORNING com.seq.boss-morning-catchup -- true | grep -q MORNING_BLOCK_OFF && [ ! -e "$MAC_WINDOW_MORNING_FLAG" ] && ok || no "last morning job clears the flag"
# two at once: the earlier one finishing past 06:14 does not clear it while the other still runs
MAC_WINDOW_NOW=06:20 "$MW" run MORNING com.seq.m-long -- sh -c "$(held m-long)" & pl=$!
until_true test -e "$T/state/morning/com.seq.m-long" || no "the long morning job never registered"
MAC_WINDOW_NOW=06:27 "$MW" run MORNING com.seq.m-short -- true >/dev/null
[ -e "$MAC_WINDOW_MORNING_FLAG" ] && ok || no "flag cleared while a morning job still ran"
touch "$T/release-m-long"; wait $pl
touch "$MAC_WINDOW_MORNING_FLAG"; MAC_WINDOW_NOW=06:56 "$MW" run ANY com.seq.boss-runtime-sync -- true | grep -q MORNING_BLOCK_SWEPT && [ ! -e "$MAC_WINDOW_MORNING_FLAG" ] && ok || no "stale flag swept at 06:56"
touch "$MAC_WINDOW_MORNING_FLAG"; MAC_WINDOW_NOW=05:00 "$MW" run ANY com.seq.boss-runtime-sync -- true >/dev/null; [ -e "$MAC_WINDOW_MORNING_FLAG" ] && ok || no "flag swept inside the morning block"
touch -t "$(date -v-3H -v-10M +%Y%m%d%H%M)" "$MAC_WINDOW_MORNING_FLAG"; MAC_WINDOW_NOW=05:00 "$MW" run ANY com.seq.boss-runtime-sync -- true | grep -q MORNING_BLOCK_SWEPT && ok || no "a flag older than 3 h is removed"

# every morning job refreshes the flag, so a block longer than 3 h is never read as stale
mkdir -p "$(dirname "$MAC_WINDOW_MORNING_FLAG")"; echo '{}' > "$MAC_WINDOW_MORNING_FLAG"; touch -t "$(date -v-2H +%Y%m%d%H%M)" "$MAC_WINDOW_MORNING_FLAG"
MAC_WINDOW_NOW=05:50 "$MW" run MORNING com.seq.boss-scorecard -- true >/dev/null
if [ -n "$(find "$MAC_WINDOW_MORNING_FLAG" -mmin -5 2>/dev/null)" ]; then ok; else no "a morning job did not refresh the flag"; fi

# A night cut off by a restart (12 Dec 2026, 22:57) starts again the same night: its slot record is still there and its process is not.
left() { mkdir -p "$T/state/heavy" "$T/state/pending"; echo '{"pid": 999999, "start": "gone", "slots": 1}' > "$T/state/heavy/$1"; : > "$T/lctl.log"; }
plist com.seq.whats-broken-night 22 0; plist com.seq.post-land-check 23 15; plist com.seq.other-heavy 22 0
left com.seq.whats-broken-night; left com.seq.post-land-check; left com.seq.other-heavy
out="$(MAC_WINDOW_NOW=23:40 "$MW" catch-up)"
grep -q 'kickstart.*com.seq.whats-broken-night' "$T/lctl.log" && grep -q 'kickstart.*com.seq.post-land-check' "$T/lctl.log" && ok || no "the cut-off night was not started again: $out"
grep -q 'kickstart.*com.seq.other-heavy' "$T/lctl.log" && no "a heavy job with no pick-up rule was started again" || ok
MAC_WINDOW_NOW=23:41 "$MW" run HEAVY com.seq.whats-broken-night -- true >/dev/null; MAC_WINDOW_NOW=23:41 "$MW" run HEAVY com.seq.post-land-check -- true >/dev/null
: > "$T/lctl.log"; MAC_WINDOW_NOW=23:50 "$MW" catch-up >/dev/null; grep -q 'kickstart' "$T/lctl.log" && no "a night that finished was started again" || ok
left com.seq.whats-broken-night; MAC_WINDOW_NOW=12:00 "$MW" catch-up | grep -q 'PENDING_WAITS com.seq.whats-broken-night' && ! grep -q 'kickstart.*whats-broken-night' "$T/lctl.log" && ok || no "past the window it must wait for the next night"

# 9. post-land-check only waits on a model, so its run holds no slot; its one heavy step (take/give) does.
rm -rf "$T/state"; rm -f "$T/release-"*
rec="$T/state/heavy"; two() { MAC_WINDOW_NOW=23:30 MAC_WINDOW_SLOTS=2 "$MW" run HEAVY com.seq.two-slots --no-wait -- sh -c "echo two-ran"; }
MAC_WINDOW_NOW=23:30 "$MW" run HEAVY com.seq.post-land-check -- sh -c "$(held plc)" > "$T/plc.out" & plc=$!
until_true test -e "$rec/com.seq.post-land-check" || no "post-land-check never registered"
two | grep -q '^two-ran' && ok || no "a waiting post-land-check held a slot"
grep -q "HEAVY_NO_SLOT com.seq.post-land-check" "$T/plc.out" && ok || no "the run did not say it holds no slot"
MAC_WINDOW_NOW=23:31 "$MW" run HEAVY com.seq.post-land-check -- true | grep -q 'HEAVY_SAME_JOB' && ok || no "a second post-land-check was not seen as the same job"
# the step: a slot is held for as long as its process holds it
sh -c "$(held step)" & step=$!
MAC_WINDOW_STATE="$T/state" "$MW" take com.seq.night-repair-step "$step" && ok || no "the step got no slot on a free Mac"
out="$(two)"; { echo "$out" | grep -q 'HEAVY_SLOTS_BUSY' && echo "$out" | grep -q 'com.seq.night-repair-step' && ! echo "$out" | grep -q 'post-land'; } && ok || no "the step's slot was not counted, or the waiting check was: $out"
"$MW" give com.seq.night-repair-step 4242; [ -e "$rec/com.seq.night-repair-step" ] && ok || no "another process freed the step's slot"
# a crash frees it: the holder is killed and never gives
kill -9 "$step"; wait "$step" 2>/dev/null
two | grep -q '^two-ran' && ok || no "a dead step still held its slot"
"$MW" give com.seq.night-repair-step "$step"; [ ! -e "$rec/com.seq.night-repair-step" ] && ok || no "give did not remove its own record"
"$MW" take com.seq.night-repair-step "$step" >/dev/null; { [ $? = 64 ] && [ ! -e "$rec/com.seq.night-repair-step" ]; } && ok || no "a process that is not running was given a slot"
rm -f "$rec/com.seq.night-repair-step"   # a failure above must not leave the next cases waiting all night
# both slots busy: nothing is taken and it says so; a waiting take gets the slot when one frees
MAC_WINDOW_NOW=23:30 "$MW" run HEAVY com.seq.busy-a -- sh -c "$(held busy-a)" & a=$!
MAC_WINDOW_NOW=23:30 "$MW" run HEAVY com.seq.busy-b -- sh -c "$(held busy-b)" & b=$!
until_true test -e "$rec/com.seq.busy-a" -a -e "$rec/com.seq.busy-b" || no "the two busy jobs never registered"
out="$("$MW" take com.seq.night-repair-step $$)"; got=$?
{ [ "$got" = 75 ] && echo "$out" | grep -q 'HEAVY_STEP_NO_SLOT' && [ ! -e "$rec/com.seq.night-repair-step" ]; } && ok || no "a third slot was handed out (rc $got): $out"
MAC_WINDOW_WAIT_POLL=0.1 "$MW" take com.seq.night-repair-step $$ --wait 30 > "$T/take.out" & tk=$!
until_true grep -q HEAVY_WAITING "$T/take.out" || no "the waiting step never said it waits"
touch "$T/release-busy-a"; wait $a; wait $tk; got=$?
{ [ "$got" = 0 ] && [ -e "$rec/com.seq.night-repair-step" ]; } && ok || no "the waiting step did not get the freed slot (rc $got)"
"$MW" give com.seq.night-repair-step $$
touch "$T/release-busy-b" "$T/release-plc" "$T/release-step"; wait $b $plc
# a cut-off night whose record holds no slot is still started again
mkdir -p "$rec"; echo '{"pid": 999999, "start": "gone", "slots": 0}' > "$rec/com.seq.post-land-check"; : > "$T/lctl.log"
MAC_WINDOW_NOW=23:40 "$MW" catch-up >/dev/null; grep -q 'kickstart.*com.seq.post-land-check' "$T/lctl.log" && ok || no "a cut-off no-slot night was not started again"

# 9a. A step that waits stands in heavy's line (28 Dec 2026: it looked once a minute and never lined up, so later
# commands went ahead and partner repairs waited up to 57 minutes). A real heavy asks after it and must not pass it.
mkdir -p "$T/home"; echo 90 > "$T/pct"; echo 10 > "$T/gb"
line="$T/state/heavy-queue"
MAC_WINDOW_NOW=23:30 "$MW" run HEAVY com.seq.line-a -- sh -c "$(held line-a)" & a=$!
MAC_WINDOW_NOW=23:30 "$MW" run HEAVY com.seq.line-b -- sh -c "$(held line-b)" & b=$!
until_true test -e "$rec/com.seq.line-a" -a -e "$rec/com.seq.line-b" || no "the two busy jobs never registered"
MAC_WINDOW_WAIT_POLL=2 "$MW" take com.seq.night-repair-step $$ --wait 60 > "$T/take.out" & tk=$!
until_true grep -q HEAVY_WAITING "$T/take.out" || no "the waiting step never said it waits"
[ "$(ls "$line" | wc -l | tr -d ' ')" = 1 ] && ok || no "the waiting step is not in heavy's line"
env HOME="$T/home" HEAVY_FREE_PCT_FILE="$T/pct" HEAVY_FREE_GB_FILE="$T/gb" HEAVY_POLL_SECS=0.1 HEAVY_WAIT_SECS=60 HEAVY_JOB_SECS=0 \
  CLAUDE_CODE_SESSION_ATTENDED=0 "$HERE/heavy" sh -c "echo later-ran" > "$T/later.out" 2>&1 & later=$!
until_true grep -q 'waiting:' "$T/later.out" || no "the later command never got in line: $(cat "$T/later.out")"
touch "$T/release-line-a"; wait $a; wait $tk; got=$?
{ [ "$got" = 0 ] && [ -e "$rec/com.seq.night-repair-step" ] && ! grep -q '^later-ran' "$T/later.out"; } && ok || no "a command that asked later went ahead of the waiting step (rc $got): $(cat "$T/later.out")"
"$MW" give com.seq.night-repair-step $$; wait $later
grep -q '^later-ran' "$T/later.out" && ok || no "the command behind the step never ran: $(cat "$T/later.out")"
grep -q 'HEAVY_STEP_STARTED com.seq.night-repair-step after [0-9]*s in line, ahead of 1 background command' "$T/take.out" && ok || no "a step that waited did not say it went ahead of a later command: $(cat "$T/take.out")"
[ -z "$(ls "$line")" ] && ok || no "a ticket was left in the line: $(ls "$line")"
# a step that gives up leaves the line, and with no poll set it looks every few seconds, not once a minute
MAC_WINDOW_NOW=23:30 "$MW" run HEAVY com.seq.line-c -- sh -c "$(held line-c)" & c=$!
until_true test -e "$rec/com.seq.line-c" || no "the third busy job never registered"
"$MW" take com.seq.night-repair-step $$ --wait 1 > /dev/null; { [ $? = 75 ] && [ -z "$(ls "$line")" ]; } && ok || no "a step that gave up stayed in the line"
env -u MAC_WINDOW_WAIT_POLL "$MW" take com.seq.night-repair-step $$ --wait 50 > "$T/take.out" & tk=$!
until_true grep -q HEAVY_WAITING "$T/take.out" || no "the step with no poll set never said it waits"
freed=$(date +%s); touch "$T/release-line-c"; wait $c; wait $tk; got=$?
{ [ "$got" = 0 ] && [ $(( $(date +%s) - freed )) -lt 30 ]; } && ok || no "the step did not notice the free slot soon (rc $got)"
"$MW" give com.seq.night-repair-step $$; touch "$T/release-line-b"; wait $b

# 9b. A command someone is waiting on (heavy's line) goes ahead of scheduled work: with a slot free, neither a
# job nor a job's step takes it while that command waits. The waiting command is a real heavy, so its ticket is real.
rm -rf "$T/state"; rm -f "$T/release-"*; mkdir -p "$T/home"; echo 90 > "$T/pct"; echo 10 > "$T/gb"
asks() { env HOME="$T/home" HEAVY_FREE_PCT_FILE="$T/pct" HEAVY_FREE_GB_FILE="$T/gb" HEAVY_POLL_SECS=0.1 HEAVY_WAIT_SECS=60 \
  CLAUDE_CODE_SESSION_ATTENDED="$1" "$HERE/heavy" sh -c "$(held asked)" > "$T/asked.out" 2>&1 & asked=$!; }
lined() { grep -q 'waiting:' "$T/asked.out" 2>/dev/null; }
MAC_WINDOW_NOW=23:30 "$MW" run HEAVY com.seq.first -- sh -c "$(held first)" > /dev/null & a=$!
until_true test -e "$rec/com.seq.first" || no "the first job never took its slot"
asks 1; until_true lined || no "the interactive command never got in line: $(cat "$T/asked.out")"
out="$(MAC_WINDOW_NOW=23:30 "$MW" run HEAVY com.seq.later --no-wait -- true)"
{ echo "$out" | grep -q 'HEAVY_SLOTS_BUSY' && echo "$out" | grep -q 'an interactive command waiting its turn'; } && ok || no "a job took a slot ahead of a waiting interactive command: $out"
out="$("$MW" take com.seq.night-repair-step $$)"; got=$?
{ [ "$got" = 75 ] && [ ! -e "$rec/com.seq.night-repair-step" ]; } && ok || no "a job's step took a slot ahead of a waiting interactive command (rc $got): $out"
kill -TERM "$asked"; wait "$asked" 2>/dev/null
asks 0; until_true lined || no "the background command never got in line: $(cat "$T/asked.out")"
MAC_WINDOW_NOW=23:30 "$MW" run HEAVY com.seq.later --no-wait -- sh -c 'echo later-ran' | grep -q '^later-ran' && ok || no "a waiting background command held a job back"
kill -TERM "$asked"; wait "$asked" 2>/dev/null
touch "$T/release-first"; wait $a

# 9c. Who a waiting step goes ahead of, and every way it leaves heavy's line.
export MAC_WINDOW_STATE="$T/state-line"; rec="$MAC_WINDOW_STATE/heavy"; line="$MAC_WINDOW_STATE/heavy-queue"; rm -f "$T/release-"*
in_line() { [ "$(ls "$line" 2>/dev/null | wc -l | tr -d ' ')" = "$1" ]; }
MAC_WINDOW_NOW=23:30 "$MW" run HEAVY com.seq.busy-c -- sh -c "$(held busy-c)" > /dev/null & a=$!
MAC_WINDOW_NOW=23:30 "$MW" run HEAVY com.seq.busy-d -- sh -c "$(held busy-d)" > /dev/null & b=$!
until_true test -e "$rec/com.seq.busy-c" -a -e "$rec/com.seq.busy-d" || no "the two busy jobs never registered"
# night-repair cuts a waiting take with TERM: the take removes its ticket on the way out
"$MW" take com.seq.step-1 $$ --wait 30 > /dev/null & tk=$!
until_true in_line 1 || no "the step to be stopped never got in line"
kill -TERM $tk; wait $tk 2>/dev/null; in_line 0 && ok || no "a stopped step left its ticket behind"
# a job already waiting when the steps asked is not held back by them; steps go in the order they asked;
# a job that asks after a waiting step does not go ahead of it
MAC_WINDOW_NOW=23:30 MAC_WINDOW_WAIT_POLL=0.1 "$MW" run HEAVY com.seq.older -- sh -c "$(held older)" > "$T/older.out" & o=$!
until_true grep -q HEAVY_WAITING "$T/older.out" || no "the older job never waited"
MAC_WINDOW_WAIT_POLL=10 "$MW" take com.seq.step-1 $$ --wait 40 > "$T/s1.out" & s1=$!
until_true grep -q HEAVY_WAITING "$T/s1.out" || no "the first step never waited"
MAC_WINDOW_WAIT_POLL=0.1 "$MW" take com.seq.step-2 $$ --wait 40 > "$T/s2.out" & s2=$!
until_true grep -q 'HEAVY_WAITING.*a command that asked first' "$T/s2.out" || no "the second step did not see the first ahead: $(cat "$T/s2.out")"
touch "$T/release-busy-c"; wait $a
until_true test -e "$rec/com.seq.older" && ok || { no "a job that asked before the steps was held back by them: $(cat "$T/older.out")"; kill -TERM $o; }   # killed, or a broken line waits for ever
touch "$T/release-older"; wait $o
out="$(MAC_WINDOW_NOW=23:30 "$MW" run HEAVY com.seq.later --no-wait -- true)"
# Refused either way: behind the waiting step, or (with #509's second slot) the step already took the freed slot.
{ echo "$out" | grep -q 'HEAVY_SLOTS_BUSY' && [ ! -e "$rec/com.seq.later" ]; } && ok || no "a later job went ahead of a waiting step: $out"
wait $s1; got=$?
{ [ "$got" = 0 ] && [ -e "$rec/com.seq.step-1" ] && [ ! -e "$rec/com.seq.step-2" ]; } && ok || no "the first step in line was not served first (rc $got)"
"$MW" give com.seq.step-1 $$
wait $s2; got=$?
{ [ "$got" = 0 ] && [ -e "$rec/com.seq.step-2" ]; } && ok || no "the second step was not served next (rc $got)"
"$MW" give com.seq.step-2 $$; touch "$T/release-busy-d"; wait $b
# only a live waiter holds a place: an empty or unreadable ticket, and a dead process's, are passed over
sleep 60 & other=$!
echo '{}' > "$line/00000000000000000001-1"; echo 'not json' > "$line/00000000000000000002-2"
"$MW" take com.seq.step-1 $$ > /dev/null && ok || no "a ticket that names no process blocked the line"
"$MW" give com.seq.step-1 $$
printf '{"pid": %d, "cmd": "made up", "class": "background"}' "$other" > "$line/00000000000000000003-$other"
out="$("$MW" take com.seq.step-1 $$)"; got=$?
{ [ "$got" = 75 ] && [ ! -e "$rec/com.seq.step-1" ]; } && ok || no "a step with no wait went ahead of an earlier waiter (rc $got): $out"
kill -9 $other; wait $other 2>/dev/null
"$MW" take com.seq.step-1 $$ > /dev/null && ok || no "a dead waiter's ticket still blocked the line"
"$MW" give com.seq.step-1 $$; rm -f "$line/"*
# a step waiting for its own label's slot holds no place: the second slot stays open to later jobs
sleep 60 & other=$!
printf '{"pid": %d, "slots": 1}' "$other" > "$rec/com.seq.step-1"
MAC_WINDOW_WAIT_POLL=0.1 "$MW" take com.seq.step-1 $$ --wait 30 > "$T/s1.out" & s1=$!
until_true grep -q HEAVY_WAITING "$T/s1.out" || no "the step did not wait for its own label: $(cat "$T/s1.out")"
out="$(MAC_WINDOW_NOW=23:30 "$MW" run HEAVY com.seq.later --no-wait -- echo later-ran)"
echo "$out" | grep -q '^later-ran' && ok || no "a step waiting on its own label held a later job back: $out"
kill -TERM $s1; wait $s1 2>/dev/null
# a line it cannot write in is said once, and the step still waits its full time
printf '{"pid": %d, "slots": 1}' "$other" > "$rec/com.seq.other"
chmod 500 "$line"
out="$(MAC_WINDOW_WAIT_POLL=0.1 "$MW" take com.seq.step-2 $$ --wait 1)"; got=$?
chmod 700 "$line"
{ [ "$got" = 75 ] && [ "$(echo "$out" | grep -c 'cannot write the turn queue')" = 1 ]; } && ok || no "an unwritable line was not said once (rc $got): $out"
kill $other; wait $other 2>/dev/null
export MAC_WINDOW_STATE="$T/state"; rec="$T/state/heavy"; line="$T/state/heavy-queue"; rm -f "$T/release-"*

# 9. RUN RECORD: a run launchd started (stdout is the plist's StandardOutPath) is sent to the sender once;
# the job's own result never changes. The sender here is a stand-in that writes down what it was asked.
cat > "$T/sender.js" <<'EOF'
require("fs").appendFileSync(process.env.SENT, process.argv.slice(2).join(" ") + "\n");
if (process.env.FAKE_HANG) setInterval(() => {}, 1000);
else if (process.env.FAKE_EXIT) { console.log("NAMED STOP [FAKE] from the stand-in"); process.exitCode = Number(process.env.FAKE_EXIT); }
EOF
export MAC_RUN_SENDER="$T/sender.js" SENT="$T/sent"
rplist() {  # label: a job whose log is $T/<label>.log
  cat > "$T/agents/$1.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>Label</key><string>$1</string><key>ProgramArguments</key><array><string>/usr/bin/true</string></array>
<key>StandardOutPath</key><string>$T/$1.log</string></dict></plist>
EOF
}
sent_lines() { if [ -e "$SENT" ]; then wc -l < "$SENT" | tr -d ' '; else echo 0; fi; }
rplist com.seq.rec; L="$T/com.seq.rec.log"
printf 'old line\n' > "$L"; : > "$SENT"
MAC_WINDOW_NOW=23:00 "$MW" run ANY com.seq.rec -- sh -c 'echo "OWED 2 things"; exit 0' >> "$L"; rc=$?
[ "$rc" = 0 ] && [ "$(cat "$SENT")" = "--label com.seq.rec --exit 0 --log $L --from 9" ] && ok || no "a run was not recorded as it ran (rc $rc): $(cat "$SENT")"
: > "$SENT"; MAC_WINDOW_NOW=23:00 "$MW" run ANY com.seq.rec -- sh -c 'exit 3' >> "$L"; rc=$?
[ "$rc" = 3 ] && grep -q -- '--exit 3 ' "$SENT" && ok || no "a failed run was not recorded as failed (rc $rc): $(cat "$SENT")"
: > "$SENT"; MAC_WINDOW_NOW=23:00 "$MW" run ANY com.seq.rec -- sh -c 'kill -TERM $$' >> "$L"; rc=$?
[ "$rc" = 143 ] && grep -q -- '--exit 143 ' "$SENT" && ok || no "a job killed by a signal was not recorded as killed (rc $rc): $(cat "$SENT")"
# a hand run (its output is not the job's log) records nothing; a run inside a recorded run records nothing
: > "$SENT"; MAC_WINDOW_NOW=23:00 "$MW" run ANY com.seq.rec -- true >/dev/null; [ "$(sent_lines)" = 0 ] && ok || no "a hand run was recorded"
: > "$SENT"; MAC_WINDOW_NOW=23:00 "$MW" run ANY com.seq.rec -- "$MW" run ANY com.seq.rec -- true >> "$L"
[ "$(sent_lines)" = 1 ] && ok || no "a wrapper inside a wrapper recorded $(sent_lines) runs"
# two runs in one day are two records, each from where it began
: > "$SENT"; : > "$T/sizes"; printf 'x\n' > "$L"
for _ in 1 2; do wc -c < "$L" | tr -d ' ' >> "$T/sizes"; MAC_WINDOW_NOW=23:00 "$MW" run ANY com.seq.rec -- echo run >> "$L"; done
[ "$(sent_lines)" = 2 ] && [ "$(awk '{print $NF}' "$SENT")" = "$(cat "$T/sizes")" ] && ok || no "the second run did not start where it began: $(cat "$SENT")"
# a sender that fails, hangs or is missing changes nothing about the job and says so, never as NAMED STOP
: > "$L"; FAKE_EXIT=4 MAC_WINDOW_NOW=23:00 "$MW" run ANY com.seq.rec -- true >> "$L"; rc=$?
[ "$rc" = 0 ] && grep -q 'RUN_NOT_RECORDED com.seq.rec: the sender exited 4' "$L" && ok || no "a failed send was not said (rc $rc): $(cat "$L")"
if grep -q 'NAMED STOP' "$L"; then no "the sender's stop reads as the job's own stop"; else ok; fi
: > "$L"; FAKE_EXIT=4 MAC_WINDOW_NOW=23:00 "$MW" run ANY com.seq.rec -- sh -c 'exit 3' >> "$L"; rc=$?
[ "$rc" = 3 ] && ok || no "a failed send changed the job's exit to $rc"
: > "$L"; before=$SECONDS; FAKE_HANG=1 MAC_RUN_SEND_TIMEOUT=1 MAC_WINDOW_NOW=23:00 "$MW" run ANY com.seq.rec -- true >> "$L"; rc=$?
[ "$rc" = 0 ] && [ $((SECONDS - before)) -lt 20 ] && grep -q 'did not finish in time' "$L" && ok || no "a hung sender held the job (rc $rc, $((SECONDS - before)) s)"
if pgrep -f "$T/sender.js" >/dev/null; then no "the hung sender was left running"; else ok; fi
: > "$L"; MAC_RUN_SENDER="$T/no-such-sender.js" MAC_WINDOW_NOW=23:00 "$MW" run ANY com.seq.rec -- true >> "$L"; rc=$?
[ "$rc" = 0 ] && grep -q 'RUN_NOT_RECORDED' "$L" && ok || no "a missing sender was silent (rc $rc)"
# a stop sent to the wrapper reaches the job, and the run is recorded with how the job ended
: > "$L"; : > "$SENT"
MAC_WINDOW_NOW=23:00 "$MW" run ANY com.seq.rec -- sh -c "trap 'exit 7' TERM; touch '$T/rec-ready'; n=0; while [ \$n -lt 200 ]; do sleep 0.1; n=\$((n+1)); done" >> "$L" & rp=$!
until_true test -e "$T/rec-ready" || no "the signal job never started"
kill -TERM $rp; wait $rp; rc=$?
[ "$rc" = 7 ] && grep -q -- '--exit 7 ' "$SENT" && ok || no "a stop did not reach the job through the wrapper (rc $rc): $(cat "$SENT")"
# a run stopped at the window end says when it goes on
rplist com.seq.rec-heavy; : > "$SENT"
MAC_WINDOW_NOW=06:30 MAC_WINDOW_STOP_IN=0 MAC_WINDOW_STOP_WHEN="$T/heavy-ready" "$MW" run HEAVY com.seq.rec-heavy -- sh -c "trap 'exit 0' TERM; touch '$T/heavy-ready'; n=0; while [ \$n -lt 200 ]; do sleep 0.1; n=\$((n+1)); done" >> "$T/com.seq.rec-heavy.log"
grep -qE -- '--wait-until [0-9]{13} --wait-for the night window' "$SENT" && ok || no "a stopped run did not say when it goes on: $(cat "$SENT")"
# nothing ran: nothing is recorded (outside its window, or paused)
: > "$SENT"; MAC_WINDOW_NOW=08:00 "$MW" run LIGHT com.seq.rec -- true >> "$L"; [ "$(sent_lines)" = 0 ] && ok || no "a run outside its window was recorded"
printf 'com.seq.rec\t2099-01-01\ttest\n' > "$T/rec-paused"
: > "$SENT"; : > "$L"; PAUSED_JOBS_FILE="$T/rec-paused" MAC_WINDOW_NOW=23:00 "$MW" run ANY com.seq.rec -- true >> "$L"
grep -q 'SKIPPED \[PAUSED\]' "$L" && [ "$(sent_lines)" = 0 ] && ok || no "a paused run was recorded, or was not paused: $(cat "$L")"

# 10. A job whose plist names no StandardOutPath asks for its record itself: `record <label> <exit> <log> <from>`.
# The real chain: launchd starts `mac-window run <label> -- job`, and the job's shell asks. On the Mac what that shell
# starts is handed XPC_SERVICE_NAME=0, which the job below does itself so Linux shows it too. The stand-in for launchd
# sets the name inside the wrapper's own process: a shell cannot hand it to a child on the Mac.
cat > "$T/launchd.py" <<'EOF'
import os, runpy, sys
os.environ["XPC_SERVICE_NAME"] = sys.argv[1]
sys.argv = sys.argv[2:]
runpy.run_path(sys.argv[0], run_name="__main__")
EOF
cat > "$T/nolog.sh" <<EOF
export XPC_SERVICE_NAME=0
"$MW" record com.seq.nolog 3 "$L" 7
EOF
launchd_runs() {  # label: what launchd does for a job under that label
  : > "$SENT"; MAC_WINDOW_NOW=23:00 /usr/bin/python3 "$T/launchd.py" "$1" "$MW" run ANY "$1" -- "${@:2}" > "$T/said"
}
launchd_runs com.seq.nolog /bin/bash "$T/nolog.sh"; rc=$?
[ "$rc" = 0 ] && [ "$(cat "$SENT")" = "--label com.seq.nolog --exit 3 --log $L --from 7" ] && ok || no "a launchd job did not get the record it asked for (rc $rc): $(cat "$SENT")"
: > "$SENT"; MAC_WINDOW_NOW=23:00 XPC_SERVICE_NAME=0 "$MW" run ANY com.seq.nolog -- /bin/bash "$T/nolog.sh" >/dev/null; rc=$?
[ "$rc" = 0 ] && [ "$(sent_lines)" = 0 ] && ok || no "a hand run asked for a record and one was sent (rc $rc)"
MAC_WINDOW_NOW=23:00 XPC_SERVICE_NAME=0 "$MW" run ANY com.seq.nolog -- /bin/bash "$T/nolog.sh" > "$T/said"
grep -q 'RUN_NOT_RECORDED com.seq.nolog: this is not a launchd run' "$T/said" && ok || no "a declined record gave no reason: $(cat "$T/said")"
launchd_runs com.seq.other /bin/bash "$T/nolog.sh"; rc=$?
[ "$rc" = 0 ] && [ "$(sent_lines)" = 0 ] && ok || no "another job's run was recorded under this job's name (rc $rc): $(cat "$SENT")"
grep -q 'RUN_NOT_RECORDED com.seq.nolog: this is the run of com.seq.other' "$T/said" && ok || no "another job's decline gave no reason: $(cat "$T/said")"
launchd_runs com.seq.nolog env MAC_WINDOW_RECORDING=1 /bin/bash "$T/nolog.sh"; rc=$?
[ "$rc" = 0 ] && [ "$(sent_lines)" = 0 ] && ok || no "record sent a second record inside a recorded run (rc $rc)"
grep -q 'RUN_NOT_SENT_HERE com.seq.nolog: the mac-window run around this job sends its record' "$T/said" && ok || no "an inner record was silent: $(cat "$T/said")"
# the wrapper says why it sends nothing for a launchd run, and nothing for a hand run
: > "$L"; MAC_WINDOW_NOW=23:00 /usr/bin/python3 "$T/launchd.py" com.seq.rec "$MW" run ANY com.seq.rec -- true >> "$L"
grep -q 'RUN_NOT_SENT_BY_WRAPPER' "$L" && no "the wrapper spoke for a run it did not decline: $(cat "$L")" || ok
launchd_runs com.seq.nolog true
grep -q 'RUN_NOT_SENT_BY_WRAPPER com.seq.nolog: its plist names no StandardOutPath' "$T/said" && ok || no "the wrapper's decline was silent: $(cat "$T/said")"
launchd_runs com.seq.rec true
grep -q "RUN_NOT_SENT_BY_WRAPPER com.seq.rec: this run's output is not the log" "$T/said" && ok || no "a launchd run writing elsewhere was declined silently: $(cat "$T/said")"
MAC_WINDOW_NOW=23:00 "$MW" run ANY com.seq.rec -- true > "$T/said"; [ ! -s "$T/said" ] && ok || no "a hand run was told about a record: $(cat "$T/said")"
# a sender that ends 0 without a word is never taken as a kept record
: > "$L"; MAC_WINDOW_NOW=23:00 "$MW" run ANY com.seq.rec -- true >> "$L"
grep -q 'RUN_NOT_RECORDED com.seq.rec: the sender said nothing' "$L" && ok || no "a silent sender read as sent: $(cat "$L")"
printf '%s\n' 'require("fs").appendFileSync(process.env.SENT, "x\n"); console.log("RUN_RECORD_KEPT com.seq.rec");' > "$T/kept.js"
: > "$L"; MAC_RUN_SENDER="$T/kept.js" MAC_WINDOW_NOW=23:00 "$MW" run ANY com.seq.rec -- true >> "$L"
grep -q 'RUN_RECORD_KEPT' "$L" && ! grep -q 'RUN_NOT_RECORDED' "$L" && ok || no "a kept record was reported as not kept: $(cat "$L")"

echo "test-mac-window: $pass passed, $fail failed"
[ "$fail" = 0 ] && [ "$pass" -ge 105 ]

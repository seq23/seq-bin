#!/bin/bash
# Behaviour test for ~/bin/heavy and mac-memory (macOS only: it reads real process memory). Every run uses
# its own turn folder and a fake HOME. The "memory hog" is bounded at 300 MB by itself and is stopped at a limit of
# tens of MB, so this is safe on an 8 GB Mac even if heavy is broken.
set -uo pipefail
[ "$(uname)" = Darwin ] || { echo "FAIL: test-heavy.sh needs macOS"; exit 1; }
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
H="$ROOT/heavy"; M="$ROOT/mac-memory"
T="$(mktemp -d)"; T="$(cd "$T" && pwd -P)"
# shellcheck disable=SC2154  # f is set by the loop inside the trap
trap 'for f in "$T"/*.pid; do [ -f "$f" ] && kill -9 "$(cat "$f")" 2>/dev/null; done; chmod -R u+w "$T" 2>/dev/null; rm -rf "$T"' EXIT
unset HEAVY_HELD HEAVY_LIMIT_MB HEAVY_MAX_SECS HEAVY_OVERDUE_SECS HEAVY_DISK_WAIT_SECS HEAVY_GRACE_SECS
mkdir -p "$T/home/Library/Logs"
export HOME="$T/home" HEAVY_SESSIONS_HOME="$T/home" MAC_WINDOW_STATE="$T/st" HEAVY_FREE_PCT_FILE="$T/pct" HEAVY_FREE_GB_FILE="$T/gb" HEAVY_POLL_SECS=0.1 HEAVY_WAIT_SECS=30
# Whoever runs this (a CI runner, a repair worker, a session), the cases start as someone at a terminal.
unset CLAUDE_PID CLAUDE_CODE_ENTRYPOINT; export CLAUDE_CODE_SESSION_ATTENDED=1 XPC_SERVICE_NAME=0
echo 90 >"$T/pct"; echo 10 >"$T/gb"
fail=0; bad(){ echo "FAIL: $1"; fail=1; }
until_true() { local _; for _ in $(seq 1 100); do eval "$1" && return 0; sleep 0.1; done; return 1; } # 10 s at most
gone() { ! kill -0 "$1" 2>/dev/null; }
records() { find "$T/st/heavy" "$T/st/heavy-queue" -type f 2>/dev/null | wc -l | tr -d ' '; }
job() { # name pid [minutes old]: a mac-window slot record
  mkdir -p "$T/st/heavy"; printf '{"pid": %s, "slots": 1}' "$2" >"$T/st/heavy/$1"
  [ -z "${3:-}" ] || touch -t "$(date -v-"$3"M +%Y%m%d%H%M)" "$T/st/heavy/$1"; }
bystander() { sleep 60 >/dev/null 2>&1 & echo $! >"$T/$1.pid"; disown; }

cat >"$T/hog.py" <<'EOF'
import sys, time, os
if len(sys.argv) > 2:
    open(sys.argv[2], "w").write(str(os.getpid()))
held = []
for _ in range(int(sys.argv[1]) // 5):
    held.append(bytearray(b"x") * (5 << 20))
    time.sleep(0.05)
time.sleep(20)
EOF

# ── plain running ────────────────────────────────────────────────────────────
"$H" --check | grep -qx "heavy: ok" || bad "--check did not say ok"
out="$(printf 'in\n' | "$H" bash -c 'read x; echo "got $x"; echo oops >&2; exit 3' 2>"$T/err")"; rc=$?
[ "$rc" = 3 ] && [ "$out" = "got in" ] && [ "$(cat "$T/err")" = oops ] || bad "stdin/stdout/stderr/exit code not passed through (rc $rc, '$out', '$(cat "$T/err")')"
"$H" no-such-program-xyz 2>/dev/null; [ $? = 127 ] || bad "a missing command did not exit 127"
{ "$H" bash -c 'kill -TERM $$'; rc=$?; } 2>/dev/null; [ "$rc" = 143 ] || bad "a command ended by a signal did not report it"
[ "$(records)" = 0 ] || bad "a finished command left a record or ticket behind"

# ── the memory limit ─────────────────────────────────────────────────────────
bystander outside
HEAVY_LIMIT_MB=80 "$H" python3 "$T/hog.py" 300 "$T/hog.pid" >/dev/null 2>"$T/err"; rc=$?
[ "$rc" = 79 ] && grep -q 'NAMED STOP \[HEAVY_OVER_MEMORY\] killed "python3 .*held .* MB (limit 80 MB)' "$T/err" || bad "a hog over the limit was not a named stop (rc $rc: $(cat "$T/err"))"
grep -q 'HEAVY_LIMIT_MB=5120 ~/bin/heavy' "$T/err" || bad "the memory stop did not name the one setting: $(cat "$T/err")"
[ -s "$T/hog.pid" ] && until_true 'gone "$(cat "$T/hog.pid")"' || bad "the hog is still running"
gone "$(cat "$T/outside.pid")" && bad "a process outside the command's tree was killed"
# The limit is for the tree: two children, neither over it alone.
HEAVY_LIMIT_MB=90 "$H" bash -c "python3 '$T/hog.py' 60 & echo \$! >'$T/kid1.pid'; python3 '$T/hog.py' 60 & echo \$! >'$T/kid2.pid'; wait" >/dev/null 2>&1; rc=$?
[ "$rc" = 79 ] || bad "two children of 60 MB each passed a 90 MB tree limit (rc $rc)"
# The shell writes both pids, so a kill during Python's start still leaves them. A killed child can show for a moment
# until macOS clears it, so each gets up to 10 s; a true survivor sleeps 20 s and still fails.
[ -s "$T/kid1.pid" ] && [ -s "$T/kid2.pid" ] && until_true 'gone "$(cat "$T/kid1.pid")"' && until_true 'gone "$(cat "$T/kid2.pid")"' || bad "a child of the killed tree survived"
[ "$(records)" = 0 ] || bad "a killed command left a record behind"

# ── turns ────────────────────────────────────────────────────────────────────
: >"$T/order"
"$H" bash -c "echo A-start >>'$T/order'; while [ -d '$T' ] && [ ! -e '$T/A.go' ]; do sleep 0.1; done; echo A-end >>'$T/order'" & a=$!
until_true '[ -s "$T/order" ]' || bad "the first command never started"
HEAVY_POLL_SECS=1 "$H" bash -c "echo B >>'$T/order'; sleep 0.3" 2>"$T/errb" & b=$! # looks for its turn seldom, C often
until_true '[ "$(ls "$T/st/heavy-queue" 2>/dev/null | wc -l)" -ge 1 ]' || bad "the second command took no place in line"
"$H" bash -c "echo C >>'$T/order'" 2>/dev/null & c=$!
sleep 0.4
MAC_WINDOW_STATE="$T/st" "$M" >"$T/mm"
grep -q "held by: bash -c .*A-start" "$T/mm" && grep -q "waiting: bash -c .*echo B" "$T/mm" || bad "mac-memory did not show who holds and who waits: $(sed -n 6,9p "$T/mm")"
grep -q "^free memory   90%" "$T/mm" && grep -q "^swap " "$T/mm" && grep -q "^free disk " "$T/mm" && grep -qE "^ +[0-9.]+ (MB|GB)  " "$T/mm" || bad "mac-memory screen is missing a line"
: >"$T/A.go" # A ends only now, so the screen above was read while A held, however slow the Mac is
wait $a $b $c
[ "$(tr '\n' ' ' <"$T/order")" = "A-start A-end B C " ] || bad "commands did not take turns in the order they came: $(tr '\n' ' ' <"$T/order")"
grep -q '^heavy: waiting: "bash -c .* has had the turn' "$T/errb" && grep -q "^heavy: your turn" "$T/errb" || bad "the waiter did not say it was waiting: $(cat "$T/errb")"

out="$(HEAVY_WAIT_SECS=3 "$H" "$H" "$H" echo nested 2>"$T/err")"; rc=$?
[ "$rc" = 0 ] && [ "$out" = nested ] && [ ! -s "$T/err" ] || bad "heavy inside heavy did not pass straight through (rc $rc: $(cat "$T/err"))"
out="$(HEAVY_WAIT_SECS=3 "$H" bash -c "'$H' echo deeper" 2>&1)"; [ "$out" = deeper ] || bad "heavy under a shell inside heavy queued behind itself: $out"
out="$(HEAVY_WAIT_SECS=3 "$H" env -u HEAVY_HELD "$H" echo bare 2>&1)"; [ "$out" = bare ] || bad "heavy under heavy with a cleared environment queued behind its own parent: $out"
# Detached from the outer command (no longer its descendant), so only the inherited mark can tell.
HEAVY_WAIT_SECS=3 "$H" bash -c "( (sleep 0.3; '$H' echo detached >'$T/detached' 2>&1) & ); sleep 2"
[ "$(cat "$T/detached" 2>/dev/null)" = detached ] || bad "a detached child of a heavy command queued behind its own parent: $(cat "$T/detached" 2>/dev/null)"

# A holder killed outright: its command is stopped, and the next one takes over.
"$H" bash -c "echo \$\$ >'$T/victim.pid'; exec sleep 40" & a=$!
until_true '[ -s "$T/victim.pid" ]' || bad "victim never started"
kill -9 "$a"; wait $a 2>/dev/null
until_true 'gone "$(cat "$T/victim.pid")"' || bad "the command of a killed wrapper kept running"
out="$(HEAVY_WAIT_SECS=5 "$H" echo next 2>/dev/null)"; [ "$out" = next ] || bad "a dead holder's turn was not taken over"

# TERM (a hook or tool time-out) stops the whole tree and frees the turn.
"$H" bash -c "sleep 41 & echo \$! >'$T/grand.pid'; wait" & a=$!
until_true '[ -s "$T/grand.pid" ]' || bad "grandchild never started"
kill -TERM "$a"; wait $a 2>/dev/null; rc=$?
[ "$rc" = 143 ] || bad "TERM to heavy gave exit $rc, not 143"
until_true 'gone "$(cat "$T/grand.pid")"' || bad "a grandchild outlived TERM"
[ "$(records)" = 0 ] || bad "TERM left a record behind"

# What a finished command leaves running in its group is stopped; a process in its own session is not.
"$H" bash -c "sleep 42 >/dev/null 2>&1 & echo \$! >'$T/left.pid'" 2>"$T/err"
gone "$(cat "$T/left.pid")" && grep -q "stopped 1 process" "$T/err" || bad "a leftover background process was not stopped: $(cat "$T/err")"
"$H" python3 -c 'import subprocess,sys; p=subprocess.Popen(["sleep","43"],start_new_session=True,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL); open(sys.argv[1],"w").write(str(p.pid))' "$T/own.pid"
gone "$(cat "$T/own.pid")" && bad "a process that started its own session was stopped"
# The same when the command stays up long enough to be seen as its parent.
"$H" python3 -c 'import subprocess,sys,time; p=subprocess.Popen(["sleep","47"],start_new_session=True,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL); open(sys.argv[1],"w").write(str(p.pid)); time.sleep(1)' "$T/own2.pid"
gone "$(cat "$T/own2.pid")" && bad "a helper in its own session was stopped when its parent stayed up a second"

# ── a command that never ends does not keep the turn ─────────────────────────
HEAVY_MAX_SECS=1 HEAVY_GRACE_SECS=1 HEAVY_WAIT_SECS=5 "$H" bash -c "sleep 44 & echo \$! >'$T/hung.pid'; wait" 2>"$T/err"; rc=$?
[ "$rc" = 77 ] && grep -q 'NAMED STOP \[HEAVY_RAN_TOO_LONG\] stopped "bash .* for time .*not a test failure' "$T/err" || bad "a command past its time was not a named stop (rc $rc: $(cat "$T/err"))"
[ -s "$T/hung.pid" ] && gone "$(cat "$T/hung.pid")" || bad "what the timed-out command started is still running"
[ "$(records)" = 0 ] || bad "a timed-out command left a record behind"
# A holder whose heavy is stopped (Ctrl-Z) cannot stop itself: the next one does, and takes the turn.
HEAVY_MAX_SECS=1 "$H" bash -c "echo \$\$ >'$T/frozen.pid'; exec sleep 45" 2>/dev/null & a=$!
until_true '[ -s "$T/frozen.pid" ]' || bad "the holder to freeze never started"
kill -STOP "$a"
out="$(HEAVY_OVERDUE_SECS=0 HEAVY_GRACE_SECS=1 HEAVY_WAIT_SECS=20 "$H" echo took-over 2>"$T/err")"; rc=$?
[ "$rc" = 0 ] && [ "$out" = took-over ] && grep -q "past its time limit" "$T/err" || bad "a frozen holder kept the turn (rc $rc: $(cat "$T/err"))"
kill -CONT "$a" 2>/dev/null; kill -KILL "$a" 2>/dev/null; wait $a 2>/dev/null
until_true 'gone "$(cat "$T/frozen.pid")"' || bad "the frozen holder's command is still running"
# A holder that ignores TERM is killed. One within its limit is never signalled.
holder() { # pid max-seconds: a turn record for a process of this test
  rm -rf "$T/st"; mkdir -p "$T/st/heavy"
  printf '{"pid": %s, "start": "%s", "cmd": "fake hung", "slots": 2, "awake": %s, "max": %s}' "$1" "$(LC_ALL=C ps -o lstart= -p "$1")" \
    "$(/usr/bin/python3 -c 'import time; print(time.clock_gettime(time.CLOCK_UPTIME_RAW) - 100)')" "$2" >"$T/st/heavy/heavy-cmd.$1"; }
bash -c "trap '' TERM; exec sleep 46" >/dev/null 2>&1 & echo $! >"$T/deaf.pid"; disown
holder "$(cat "$T/deaf.pid")" 1000
HEAVY_OVERDUE_SECS=0 HEAVY_WAIT_SECS=1 "$H" true 2>"$T/err"; rc=$?
[ "$rc" = 75 ] && grep -q "stopped for time within" "$T/err" && ! gone "$(cat "$T/deaf.pid")" || bad "a holder inside its limit was touched (rc $rc: $(cat "$T/err"))"
holder "$(cat "$T/deaf.pid")" 1
out="$(HEAVY_OVERDUE_SECS=0 HEAVY_GRACE_SECS=1 HEAVY_WAIT_SECS=20 "$H" echo took-over 2>"$T/err")"; rc=$?
[ "$rc" = 0 ] && [ "$out" = took-over ] && gone "$(cat "$T/deaf.pid")" || bad "an overdue holder that ignores TERM kept the turn (rc $rc: $(cat "$T/err"))"

# ── a reused number never blocks ─────────────────────────────────────────────
rm -rf "$T/st"; mkdir -p "$T/st/heavy"
printf '{"pid": 1, "start": "Wed Jan  1 00:00:00 2020", "cmd": "long gone", "slots": 2}' >"$T/st/heavy/heavy-cmd.1"
out="$(HEAVY_WAIT_SECS=2 "$H" echo free 2>"$T/err")"; rc=$?
[ "$rc" = 0 ] && [ "$out" = free ] || bad "a record whose number now belongs to root's process blocked (rc $rc: $(cat "$T/err"))"
printf '{"pid": 1, "start": "%s", "cmd": "still here", "slots": 2}' "$(LC_ALL=C ps -o lstart= -p 1)" >"$T/st/heavy/heavy-cmd.1"
HEAVY_WAIT_SECS=1 "$H" true 2>"$T/err"; rc=$?
[ "$rc" = 75 ] && grep -q "still here" "$T/err" || bad "a root process with the record's start time was called dead (rc $rc: $(cat "$T/err"))"
rm -rf "$T/st"

# Every process reads one clock for the whole Mac. On a clock counted from each process's own start, a command that
# had waited past the limit read a holder that began a second ago as overdue, and stopped it (23 Dec 2026).
"$H" bash -c 'cat "$MAC_WINDOW_STATE"/heavy/heavy-cmd.*' >"$T/awake" 2>"$T/err"
/usr/bin/python3 -c 'import json,sys,time; sys.exit(abs(json.load(open(sys.argv[1]))["awake"] - time.clock_gettime(time.CLOCK_UPTIME_RAW)) > 60)' "$T/awake" 2>>"$T/err" || bad "a turn's start is not on the Mac's own clock: $(cat "$T/awake" "$T/err")"

# ── one command's own limits ─────────────────────────────────────────────────
cat >"$T/unit.py" <<'EOF'
import importlib.machinery, importlib.util, os, sys
sys.dont_write_bytecode = True
loader = importlib.machinery.SourceFileLoader("heavy", sys.argv[1])
heavy = importlib.util.module_from_spec(importlib.util.spec_from_loader("heavy", loader))
loader.exec_module(heavy)
def got(**env):
    for k in ("HEAVY_LIMIT_MB", "HEAVY_MAX_SECS"):
        os.environ.pop(k, None)
    os.environ.update(env)
    return heavy.limits()
assert got() == (3072, 2700), got()
for junk in ("junk", "0", "-5", ""):
    assert got(HEAVY_LIMIT_MB=junk, HEAVY_MAX_SECS=junk) == (3072, 2700), junk
assert got(HEAVY_LIMIT_MB="4096", HEAVY_MAX_SECS="7200") == (4096, 7200), got(HEAVY_LIMIT_MB="4096", HEAVY_MAX_SECS="7200")
assert got(HEAVY_LIMIT_MB="999999", HEAVY_MAX_SECS="999999") == (5120, 10800), "no ceiling"
EOF
/usr/bin/python3 -I "$T/unit.py" "$H" >"$T/err" 2>&1 || bad "limits: $(tail -1 "$T/err")"

# A real terminal: keyboard input reaches the command and Ctrl-C ends it.
cat >"$T/ttyrun.py" <<'EOF'
import os, pty, select, signal, sys, time
def run(argv, typed, until):
    pid, fd = pty.fork()
    if pid == 0:
        os.execv(argv[0], argv)
    out, end, sent = b"", time.time() + 15, False
    while time.time() < end:
        if select.select([fd], [], [], 0.1)[0]:
            try:
                chunk = os.read(fd, 1000)
            except OSError:
                break
            if not chunk:
                break
            out += chunk
        if until in out and not sent:
            time.sleep(0.5); os.write(fd, typed); sent = True   # let the command reach its read or sleep
    for _ in range(50):                       # the terminal can close a moment before the exit is there
        done, status = os.waitpid(pid, os.WNOHANG)
        if done:
            break
        time.sleep(0.1)
    if not done:
        os.kill(pid, signal.SIGKILL); os.waitpid(pid, 0); return out, "hung"
    return out, os.waitstatus_to_exitcode(status)
H = sys.argv[1]
out, rc = run([H, "bash", "-c", 'echo ready; read x; echo "got=$x"'], b"typed\n", b"ready")
assert b"got=typed" in out and rc == 0, ("keyboard input", out, rc)
out, rc = run([H, "bash", "-c", 'echo ready; sleep 30; echo survived'], b"\x03", b"ready")
assert rc != "hung" and rc != 0 and b"survived" not in out, ("ctrl-c", out, rc)
EOF
python3 "$T/ttyrun.py" "$H" >"$T/err" 2>&1 || bad "on a terminal: $(tail -1 "$T/err")"

# ── when it must not start ───────────────────────────────────────────────────
refused() { # label expected-words [VAR=value]
  local label="$1" words="$2"; shift 2
  env "$@" HEAVY_WAIT_SECS=1 "$H" touch "$T/ran" >/dev/null 2>"$T/err"; local rc=$?
  [ "$rc" = 75 ] && grep -q "NAMED STOP \[HEAVY_WAITED_TOO_LONG\].*$words" "$T/err" && [ ! -e "$T/ran" ] || bad "$label (rc $rc: $(cat "$T/err"))"
  rm -f "$T/ran"; }
echo 24 >"$T/pct"; refused "started with 24% of memory free" "only 24% of memory is free"
echo 25 >"$T/pct"; HEAVY_WAIT_SECS=1 "$H" true 2>/dev/null || bad "refused with exactly 25% free"
echo junk >"$T/pct"; refused "started when free memory could not be read" "free memory cannot be read"
echo 90 >"$T/pct"
refused "started when free disk could not be read" "free disk space cannot be read" HEAVY_FREE_GB_FILE= HEAVY_DISK_PATH="$T/nowhere"
echo 0.9 >"$T/gb"; refused "started with 0.9 GB of disk" "only 0.9 GB of disk is free" HEAVY_DISK_WAIT_SECS=0
echo junk >"$T/gb"; refused "started when the disk reading was junk" "free disk space cannot be read" HEAVY_DISK_WAIT_SECS=0
echo 1.5 >"$T/gb"
HEAVY_DISK_WAIT_SECS=1 HEAVY_WAIT_SECS=20 "$H" true 2>"$T/err"; rc=$?
[ "$rc" = 0 ] && grep -q "waiting: only 1.5 GB" "$T/err" && grep -q "WARNING: only 1.5 GB of disk is free.*starting anyway" "$T/err" || bad "1.5 GB of disk did not wait and then run with a warning (rc $rc: $(cat "$T/err"))"
HEAVY_DISK_WAIT_SECS=600 HEAVY_WAIT_SECS=1 "$H" true 2>"$T/err"; rc=$?
[ "$rc" = 0 ] && grep -q "starting anyway" "$T/err" || bad "1.5 GB of disk refused when the caller's wait ran out (rc $rc: $(cat "$T/err"))"
echo 2 >"$T/gb"; HEAVY_WAIT_SECS=1 "$H" true 2>"$T/err"; [ $? = 0 ] && [ ! -s "$T/err" ] || bad "2 GB of disk was not simply enough: $(cat "$T/err")"
echo 10 >"$T/gb"

# ── mac-window's scheduled jobs ──────────────────────────────────────────────
bystander job1; bystander job2
job com.example.young "$(cat "$T/job1.pid")"
refused "ran beside a scheduled job that just started" "the scheduled job com.example.young"
job com.example.young "$(cat "$T/job1.pid")" 20
out="$(HEAVY_WAIT_SECS=2 "$H" bash -c "cat '$T/st/heavy/'heavy-cmd.*" 2>"$T/err")"; rc=$?
[ "$rc" = 0 ] && echo "$out" | grep -q '"slots": 1' && grep -q "com.example.young has run for .*starting beside it" "$T/err" || bad "did not run beside a 20-minute-old job with one slot (rc $rc, $out, $(cat "$T/err"))"
job com.example.other "$(cat "$T/job2.pid")" 20
refused "ran as a third beside two scheduled jobs" "the scheduled job com.example"
[ -f "$T/st/heavy/com.example.young" ] && [ -f "$T/st/heavy/com.example.other" ] || bad "removed a mac-window record"
# A dead job's record blocks nothing and is left for mac-window.
rm "$T/st/heavy/com.example.other"; job com.example.young 999999
out="$(HEAVY_WAIT_SECS=2 "$H" echo past 2>/dev/null)"; [ "$out" = past ] || bad "a dead job's record blocked the turn"
[ -f "$T/st/heavy/com.example.young" ] || bad "a dead mac-window record was deleted"
# Inside a scheduled job (this shell is the job): no queue, even with every slot taken, memory still watched.
job com.example.young $$; job com.example.other "$(cat "$T/job2.pid")"
out="$(HEAVY_WAIT_SECS=2 "$H" echo inside 2>&1)"; [ "$out" = inside ] || bad "a command inside a scheduled job queued behind it: $out"
HEAVY_LIMIT_MB=80 "$H" python3 "$T/hog.py" 300 >/dev/null 2>&1; [ $? = 79 ] || bad "inside a scheduled job the memory limit was not applied"
rm "$T/st/heavy/com.example.young" "$T/st/heavy/com.example.other"

# A job that only waits holds no slot (mac-window, post-land-check): it blocks nothing, even just started.
mkdir -p "$T/st/heavy"; printf '{"pid": %s, "slots": 0}' "$(cat "$T/job1.pid")" >"$T/st/heavy/com.example.waits"
out="$(HEAVY_WAIT_SECS=2 "$H" echo free 2>&1)"; [ "$out" = free ] || bad "a job holding no slot blocked a command: $out"
HEAVY_WAIT_SECS=2 "$M" >"$T/mm"; grep -q "com.example.waits" "$T/mm" && bad "mac-memory shows a no-slot job as holding a turn: $(cat "$T/mm")"
# A command run by that job takes a turn like any other: it has no slot to run under.
printf '{"pid": %s, "slots": 0}' "$$" >"$T/st/heavy/com.example.waits"
out="$(HEAVY_WAIT_SECS=2 "$H" bash -c "cat '$T/st/heavy/'heavy-cmd.*" 2>&1)"; echo "$out" | grep -q '"slots": 2' || bad "a command under a no-slot job took no turn of its own: $out"
rm "$T/st/heavy/com.example.waits"
# A job's one heavy step (mac-window take) holds one slot: one command runs beside it at once, never two.
printf '{"pid": %s, "slots": 1, "beside": true}' "$(cat "$T/job1.pid")" >"$T/st/heavy/com.example.step"
out="$(HEAVY_WAIT_SECS=2 "$H" bash -c "cat '$T/st/heavy/'heavy-cmd.*" 2>&1)"; echo "$out" | grep -q '"slots": 1' || bad "did not run beside a heavy step that just started: $out"
job com.example.other "$(cat "$T/job2.pid")" 20
refused "ran as a third beside a heavy step and a job" "the scheduled job com.example"
rm "$T/st/heavy/com.example.step" "$T/st/heavy/com.example.other"

# The turn folder cannot be written (the Codex sandbox): say so and run.
mkdir -p "$T/ro" && chmod 500 "$T/ro"
out="$(MAC_WINDOW_STATE="$T/ro/st" "$H" echo anyway 2>"$T/err")"; rc=$?
[ "$rc" = 0 ] && [ "$out" = anyway ] && grep -q "cannot write the turn queue" "$T/err" || bad "an unwritable turn folder did not warn and run (rc $rc: $(cat "$T/err"))"
# A secret on the command line never reaches the record or the messages.
"$H" bash -c "cat '$T/st/heavy/'heavy-cmd.*" x --token=abc123secret >"$T/rec"
grep -q '"cmd"' "$T/rec" && ! grep -q abc123secret "$T/rec" || bad "a token on the command line was written down"
# mac-memory writes and deletes nothing.
rm -rf "$T/st"; "$M" >/dev/null; [ ! -e "$T/st" ] || bad "mac-memory created the turn folder"
job com.example.dead 999999; printf '{"pid": 999999}' >"$T/st/heavy/heavy-cmd.999999"; "$M" >"$T/mm"
[ -f "$T/st/heavy/heavy-cmd.999999" ] && grep -q "^heavy turn    free" "$T/mm" || bad "mac-memory removed a record or showed a dead holder"

# ── two at once when there is room ───────────────────────────────────────────
export HEAVY_SECOND_SECS=0.3 HEAVY_GRACE_SECS=1 HEAVY_GIVE_WAY_SECS=60
fresh() { rm -rf "$T/st" "$T/order" "$T"/*.go "$T"/{a,b,c,o}.pid "$T"/o.rc "$T"/{a,b,c,o}.err; echo 90 >"$T/pct"; }
running() { [ -s "$T/$1.pid" ]; }
p_b=""   # hold sets p_a, p_b... through eval, which shellcheck cannot see
let_go() { local n; for n in "$@"; do : >"$T/$n.go"; done; }
hold() { # name [VAR=value...]: a heavy command in the background that runs until let go
  local n="$1"; shift
  env "$@" "$H" bash -c "echo \$\$ >'$T/$n.pid'; echo $n >>'$T/order'; while [ -d '$T' ] && [ ! -e '$T/$n.go' ]; do sleep 0.1; done" 2>"$T/$n.err" & eval "p_$n=\$!"; }
said() { until_true "grep -q \"$2\" '$T/$1.err' 2>/dev/null"; }
waits() { said "$1" "$2" && ! running "$1"; } # still in line, and for this reason
ends() { local p="p_$1" rc; wait "${!p}" 2>/dev/null; rc=$?; [ "$rc" = "$2" ]; }
alive_after() { sleep "$1"; shift; local n p; for n in "$@"; do p="p_$n"; kill -0 "${!p}" 2>/dev/null || return 1; done; }

fresh
hold a; until_true 'running a' || bad "the first never started"
hold b; until_true 'running b' || bad "no second command ran beside the first: $(cat "$T/b.err")"
grep -q "starting as the second heavy command, held to 2.0 GB" "$T/b.err" || bad "the second did not say it was held to less: $(cat "$T/b.err")"
grep -q '"limit": 2048' "$T/st/heavy/heavy-cmd.$p_b" && grep -q '"slots": 2' "$T/st/heavy/heavy-cmd.$p_b" || bad "the second's record: $(cat "$T/st/heavy/heavy-cmd.$p_b")"
hold c; waits c "no second slot: two heavy commands already run" || bad "a third was not held back: $(cat "$T/c.err")"
let_go a; until_true 'running c' || bad "the third did not start when the first ended"
let_go b c; ends a 0 && ends b 0 && ends c 0 || bad "two side by side did not both finish well"
[ "$(records)" = 0 ] || bad "two side by side left a record behind"

# The second is really held to the lower limit, not just recorded with it.
cat >"$T/cap.py" <<'EOF'
import importlib.machinery, importlib.util, sys
sys.dont_write_bytecode = True
loader = importlib.machinery.SourceFileLoader("heavy", sys.argv[1])
heavy = importlib.util.module_from_spec(importlib.util.spec_from_loader("heavy", loader))
loader.exec_module(heavy)
heavy.SECOND_LIMIT_MB = 40
sys.argv = ["heavy"] + sys.argv[2:]
sys.exit(heavy.main(sys.argv[1:]))
EOF
fresh; hold a; until_true 'running a' || bad "cap: the first never started"
HEAVY_WAIT_SECS=10 /usr/bin/python3 -I "$T/cap.py" "$H" python3 "$T/hog.py" 300 >/dev/null 2>"$T/err"; rc=$?
[ "$rc" = 79 ] && grep -q "limit 40 MB, because it ran beside another command" "$T/err" || bad "the second was not held to its lower limit (rc $rc: $(cat "$T/err"))"
let_go a; ends a 0 || bad "cap: the first was disturbed"

# When it must stay one.
one_only() { # label words [VAR=value of the second]: with "a" running, a second waits for this reason
  local label="$1" words="$2"; shift 2
  refused "$label" "no second slot: $words" "$@"; }
fresh; hold a HEAVY_LIMIT_MB=4096; until_true 'running a' || bad "the big one never started"
one_only "a second beside a command given more memory" "the running one was given more memory than usual"
let_go a; ends a 0 || bad "the big one failed"
fresh; hold a; until_true 'running a' || bad "one: the first never started"
one_only "a second that asks for more memory than usual" "this one asks for more memory than usual" HEAVY_LIMIT_MB=4096
one_only "a second before the first had time to show its memory" "the running one started under 60s ago" HEAVY_SECOND_SECS=60
# A first that was measured before is not waited for: what it used last time is set aside. Too big, stopped for low
# memory, or no room once that is set aside: one only.
measured() { /usr/bin/python3 -I - "$T/st" "$1" <<'EOF'
import glob, json, sys
base, used = sys.argv[1], json.loads(sys.argv[2])
rec = json.load(open(glob.glob(base + "/heavy/heavy-cmd.*")[0]))
json.dump({rec["key"]: used}, open(base + "/peaks.json", "w"))
EOF
}
SMALL=$((200 * 1024 * 1024)); EIGHT=$((8 * 1024 * 1024 * 1024))
measured "$SMALL" || bad "known size: the running record has no key"
HEAVY_TOTAL_BYTES=$EIGHT HEAVY_SECOND_SECS=60 HEAVY_WAIT_SECS=3 "$H" true 2>"$T/err" || bad "a first known to be small was waited for: $(cat "$T/err")"
measured "$((3 * 1024 * 1024 * 1024))"; one_only "a second beside a first known to be big" "the running one started under 60s ago" HEAVY_SECOND_SECS=60 HEAVY_TOTAL_BYTES=$EIGHT
measured '{"stopped_at": 5}'; one_only "a second beside a first stopped for memory last time" "the running one started under 60s ago" HEAVY_SECOND_SECS=60 HEAVY_TOTAL_BYTES=$EIGHT
measured "$((1900 * 1024 * 1024))"; echo 50 >"$T/pct"
one_only "a second with no room once the first's size is set aside" "only 26% of memory is free" HEAVY_SECOND_SECS=60 HEAVY_TOTAL_BYTES=$EIGHT
echo 90 >"$T/pct"; rm "$T/st/peaks.json"
remembered() { until_true "grep -q '\"open\": $1' '$T/st/second-slot'"; }
# Shut the slot first and wait until that is written down: the running command's own look, taken while 90% was
# still being read, would otherwise open it again behind the test's back.
echo 34 >"$T/pct"; remembered false || bad "34% free did not shut the slot before the 44% check"
echo 44 >"$T/pct"; one_only "a second with 44% free" "only 44% of memory is free (the second slot opens at 45%"
echo junk >"$T/pct"; one_only "a second when free memory cannot be read" "free memory cannot be read"
echo 45 >"$T/pct"; HEAVY_WAIT_SECS=3 "$H" true 2>"$T/err" || bad "no second at exactly 45% free: $(cat "$T/err")"
bystander job3; printf '{"pid": %s, "slots": 1, "beside": true}' "$(cat "$T/job3.pid")" >"$T/st/heavy/com.example.step"
one_only "a second beside a command and a job's heavy step" "a scheduled job holds a slot"
rm "$T/st/heavy/com.example.step"; let_go a; ends a 0 || bad "one: the first failed"
# A record from the heavy before this one carries no limit, so nothing joins it.
holder "$(cat "$T/job3.pid")" 1000; sed -i '' 's/"slots": 2/"slots": 1/' "$T/st/heavy/heavy-cmd.$(cat "$T/job3.pid")"
refused "joined a command started by an older heavy" "started by an older heavy"

# ── down to one, and back to two ─────────────────────────────────────────────
slots() { "$H" --check 2>&1; }
# Nothing running and no room, or no reading: --check says none, as the queue does.
fresh; echo junk >"$T/pct"; slots | grep -q "slots open now: 0 (free memory cannot be read)" || bad "--check with unreadable memory: $(slots)"
refused "started with unreadable memory and nothing running" "free memory cannot be read"
echo 24 >"$T/pct"; slots | grep -q "slots open now: 0 (only 24% of memory is free" || bad "--check with too little memory: $(slots)"
# Nothing running and room to start: two while memory is plentiful, one when the second slot is shut.
fresh; slots | grep -q "slots open now: 2 (90% of memory is free)" || bad "--check on an idle Mac: $(slots)"
echo 30 >"$T/pct"; slots | grep -q "slots open now: 1 (only 30% of memory is free" || bad "--check on an idle Mac short of room for two: $(slots)"
fresh; hold a; until_true 'running a' || bad "gap: the first never started"
remembered true || bad "90% free did not open the second slot"; sleep 0.5
slots | grep -q "slots open now: 2 (90% of memory is free)" || bad "--check with room: $(slots)"
echo 40 >"$T/pct"; sleep 0.5
slots | grep -q "slots open now: 2" || bad "40% free shut a second slot that was open: $(slots)"
echo 34 >"$T/pct"; remembered false || bad "34% free did not shut the second slot"
slots | grep -q "slots open now: 1 (only 34% of memory is free (the second slot opens at 45% and shuts under 35%))" || bad "--check without room: $(slots)"
hold b; waits b "no second slot: only 34%" || bad "a second started with 34% free: $(cat "$T/b.err")"
echo 40 >"$T/pct"; alive_after 0.7 b && ! running b || bad "a shut second slot reopened at 40% free"
echo 46 >"$T/pct"; until_true 'running b' || bad "the second slot did not come back at 46% free"
let_go a b; ends a 0 && ends b 0 || bad "gap: a command failed"

# ── nearly out of memory with two running ────────────────────────────────────
fresh; hold a; until_true 'running a' || bad "low: the first never started"
hold b; until_true 'running b' || bad "low: the second never started"
echo 15 >"$T/pct"; alive_after 0.7 a b || bad "one was stopped at exactly 15% free"
echo 14 >"$T/pct"; ends b 76 || bad "the younger was not stopped at 14% free: $(cat "$T/b.err")"
grep -q "NAMED STOP \[HEAVY_STOPPED_FOR_MEMORY\].*this was the younger one. This is not a test failure: run it again" "$T/b.err" || bad "the low-memory stop did not say what happened: $(cat "$T/b.err")"
until_true 'gone "$(cat "$T/b.pid")"' || bad "the stopped command is still running"
echo 10 >"$T/pct"; alive_after 0.7 a || bad "a command running alone was stopped for low memory: $(cat "$T/a.err")"
# Its rerun does not start second again, until it has finished once on its own.
echo 90 >"$T/pct"; rm -f "$T/b.pid"; hold b
waits b "it was stopped for low memory last time" || bad "a rerun of a command stopped for memory started second again: $(cat "$T/b.err")"
let_go a; ends a 0 || bad "low: the older failed"
until_true 'running b' || bad "the stopped command did not get to run alone: $(cat "$T/b.err")"
hold c; waits c "the running one cannot be joined: it was stopped for low memory last time" || bad "a command that runs alone was joined because it started first: $(cat "$T/c.err")"
let_go c
let_go b; ends b 0 || bad "low: the rerun failed"
rm -f "$T"/{a,b}.{pid,go,err}; hold a; until_true 'running a' || bad "low: the holder after the rerun never started"
hold b; until_true 'running b' || bad "a command that has since finished alone is still kept from running second: $(cat "$T/b.err")"
let_go a b; ends a 0 && ends b 0 || bad "low: the pair after the rerun failed"
fresh; hold a CLAUDE_CODE_SESSION_ATTENDED=0; until_true 'running a' || bad "low: the background one never started"
hold b; until_true 'running b' || bad "low: the interactive one never joined it"
echo 14 >"$T/pct"; ends a 76 && grep -q "this was the background one" "$T/a.err" || bad "the older background command was not the one stopped: $(cat "$T/a.err" "$T/b.err")"
alive_after 0.5 b || bad "the interactive command was stopped too: $(cat "$T/b.err")"
let_go b; ends b 0 || bad "low: the interactive one failed"

# What a command used last time decides whether it fits beside another.
fresh; HEAVY_WAIT_SECS=5 "$H" sleep 0.7 2>"$T/err" || bad "peak: the first run failed: $(cat "$T/err")"
grep -q '[0-9]' "$T/st/peaks.json" || bad "no peak was written down: $(cat "$T/st/peaks.json" 2>&1)"
hold a; until_true 'running a' || bad "peak: the holder never started"
HEAVY_TOTAL_BYTES=1000 HEAVY_WAIT_SECS=1 "$H" sleep 0.7 2>"$T/err"; rc=$?
[ "$rc" = 75 ] && grep -q "last time this command used .*, too much to run beside another" "$T/err" || bad "a command that did not fit last time ran beside another (rc $rc: $(cat "$T/err"))"
HEAVY_TOTAL_BYTES=1000 HEAVY_WAIT_SECS=5 "$H" true 2>"$T/err" || bad "a command with nothing recorded was held back: $(cat "$T/err")"
let_go a; ends a 0 || bad "peak: the holder failed"

# ── one that has to run alone does not hold the empty slot (28 Dec 2026) ─────────────────────────────────────────
# 16:37 that day: two slots open, 62% free, one command running, `npm run -s typecheck` (2.09 GB last time) first in
# line and six behind it, the second slot empty. These run in $T, so a command reads as `bash w.sh . name`.
export HEAVY_TOTAL_BYTES=8589934592
TYPECHECK=2244120576
cat >"$T/w.sh" <<'EOF'
# w.sh folder name: runs until let go, and notes how many of these ran at once
mkdir -p "$1/on"; : >"$1/on/$2.$$"; find "$1/on" -type f | wc -l >>"$1/most"
echo $$ >"$1/$2.pid"; echo "$2" >>"$1/order"
while [ -d "$1" ] && [ ! -e "$1/$2.go" ]; do sleep 0.1; done
rm -f "$1/on/$2.$$"
EOF
cat >"$T/s.sh" <<'EOF'
# one of a stream of small ones: a second long, and the same command every time
mkdir -p "$1/on"; : >"$1/on/s.$$"; find "$1/on" -type f | wc -l >>"$1/most"
echo s >>"$1/order"; sleep 1; rm -f "$1/on/s.$$"
EOF
cat >"$T/learn.py" <<'EOF'
# what heavy would have written down about a command: learn.py heavy peak-bytes seconds command...
import importlib.machinery, importlib.util, os, sys
sys.dont_write_bytecode = True
loader = importlib.machinery.SourceFileLoader("heavy", sys.argv[1])
h = importlib.util.module_from_spec(importlib.util.spec_from_loader("heavy", loader))
loader.exec_module(h)
os.makedirs(h.base_dir(), exist_ok=True)
h.remember_peak(h.peak_key(sys.argv[4:]), int(sys.argv[2]))
h.remember_time(h.peak_key(sys.argv[4:]), float(sys.argv[3]))
EOF
line_up() { local n="$1"; shift; (cd "$T" && exec env "$@" "$H" bash w.sh . "$n") 2>"$T/$n.err" & eval "p_$n=\$!"; }
learn() { (cd "$T" && python3 learn.py "$H" "$2" "$3" bash w.sh . "$1") || bad "could not write down what $1 used"; }
measured() { # the real path: run it once, and heavy writes down what it used and how long it took
  local n; for n in "$@"; do
    line_up "$n"; until_true "running $n" || bad "$n: the measuring run never started: $(cat "$T/$n.err")"
    sleep 0.5; let_go "$n"; ends "$n" 0 || bad "$n: the measuring run failed: $(cat "$T/$n.err")"; rm -f "$T/$n".{pid,go,err}
  done; : >"$T/order"; }
anew() { fresh; rm -rf "$T/on" "$T/most" "$T/stop"; rm -f "$T"/{h,big,q,n,r,slow}.{pid,err}; echo 62 >"$T/pct"; }
occupy() { learn big "$TYPECHECK" 30; line_up h; until_true 'running h' || bad "$1: the holder never started"; sleep 0.5
  line_up big; said big "no second slot: last time this command used 2.1 GB" || bad "$1: the big one is not held to run alone: $(cat "$T/big.err")"; }
waiting() { (cd "$T" && "$H" --status 2>&1); }
shows() { until_true "waiting | grep -q \"$1\""; }
at_most_two() { [ "$(sort -n "$T/most" | tail -1 | tr -d ' ')" -le 2 ] || bad "$1: more than two ran at once: $(tr '\n' ' ' <"$T/most")"; }

anew; measured q r; occupy replay
line_up n; shows "it has no measured run that ended well" || bad "replay: an unmeasured one was not held back: $(waiting)"
out="$(waiting)"
grep -A1 '^  1\. "bash w.sh . big"' <<<"$out" | grep -q "waits: .*no second slot: last time this command used 2.1 GB" || bad "replay: --status does not say why the first in line waits: $out"
grep -A1 '^  2\. "bash w.sh . n"' <<<"$out" | grep -q "waits: 1 other heavy command(s) asked first; it cannot go ahead of the one that has to run alone: it has no measured run that ended well" || bad "replay: --status does not say why the second in line waits: $out"
line_up q; until_true 'running q' || bad "replay: the second slot stayed empty behind the one that has to run alone: $(cat "$T/q.err")"
grep -q "starting as the second heavy command, held to 2.0 GB, ahead of one that has to run alone" "$T/q.err" || bad "replay: it did not say it went ahead: $(cat "$T/q.err")"
# A command is "running" a moment before it writes its name down: wait for the line, then read the order.
until_true 'grep -qx q "$T/order"' || true
! running big && ! running n && [ "$(tr '\n' ' ' <"$T/order")" = "h q " ] || bad "replay: who ran: $(tr '\n' ' ' <"$T/order")"
line_up r; waits r "no second slot: two heavy commands already run" || bad "replay: a third was not held back: $(waiting)"
# --status: at once, without a turn or a place in line, with each waiter's own reason.
before="$(records)"
out="$(cd "$T" && HEAVY_WAIT_SECS=2 "$H" --status 2>"$T/err")"; rc=$?
[ "$rc" = 0 ] && [ ! -s "$T/err" ] && [ "$(records)" = "$before" ] || bad "--status waited for a turn or took a place (rc $rc, records $before then $(records): $(cat "$T/err"))"
for want in '^heavy: running: 2$' '"bash w.sh . h" (.*interactive, pid [0-9]*) for ' '^heavy: waiting, in line order: 3$' \
  '^  1\. "bash w.sh . big"' '^  2\. "bash w.sh . n"' '^  3\. "bash w.sh . r"' '^     waits: .*no second slot: two heavy commands already run$' \
  'small, short commands may go ahead of it for another [0-9]*s$' '^heavy: slots open now: [012] ('; do
  grep -q "$want" <<<"$out" || bad "--status lacks '$want': $out"
done
let_go h; until_true 'gone "$p_h"' || bad "replay: the holder did not end"
# The freed slot goes to the next one known to fit, past the big one and past one never measured.
until_true 'running r' || bad "replay: the freed second slot was not filled again: $(waiting)"
! running big && ! running n || bad "replay: the big one or an unmeasured one started beside another"
let_go q r; until_true 'running big' || bad "replay: the big one did not start once the Mac was its own: $(cat "$T/big.err")"
! running n || bad "replay: something joined the one that runs alone"
let_go big n r; ends h 0 && ends q 0 && ends big 0 && ends n 0 && ends r 0 || bad "replay: a command failed"
at_most_two replay; [ "$(records)" = 0 ] || bad "replay: a record or ticket was left behind"

# The one that has to run alone still gets its turn under a stream of small ones that never lets up.
anew; (cd "$T" && "$H" bash s.sh . 2>"$T/s.err") || bad "stream: the measuring run failed: $(cat "$T/s.err")"
: >"$T/order"; export HEAVY_PASS_SECS=3
occupy stream
(cd "$T" && n=0; while [ ! -e stop ] && [ "$n" -lt 70 ]; do "$H" bash s.sh . 2>>s.err & n=$((n+1)); sleep 0.4; done; wait) & stream=$!
until_true "grep -qx s '$T/order'" || bad "stream: no small one went ahead: $(cat "$T/s.err")"
let_go h
until_true 'running big' || bad "stream: the one that has to run alone was starved: $(waiting | head -12)"
[ ! -e "$T/stop" ] && kill -0 "$stream" 2>/dev/null || bad "stream: the stream had ended, so this proved nothing"
until_true 'grep -qx big "$T/order"' || bad "stream: the big one never wrote its name down"
[ "$(grep -n -m1 -x s "$T/order" | cut -d: -f1)" -lt "$(grep -n -x big "$T/order" | cut -d: -f1)" ] || bad "stream: nothing went ahead first: $(tr '\n' ' ' <"$T/order")"
: >"$T/stop"; let_go big; ends h 0 && ends big 0 || bad "stream: a command failed"
wait "$stream"; at_most_two stream; [ "$(records)" = 0 ] || bad "stream: a record or ticket was left behind"
unset HEAVY_PASS_SECS

# An earlier one that could go takes the free slot first.
anew; measured q r; occupy order
line_up q HEAVY_SECOND_SECS=999; waits q "the running one started under 999s ago" || bad "order: the earlier one is not waiting: $(cat "$T/q.err")"
line_up r; said r "waiting:" || bad "order: the later one is not waiting"
grep -q "2 other heavy command(s) asked first; an earlier one takes the free slot" "$T/r.err" && ! running r || bad "order: a later one went ahead of an earlier one that could go: $(cat "$T/r.err")"
let_go h q big r; ends h 0 && ends q 0 && ends big 0 && ends r 0 || bad "order: a command failed"

# A background command never goes ahead of an interactive one.
anew; measured q; occupy background
line_up q CLAUDE_CODE_SESSION_ATTENDED=0; said q "waiting:" || bad "background: it is not waiting"
grep -q "a background command never goes ahead of an interactive one" "$T/q.err" && ! running q || bad "background: it went ahead of an interactive one: $(cat "$T/q.err")"
let_go h big q; ends h 0 && ends big 0 && ends q 0 || bad "background: a command failed"

# One whose last run was long does not go ahead, and none does once the time is up.
anew; measured q; learn slow 1000000 301; occupy long
line_up slow; said slow "waiting:" || bad "long: it is not waiting"
grep -q "it cannot go ahead of the one that has to run alone: its last run took over 300s" "$T/slow.err" && ! running slow || bad "long: a long one went ahead: $(cat "$T/slow.err")"
line_up q HEAVY_PASS_SECS=0; said q "waiting:" || bad "spent: it is not waiting"
grep -q "the first in line has been passed for long enough, so nothing more goes ahead of it" "$T/q.err" && ! running q || bad "spent: it went ahead after the time was up: $(cat "$T/q.err")"
let_go h big slow q; ends h 0 && ends big 0 && ends slow 0 && ends q 0 || bad "long: a command failed"

# The copy installed before this one writes no such mark on its ticket: nothing goes ahead of it.
anew; measured q; line_up h; until_true 'running h' || bad "old line: the holder never started"; sleep 0.5
bystander old; mkdir -p "$T/st/heavy-queue"
printf '{"pid": %s, "class": "interactive", "cmd": "old heavy", "since": 0}' "$(cat "$T/old.pid")" >"$T/st/heavy-queue/00000000000000000000-1"
line_up q; said q "waiting:" || bad "old line: it is not waiting"
sleep 0.5; grep -q "waiting: 1 other heavy command(s) asked first\. " "$T/q.err" && ! running q || bad "old line: it went ahead of an older heavy's ticket: $(cat "$T/q.err")"
kill "$(cat "$T/old.pid")"; until_true 'running q' || bad "old line: it did not start once the ticket was gone: $(cat "$T/q.err")"
let_go h q; ends h 0 && ends q 0 || bad "old line: a command failed"

# What may go ahead is learnt from real runs: a good one, a long one that failed, one stopped for time. A quick
# failure says nothing.
times() { python3 -c 'import json,sys; print(sorted(int(v) for v in json.load(open(sys.argv[1])).values()))' "$T/st/runtimes.json" 2>/dev/null; }
fresh; "$H" sleep 0.2 || bad "times: the good run failed"
[ "$(times)" = "[0]" ] || bad "a good run's time was not written down: $(times)"
"$H" bash -c 'exit 1'; [ "$(times)" = "[0]" ] || bad "a quick failure was taken as a measured run: $(times)"
HEAVY_PASS_RUN_SECS=0.5 "$H" bash -c 'sleep 1.2; exit 1'; [ "$(times)" = "[0, 1]" ] || bad "a long run that failed still counts as quick: $(times)"
HEAVY_MAX_SECS=1 "$H" sleep 9 2>"$T/err"; rc=$?
[ "$rc" = 77 ] && [ "$(times)" = "[0, 1, 10800]" ] || bad "a command stopped for time still counts as quick (rc $rc: $(times))"

# --status on an idle Mac, with a job's command standing aside, and with records nobody can read.
fresh; out="$("$H" --status 2>&1)"; rc=$?
[ "$rc" = 0 ] && grep -qx "heavy: running: 0" <<<"$out" && grep -qx "heavy: waiting, in line order: 0" <<<"$out" || bad "--status on an idle Mac (rc $rc): $out"
bystander aside; mkdir -p "$T/st/heavy-queue"
printf '{"pid": %s, "class": "background", "under": "com.seq.x"}' "$(cat "$T/aside.pid")" >"$T/st/heavy-queue/00000000000000000000-2"
"$H" --status 2>&1 | grep -q "the scheduled job com.seq.x's next command stands aside" || bad "--status hid a job's command standing aside"
fresh; mkdir -p "$T/st" "$T/elsewhere"; ln -s "$T/elsewhere" "$T/st/heavy-queue"
out="$("$H" --status 2>&1)"; rc=$?
[ "$rc" = 1 ] && grep -q "the slot records cannot be read .*unknown" <<<"$out" || bad "--status on unreadable records (rc $rc): $out"

# Help answers, and any other leading option is refused by name instead of queued as a command.
fresh; "$H" --help | grep -q "heavy --status  " || bad "--help does not name --status"
for opt in --stauts -n --version; do
  HEAVY_WAIT_SECS=2 "$H" "$opt" >"$T/out" 2>"$T/err"; rc=$?
  [ "$rc" = 2 ] && grep -q "unknown option $opt: nothing ran" "$T/err" && [ ! -s "$T/out" ] && [ "$(records)" = 0 ] || bad "$opt was not refused by name (rc $rc: $(cat "$T/err"))"
done
"$H" -- true 2>"$T/err" || bad "a command after -- did not run: $(cat "$T/err")"
unset HEAVY_TOTAL_BYTES; echo 90 >"$T/pct"

# ── interactive or background ────────────────────────────────────────────────
class_of() { env -u CLAUDE_CODE_SESSION_ATTENDED "$@" "$H" bash -c "cat '$T/st/heavy/'heavy-cmd.*" 2>&1 | sed -n 's/.*"class": "\([a-z]*\)".*/\1/p'; }
fresh
is() { local want="$1"; shift; local got; got="$(class_of "$@")"; [ "$got" = "$want" ] || bad "started with '$*' counted as '$got', not $want"; }
is interactive CLAUDE_CODE_SESSION_ATTENDED=1
is background CLAUDE_CODE_SESSION_ATTENDED=0
is background CLAUDE_CODE_ENTRYPOINT=sdk-cli
is background XPC_SERVICE_NAME=ventures.example.job
is interactive XPC_SERVICE_NAME=application.com.apple.Terminal.1
is interactive XPC_SERVICE_NAME=0

# Interactive goes ahead of a background command that asked first.
fresh; hold a HEAVY_LIMIT_MB=4096; until_true 'running a' || bad "line: the holder never started"
hold b CLAUDE_CODE_SESSION_ATTENDED=0 HEAVY_SECOND_SECS=60; said b "waiting:" || bad "the background one is not waiting"
grep -q "waiting: giving way to an interactive session: " "$T/b.err" || bad "the waiting line does not say it is giving way: $(cat "$T/b.err")"
hold c HEAVY_SECOND_SECS=60; said c "waiting:" || bad "the interactive one is not waiting"
let_go a; until_true 'running c' || bad "the interactive one did not get the free turn: $(cat "$T/c.err")"
! running b && [ "$(tr '\n' ' ' <"$T/order")" = "a c " ] || bad "a background command that asked first went ahead: $(cat "$T/order")"
let_go c; until_true 'running b' || bad "the background one never got its turn"
let_go b; ends a 0 && ends b 0 && ends c 0 || bad "line: a command failed"

# While someone's session is open, background work holds one slot at most.
session() { # pid started-ms entrypoint: what Claude Code keeps per open session
  mkdir -p "$T/home/.claude/sessions"; printf '{"pid": %s, "startedAt": %s, "entrypoint": "%s"}' "$1" "$2" "$3" >"$T/home/.claude/sessions/1.json"; }
bystander claude; now_ms="$(( $(date +%s) * 1000 ))"
fresh; session "$(cat "$T/claude.pid")" "$now_ms" cli
hold a CLAUDE_CODE_SESSION_ATTENDED=0; until_true 'running a' || bad "kept: the first background one never started"
hold b CLAUDE_CODE_SESSION_ATTENDED=0; waits b "the second slot is kept for your interactive session" || bad "two background commands ran while a session was open: $(cat "$T/b.err")"
hold c; until_true 'running c' || bad "the interactive one could not use the kept slot: $(cat "$T/c.err")"
let_go c; ends c 0 || bad "kept: the interactive one failed"
alive_after 0.7 b && ! running b || bad "the background one took the kept slot back"
rm "$T/home/.claude/sessions/1.json"; until_true 'running b' || bad "background did not use both slots once no session was open: $(cat "$T/b.err")"
let_go a b; ends a 0 && ends b 0 || bad "kept: a background command failed"
both_background() { # label: two background commands run side by side
  fresh; hold a CLAUDE_CODE_SESSION_ATTENDED=0; until_true 'running a' || bad "$1: the first never started"
  hold b CLAUDE_CODE_SESSION_ATTENDED=0; until_true 'running b' || bad "$1: a slot was kept for nobody: $(cat "$T/b.err")"
  let_go a b; ends a 0 && ends b 0 || bad "$1: a command failed"; }
session "$(cat "$T/claude.pid")" "$now_ms" sdk-cli; both_background "a headless session"
session 999999 "$now_ms" cli; both_background "a closed session"
session "$(cat "$T/claude.pid")" 1000 cli; both_background "a session file whose number was reused"
rm -rf "$T/home/.claude"

# Time spent giving way does not count towards the wait stop, up to its own bound.
fresh; hold a HEAVY_LIMIT_MB=4096; until_true 'running a' || bad "clock: the holder never started"
hold b CLAUDE_CODE_SESSION_ATTENDED=0 HEAVY_WAIT_SECS=1; alive_after 2.5 b || bad "giving way counted towards the wait stop: $(cat "$T/b.err")"
let_go a; until_true 'running b' || bad "clock: the background one never ran"
let_go b; ends a 0 && ends b 0 || bad "clock: a command failed"
fresh; hold a HEAVY_LIMIT_MB=4096; until_true 'running a' || bad "bound: the holder never started"
gives_up() { # label [VAR=value...]: a new command stops waiting by itself, well within 10 s
  local label="$1" w; shift
  env "$@" CLAUDE_CODE_SESSION_ATTENDED=0 "$H" true 2>"$T/err" & w=$!
  until_true "gone $w" || { bad "$label"; kill -TERM "$w"; }
  wait "$w"; [ $? = 75 ] && grep -q "NAMED STOP \[HEAVY_WAITED_TOO_LONG\]" "$T/err" || bad "$label: $(cat "$T/err")"; }
gives_up "gave way past its bound" HEAVY_GIVE_WAY_SECS=2 HEAVY_WAIT_SECS=1
let_go a; ends a 0 || bad "bound: the holder failed"
# Behind other background work nothing is being given way to: the ordinary wait stop holds.
fresh; hold a CLAUDE_CODE_SESSION_ATTENDED=0 HEAVY_LIMIT_MB=4096; until_true 'running a' || bad "own kind: the holder never started"
gives_up "a background wait behind background work never stopped" HEAVY_GIVE_WAY_SECS=600 HEAVY_WAIT_SECS=1
let_go a; ends a 0 || bad "own kind: the holder failed"

# ── a session that has died holds nothing ────────────────────────────────────
cat >"$T/claude.py" <<'EOF'
import os, subprocess, sys, time
env = dict(os.environ, CLAUDE_PID=str(os.getpid()), CLAUDE_CODE_SESSION_ATTENDED=sys.argv[1])
subprocess.Popen(["bash", "-c", sys.argv[2]], env=env, start_new_session=True, stdin=subprocess.DEVNULL)
time.sleep(60)
EOF
launch() { # attended words-in-front-of-heavy: a claude whose shell runs a heavy command "o"
  python3 "$T/claude.py" "$1" "$2 '$H' bash -c 'echo \$\$ >$T/o.pid; while [ -d $T ] && [ ! -e $T/o.go ]; do sleep 0.1; done' 2>'$T/o.err'; echo \$? >'$T/o.rc'" >/dev/null 2>&1 & claude=$!; }
session_dies() { kill -9 "$claude"; wait "$claude" 2>/dev/null; }
fresh; launch 0 ""; until_true 'running o' || bad "orphan: it never started"
session_dies; until_true '[ -s "$T/o.rc" ]' || bad "an orphan kept running"
[ "$(cat "$T/o.rc")" = 80 ] && grep -q "NAMED STOP \[HEAVY_ORPHANED\].*has ended.*It did not finish. This is not a test failure" "$T/o.err" || bad "an orphan was not a named stop (rc $(cat "$T/o.rc"): $(cat "$T/o.err"))"
until_true 'gone "$(cat "$T/o.pid")"' || bad "the orphan's command is still running"
[ "$(records)" = 0 ] || bad "an orphan left a record behind"
fresh; hold a HEAVY_LIMIT_MB=4096; until_true 'running a' || bad "orphan line: the holder never started"
launch 0 ""; said o "waiting:" || bad "orphan line: it never got in line"
session_dies; until_true '[ -s "$T/o.rc" ]' || bad "an orphan stayed in line"
[ "$(cat "$T/o.rc")" = 80 ] && grep -q "still waiting, so nothing ran" "$T/o.err" && ! running o || bad "a waiting orphan was not stopped (rc $(cat "$T/o.rc"): $(cat "$T/o.err"))"
let_go a; ends a 0 || bad "orphan line: the holder failed"
keeps_running() { # label attended words-in-front: its result is still wanted after the session ends
  fresh; launch "$2" "$3"; until_true 'running o' || bad "$1: it never started: $(cat "$T/o.err")"
  session_dies; sleep 1.5
  [ ! -e "$T/o.rc" ] && ! gone "$(cat "$T/o.pid")" || bad "$1 was stopped when the session ended: $(cat "$T/o.err")"
  let_go o; until_true '[ -s "$T/o.rc" ]' && [ "$(cat "$T/o.rc")" = 0 ] || bad "$1 did not finish well: $(cat "$T/o.err")"; }
keeps_running "an attended session's command" 1 ""
keeps_running "a nohup command" 0 "nohup"
keeps_running "a command in its own session" 0 "python3 -c 'import os,sys; os.setsid(); os.execv(sys.argv[1], sys.argv[1:])'"

# ── a helper the command detached with setsid is never taken down with it ────
cat >"$T/kids.sh" <<'EOF'
sleep 60 >/dev/null 2>&1 & echo $! >"$1/$2-kid.pid"
python3 -c 'import os,sys,time; os.setsid(); open(sys.argv[1], "w").write(str(os.getpid())); time.sleep(60)' "$1/$2-help.pid" >/dev/null 2>&1 &
echo $$ >"$1/$2.pid"
while [ -d "$1" ] && [ ! -e "$1/$2.go" ]; do sleep 0.1; done
EOF
detached_survives() { # label name: the ordinary child is stopped, the setsid helper is not
  local help; help="$(cat "$T/$2-help.pid")"
  until_true "gone $(cat "$T/$2-kid.pid")" || bad "$1: an ordinary child was left running"
  sleep 0.5; gone "$help" && bad "$1 took down a helper that had moved to its own session"
  kill "$help" 2>/dev/null; }
fresh; hold a; until_true 'running a' || bad "detached, low: the first never started"
"$H" bash "$T/kids.sh" "$T" b 2>"$T/b.err" & p_b=$!
until_true '[ -s "$T/b-help.pid" ] && running b' || bad "detached, low: the second never started: $(cat "$T/b.err")"
sleep 1.3; echo 14 >"$T/pct"; ends b 76 || bad "detached, low: not stopped: $(cat "$T/b.err")"
detached_survives "the low-memory stop" b
let_go a; ends a 0 || bad "detached, low: the older failed"
# A detached helper that holds real memory (a test's browser) goes with its command; the line is lowered to 40 MB
# here so that a 60 MB one is over it.
sed 's/heavy.SECOND_LIMIT_MB = 40/heavy.SPARE_MB = 40/' "$T/cap.py" >"$T/spare.py"
grep -q "heavy.SPARE_MB = 40" "$T/spare.py" || bad "detached, big: the loader was not written"
fresh; rm -f "$T/big.pid"; hold a; until_true 'running a' || bad "detached, big: the first never started"
/usr/bin/python3 -I "$T/spare.py" "$H" bash -c "python3 -c 'import os,sys; os.setsid(); os.execv(sys.executable, [sys.executable] + sys.argv[1:])' '$T/hog.py' 60 '$T/big.pid' >/dev/null 2>&1 & echo \$\$ >'$T/b.pid'; wait" 2>"$T/b.err" & p_b=$!
until_true '[ -s "$T/big.pid" ] && running b' || bad "detached, big: the second never started: $(cat "$T/b.err")"
sleep 1.3; gone "$(cat "$T/big.pid")" && bad "detached, big: the helper ended before the stop"
echo 14 >"$T/pct"; ends b 76 || bad "detached, big: not stopped: $(cat "$T/b.err")"
until_true "gone $(cat "$T/big.pid")" || { bad "detached, big: a detached helper holding 60 MB was left holding it"; kill "$(cat "$T/big.pid")"; }
let_go a; ends a 0 || bad "detached, big: the older failed"
fresh; rm -f "$T"/o-{kid,help}.pid
python3 "$T/claude.py" 0 "'$H' bash '$T/kids.sh' '$T' o 2>'$T/o.err'; echo \$? >'$T/o.rc'" >/dev/null 2>&1 & claude=$!
until_true '[ -s "$T/o-help.pid" ] && running o' || bad "detached, orphan: it never started: $(cat "$T/o.err")"
sleep 1.3; session_dies; until_true '[ -s "$T/o.rc" ]' && [ "$(cat "$T/o.rc")" = 80 ] || bad "detached, orphan: not stopped: $(cat "$T/o.err")"
detached_survives "the orphan stop" o

# The same for one that used more than the second slot allows (the line is lowered to 40 MB here).
big="echo \$\$ >'$T/o.pid'; python3 '$T/hog.py' 60 '$T/big.pid' & h=\$!; while [ -d '$T' ] && [ ! -e '$T/o.go' ]; do sleep 0.1; done; kill \$h"
fresh; rm -f "$T/big.pid"; /usr/bin/python3 -I "$T/cap.py" "$H" bash -c "$big" 2>"$T/o.err" & p_o=$!
until_true '[ -s "$T/big.pid" ]' || bad "alone, big: the first run never started: $(cat "$T/o.err")"
sleep 1.3; let_go o; wait "$p_o" || bad "alone, big: the first run failed: $(cat "$T/o.err")"
rm -f "$T"/o.{go,pid,err} "$T/big.pid"; /usr/bin/python3 -I "$T/cap.py" "$H" bash -c "$big" 2>"$T/o.err" & p_o=$!
until_true 'running o' || bad "alone, big: the rerun never started: $(cat "$T/o.err")"
hold b; waits b "the running one cannot be joined: last time this command used" || bad "a command that used too much to run beside another was joined: $(cat "$T/b.err")"
let_go o; until_true 'running b' || bad "alone, big: the waiter never started: $(cat "$T/b.err")"
let_go b; wait "$p_o" && ends b 0 || bad "alone, big: a command failed"

# A detached land worker is never stopped for low memory, however much it holds: a land cut off half way is worse.
printf '%s\n' '#!/bin/bash' 'python3 "$2" 60 "$3"' >"$T/land-after"
land="python3 -c 'import os,sys; os.setsid(); os.execv(\"/bin/bash\", [\"bash\"] + sys.argv[1:])' '$T/land-after' --worker '$T/hog.py' '$T/big.pid' >/dev/null 2>&1 & echo \$\$ >'$T/b.pid'; wait"
fresh; rm -f "$T/big.pid"; hold a; until_true 'running a' || bad "land worker: the first never started"
/usr/bin/python3 -I "$T/spare.py" "$H" bash -c "$land" 2>"$T/b.err" & p_b=$!
until_true '[ -s "$T/big.pid" ] && running b' || bad "land worker: the second never started: $(cat "$T/b.err")"
sleep 1.3; echo 14 >"$T/pct"; ends b 76 || bad "land worker: the command was not stopped: $(cat "$T/b.err")"
sleep 0.5; if gone "$(cat "$T/big.pid")"; then bad "a detached land worker was stopped for low memory"; else kill "$(cat "$T/big.pid")"; fi
let_go a; ends a 0 || bad "land worker: the older failed"

# A process list that cannot be read: which detached one is a land worker is unknown, so every one is left.
{ sed '/^sys.argv = /,$d' "$T/spare.py"; cat <<'EOF'
real = heavy.subprocess.run
def blind(argv, *a, **k):
    if argv[0] == "/bin/ps":
        raise OSError("test: the process list cannot be read")
    return real(argv, *a, **k)
heavy.subprocess.run = blind
sys.argv = ["heavy"] + sys.argv[2:]
sys.exit(heavy.main(sys.argv[1:]))
EOF
} >"$T/blind.py"
helper="python3 -c 'import os,sys; os.setsid(); os.execv(sys.executable, [sys.executable] + sys.argv[1:])' '$T/hog.py' 60 '$T/big.pid' >/dev/null 2>&1 & echo \$\$ >'$T/b.pid'; wait"
fresh; rm -f "$T/big.pid"; hold a; until_true 'running a' || bad "blind: the first never started"
/usr/bin/python3 -I "$T/blind.py" "$H" bash -c "$helper" 2>"$T/b.err" & p_b=$!
until_true '[ -s "$T/big.pid" ] && running b' || bad "blind: the second never started: $(cat "$T/b.err")"
sleep 1.3; echo 14 >"$T/pct"; ends b 76 || bad "blind: the command was not stopped: $(cat "$T/b.err")"
sleep 0.5; if gone "$(cat "$T/big.pid")"; then bad "with no process list a detached process was stopped, which could have been a land worker"; else kill "$(cat "$T/big.pid")"; fi
let_go a; ends a 0 || bad "blind: the older failed"

# What was learnt in one worktree of a repo holds in the next one.
git init -q "$T/repo" && git -C "$T/repo" -c user.name=t -c user.email=t@invalid commit -q --allow-empty -m x &&
  git -C "$T/repo" worktree add -q "$T/wt" -b wt && mkdir "$T/wt/sub" || bad "repo peak: could not build the test repo"
fresh; (cd "$T/repo" && HEAVY_WAIT_SECS=5 "$H" sleep 0.7) 2>"$T/err" || bad "repo peak: the first run failed: $(cat "$T/err")"
hold a; until_true 'running a' || bad "repo peak: the holder never started"
(cd "$T/wt" && HEAVY_TOTAL_BYTES=1000 HEAVY_WAIT_SECS=1 "$H" sleep 0.7) 2>"$T/err"; rc=$?
[ "$rc" = 75 ] && grep -q "last time this command used" "$T/err" || bad "a new worktree did not know what this command used (rc $rc: $(cat "$T/err"))"
(cd "$T/wt/sub" && HEAVY_TOTAL_BYTES=1000 HEAVY_WAIT_SECS=5 "$H" sleep 0.7) 2>"$T/err" || bad "another folder of the repo was taken for the same command: $(cat "$T/err")"
let_go a; ends a 0 || bad "repo peak: the holder failed"

# ── a scheduled job's commands take the job's slot, one at a time ────────────
cat >"$T/job.sh" <<'EOF'
T="$1"; H="$2"; mkdir -p "$T/st/heavy"
printf '{"pid": %s, "slots": 1, "beside": true}' $$ >"$T/st/heavy/com.example.step"
for n in a b; do
  "$H" bash -c "echo \$\$ >'$T/$n.pid'; while [ -d '$T' ] && [ ! -e '$T/$n.go' ]; do sleep 0.1; done" 2>"$T/$n.err" &
  [ "$n" = a ] && while [ -d "$T" ] && [ ! -s "$T/a.pid" ]; do sleep 0.1; done
done
wait
EOF
fresh; bash "$T/job.sh" "$T" "$H" & p_job=$!
until_true 'running a' || bad "job turn: the job's first command never started: $(cat "$T/a.err")"
waits b "one command of the scheduled job com.example.step runs at a time" || bad "two commands of one job ran at once: $(cat "$T/b.err")"
sleep 0.5; out="$("$H" --check)"; echo "$out" | grep -q "slots open now: 2" || bad "--check counted a job and its own command as two holders: $out"
hold c; until_true 'running c' || bad "job turn: nothing could run beside the job's command: $(cat "$T/c.err")"
HEAVY_WAIT_SECS=1 "$H" true 2>"$T/err"; [ $? = 75 ] || bad "a third command ran beside a job's command and another: $(cat "$T/err")"
running b && bad "the job's second command ran as a third"
let_go a; until_true 'running b' || bad "job turn: the job's second command never took the freed slot: $(cat "$T/b.err")"
let_go b c; wait "$p_job"; ends c 0 || bad "job turn: the outside command failed"
# Beside an outside command it is a second command like any other: not when memory is short.
fresh; hold c; until_true 'running c' || bad "job turn, low: the outside command never started"
sleep 0.5; echo 30 >"$T/pct"; bash "$T/job.sh" "$T" "$H" & p_job=$!
waits a "only 30% of memory is free" || bad "a job's command joined another with memory short: $(cat "$T/a.err")"
echo 90 >"$T/pct"; until_true 'running a' || bad "job turn, low: it never started once there was room: $(cat "$T/a.err")"
let_go a c; until_true 'running b' || bad "job turn, low: the job's second command never started"
let_go b; wait "$p_job"; ends c 0 || bad "job turn, low: the outside command failed"

# ── a waiting interactive command goes ahead of a scheduled job's next one ───
# The interactive one polls slowly, so a job's command that did not stand aside would always win.
fresh; CLAUDE_CODE_SESSION_ATTENDED=0 bash "$T/job.sh" "$T" "$H" & p_job=$!
until_true 'running a' || bad "first: the job's first command never started: $(cat "$T/a.err")"
hold c HEAVY_LIMIT_MB=4000 HEAVY_POLL_SECS=2
waits c "asks for more memory than usual" || bad "first: the interactive command was not waiting: $(cat "$T/c.err")"
let_go a; until_true 'running c' || bad "first: the job's next command went ahead of a waiting interactive one: $(cat "$T/c.err")"
running b && bad "first: the job's command ran while the interactive one should go first"
let_go c; until_true 'running b' || bad "first: the job's command never started afterwards: $(cat "$T/b.err")"
[ "$(grep -c 'the scheduled job com.example.step stood aside' "$T/home/Library/Logs/heavy.log" 2>/dev/null)" = 1 ] || bad "first: standing aside was not written down once: $(cat "$T/home/Library/Logs/heavy.log" 2>&1)"
let_go b; wait "$p_job"; ends c 0 || bad "first: the interactive command failed"
# Both slots held by jobs: the job whose command stands aside lends its slot, and the time aside is not a give-up.
fresh; bystander other; job com.example.other "$(cat "$T/other.pid")"
CLAUDE_CODE_SESSION_ATTENDED=0 HEAVY_WAIT_SECS=5 bash "$T/job.sh" "$T" "$H" & p_job=$!
until_true 'running a' || bad "lend: the job's first command never started: $(cat "$T/a.err")"
hold c; waits c "a scheduled job holds a slot" || bad "lend: the interactive command was not waiting: $(cat "$T/c.err")"
let_go a; until_true "grep -qs '\"under\": \"com.example.step\"' '$T/st/heavy-queue/'*" || bad "lend: the job's next command did not stand aside: $(cat "$T/b.err")"
sleep 6; grep -q "HEAVY_WAITED_TOO_LONG" "$T/b.err" && bad "lend: standing aside counted against the job's wait: $(cat "$T/b.err")"
running c && bad "lend: ran beside a job that had only just started"
job com.example.other "$(cat "$T/other.pid")" 20
until_true 'running c' || bad "lend: two jobs held both slots and the interactive command never got one: $(cat "$T/c.err")"
running b && bad "lend: the job's command ran while its slot was lent"
let_go c; until_true 'running b' || bad "lend: the job's command never got its slot back: $(cat "$T/b.err")"
let_go b; wait "$p_job"; ends c 0 || bad "lend: the interactive command failed"
kill "$(cat "$T/other.pid")" 2>/dev/null

# ── a private HOME is still the same Mac (a repair worker's) ─────────────────
# The account's home comes from the password database; here that lookup is pointed at a folder of the test's own.
cat >"$T/acct.py" <<'EOF'
import os, pwd, runpy, sys
real = pwd.getpwuid
def faked(uid):
    entry = list(real(uid))
    entry[5] = os.environ["TEST_ACCOUNT"]
    return pwd.struct_passwd(entry)
pwd.getpwuid = faked
sys.argv = sys.argv[1:]
runpy.run_path(sys.argv[0], run_name="__main__")
EOF
acct="$T/acct"; state="$acct/.local/state/mac-window"; mkdir -p "$acct/.claude/sessions" "$T/one" "$T/two"
at() { local home="$1"; shift; env -u MAC_WINDOW_STATE -u HEAVY_SESSIONS_HOME TEST_ACCOUNT="$acct" HOME="$T/$home" /usr/bin/python3 -I "$T/acct.py" "$@"; }
fresh; rm -rf "$state"
at one "$H" bash -c "echo \$\$ >'$T/a.pid'; while [ -d '$T' ] && [ ! -e '$T/a.go' ]; do sleep 0.1; done" 2>"$T/a.err" &
# shellcheck disable=SC2034 # ends a reads p_a through eval
p_a=$!
until_true 'running a' || bad "private HOME: the first never started: $(cat "$T/a.err")"
HEAVY_SECOND_SECS=60 HEAVY_WAIT_SECS=1 at two "$H" true 2>"$T/err"; rc=$?
[ "$rc" = 75 ] && grep -q "had the turn" "$T/err" || bad "a command with another HOME did not see the running one (rc $rc: $(cat "$T/err"))"
let_go a; ends a 0 || bad "private HOME: the first failed"
printf '{"pid": %s, "startedAt": %s000, "entrypoint": "cli"}' $$ "$(date +%s)" >"$acct/.claude/sessions/1.json"
out="$(at two "$H" --check)"; echo "$out" | grep -q "while a session is open" || bad "a private HOME saw no open session: $out"
at two "$M/../mac-window" take com.example.take $$ 2>"$T/err" && [ -f "$state/heavy/com.example.take" ] || bad "mac-window with another HOME kept its own slots: $(cat "$T/err")"
rm -f "$state/heavy/com.example.take"

# A fenced repair worker (night-repair's sandbox-exec rules) takes its turn in that folder, and writes nothing else there.
cat >"$T/fence.py" <<'EOF'
import runpy, sys
runpy.run_path(sys.argv[1], run_name="fence_test")["fence"](*sys.argv[2:])
EOF
box="$T/box"; mkdir -p "$T/stub" "$T/wt-fence" "$T/common" "$box/home" "$state/pending" "$state/heavy" "$state/heavy-queue"
printf '#!/bin/sh\nexec "$@"\n' >"$T/stub/claude"; chmod +x "$T/stub/claude"
env -u MAC_WINDOW_STATE HOME="$acct" PATH="$T/stub:$PATH" /usr/bin/python3 -I "$T/fence.py" "$ROOT/night-repair" "$T/wt-fence" "$box" "$T/common" || bad "fence: could not write it"
fenced() { env -u MAC_WINDOW_STATE -u HEAVY_SESSIONS_HOME TEST_ACCOUNT="$acct" HOME="$box/home" "$box/claude" "$@"; }
fresh; rm -f "$state/heavy.lock" "$state/peaks.json" "$state/second-slot"
out="$(HEAVY_WAIT_SECS=3 fenced /usr/bin/python3 -I "$T/acct.py" "$H" bash -c "cat '$state/heavy/'heavy-cmd.*" 2>&1)"
echo "$out" | grep -q '"slots": 2' && ! echo "$out" | grep -q "cannot write" || bad "a fenced worker's command took no turn: $out"
at one "$H" bash -c "echo \$\$ >'$T/a.pid'; while [ -d '$T' ] && [ ! -e '$T/a.go' ]; do sleep 0.1; done" 2>"$T/a.err" &
# shellcheck disable=SC2034 # ends a reads p_a through eval
p_a=$!
until_true 'running a' || bad "fence: the outside command never started: $(cat "$T/a.err")"
HEAVY_SECOND_SECS=60 HEAVY_WAIT_SECS=1 fenced /usr/bin/python3 -I "$T/acct.py" "$H" true 2>"$T/err"; rc=$?
[ "$rc" = 75 ] && ! grep -q "cannot write" "$T/err" || bad "a fenced worker's command did not wait its turn (rc $rc: $(cat "$T/err"))"
let_go a; ends a 0 || bad "fence: the outside command failed"
# The fence hides the session folders, so a fenced worker cannot tell whether someone is at the Mac: the second slot stays kept.
fresh; CLAUDE_CODE_SESSION_ATTENDED=0 at one "$H" bash -c "echo \$\$ >'$T/a.pid'; while [ -d '$T' ] && [ ! -e '$T/a.go' ]; do sleep 0.1; done" 2>"$T/a.err" &
# shellcheck disable=SC2034 # ends a reads p_a through eval
p_a=$!
until_true 'running a' || bad "fence, session: the outside command never started: $(cat "$T/a.err")"
CLAUDE_CODE_SESSION_ATTENDED=0 HEAVY_SECOND_SECS=0 HEAVY_WAIT_SECS=2 HEAVY_GIVE_WAY_SECS=2 fenced /usr/bin/python3 -I "$T/acct.py" "$H" true 2>"$T/err"; rc=$?
[ "$rc" = 75 ] && grep -q "kept for your interactive session" "$T/err" || bad "a fenced worker took the slot kept for the open session (rc $rc: $(cat "$T/err"))"
let_go a; ends a 0 || bad "fence, session: the outside command failed"
for f in heavy/com.example.forged pending/com.example.forged heavy-queue/forged second-slot.other; do
  fenced /bin/sh -c "echo x >'$state/$f'" 2>/dev/null; [ -e "$state/$f" ] && bad "a fenced worker wrote mac-window's $f"
done


# What a command used last time is a number whoever can write the slot folder chose. One no measurement can be counts
# for nothing: a lone command read it at its start and died on it.
cat >"$T/peak.py" <<'EOF'
import importlib.machinery, importlib.util, json, os, sys
sys.dont_write_bytecode = True
loader = importlib.machinery.SourceFileLoader("heavy", sys.argv[1])
h = importlib.util.module_from_spec(importlib.util.spec_from_loader("heavy", loader))
loader.exec_module(h)
key, path = h.peak_key(["true"]), os.path.join(h.base_dir(), "peaks.json")
os.makedirs(h.base_dir(), exist_ok=True)
for huge in (-int("9" * 400), int("9" * 400)):          # the long positive one is left in place for the real run
    with open(path, "w") as f:
        json.dump({key: huge}, f)
    if h.peak_refusal(90, key) is not None:
        sys.exit("a number no measurement can be was believed")
EOF
fresh; out="$(python3 "$T/peak.py" "$H" 2>&1)" || bad "a 400-digit peak: $(echo "$out" | tail -1)"
HEAVY_WAIT_SECS=2 "$H" true 2>"$T/err"; rc=$?
[ "$rc" = 0 ] && ! grep -q Traceback "$T/err" || bad "a 400-digit peak stopped the command it was written for (rc $rc: $(tail -1 "$T/err"))"

# A run that failed in its first moments looks small. It never lowers what is known, never clears a stop for memory, and
# never makes an unmeasured command "known to be small", or a full run would be joined as if it were small.
cat >"$T/early.py" <<'EOF'
import json, os, subprocess, sys
heavy, base = sys.argv[1:3]
path, cmd = os.path.join(base, "peaks.json"), ["sh", "-c", "sleep 0.5; exit ${EARLY_RC:-1}"]
def run(rc):
    subprocess.run([heavy] + cmd, env=dict(os.environ, EARLY_RC=str(rc)), stderr=subprocess.DEVNULL)
    return json.load(open(path)) if os.path.exists(path) else {}
if run(1):
    sys.exit("an early failure was written down as a size: %s" % run(1))
key = list(run(0))[0]
for old in (3 * 1024 ** 3, {"stopped_at": 5}):
    json.dump({key: old}, open(path, "w"))
    if run(1).get(key) != old:
        sys.exit("an early failure replaced %s" % (old,))
if run(0).get(key) == old:
    sys.exit("a run that ended well no longer writes its size")
EOF
fresh; rm -f "$T/st/peaks.json"; out="$(python3 "$T/early.py" "$H" "$T/st" 2>&1)" || bad "early failure: $(echo "$out" | tail -1)"
rm -f "$T/st/peaks.json"

# ── a deploy is never cut ────────────────────────────────────────────────────
# Every way heavy stops a command, met by a stand-in deploy: it must finish first, then the stop lands.
mkdir -p "$T/dep"
cat >"$T/dep/wrangler" <<'EOF'
#!/bin/bash
: >"$D.started"
[ -z "${HOG:-}" ] || python3 "$HOG" 100 >/dev/null 2>&1 & hog=$!
sleep "${DEPLOY_SECS:-3}"
[ -z "${HOG:-}" ] || kill "$hog"
: >"$D.done"
EOF
ship="bash '$T/dep/wrangler' pages deploy"
started_d() { until_true "[ -e '$T/$1.started' ]" || bad "deploy $1: it never started: $(cat "$T/$1.err" 2>/dev/null)"; }
finished() { [ -e "$T/$1.done" ]; }

fresh; D="$T/d1" HEAVY_MAX_SECS=1 "$H" bash -c "$ship; sleep 30" 2>"$T/d1.err"; rc=$?
finished d1 || bad "the time limit cut a deploy off (rc $rc: $(cat "$T/d1.err"))"
[ "$rc" = 77 ] && grep -q "is deploying; nothing of it is stopped until the deploy ends" "$T/d1.err" || bad "a deploy past the time limit: rc $rc, $(cat "$T/d1.err")"

fresh; D="$T/d2" HOG="$T/hog.py" HEAVY_LIMIT_MB=40 "$H" bash -c "$ship" 2>"$T/d2.err"; rc=$?
finished d2 && [ "$rc" = 0 ] || bad "the memory limit cut a deploy off (rc $rc: $(cat "$T/d2.err"))"
# The deploy ends between heavy's reading and its stop: a finished deploy is never reported as stopped. A race, so ten.
for n in 1 2 3 4 5 6 7 8 9 10; do
  fresh; D="$T/e$n" DEPLOY_SECS=1.1 HEAVY_SAMPLE_SECS=0.05 HOG="$T/hog.py" HEAVY_LIMIT_MB=40 "$H" bash -c "$ship" 2>"$T/e$n.err"; rc=$?
  finished "e$n" && [ "$rc" = 0 ] || { bad "a deploy that finished over the limit was reported as stopped (round $n, rc $rc)"; break; }
done
# The same moment held open: the deploy is over, its memory not yet back, and the command ends by itself 0.4 s later.
fresh; D="$T/e11" HEAVY_SAMPLE_SECS=0.05 HEAVY_LIMIT_MB=40 "$H" bash -c "python3 '$T/hog.py' 100 & h=\$!; $ship; sleep 0.4; kill \$h" 2>"$T/e11.err"; rc=$?
finished e11 && [ "$rc" = 0 ] || bad "a command on its way out after its deploy was reported as stopped (rc $rc: $(cat "$T/e11.err"))"

fresh; D="$T/d3" "$H" bash -c "$ship; sleep 30" 2>"$T/d3.err" & a=$!
started_d d3; kill -TERM "$a"; { wait "$a"; rc=$?; } 2>/dev/null
finished d3 && [ "$rc" = 143 ] || bad "a stop from outside cut a deploy off, or was lost (rc $rc: $(cat "$T/d3.err"))"

# Told to stop before the deploy began: the hard stop that follows the grace must not land inside it.
fresh; D="$T/d9" HEAVY_GRACE_SECS=2 "$H" bash -c "trap '' TERM; : >'$T/d9.up'; sleep 1; $ship" 2>"$T/d9.err" & a=$!
until_true "[ -e '$T/d9.up' ]" || bad "deploy, early stop: it never started"
kill -TERM "$a"; { wait "$a"; } 2>/dev/null
finished d9 || bad "the hard stop after the grace cut a deploy off: $(cat "$T/d9.err")"

fresh; D="$T/d4" "$H" bash -c "echo \$\$ >'$T/d4.pid'; $ship; exec sleep 30" 2>"$T/d4.err" & a=$!
started_d d4; kill -9 "$a"; { wait "$a"; } 2>/dev/null
until_true 'finished d4' || bad "a killed wrapper's reaper cut a deploy off"
until_true 'gone "$(cat "$T/d4.pid")"' || bad "the reaper left the command running after its deploy"

fresh; D="$T/d5" "$H" bash -c "$ship >/dev/null 2>&1 & sleep 0.5" 2>"$T/d5.err"; rc=$?
finished d5 && [ "$rc" = 0 ] || bad "a deploy left running behind the command was cut off (rc $rc)"

# Another heavy finds the holder long past its limit: it waits for the deploy, it does not kill its way in.
fresh; D="$T/d6" DEPLOY_SECS=9 HEAVY_MAX_SECS=1 "$H" bash -c "$ship" 2>"$T/d6.err" & a=$!
started_d d6; sleep 1.5
HEAVY_SECOND_SECS=999 HEAVY_OVERDUE_SECS=0 HEAVY_GRACE_SECS=1 HEAVY_WAIT_SECS=30 "$H" test -e "$T/d6.done" 2>"$T/err"; rc=$?
[ "$rc" = 0 ] || bad "another command took an overdue holder's turn in the middle of its deploy (rc $rc: $(cat "$T/err"))"
{ wait "$a"; } 2>/dev/null

fresh; hold a; until_true 'running a' || bad "deploy, low memory: the first never started"
D="$T/d7" "$H" bash -c "$ship" 2>"$T/d7.err" & a=$!
started_d d7; echo 14 >"$T/pct"; { wait "$a"; rc=$?; } 2>/dev/null
finished d7 && [ "$rc" = 0 ] || bad "low memory cut a deploy off (rc $rc: $(cat "$T/d7.err"))"
echo 90 >"$T/pct"; let_go a; ends a 0 || bad "deploy, low memory: the other command failed"

fresh; rm -f "$T/o.rc"
python3 "$T/claude.py" 0 "D='$T/d8' '$H' bash -c \"$ship; sleep 30\" 2>'$T/d8.err'; echo \$? >'$T/o.rc'" >/dev/null 2>&1 & claude=$!
started_d d8; session_dies; until_true '[ -s "$T/o.rc" ]' || bad "deploy, orphan: it kept running"
finished d8 && [ "$(cat "$T/o.rc")" = 80 ] || bad "a dead session's deploy was cut off (rc $(cat "$T/o.rc"): $(cat "$T/d8.err"))"

# What counts as a deploy, and that a live process nothing can be read from is left alone.
# A command ended by kill -9 (the hard stop, the system's own memory killer) is passed on, not turned into a crash.
fresh; "$H" bash -c 'kill -9 $$' 2>"$T/d10.err"; rc=$?
[ "$rc" = 137 ] && ! grep -q Traceback "$T/d10.err" || bad "a command ended by kill -9: rc $rc, $(cat "$T/d10.err")"

cat >"$T/words.py" <<'EOF'
import importlib.machinery, importlib.util, os, sys
sys.dont_write_bytecode = True
loader = importlib.machinery.SourceFileLoader("heavy", sys.argv[1])
h = importlib.util.module_from_spec(importlib.util.spec_from_loader("heavy", loader))
loader.exec_module(h)
YES = ["wrangler pages deploy dist", "node /r/node_modules/wrangler/wrangler-dist/cli.js pages deploy dist",
       "npm exec wrangler pages deploy dist", "npx wrangler d1 migrations apply DB --remote",
       "npx wrangler d1 execute DB --remote --file x.sql", "node scripts/deploy/production.mjs",
       "bash scripts/deploy-production.sh", "bash distribution_scripts/deploy_distribution.sh",
       "npm run deploy", "npm run deploy:production", "eas submit --platform ios", "xcrun altool --upload-app -f a.ipa",
       "npm publish"]
NO = ["npx wrangler d1 execute DB --local --file x.sql", "npx wrangler dev", "npm run ship", "npm run build",
      "npm run postdeploy:smoke", "node scripts/post_deploy_smoke_test.js",
      "node /r/node_modules/.bin/vitest run tests/deploy.test.js", "sh -c npm run build && wrangler pages deploy dist",
      "bash -lc wrangler deploy", "grep -r wrangler deploy", "sleep 30"]
wrong = [c for c in YES if not h.deploy_words(c.split())] + [c for c in NO if h.deploy_words(c.split())]
if wrong:
    sys.exit("read wrongly: %s" % wrong)
h.argv_of = lambda pid: None
if not h.deploying([os.getpid()]):
    sys.exit("a live process whose command line cannot be read was taken as safe to cut")
EOF
out="$(python3 "$T/words.py" "$H" 2>&1)" || bad "what counts as a deploy: $out"

# ── an install never reaches another checkout's packages through a linked node_modules ──
# The stand-in npm drops a mark in whatever node_modules it is given: a mark in the shared folder means it got there.
mkdir -p "$T/stub"; printf '#!/bin/bash\nd=.; [ "$1" = --prefix ] && d="$2"\n[ -d "$d/node_modules" ] && : >"$d/node_modules/mark"; echo ran\n' >"$T/stub/npm"; chmod +x "$T/stub/npm"
linked() { K="$(mktemp -d "$T/pkXXXXXX")"; mkdir -p "$K/main/node_modules" "$K/wt"; ln -s "$K/main/node_modules" "$K/wt/node_modules"; }
npmh() { (cd "$K/${IN:-wt}" && PATH="$T/stub:$PATH" "$H" npm "$@" 2>"$T/err"); }
for v in ci install "audit fix"; do
  linked; # shellcheck disable=SC2086  # "audit fix" is two words on purpose
  [ "$(npmh $v)" = ran ] && [ ! -e "$K/main/node_modules/mark" ] && [ ! -L "$K/wt/node_modules" ] || bad "npm $v through a link reached the shared packages"
done
linked; IN=main npmh --prefix "$K/wt" ci >/dev/null; [ ! -e "$K/main/node_modules/mark" ] || bad "npm --prefix ci through a link reached the shared packages"
linked; npmh test >/dev/null; [ -L "$K/wt/node_modules" ] || bad "npm test took the packages link away"
linked; npmh audit fix --package-lock-only >/dev/null; [ -L "$K/wt/node_modules" ] || bad "a lockfile-only update took the packages link away"
linked; chmod a-w "$K/wt"; out="$(npmh ci)"; rc=$?; chmod u+w "$K/wt"
[ "$rc" = 81 ] && [ -z "$out" ] && grep -q 'NAMED STOP \[HEAVY_SHARED_PACKAGES\]' "$T/err" && [ ! -e "$K/main/node_modules/mark" ] || bad "a link that cannot be removed did not stop the install (exit $rc)"

[ "$fail" = 0 ] && echo "PASS: heavy and mac-memory behaviour"
exit "$fail"

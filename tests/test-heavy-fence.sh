#!/bin/bash
# What a fenced repair worker can leave in the slot folder, and what heavy and mac-window then do with it (28 Dec 2026,
# review of PR 505: a link in place of heavy-queue made the next ordinary heavy delete every file in the linked folder).
# Two layers, each tested without the other: night-repair's fence refuses to make the link, and heavy and mac-window
# refuse one that is there anyway. macOS only (sandbox-exec). Private folders only; every command run is `true`.
set -uo pipefail
[ "$(uname)" = Darwin ] || { echo "FAIL: test-heavy-fence.sh needs macOS"; exit 1; }
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
H="$ROOT/heavy"; W="$ROOT/mac-window"; PY=/usr/bin/python3
T="$(mktemp -d)"; T="$(cd "$T" && pwd -P)"
trap 'rm -rf "$T"' EXIT
unset HEAVY_HELD HEAVY_LIMIT_MB HEAVY_MAX_SECS CLAUDE_PID CLAUDE_CODE_ENTRYPOINT
acct="$T/acct"; state="$acct/.local/state/mac-window"; mine="$acct/bin"; box="$T/box"
export HOME="$acct" HEAVY_SESSIONS_HOME="$acct" MAC_WINDOW_STATE="$state" HEAVY_FREE_PCT_FILE="$T/pct" HEAVY_FREE_GB_FILE="$T/gb"
export HEAVY_POLL_SECS=0.1 HEAVY_WAIT_SECS=5 CLAUDE_CODE_SESSION_ATTENDED=1 XPC_SERVICE_NAME=0
echo 90 >"$T/pct"; echo 10 >"$T/gb"
fail=0; bad(){ echo "FAIL: $1"; fail=1; }
fresh() { rm -rf "$state" "$mine"; mkdir -p "$state/heavy" "$state/heavy-queue" "$mine"; echo precious >"$mine/land"; echo precious >"$mine/notes"; }
listing() { find "$mine" -mindepth 1 -exec basename {} \; | sort | tr '\n' ' '; }
intact() { [ "$(listing)" = "$1" ] && [ "$(cat "$mine/land")" = precious ] || bad "$2: her folder now holds [$(listing)], land reads [$(cat "$mine/land" 2>/dev/null)]"; }
run() { # a command given ten seconds; its output in $T/out
  "$@" >"$T/out" 2>&1 & local p=$! _
  for _ in $(seq 1 100); do kill -0 "$p" 2>/dev/null || break; sleep 0.1; done
  kill -9 "$p" 2>/dev/null && echo "HUNG" >>"$T/out"
  wait "$p"; }
clean() { [ "$rc" = 0 ] && ! grep -qE "Traceback|HUNG" "$T/out" || bad "$1 (rc $rc: $(tail -3 "$T/out"))"; }

# ── layer 1: inside night-repair's fence none of it can be made ──
fresh
mkdir -p "$T/stub" "$T/wt" "$T/common" "$box"
printf '#!/bin/sh\nexec "$@"\n' >"$T/stub/claude"; chmod +x "$T/stub/claude"
cat >"$T/fence.py" <<'EOF'
import runpy, sys
runpy.run_path(sys.argv[1], run_name="fence_test")["fence"](*sys.argv[2:])
EOF
PATH="$T/stub:$PATH" $PY -B "$T/fence.py" "$ROOT/night-repair" "$T/wt" "$box" "$T/common" || bad "fence: could not write it"
fenced() { "$box/claude" "$@" >/dev/null 2>&1; }
fenced /bin/ln -s "$mine/land" "$box/l"; [ -L "$box/l" ] || bad "the control failed: no link can be made in the worker's own folder either"
rm -f "$box/l"
fenced /bin/mv "$state/heavy" "$box/old-heavy"; [ -d "$state/heavy" ] && [ ! -e "$box/old-heavy" ] || bad "a fenced worker moved the heavy folder"
fenced /bin/rmdir "$state/heavy-queue"; [ -d "$state/heavy-queue" ] || bad "a fenced worker removed the queue folder"
for n in heavy/heavy-cmd.5 heavy-queue/1-1 heavy.lock peaks.json second-slot .tmp.4242; do
  rm -f "$state/$n"
  fenced /bin/sh -c "echo '{}' >'$state/$n'"; [ -f "$state/$n" ] || bad "a fenced worker cannot write heavy's own $n"
  rm -f "$state/$n"
  fenced /bin/ln -s "$mine/land" "$state/$n"; [ ! -L "$state/$n" ] || bad "a fenced worker made a link at $n"
  rm -f "$state/$n"
  fenced /bin/sh -c "ln -s '$mine/land' '$box/l' && mv '$box/l' '$state/$n'"; [ ! -L "$state/$n" ] || bad "a fenced worker moved a link to $n"
  rm -f "$state/$n" "$box/l"
  fenced /bin/ln "$mine/land" "$state/$n"; [ ! -e "$state/$n" ] || bad "a fenced worker hard linked her file to $n"
  rm -f "$state/$n"
  fenced /usr/bin/mkfifo "$state/$n"; [ ! -p "$state/$n" ] || bad "a fenced worker made a pipe at $n"
  rm -f "$state/$n"
done

# ── layer 2: a link that is there anyway is not followed by an ordinary, unfenced heavy ──
fresh; rmdir "$state/heavy-queue"; ln -s "$mine" "$state/heavy-queue"
run $PY -B "$H" true; rc=$?; clean "with the queue folder swapped for a link"
grep -q "cannot write the turn queue" "$T/out" || bad "a linked queue folder was not named: $(cat "$T/out")"
intact "land notes " "queue folder linked"

fresh; rmdir "$state/heavy"; ln -s "$mine" "$state/heavy"; echo precious >"$mine/heavy-cmd.notes"
run $PY -B "$H" true; rc=$?; clean "with the heavy folder swapped for a link"
grep -q "cannot write the turn queue" "$T/out" || bad "a linked heavy folder was not named: $(cat "$T/out")"
intact "heavy-cmd.notes land notes " "heavy folder linked"

for how in "ln -s" "ln"; do   # the name heavy writes its record to first; exec keeps the process number
  fresh
  run bash -c "$how '$mine/land' '$state/.tmp.'\$\$; exec $PY -B '$H' true"; rc=$?; clean "with a $how waiting at the temporary name"
  grep -q "cannot write" "$T/out" && bad "a $how at the temporary name cost the command its turn: $(cat "$T/out")"
  intact "land notes " "$how at the temporary name"
done

fresh; ln -s "$mine/made" "$state/heavy.lock"
run $PY -B "$H" true; rc=$?; clean "with the lock swapped for a link"
intact "land notes " "lock linked"

fresh   # a waiting command keeps its place by touching its turn file: swapped for a link, her file keeps its time
sleep 30 & other=$!   # both slots are held by somebody else's live command
printf '{"pid": %s, "slots": 2, "since": %s}' "$other" "$(date +%s)" >"$state/heavy/heavy-cmd.1"
touch -t 202001010000 "$mine/notes"; before="$(stat -f %m "$mine/notes")"
HEAVY_WAIT_SECS=4 $PY -B "$H" true >"$T/out" 2>&1 & p=$!
ticket=""
for _ in $(seq 1 50); do ticket="$(find "$state/heavy-queue" -type f | head -1)"; [ -n "$ticket" ] && break; sleep 0.1; done
ln -s "$mine/notes" "$T/swap"; [ -n "$ticket" ] && mv -f "$T/swap" "$ticket"
sleep 1; [ -L "$ticket" ] || bad "ticket linked: the control failed, no link was in the queue while it waited"
[ "$(stat -f %m "$mine/notes")" = "$before" ] || bad "ticket linked: heavy changed the time on her file"
wait "$p"; rc=$?; [ "$rc" = 75 ] || bad "ticket linked: the command did not wait its turn out (rc $rc: $(cat "$T/out"))"
intact "land notes " "ticket linked"
kill "$other" 2>/dev/null; wait "$other" 2>/dev/null

# ── a record of the wrong shape counts for nothing and stops nobody ──
fresh; echo '[]' >"$state/heavy/heavy-cmd.77"   # alone first: this one by itself failed every scheduled heavy job
run $PY -B "$W" take com.example.step $$; rc=$?; clean "mac-window take beside a turn file holding []"
[ -f "$state/heavy/com.example.step" ] || bad "mac-window took no slot beside a turn file holding []: $(cat "$T/out")"

odd() { # every wrong shape a worker can write under heavy's own names
  fresh
  echo '[]' >"$state/heavy/heavy-cmd.77"
  echo '{"pid": [1]}' >"$state/heavy/heavy-cmd.78"
  printf '{"pid": %s, "slots": "two"}' $$ >"$state/heavy/heavy-cmd.79"
  printf '{"pid": %s, "slots": 1, "since": "now"}' $$ >"$state/heavy/heavy-cmd.80"
  head -c 200000 /dev/zero | tr '\0' '[' >"$state/heavy/heavy-cmd.81"
  mkfifo "$state/heavy/heavy-cmd.82" "$state/heavy-queue/1-1"
  echo '{"pid": 99999999999}' >"$state/heavy/heavy-cmd.83"   # too big for os.kill
  printf '{"pid": %s}' "$(printf '%0400d' 0 | tr 0 9)" >"$state/heavy/heavy-cmd.84"   # too big for a float
  printf '{"pid": %s, "slots": 1, "since": %s}' $$ "$(printf '%0400d' 0 | tr 0 9)" >"$state/heavy/heavy-cmd.86"   # in a sum
  echo '[]' >"$state/heavy-queue/1-2"; }
odd
run $PY -B "$H" true; rc=$?; clean "heavy with wrong-shaped records"
odd
run $PY -B "$W" take com.example.step $$; rc=$?; clean "mac-window take with wrong-shaped records"
[ -f "$state/heavy/com.example.step" ] || bad "mac-window took no slot beside wrong-shaped records: $(cat "$T/out")"
odd; echo '[]' >"$state/heavy/com.example.step"
run $PY -B "$W" take com.example.step $$; rc=$?; clean "mac-window take over its own broken record"
odd; echo '[]' >"$state/heavy/com.example.step"
run $PY -B "$W" give com.example.step $$; rc=$?; clean "mac-window give on a broken record"

# A slot count nobody writes is unknown and holds one place. One real holder beside it: the two places are full.
odd; sleep 30 & other=$!
printf '{"pid": %s, "slots": 1}' "$other" >"$state/heavy/com.example.other"
printf '{"pid": %s, "slots": -5}' "$other" >"$state/heavy/heavy-cmd.85"
run $PY -B "$W" take com.example.step $$; rc=$?
[ "$rc" = 75 ] && ! grep -qE "Traceback|HUNG" "$T/out" && [ ! -e "$state/heavy/com.example.step" ] || bad "a turn file saying -5 slots freed a slot (rc $rc: $(tail -3 "$T/out"))"
kill "$other" 2>/dev/null; wait "$other" 2>/dev/null

# mac-window's own liveness check says no to a number no process can have, wherever it came from.
run $PY -B -c 'import importlib.machinery as m, importlib.util as u, sys
l = m.SourceFileLoader("w", sys.argv[1]); w = u.module_from_spec(u.spec_from_loader("w", l)); l.exec_module(w)
sys.exit(int(w.alive(99999999999)))' "$W"; rc=$?; clean "mac-window asked about a pid too big"

[ "$fail" = 0 ] && echo "PASS: nothing planted in the slot folder reaches her files or stops heavy"
exit "$fail"

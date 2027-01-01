#!/bin/bash
# night-shift against a fake `claude`, fake task sheets, a forced clock and scratch dirs: offline, no model, no money.
# Proves: the Stop hook blocks ONCE per turn (ending ✅ or 🔴) while an approved plan has a step no live builder holds, and never
# with no plan, all parked, all waiting on her, a stale plan, a finished plan, another session's plan or inside a night or
# builder session; blitz mode (on, off, 22:00, the 24 h cap, an unreadable flag) blocks at night too and asks for one self wake; night mode starts a detached shift only when the lock is free;
# the night window follows the Mac's zone; the supervisor runs a FRESH session per step on the plan seat (no API key, the
# starting session's config dir), works dependent steps in order, leaves her step alone and puts it on the morning list, parks a
# step after two failures (error kept), stops at the run cap, the 06:30 wall clock, a systemic failure and a refused seat
# (each a NAMED STOP, never "done"), takes no second shift while one holds the lock, counts done-without-proof as failed,
# writes the report and the morning-email section; a failed step (or one parked waiting on nobody) rings Simone once, and a
# ring Boss OS did not take stays owed, is listed and is sent later; `install` appends to Stop hooks, backs up, is idempotent, and leaves an
# unreadable settings.json alone.
set -uo pipefail
HERE="$(cd "$(dirname "$0")/.." && pwd)"; NS="${NS_UNDER_TEST:-$HERE/night-shift}"
W="${KEEP_W:-$(mktemp -d)}"; [ -n "${KEEP_W:-}" ] || trap 'rm -rf "$W"' EXIT
fails=0; passes=0
check() { local label="$1"; shift; if "$@"; then passes=$((passes+1)); else echo "  FAIL $label"; fails=$((fails+1)); fi; }
has() { grep -qF -- "$2" "$1"; }
hasnt() { ! grep -qF -- "$2" "$1"; }
eq() { [ "$1" = "$2" ]; }
count() { grep -c -- "$2" "$1" 2>/dev/null || true; }

export NIGHT_SHIFT_HOME="$W/home" NIGHT_SHIFT_TASKS="$W/tasks" NIGHT_SHIFT_MORNING="$W/morning" NIGHT_SHIFT_CONFIG="$W/cfg.json"
export NIGHT_SHIFT_TZ="America/Chicago" NIGHT_SHIFT_CLAUDE="$W/bin/claude" NIGHT_SHIFT_SPAWN_LOG="$W/spawn.log" NIGHT_SHIFT_NO_CAFFEINATE=1
export WHATS_BROKEN_DIR="$W/wb" BOSS_MORNING_STORE=off
export NIGHT_SHIFT_SCRIPT="$NS" NS CLAUDE_CONFIG_DIR="$W/cfgdir-a" ANTHROPIC_API_KEY="sk-test-never-used" W
unset NIGHT_SHIFT_NOW NIGHT_SHIFT_CHILD NIGHT_SHIFT_QUIET_SECONDS NIGHT_SHIFT_PUSH CLAUDE_CODE_SESSION_ID
NIGHT="2026-12-22T23:00:00"; DAY="2026-12-22T14:00:00"; APPROVED="2026-12-22T16:00:00"
mkdir -p "$W/bin" "$W/beh" "$W/scratch"
# The fake session: reads the prompt on stdin, finds its STEP, then behaves as told by $W/beh/<job>-<step>.
cat > "$W/bin/claude" <<'FAKE'
#!/bin/bash
prompt="$(cat)"
line="$(printf '%s\n' "$prompt" | grep -m1 '^STEP: ')"; job="$(echo "$line" | awk '{print $2}')"; sid="$(echo "$line" | awk '{print $3}')"
echo "$job $sid cfg=${CLAUDE_CONFIG_DIR:-unset} key=${ANTHROPIC_API_KEY:-unset} child=${NIGHT_SHIFT_CHILD:-unset} cwd=$(pwd) args=$*" >> "$W/calls.log"
printf '%s' "$prompt" > "$W/last-prompt.txt"
beh="$(cat "$W/beh/$job-$sid" 2>/dev/null || echo ok)"
case "$beh" in
  ok) echo "ran $sid" > "out-$sid.txt"; python3 "$NS" mark "$job" "$sid" done --proof "echo ran -> out-$sid.txt" >/dev/null; echo '{"result":"ok","is_error":false}';;
  park) python3 "$NS" mark "$job" "$sid" parked --waits her --why "open the Cloudflare billing page and click Upgrade" >/dev/null; echo '{"result":"parked","is_error":false}';;
  fail) echo '{"result":"boom: tool crashed","is_error":true}'; exit 1;;
  limit) echo '{"result":"You have hit your usage limit","is_error":true}'; exit 1;;
  sleep) sleep 30;;
  noproof) sed -i.bak "s/^- \[doing\] $sid /- [done] $sid /" "$NIGHT_SHIFT_TASKS/$job.md"; echo '{"result":"claimed","is_error":false}';;
  slowok) sleep 2; echo "ran $sid" > "out-$sid.txt"; python3 "$NS" mark "$job" "$sid" done --proof "echo ran" >/dev/null; echo '{"result":"ok"}';;
esac
FAKE
chmod +x "$W/bin/claude"

reset() { rm -rf "${W:?}/home" "$W/tasks" "$W/morning" "$W/beh" "$W/calls.log" "$W/spawn.log" "$W/scratch" "$W/wb"; mkdir -p "$W/tasks" "$W/beh" "$W/scratch"; echo '{}' > "$W/cfg.json"; unset NIGHT_SHIFT_NOW; }
# sheet <job> <STATUS word> <approved> <step lines...>
sheet() { local job="$1" st="$2" ap="$3"; shift 3; { echo "STATUS: $st - 2026-12-22"; echo "Goal: test plan"; echo "Dir: $W/scratch"; [ -z "$ap" ] || echo "Approved: $ap"; printf '%s\n' "$@"; } > "$W/tasks/$job.md"; }
# sec <python test on the section d>; listed [alarm line] = a complete 06:25 list for the 22nd
sec() { python3 -c "import json,sys; d=json.load(open(sys.argv[1])); assert $1, d" "$W/morning/night_shift.json"; }
listed() { mkdir -p "$W/wb"; { echo "### list"; [ -z "${1:-}" ] || echo "$1"; echo "- _Night: 1 open checked_"; } > "$W/wb/list-2026-12-22.md"; }
hook() { printf '%s' "$1" | python3 "$NS" hook; }
NEEDS='{"stop_hook_active":false,"last_assistant_message":"done for now\n\n🔴 NEEDS YOU: upgrade Cloudflare","transcript_path":"'"$W"'/cfgdir-b/projects/p/s.jsonl","session_id":"s1"}'
NEEDS_ACTIVE="${NEEDS/\"stop_hook_active\":false/\"stop_hook_active\":true}"
NONEEDS='{"stop_hook_active":false,"last_assistant_message":"all good\n\n✅ nothing needed from you","transcript_path":"'"$W"'/cfgdir-b/projects/p/s.jsonl","session_id":"s1"}'
S1='- [todo] s1 | waits: none | write the first file'
S2='- [todo] s2 | waits: none | write the second file'
SHER='- [todo] s3 | waits: her | upgrade Cloudflare: open the billing page and click Upgrade'
holdlock() { python3 - "$W/home/run.lock" <<'PY' &
import fcntl, sys, time
f = open(sys.argv[1], "a+"); fcntl.flock(f, fcntl.LOCK_EX); time.sleep(8)
PY
}

# ---- the login each run uses (22 Dec 2026: naming the default dir made every run "Not logged in")
reset; sheet j building "$APPROVED" "$S1"; export NIGHT_SHIFT_NOW="$NIGHT"
python3 "$NS" run --config-dir "$HOME/.claude" --job j > /dev/null 2>&1
check "default config dir: left unnamed, so its own login is found" has "$W/calls.log" "j s1 cfg=unset"
reset; sheet j building "$APPROVED" "$S1"; export NIGHT_SHIFT_NOW="$NIGHT"
python3 "$NS" run --config-dir "$W/cfgdir-b" --job j > /dev/null 2>&1
check "any other config dir: named" has "$W/calls.log" "j s1 cfg=$W/cfgdir-b"

# ---- the Stop hook, daytime backstop
reset; export NIGHT_SHIFT_NOW="$DAY"
out="$(hook "$NEEDS")"; check "no plan: no block" eq "$out" ""
sheet j building "$APPROVED" "$S1" "$SHER"; out="$(hook "$NEEDS")"
check "open step + NEEDS YOU: blocks" has <(echo "$out") '"decision": "block"'
check "block names the open step" has <(echo "$out") "j:s1 write the first file"
check "block does not list her step" hasnt <(echo "$out") "Cloudflare"
rm -f "$W/spawn.log"; out="$(hook "$NEEDS_ACTIVE")"; check "stop_hook_active: no second block (never loops)" eq "$out" ""
check "active turn arms the quiet watcher, once" has "$W/spawn.log" "watch --session s1"
check "watcher gets the session's own config dir" has "$W/spawn.log" "--config-dir $W/cfgdir-b"
rm -f "$W/spawn.log"; out="$(hook "$NONEEDS")"; check "a turn ending ✅ with an unheld step is blocked too" has <(echo "$out") '"decision": "block"'
check "turn not ending on NEEDS YOU: no watcher by day" test ! -s "$W/spawn.log"
sheet j building "$APPROVED" '- [parked] s1 | waits: none | x | why: no' '- [done] s2 | waits: none | y | proof: z' "$SHER"
out="$(hook "$NEEDS")"; check "all parked/done/her: no block" eq "$out" ""
sheet j building "$APPROVED" '- [todo] s1 | waits: maybe | unreadable wait value' '- [todo] s2 | waits: outside:cloudflare | x'
out="$(hook "$NEEDS")"; check "unknown or outside wait is never independent" eq "$out" ""
sheet j building "$APPROVED" "$S1"; echo '- [todo] s9 | waits: none | needs s1 first | after: s1' >> "$W/tasks/j.md"
out="$(hook "$NEEDS")"; check "a step behind an open step is not listed" hasnt <(echo "$out") "s9"
sheet j PASS "$APPROVED" "$S1"; out="$(hook "$NEEDS")"; check "a finished job (STATUS PASS) is not worked" eq "$out" ""
sheet j building "" "$S1"; out="$(hook "$NEEDS")"; check "no Approved line: not worked" eq "$out" ""
sheet j building "2026-12-17T10:00:00" "$S1"; out="$(hook "$NEEDS")"; check "a plan approved 5 days ago is not worked" eq "$out" ""
sheet j building "$APPROVED" "$S1"; echo "Night: off" >> "$W/tasks/j.md"; out="$(hook "$NEEDS")"; check "Night: off is respected" eq "$out" ""
sheet j building "$APPROVED" "$S1"; out="$(NIGHT_SHIFT_CHILD=1 hook "$NEEDS")"; check "inside a night session the hook does nothing" eq "$out" ""
out="$(hook 'not json')"; check "garbage on stdin: no block" eq "$out" ""

# ---- night mode, the clock and the zone
reset; sheet j building "$APPROVED" "$S1"
NIGHT_SHIFT_NOW="2026-12-22T22:00:00" python3 "$NS" status > "$W/st.txt"; check "22:00 is night" has "$W/st.txt" "night=True"
NIGHT_SHIFT_NOW="2026-12-23T06:29:00" python3 "$NS" status > "$W/st.txt"; check "06:29 is night" has "$W/st.txt" "night=True"
NIGHT_SHIFT_NOW="2026-12-23T06:30:00" python3 "$NS" status > "$W/st.txt"; check "06:30 is day" has "$W/st.txt" "night=False"
NIGHT_SHIFT_NOW="2026-12-22T21:59:00" python3 "$NS" status > "$W/st.txt"; check "21:59 is day" has "$W/st.txt" "night=False"
NIGHT_SHIFT_NOW="2026-12-23T04:00:00+00:00" python3 "$NS" status > "$W/st.txt"; check "04:00 UTC = 22:00 the day before in Chicago: night" has "$W/st.txt" "night=True"
NIGHT_SHIFT_NOW="2026-12-22T15:00:00+00:00" python3 "$NS" status > "$W/st.txt"; check "15:00 UTC = 09:00 in Chicago: day" has "$W/st.txt" "night=False"
NIGHT_SHIFT_TZ="Asia/Tokyo" NIGHT_SHIFT_NOW="2026-12-22T15:00:00+00:00" python3 "$NS" status > "$W/st.txt"; check "same instant in Tokyo (00:00): night (zone is read, not hard-coded)" has "$W/st.txt" "night=True"
NIGHT_SHIFT_TZ="America/New_York" NIGHT_SHIFT_NOW="2026-12-23T05:45:00-06:00" python3 "$NS" status > "$W/st.txt"; check "the same 05:45 CST is 06:45 in New York: day" has "$W/st.txt" "night=False"
export NIGHT_SHIFT_NOW="$NIGHT"; rm -f "$W/spawn.log"
out="$(hook "$NONEEDS")"
check "night + open step: allows the stop (a shift starts instead)" hasnt <(echo "$out") '"decision"'
check "night: starts a detached run" has "$W/spawn.log" "run --reason night --config-dir $W/cfgdir-b"
sheet j building "$APPROVED" '- [parked] s1 | waits: none | x | why: no'; rm -f "$W/spawn.log"; hook "$NONEEDS" >/dev/null
check "night + everything parked: nothing is started" test ! -s "$W/spawn.log"
sheet j building "$APPROVED" "$S1"; rm -f "$W/spawn.log"; mkdir -p "$W/home"
holdlock; holder=$!; sleep 1; hook "$NONEEDS" >/dev/null
check "night + a shift already running: no second one is spawned" test ! -s "$W/spawn.log"
kill "$holder" 2>/dev/null; wait "$holder" 2>/dev/null

# ---- a `doing` step: only a shift's own dead claim is put back, never one a live session holds
reset; export NIGHT_SHIFT_NOW="$NIGHT"; sheet j building "$APPROVED" '- [doing] s1 | waits: none | a session holds this' '- [doing] s2 | waits: none | a dead shift left this | by: night-shift'
python3 "$NS" run --reason test > "$W/run.out" 2>&1
check "a step a session holds is left alone" has "$W/tasks/j.md" "- [doing] s1 | waits: none | a session holds this"
check "…and is named as held" has "$W/run.out" "HELD j s1"
check "no night session is started on it" eq "$(count "$W/calls.log" '^j s1 ')" 0
check "a dead shift's claim is put back and worked" has "$W/tasks/j.md" "- [done] s2 "
reset; sheet j building "$APPROVED" "$S1" "$S2"
NIGHT_SHIFT_CHILD=1 python3 "$NS" mark j s1 doing > /dev/null; python3 "$NS" mark j s2 doing > /dev/null
check "a night session's doing mark is its shift's claim" has "$W/tasks/j.md" "- [doing] s1 | waits: none | write the first file | by: night-shift"
check "a session's doing mark claims nothing for a shift" eq "$(grep -c '^- \[doing\] s2 .*by: night-shift' "$W/tasks/j.md")" 0
reset; export NIGHT_SHIFT_NOW="$NIGHT"; sheet j building "$APPROVED" "$S1"; echo fail > "$W/beh/j-s1"; echo '{"max_runs":1}' > "$W/cfg.json"
python3 "$NS" run --reason test > "$W/run.out" 2>&1; NIGHT_SHIFT_NOW="2026-12-23T06:30:00" python3 "$NS" report > "$W/rep.out" 2>&1
check "a night that finished nothing reports OUTPUT 0 steps, whatever it ran" has "$W/rep.out" "OUTPUT 0 night-shift steps done with proof (1 runs reported)"

# ---- the supervisor: the live-proof shape (2 independent steps + 1 waiting on her)
reset; export NIGHT_SHIFT_NOW="$NIGHT"; sheet j building "$APPROVED" "$S1" "$S2" "$SHER"
python3 "$NS" run --reason test --config-dir "$W/cfgdir-a" > "$W/run.out" 2>&1; rc=$?
check "run exits 0 when the independent steps are all done" eq "$rc" 0
check "step 1 done with its own proof" has "$W/tasks/j.md" "- [done] s1 | waits: none | write the first file | proof: echo ran -> out-s1.txt"
check "step 2 done" has "$W/tasks/j.md" "- [done] s2 "
check "her step untouched" has "$W/tasks/j.md" "- [todo] s3 | waits: her |"
check "both scratch files were written" test -f "$W/scratch/out-s1.txt" -a -f "$W/scratch/out-s2.txt"
check "a FRESH session per step (two calls)" eq "$(wc -l < "$W/calls.log" | tr -d ' ')" 2
check "session runs in the plan's Dir" has "$W/calls.log" "cwd=$(cd "$W/scratch" && pwd -P)"
check "session sees NO API key (plan seat only)" hasnt "$W/calls.log" "sk-test-never-used"
check "session uses the starting session's config dir" has "$W/calls.log" "cfg=$W/cfgdir-a"
check "session is marked as a night child" has "$W/calls.log" "child=1"
check "session runs dontAsk" has "$W/calls.log" "--permission-mode dontAsk"
check "session cannot use Chrome" has "$W/calls.log" "mcp__claude-in-chrome"
check "session cannot use either Gmail" has "$W/calls.log" "mcp__claude_ai_Gmail_da442830"
check "session cannot use land --owner" has "$W/calls.log" "Bash(land --owner:*)"
check "prompt carries the safety rules" has "$W/last-prompt.txt" "NEVER (a fixed list"
check "prompt carries the task sheet" has "$W/last-prompt.txt" "upgrade Cloudflare"
rep="$W/home/2026-12-23.md"
check "morning report written for the morning it ends" test -f "$rep"
check "report lists done with proof" has "$rep" "j s1: write the first file -- proof: echo ran -> out-s1.txt"
check "report lists her step with the page and click" has "$rep" "open the billing page and click Upgrade"
check "run output says DONE" has "$W/run.out" "DONE every step is done"
check "morning-email section written" test -f "$W/morning/night_shift.json"
check "morning section has the shape boss-os reads" python3 -c "
import json,sys; d=json.load(open('$W/morning/night_shift.json'))
assert d['section']=='night_shift' and d['title'].strip() and d['decide']==[] and d['at'].endswith('Z') and any('2 step' in l for l in d['lines']) and any('Cloudflare' in l for l in d['lines'])"
python3 "$NS" run --reason test > "$W/run2.out" 2>&1; check "a second run with nothing open starts no session" eq "$(wc -l < "$W/calls.log" | tr -d ' ')" 2

# ---- dependency order, run cap, wall clock
reset; export NIGHT_SHIFT_NOW="$NIGHT"; sheet j building "$APPROVED" '- [todo] s2 | waits: none | second | after: s1' "$S1"
python3 "$NS" run --reason test > "$W/run.out" 2>&1
check "s1 runs before s2 although s2 is listed first" eq "$(awk '{print $2}' "$W/calls.log" | tr '\n' ' ')" "s1 s2 "
reset; export NIGHT_SHIFT_NOW="$NIGHT"; echo '{"max_runs":1}' > "$W/cfg.json"; sheet j building "$APPROVED" "$S1" "$S2"
python3 "$NS" run --reason test > "$W/run.out" 2>&1; rc=$?
check "run cap: exit 75, not 0" eq "$rc" 75
check "run cap: NAMED STOP RUN_CAP" has "$W/run.out" "NAMED STOP [RUN_CAP]"
check "run cap: exactly one session ran" eq "$(wc -l < "$W/calls.log" | tr -d ' ')" 1
check "run cap: the unreached step is reported as not reached" has "$W/home/2026-12-23.md" "j s2: write the second file"
reset; export NIGHT_SHIFT_NOW="2026-12-23T06:29:58"; sheet j building "2026-12-23T01:00:00" "$S1" "$S2"; echo slowok > "$W/beh/j-s1"
python3 "$NS" run --reason test > "$W/run.out" 2>&1; rc=$?
check "06:30 wall clock: exit 75" eq "$rc" 75
check "06:30 wall clock: NAMED STOP WALL_CLOCK" has "$W/run.out" "NAMED STOP [WALL_CLOCK]"
check "06:30 wall clock: the second step was not started" eq "$(wc -l < "$W/calls.log" | tr -d ' ')" 1

# ---- failures: two fails parks the step with the error; systemic; seat; no proof; timeout
reset; export NIGHT_SHIFT_NOW="$NIGHT"; sheet j building "$APPROVED" "$S1" "$S2"; echo fail > "$W/beh/j-s1"
python3 "$NS" run --reason test > "$W/run.out" 2>&1; rc=$?
check "same step failing twice: parked" has "$W/tasks/j.md" "- [parked] s1 "
check "parked step keeps the error" has "$W/tasks/j.md" "night-shift: failed 2 times, last: session error rc=1: boom: tool crashed"
check "the step was tried exactly twice" eq "$(count "$W/calls.log" '^j s1 ')" 2
check "the next independent step still ran" has "$W/tasks/j.md" "- [done] s2 "
check "failure is in the report with its cause" has "$W/home/2026-12-23.md" "failed 2 times"
reset; export NIGHT_SHIFT_NOW="$NIGHT"; sheet j building "$APPROVED" "$S1" "$S2" '- [todo] s4 | waits: none | fourth'; for s in s1 s2 s4; do echo fail > "$W/beh/j-$s"; done
python3 "$NS" run --reason test > "$W/run.out" 2>&1; rc=$?
check "three unfinished sessions in a row: SYSTEMIC stop, exit 75" eq "$rc.$(count "$W/run.out" 'NAMED STOP \[SYSTEMIC\]')" "75.1"
check "systemic: the later step was not burned" has "$W/tasks/j.md" "- [todo] s4 "
reset; export NIGHT_SHIFT_NOW="$NIGHT"; sheet j building "$APPROVED" "$S1" "$S2"; echo limit > "$W/beh/j-s1"
python3 "$NS" run --reason test > "$W/run.out" 2>&1; rc=$?
check "usage limit: SEAT_UNAVAILABLE, exit 75" eq "$rc.$(count "$W/run.out" 'NAMED STOP \[SEAT_UNAVAILABLE\]')" "75.1"
check "usage limit: the step goes back to todo, not charged a failure" has "$W/tasks/j.md" "- [todo] s1 | waits: none | write the first file"
check "usage limit: no second session was tried" eq "$(wc -l < "$W/calls.log" | tr -d ' ')" 1
reset; export NIGHT_SHIFT_NOW="$NIGHT"; sheet j building "$APPROVED" "$S1"; echo noproof > "$W/beh/j-s1"
python3 "$NS" run --reason test > "$W/run.out" 2>&1
check "done with no proof is a failure, never a pass (parked after two)" has "$W/tasks/j.md" "- [parked] s1 "
check "no-proof cause is named" has "$W/tasks/j.md" "done without proof"
reset; export NIGHT_SHIFT_NOW="$NIGHT"; echo '{"step_minutes":0.03}' > "$W/cfg.json"; sheet j building "$APPROVED" "$S1"; echo sleep > "$W/beh/j-s1"
python3 "$NS" run --reason test > "$W/run.out" 2>&1
check "a session past its cap is killed and the step parked with the cause" has "$W/tasks/j.md" "timed out after"
reset; export NIGHT_SHIFT_NOW="$NIGHT"; sheet j building "$APPROVED" "$S1" "$S2"; echo park > "$W/beh/j-s1"
python3 "$NS" run --reason test > "$W/run.out" 2>&1
check "a session that parks its step for her: step waits her with the click" has "$W/tasks/j.md" "- [parked] s1 | waits: her | write the first file | why: open the Cloudflare billing page and click Upgrade"
check "a parked step is not retried" eq "$(count "$W/calls.log" '^j s1 ')" 1
check "and it lands on the morning list" has "$W/home/2026-12-23.md" "open the Cloudflare billing page"

# ---- the lock: a held lock stops a second shift before any session
reset; export NIGHT_SHIFT_NOW="$NIGHT"; sheet j building "$APPROVED" "$S1"; mkdir -p "$W/home"
holdlock; holder=$!; sleep 1
python3 "$NS" run --reason test > "$W/run.out" 2>&1; rc=$?
check "lock held: exit 73 ALREADY_RUNNING" eq "$rc.$(count "$W/run.out" 'NAMED STOP \[ALREADY_RUNNING\]')" "73.1"
check "lock held: no session started" test ! -e "$W/calls.log"
kill "$holder" 2>/dev/null; wait "$holder" 2>/dev/null

# ---- the real path: the hook itself starts a detached shift that works the step (no spawn log)
reset; export NIGHT_SHIFT_NOW="$NIGHT"; sheet j building "$APPROVED" "$S1"; unset NIGHT_SHIFT_SPAWN_LOG
hook "$NONEEDS" >/dev/null
for _ in $(seq 1 40); do grep -q "^- \[done\] s1 " "$W/tasks/j.md" 2>/dev/null && break; sleep 0.5; done
check "hook at night really starts a shift that finishes the step" has "$W/tasks/j.md" "- [done] s1 "
check "that shift used the transcript's config dir" has "$W/calls.log" "cfg=$W/cfgdir-b"
export NIGHT_SHIFT_SPAWN_LOG="$W/spawn.log"
# the quiet watcher: starts the shift when nobody touches the transcript, stands down when someone does
reset; export NIGHT_SHIFT_NOW="$DAY"; sheet j building "$APPROVED" "$S1"; mkdir -p "$W/tr"; : > "$W/tr/s.jsonl"
NIGHT_SHIFT_QUIET_SECONDS=2 python3 "$NS" watch --session w1 --transcript "$W/tr/s.jsonl" --config-dir "$W/cfgdir-a" > "$W/watch.out" 2>&1
check "quiet after NEEDS YOU: the watcher starts the shift and the step is done" has "$W/tasks/j.md" "- [done] s1 "
reset; export NIGHT_SHIFT_NOW="$DAY"; sheet j building "$APPROVED" "$S1"; mkdir -p "$W/tr"; : > "$W/tr/s.jsonl"
( sleep 1; echo reply >> "$W/tr/s.jsonl" ) &
NIGHT_SHIFT_QUIET_SECONDS=4 python3 "$NS" watch --session w2 --transcript "$W/tr/s.jsonl" --config-dir "$W/cfgdir-a" > "$W/watch.out" 2>&1; wait
check "she replied: the watcher stands down and starts nothing" has "$W/tasks/j.md" "- [todo] s1 "

# ---- plan and mark
reset; export NIGHT_SHIFT_NOW="$DAY"
python3 "$NS" plan p1 --dir "$W/scratch" --goal "demo" --step "first thing" --step "upgrade billing: open the page @her" --step "third after the first @after:s1" > "$W/plan.out" 2>&1
check "plan writes steps with ids" has "$W/tasks/p1.md" "- [todo] s1 | waits: none | first thing"
check "plan understands @her" has "$W/tasks/p1.md" "- [todo] s2 | waits: her | upgrade billing: open the page"
check "plan understands @after" has "$W/tasks/p1.md" "| after: s1"
check "plan stamps Approved and Dir" eq "$(grep -c '^Approved: \|^Dir: ' "$W/tasks/p1.md")" 2
check "plan line 1 is the STATUS line" eq "$(head -1 "$W/tasks/p1.md" | cut -c1-16)" "STATUS: building"
python3 "$NS" mark p1 s1 "done" > "$W/mark.out" 2>&1; rc=$?
check "mark done without proof is refused" eq "$rc.$(count "$W/tasks/p1.md" '^- \[done\] s1')" "1.0"
python3 "$NS" mark p1 s1 "done" --proof "ls out -> 1 file" > /dev/null; check "mark done with proof" has "$W/tasks/p1.md" "- [done] s1 | waits: none | first thing | proof: ls out -> 1 file"
python3 "$NS" mark p1 s9 "done" --proof x > "$W/mark.out" 2>&1; check "mark an unknown step is refused" test $? -ne 0
args=(); for i in $(seq 1 45); do args+=(--step "step $i"); done
python3 "$NS" plan big --dir "$W/scratch" "${args[@]}" > "$W/plan.out" 2>&1; check "a sheet over 40 lines is refused" has "$W/plan.out" "at most 40"
check "and no half-sheet is left" test ! -e "$W/tasks/big.md"

# ---- install: every config dir, appended, backed up, idempotent
reset; A="$W/cfg-a"; B="$W/cfg-b"; C="$W/cfg-c"; D="$W/cfg-d"; mkdir -p "$A" "$B" "$D"
printf '{"theme":"dark","hooks":{"Stop":[{"hooks":[{"type":"command","command":"node reply-check.mjs"}]}],"PreToolUse":[{"matcher":"Bash","hooks":[]}]}}' > "$A/settings.json"
printf '{"theme":"dark"}' > "$B/settings.json"; printf '{broken' > "$D/settings.json"
python3 "$NS" install --config-dir "$A" --config-dir "$B" --config-dir "$C" --config-dir "$D" > "$W/inst.out" 2>&1; rc=$?
check "install: an unreadable settings.json makes exit 1 and is named" eq "$rc.$(count "$W/inst.out" 'SETTINGS_UNREADABLE')" "1.1"
check "install: the broken file is untouched" eq "$(cat "$D/settings.json")" "{broken"
check "install: existing Stop hook kept, ours appended after it" python3 -c "
import json; s=json.load(open('$A/settings.json')); st=s['hooks']['Stop']
assert len(st)==2 and 'reply-check' in st[0]['hooks'][0]['command'] and 'night-shift' in st[1]['hooks'][0]['command'] and st[1]['hooks'][0]['command'].endswith(' hook')
assert s['theme']=='dark' and 'PreToolUse' in s['hooks']"
check "install: a file with no hooks key gets one" python3 -c "
import json; s=json.load(open('$B/settings.json')); assert len(s['hooks']['Stop'])==1 and s['theme']=='dark'"
check "install: a missing config dir gets a settings.json" python3 -c "
import json; assert len(json.load(open('$C/settings.json'))['hooks']['Stop'])==1"
check "install: backup of the old settings written first" eq "$(find "$A" -name 'settings.json.bak-night-shift-*' | wc -l | tr -d ' ')" 1
check "install: backup holds the OLD content (no night-shift)" hasnt "$(find "$A" -name 'settings.json.bak-night-shift-*' | head -1)" "night-shift"
python3 "$NS" install --config-dir "$A" --config-dir "$B" --config-dir "$C" > "$W/inst.out" 2>&1
check "install again: no duplicate hook" eq "$(python3 -c "import json; print(len(json.load(open('$A/settings.json'))['hooks']['Stop']))")" 2
check "install again: no second backup" eq "$(find "$A" -name 'settings.json.bak-night-shift-*' | wc -l | tr -d ' ')" 1
python3 "$NS" install --check --config-dir "$A" --config-dir "$D" > "$W/inst.out" 2>&1; check "install --check: exit 1 when a dir is not wired" test $? -ne 0
HOME_FAKE="$W/fakehome"; mkdir -p "$HOME_FAKE/.claude" "$HOME_FAKE/.claude-wp" "$HOME_FAKE/.claude-westpeek" "$HOME_FAKE/.claudeX" "$HOME_FAKE/other"
HOME="$HOME_FAKE" python3 "$NS" install --all > "$W/inst.out" 2>&1
check "install --all wires every ~/.claude and ~/.claude-<name> dir" eq "$(grep -c ': installed' "$W/inst.out")" 3
check "install --all leaves other dirs alone" test ! -e "$HOME_FAKE/other/settings.json" -a ! -e "$HOME_FAKE/.claudeX/settings.json"

# ---- the report command is idempotent and a night with no shift writes nothing to her email
reset; export NIGHT_SHIFT_NOW="$DAY"; sheet j building "$APPROVED" "$S1"
listed; python3 "$NS" report > "$W/rep.out" 2>&1
check "report with no shift and nothing stuck: an empty section, so nothing stale rides along" sec 'd["lines"]==[]'
check "report with no shift still writes the file, honestly empty" has "$W/home/2026-12-22.md" "0 done with proof"

# ---- the repair backlog alarm in her morning email: whats-broken's own line, never "nothing stuck" when it was not counted
ALARM="🔴 STUCK — NEEDS YOU: 7 repair note(s) open; 2 live failure(s) older than 24 h, the oldest repo#9 (11 Dec 2026)."
listed "$ALARM"; python3 "$NS" report > "$W/rep.out" 2>&1
check "the backlog line is in the section, word for word, on a night with no shift" sec "d['lines']==['$ALARM'] and 'backlog' in d['title']"
rm -f "$W/wb/list-2026-12-22.md"; python3 "$NS" report > "$W/rep.out" 2>&1
check "a missing list says not counted" sec 'len(d["lines"])==1 and "not counted" in d["lines"][0] and "is missing" in d["lines"][0]'
printf "### What's broken\n- half a line\n" > "$W/wb/list-2026-12-22.md"; python3 "$NS" report > "$W/rep.out" 2>&1
check "a list cut short says not counted" sec 'len(d["lines"])==1 and "cut short" in d["lines"][0]'
printf "### What's broken\n- **NOT READ** — no night pass\n" > "$W/wb/list-2026-12-22.md"; python3 "$NS" report > "$W/rep.out" 2>&1
check "a NOT READ list with no alarm was still counted" sec 'd["lines"]==[]'
rm -f "$W/wb/list-2026-12-22.md"; NIGHT_SHIFT_NOW="2026-12-22T06:00:00" python3 "$NS" report > "$W/rep.out" 2>&1
check "before 06:30 a list not yet written is not an alarm" sec 'd["lines"]==[]'

# ---- the section reaches Boss OS, which the 06:40 email is built from
printf '#!/bin/bash\ncat > "%s/push.json"\n' "$W" > "$W/bin/push"; printf '#!/bin/bash\ncat >/dev/null; echo "POST /morning/sections 500" >&2; exit 1\n' > "$W/bin/push-fail"
chmod +x "$W/bin/push" "$W/bin/push-fail"
listed "$ALARM"; NIGHT_SHIFT_PUSH="$W/bin/push" python3 "$NS" report > "$W/rep.out" 2>&1; rc=$?
check "a sent section exits 0" eq "$rc" 0
check "and the job log says it was sent" has "$W/rep.out" "MORNING_SENT 1 line(s) for the morning email"
check "the daily work check reads one morning report owed and one written" eval '[ "$(grep -c "^OWED " "$W/rep.out")" -eq 1 ] && has "$W/rep.out" "OWED 1 morning reports" && has "$W/rep.out" "OUTPUT 1 morning reports written"'
check "the section is sent as a replace of night_shift" python3 -c "
import json; d=json.load(open('$W/push.json')); assert d['mode']=='replace' and d['section']=='night_shift' and d['body']['lines']==['$ALARM']"
NIGHT_SHIFT_PUSH="$W/bin/push-fail" python3 "$NS" report > "$W/rep.out" 2>&1; rc=$?
check "a section that was not sent exits non-zero" eq "$rc" 1
check "and never says it was sent" eq "$(grep -c MORNING_SENT "$W/rep.out")" 0
check "and says why" has "$W/rep.out" "NAMED STOP [MORNING_NOT_SENT] the morning email will not carry this section: POST /morning/sections 500"
check "a report that did not reach the morning email is owed and counts 0" eval '[ "$(grep -c "^OWED " "$W/rep.out")" -eq 1 ] && has "$W/rep.out" "OUTPUT 0 morning reports written"'

# the real command (no scratch morning dir): vault:run in ~/GitHub/boss-os, and no passcode is a failure, not a quiet skip
mkdir -p "$W/realhome/GitHub/boss-os" "$W/fakenpm"
cat > "$W/fakenpm/npm" <<'FAKE'
#!/bin/bash
printf '%s %s\n' "$PWD" "$1 $2 $3 $4" >> "$W/npm.log"
shift 4; [ -z "${FAKE_PASSCODE:-}" ] || export BOSS_PASSCODE="$FAKE_PASSCODE"; exec "$@"
FAKE
printf '#!/bin/bash\necho "$@" > "$W/node.log"; cat > "$W/node.in"\n' > "$W/fakenpm/node"; chmod +x "$W/fakenpm/npm" "$W/fakenpm/node"
real() { env -u NIGHT_SHIFT_MORNING -u BOSS_PASSCODE HOME="$W/realhome" PATH="$W/fakenpm:$PATH" "$@" python3 "$NS" report > "$W/rep.out" 2>&1; }
real FAKE_PASSCODE=test-only; rc=$?
check "the real command runs vault:run inside boss-os" has "$W/npm.log" "/realhome/GitHub/boss-os run -s vault:run --"
check "and hands the section to morning-push" eq "$rc:$(cat "$W/node.log" 2>/dev/null)" "0:scripts/ops/lib/morning-push.mjs"
check "with the backlog line on stdin" has "$W/node.in" '"section": "night_shift"'
rm -f "$W/node.log"; real; rc=$?
check "no passcode in the vault is not sent, and says so" eq "$rc:$(test -e "$W/node.log" && echo ran):$(grep -c 'no BOSS_PASSCODE' "$W/rep.out")" "1::1"

# ---- never finished over an open step (her yes 24 Dec 2026)
reset; export NIGHT_SHIFT_NOW="$NIGHT"; sheet j building "$APPROVED" "$S1"
# line 1 the way job-steps leaves it when land could not finish the job
sed -i.bak '1s/.*/STATUS: OPEN t\/r#7 sha 2026-12-22 — 1 open: s1 (todo); would be PASS/' "$W/tasks/j.md"
python3 "$NS" run --config-dir "$W/cfgdir-b" --job j > /dev/null 2>&1
check "a sheet land left OPEN is still worked" has "$W/calls.log" "j s1 cfg="
check "…and reads finished again once its last step is marked done" has <(head -1 "$W/tasks/j.md") "STATUS: PASS t/r#7 sha 2026-12-22 (every step closed "
reset; export NIGHT_SHIFT_NOW="$DAY"
printf 'STATUS: OPEN t/r#1 sha 2026-12-22 — 1 open: p5 (waits on Scooter); would be PASS\n- [todo] p5 | waits: outside:Scooter | dress rehearsal\n' > "$W/tasks/miles.md"
printf 'STATUS: OPEN t/r#2 sha 2026-12-22 — 1 open: p1 (todo); would be PASS\n- [done] p1 | waits: none | built by hand\n' > "$W/tasks/byhand.md"
mkdir -p "$W/booth"; printf '# Booth panel\n## Phase 2: the second round\n- text\n' > "$W/booth/panel-phase2.md"
printf '# Plan\n## Phase 2\n' > "$W/booth/plan-listed.md"
printf 'STATUS: building - 2026-12-22\nPlan: booth/plan-listed.md\n- [todo] p2 | waits: none | phase 2\n' > "$W/tasks/listed.md"
python3 "$NS" report > "$W/rep.out" 2>&1
rep="$W/home/2026-12-22.md"
check "the report names the panel file whose second round is on no sheet" has "$rep" "booth/panel-phase2.md: ## Phase 2: the second round"
check "…and not the plan file a sheet with steps names" hasnt "$rep" "plan-listed.md"
check "…in her morning section too" has "$W/morning/night_shift.json" "panel-phase2.md"
check "…and the job log says the scan ran" has "$W/rep.out" "PHASES scan: 1 newly named"
check "a step waiting on a person keeps the job OPEN" has <(head -1 "$W/tasks/miles.md") "STATUS: OPEN t/r#1"
check "…and is not counted as failed" has "$rep" "0 failed and parked"
check "an OPEN sheet whose steps were closed by hand is settled by the report" has <(head -1 "$W/tasks/byhand.md") "STATUS: PASS t/r#2 sha 2026-12-22 (every step closed "
printf 'STATUS: OPEN t/r#3 sha 2026-12-22 — 1 open: p1 (todo); would be PASS\n- [todo] p1 | waits: none | one thing\n' > "$W/tasks/marked.md"
python3 "$NS" mark marked p1 "done" --proof x > "$W/mark.out" 2>&1
check "marking the last open step done by hand finishes an OPEN sheet at once" has <(head -1 "$W/tasks/marked.md") "STATUS: PASS t/r#3 sha 2026-12-22 (every step closed "
export NIGHT_SHIFT_NOW="2026-12-23T14:00:00"
python3 - "$W/home/phases-named.json" <<'PY'
import json, sys
d = {k: "2000-01-01" for k in json.load(open(sys.argv[1]))}
json.dump(d, open(sys.argv[1], "w"))
PY
python3 "$NS" report > "$W/rep.out" 2>&1
check "named once: the next morning does not name it again" has "$W/home/2026-12-23.md" "- nothing new"

# ---- no idle ending while approved work has no builder, and blitz mode (26 Dec 2026)
# inp <field>=<json> ... : a Stop input for session s1 ending ✅, with the given fields replaced
inp() { python3 - "$W" "$@" <<'PY'
import json, sys
d = {"stop_hook_active": False, "session_id": "s1", "last_assistant_message": "all good\n\n✅ nothing needed from you",
     "transcript_path": sys.argv[1] + "/cfgdir-b/projects/p/s.jsonl", "background_tasks": [], "session_crons": []}
for kv in sys.argv[2:]:
    k, v = kv.split("=", 1); d[k] = json.loads(v)
print(json.dumps(d))
PY
}
# job <description> [type] [id] : one in-flight background task
task() { printf '[{"id":"%s","type":"%s","status":"running","description":"%s"}]' "${3:-a1}" "${2:-subagent}" "$1"; }
BLOCK='"decision": "block"'
blocked() { has <(echo "$1") "$BLOCK"; }
free() { ! blocked "$1"; }

reset; export NIGHT_SHIFT_NOW="$DAY"; sheet j building "$APPROVED" "$S1"
out="$(hook "$(inp)")"; check "✅ ending, unheld step: refused" blocked "$out"
check "the refusal says it asks once" has <(echo "$out") "blocks once per turn"
check "blitz off: the refusal does not claim blitz" hasnt <(echo "$out") "blitz mode"
out="$(hook "$(inp stop_hook_active=true)")"; check "once per turn: the second ending is let through" eq "$out" ""
out="$(hook "$(inp background_tasks="$(task 'j:s1 write the first file')")")"; check "a builder naming job:id holds the step" eq "$out" ""
out="$(hook "$(inp background_tasks="$(task 'j:s10 another step')")")"; check "job:s10 does not hold s1" blocked "$out"
out="$(hook "$(inp background_tasks="$(task 'otherj:s1 another job')")")"; check "another job's s1 does not hold this one" blocked "$out"
out="$(hook "$(inp background_tasks="$(task 'j:s1 tailing a log' shell)")")"; check "a shell that names the step is not a builder" blocked "$out"
out="$(hook "$(inp agent_id='"a9"')")"; check "a builder's own ending is not checked" eq "$out" ""
out="$(hook "$(inp transcript_path='"/x/projects/p/u/subagents/agent-a9.jsonl"')")"; check "a subagent transcript is not checked" eq "$out" ""

python3 "$NS" mark j s1 doing --by a7 > /dev/null
check "mark --by records the holder" has "$W/tasks/j.md" "| by: a7"
out="$(hook "$(inp background_tasks="$(task 'no name here' subagent a7)")")"; check "doing by a live task: held" eq "$out" ""
out="$(hook "$(inp)")"; check "doing by a task that is gone: refused again" blocked "$out"
sheet j building "$APPROVED" '- [doing] s1 | waits: none | claimed by the shift | by: night-shift'
out="$(hook "$(inp)")"; check "a dead night shift's claim holds nothing" blocked "$out"
mkdir -p "$W/home"; holdlock; holder=$!; sleep 1
out="$(hook "$(inp)")"; check "a running night shift's claim holds its step" eq "$out" ""
kill "$holder" 2>/dev/null; wait "$holder" 2>/dev/null

# only the session that owns the plan is asked
reset; export NIGHT_SHIFT_NOW="$DAY"
CLAUDE_CODE_SESSION_ID=other python3 "$NS" plan p --dir "$W/scratch" --step "first thing" > /dev/null
check "plan stamps the session" has "$W/tasks/p.md" "Session: other"
out="$(hook "$(inp)")"; check "another session's plan is not asked of this one" eq "$out" ""
out="$(hook "$(inp session_id='"other"')")"; check "the session that planned it is asked" blocked "$out"
CLAUDE_CODE_SESSION_ID=s1 NIGHT_SHIFT_CHILD=1 python3 "$NS" mark p s1 doing > /dev/null
check "a night session's claim does not take the plan over" has "$W/tasks/p.md" "Session: other"
CLAUDE_CODE_SESSION_ID=s1 python3 "$NS" mark p s1 doing > /dev/null
check "mark doing takes the plan over" has "$W/tasks/p.md" "Session: s1"
check "…with one Session line" eq "$(count "$W/tasks/p.md" '^Session: ')" 1
out="$(hook "$(inp)")"; check "…and this session is now asked" blocked "$out"
filler=(); for i in $(seq 1 36); do filler+=("note $i"); done
sheet full building "$APPROVED" "${filler[@]:0:35}" "$S1"
CLAUDE_CODE_SESSION_ID=other python3 "$NS" mark full s1 doing > /dev/null
check "a full 40-line sheet is not grown by a stamp" eq "$(grep -c '' "$W/tasks/full.md")" 40

# a sheet or folder that cannot be read is said, never passed over
reset; export NIGHT_SHIFT_NOW="$DAY"; sheet j building "$APPROVED" "$S1"; mkdir -p "$W/tasks/bad.md"
out="$(hook "$(inp)")"; check "an unreadable sheet is named" has <(echo "$out") "could not read 1 task sheet(s): bad.md"
check "…and the readable plan is still enforced" blocked "$out"
: > "$W/notadir"; out="$(NIGHT_SHIFT_TASKS="$W/notadir" hook "$(inp)")"
check "an unreadable sheets folder is said" has <(echo "$out") "could not read the task sheets folder"
out="$(NIGHT_SHIFT_TASKS="$W/absent" hook "$(inp)")"; check "no sheets folder at all: nothing to say" eq "$out" ""

# blitz: on, off, when it ends
reset; export NIGHT_SHIFT_NOW="$DAY"
python3 "$NS" blitz > "$W/b.txt"; check "off by default" has "$W/b.txt" "blitz mode is OFF"
python3 "$NS" blitz on > "$W/b.txt"; check "on: says until 22:00 today" has "$W/b.txt" "blitz mode is ON until Tue 22:00"
python3 "$NS" status > "$W/b.txt"; check "status shows it" has "$W/b.txt" "blitz mode is ON until Tue 22:00"
NIGHT_SHIFT_NOW="2026-12-22T21:59:00" python3 "$NS" blitz > "$W/b.txt"; check "21:59 still on" has "$W/b.txt" "blitz mode is ON"
NIGHT_SHIFT_NOW="2026-12-22T22:00:00" python3 "$NS" blitz > "$W/b.txt"; check "ends at 22:00" has "$W/b.txt" "blitz mode is OFF"
python3 "$NS" blitz off > "$W/b.txt"; check "off switch" has "$W/b.txt" "blitz mode is OFF"
check "off removes the flag" test ! -e "$W/home/blitz"
python3 "$NS" blitz off > "$W/b.txt" 2>&1; check "off twice is fine" has "$W/b.txt" "blitz mode is OFF"
NIGHT_SHIFT_NOW="2026-10-31T22:00:00" python3 "$NS" blitz on > /dev/null
NIGHT_SHIFT_NOW="2026-11-01T20:59:00" python3 "$NS" blitz > "$W/b.txt"; check "clock-change day: on at 20:59" has "$W/b.txt" "blitz mode is ON"
NIGHT_SHIFT_NOW="2026-11-01T21:00:00" python3 "$NS" blitz > "$W/b.txt"; check "never longer than 24 real hours (25 h day)" has "$W/b.txt" "blitz mode is OFF"
echo 'not json' > "$W/home/blitz"
python3 "$NS" blitz > "$W/b.txt"; check "an unreadable flag is off, and said" has "$W/b.txt" "OFF (its flag file cannot be read)"
sheet j building "$APPROVED" "$S1"; rm -f "$W/spawn.log"; out="$(NIGHT_SHIFT_NOW="$NIGHT" hook "$(inp)")"
check "unreadable flag at night: night shift as usual" has "$W/spawn.log" "run --reason night"

# blitz refuses at night too; off hands the night back to the shift
reset; export NIGHT_SHIFT_NOW="$NIGHT"; sheet j building "$APPROVED" "$S1"; python3 "$NS" blitz on > /dev/null; rm -f "$W/spawn.log"
out="$(hook "$(inp)")"; check "blitz at 23:00: refused, not handed to the shift" blocked "$out"
check "…says it is blitz mode" has <(echo "$out") "(blitz mode)"
check "…and no shift is started beside the live session" test ! -s "$W/spawn.log"
python3 "$NS" blitz off > /dev/null; rm -f "$W/spawn.log"; out="$(hook "$(inp)")"
check "after off: the ending is free again at night" free "$out"
check "…and the shift takes the step" has "$W/spawn.log" "run --reason night"

# the self wake
reset; export NIGHT_SHIFT_NOW="$DAY"; sheet j building "$APPROVED" "$S1"; python3 "$NS" blitz on > /dev/null
WAKE='[{"id":"c42","schedule":"*/10 * * * *","recurring":true,"prompt":"blitz-wake: check"}]'
RUNNING="$(task 'j:s1 write the first file')"
out="$(hook "$(inp background_tasks="$RUNNING")")"; check "blitz, builder running, no wake: refused" blocked "$out"
check "…asks for a 10 minute CronCreate" has <(echo "$out") 'CronCreate (skip if CronList already shows a blitz-wake one): cron `*/10 * * * *`'
out="$(hook "$(inp background_tasks="$RUNNING" session_crons="$WAKE")")"; check "wake already set: free to end" eq "$out" ""
out="$(hook "$(inp background_tasks="$RUNNING" stop_hook_active=true)")"; check "the wake is asked once per turn" eq "$out" ""
sheet j building "$APPROVED" '- [done] s1 | waits: none | x | proof: y'
out="$(hook "$(inp session_crons="$WAKE")")"; check "nothing left: asks to delete the wake" has <(echo "$out") "CronDelete c42"
out="$(hook "$(inp)")"; check "nothing left and no wake: free" eq "$out" ""
python3 "$NS" blitz off > /dev/null
out="$(hook "$(inp background_tasks="$RUNNING" session_crons="$WAKE")")"; check "blitz off: asks to delete the wake" has <(echo "$out") "CronDelete c42"
out="$(hook "$(inp background_tasks="$RUNNING")")"; check "blitz off: no wake is asked for" eq "$out" ""

# a shift or watcher never takes a step a live builder holds
reset; export NIGHT_SHIFT_NOW="$NIGHT"; sheet j building "$APPROVED" "$S1" "$S2"; rm -f "$W/spawn.log"
hook "$(inp background_tasks="$(task 'j:s1 write')")" > /dev/null
check "night: the shift is told to skip the held step" has "$W/spawn.log" "--skip j:s1"
export NIGHT_SHIFT_NOW="$DAY"; rm -f "$W/spawn.log"
out="$(hook "$(inp background_tasks="$(task 'j:s1 write')")")"; check "the held step is not listed" hasnt <(echo "$out") "j:s1 "
check "the unheld one is" has <(echo "$out") "j:s2 "
hook "$(inp stop_hook_active=true background_tasks="$(task 'j:s1 write')" last_assistant_message='"x\n\n🔴 NEEDS YOU: y"')" > /dev/null
check "day watcher is told to skip it too" has "$W/spawn.log" "--skip j:s1"
export NIGHT_SHIFT_NOW="$NIGHT"; python3 "$NS" run --reason test --skip j:s1 > /dev/null 2>&1
check "run --skip leaves the held step alone" has "$W/tasks/j.md" "- [todo] s1 "
check "…and works the other" has "$W/tasks/j.md" "- [done] s2 "

# the prompt hook is her switch: "#blitzmode" and "#blitzmode off" through the real ask-hook
reset; export NIGHT_SHIFT_NOW="$DAY"; sheet j building "$APPROVED" "$S1"
ASK="$(dirname "$NS")/ask-hook.mjs"
ask() { python3 -c 'import json,sys; print(json.dumps({"prompt": sys.argv[1], "session_id": "s1"}))' "$1" | node "$ASK"; }
out="$(ask '#blitzmode')"; check "#blitzmode switches it on and says until when" has <(echo "$out") "blitz mode is ON until Tue 22:00"
check "…the flag is written" test -e "$W/home/blitz"
out="$(hook "$(inp)")"; check "…and the Stop hook is then in blitz mode" has <(echo "$out") "(blitz mode)"
out="$(ask '<task-notification><result>#blitzmode off</result></task-notification>')"; check "an agent report cannot switch it off" test -e "$W/home/blitz"
out="$(ask '#blitzmode off')"; check "#blitzmode off says off" has <(echo "$out") "blitz mode is OFF"
check "…and removes the flag" test ! -e "$W/home/blitz"
out="$(NIGHT_SHIFT_CHILD=1 ask '#blitzmode')"; check "a night session's prompt switches nothing" test ! -e "$W/home/blitz"
out="$(NIGHT_SHIFT_BIN="$W/absent" ask '#blitzmode')"; check "no night-shift: she is told it is NOT on" has <(echo "$out") "NOT on"

reset; export NIGHT_SHIFT_NOW="$DAY"; sheet j building "$APPROVED" "$S1"
ask '#blitzmode' >/dev/null; out="$(hook "$(inp)")"; ask '#blitzmode off' >/dev/null
check "the switch on is logged" grep -q "T14:00:00.* blitz mode is ON until Tue 22:00" "$W/home/hook.log"
check "a held turn ending is logged" grep -q "held the turn ending: 1 step(s) with no live builder (blitz)" "$W/home/hook.log"
check "the switch off is logged" grep -q "blitz mode is OFF" "$W/home/hook.log"

# ---- the ring: Simone is told when a step fails (1 Jan 2027, p0-nightring)
# Stubs stand in for Boss OS; the last block drives the real command against a local fake of the two routes it calls.
cat > "$W/bin/ring" <<'FAKE'
#!/bin/bash
sleep "${RING_SLOW:-0}"
n=$(( $(ls "$W/rung" | wc -l) + 1 ))
cp "$W/home/rings.json" "$W/at-send.json"
cat > "$W/rung/$n-$$"; echo "RING_CARD card-$n"
FAKE
printf '#!/bin/bash\ncat >/dev/null; echo "Boss OS did not take the ring: HTTP Error 503" >&2; exit 1\n' > "$W/bin/ring-down"
printf '#!/bin/bash\ncat >/dev/null; echo "some wrapper said fine"\n' > "$W/bin/ring-nocard"
cat > "$W/bin/claude-ring" <<'FAKE'
#!/bin/bash
prompt="$(cat)"; job="$(printf '%s\n' "$prompt" | grep -m1 '^STEP: ' | awk '{print $2}')"; sid="$(printf '%s\n' "$prompt" | grep -m1 '^STEP: ' | awk '{print $3}')"
case "$(cat "$W/beh/$job-$sid" 2>/dev/null)" in
  parknone) python3 "$NS" mark "$job" "$sid" parked --waits none --why "SECRET-WHY the key is stale" >/dev/null;;
  parkout) python3 "$NS" mark "$job" "$sid" parked --waits outside:Scooter --why "he has not answered" >/dev/null;;
  failher) python3 "$NS" mark "$job" "$sid" todo --waits her >/dev/null; exit 1;;
  failonce) echo ok > "$W/beh/$job-$sid"; echo '{"result":"boom","is_error":true}'; exit 1;;
  *) printf '%s' "$prompt" | "$W/bin/claude"; exit $?;;
esac
echo '{"result":"parked","is_error":false}'
FAKE
chmod +x "$W/bin/ring" "$W/bin/ring-down" "$W/bin/ring-nocard" "$W/bin/claude-ring"
rings() { ls "$W/rung" | wc -l | tr -d ' '; }
# alert <python test on d, the list of what was sent, oldest first>
alert() { python3 -c "import glob,json,os,sys; d=[json.load(open(p)) for p in sorted(glob.glob(sys.argv[1]+'/*'), key=lambda p: int(os.path.basename(p).split('-')[0]))]; assert $1, d" "$W/rung"; }
ledger() { python3 -c "import json; d=json.load(open('$W/home/rings.json')); assert $1, d"; }
ringing() { reset; rm -rf "$W/rung"; mkdir -p "$W/rung"; export NIGHT_SHIFT_NOW="$NIGHT"; sheet "$1" building "$APPROVED" "$2"; }
shift_() { NIGHT_SHIFT_CLAUDE="$W/bin/claude-ring" python3 "$NS" run --config-dir "$W/cfgdir-b" --job "$1" > "$W/run.out" 2>&1; }
owing() { NIGHT_SHIFT_RING="$W/bin/ring-down" shift_ j; }
morning() { python3 "$NS" report --date 2026-12-23 > "$W/rep.out" 2>&1; }
onerun() { echo '{"max_runs": 1}' > "$W/cfg.json"; }
export NIGHT_SHIFT_RING="$W/bin/ring"

ringing j "$S1"; echo fail > "$W/beh/j-s1"; shift_ j
check "a forced failed step rings once for both attempts, and says parked" eval '[ "$(count "$W/calls.log" "^j s1")/$(rings)" = "2/1" ] && alert "d[0][\"subject\"]==\"night-shift step j s1: parked\""'
check "…as a data alert: kind, sender, key, slugs and nothing else" alert "sorted(d[0])==['key','kind','sender','subject','test'] and d[0]['kind']=='night-step' and d[0]['sender']=='night-shift' and d[0]['key'].startswith('night:j/s1/') and len(d[0]['key'])==len('night:j/s1/')+8 and d[0]['test'] is False"
check "…and it was written down before it was sent" python3 -c "import json; d=json.load(open('$W/at-send.json')); assert len(d['owed'])==1 and not d['sent'], d"
check "…and marked sent with its card" ledger "not d['owed'] and list(d['sent'].values())==['card-1']"
python3 "$NS" mark j s1 todo >/dev/null; shift_ j
check "the same step failing on a later shift never rings twice" eq "$(rings)" "1"
sheet j building "$APPROVED" '- [todo] s1 | waits: none | a later plan reuses the id'; shift_ j
check "a later plan's step with the same id rings again" alert "len(d)==2 and d[0]['key']!=d[1]['key']"

ringing j "$S1"; echo failonce > "$W/beh/j-s1"; shift_ j
check "a step that fails then passes rings nobody" eval '[ "$(count "$W/run.out" "RESULT j s1 done")/$(rings)" = "1/0" ] && ledger "not d[\"owed\"] and not d[\"sent\"]"'
ringing j "$S1"; onerun; echo fail > "$W/beh/j-s1"; shift_ j
check "one failure, then the shift stops: rings once and says it is open" eval '[ "$(rings)" = 1 ] && alert "d[0][\"subject\"]==\"night-shift step j s1: failed and left open\""'
ringing j "$S1"; echo noproof > "$W/beh/j-s1"; shift_ j
check "done without proof rings" eq "$(rings)" "1"
ringing j "$S1"; shift_ j
check "a step done with proof rings nobody" eq "$(count "$W/calls.log" '^j s1')/$(rings)" "1/0"
ringing j "$S1"; echo parknone > "$W/beh/j-s1"; shift_ j
check "parked waiting on nobody rings, says parked, carries no why" eval '[ "$(rings)" = 1 ] && alert "d[0][\"subject\"].endswith(\": parked\")" && ! grep -q SECRET-WHY "$W"/rung/*'
ringing j "$S1"; echo park > "$W/beh/j-s1"; shift_ j
check "parked on her never rings" eq "$(count "$W/home/2026-12-23.md" 'j s1 \[her\]')/$(rings)" "1/0"
ringing j "$S1"; echo parkout > "$W/beh/j-s1"; shift_ j
check "parked on someone outside never rings" eq "$(count "$W/home/2026-12-23.md" 'j s1 \[outside:Scooter\]')/$(rings)" "1/0"
ringing j "$S1"; echo failher > "$W/beh/j-s1"; shift_ j
check "a failed step that now waits on her never rings" eq "$(count "$W/run.out" 'RESULT j s1 failed')/$(rings)" "1/0"
ringing 'j!x' "$S1"; echo fail > "$W/beh/j!x-s1"; shift_ 'j!x'
check "a plan name goes into the ring as a slug" eval 'grep -qF "step j-x s1" "$W"/rung/* && ! grep -qF "j!x" "$W"/rung/*'
LONG=nb-dream-wedding-builder-416-2
ringing j "- [todo] $LONG | waits: none | a long id"; echo fail > "$W/beh/j-$LONG"; shift_ j
check "a step id over 24 characters arrives whole in the key" alert "d[0]['key'].startswith('night:j/nb-dream-wedding-builder-416-2/')"
ringing j "$S1"; echo fail > "$W/beh/j-s1"; NIGHT_SHIFT_RING_TEST=1 shift_ j
check "a proof run can mark its ring TEST" alert "d[0]['test'] is True"

# Boss OS down: never counted as rung, on the report and the morning email, and sent once when it is back
for down in ring-down ring-nocard; do
  ringing j "$S1"; echo fail > "$W/beh/j-s1"; NIGHT_SHIFT_RING="$W/bin/$down" shift_ j
  check "$down: says it did not ring" has "$W/run.out" "NAMED STOP [RING_NOT_SENT] Simone has not been told about j s1"
  check "$down: stays owed, never marked sent" ledger "d['owed'] and not d['sent']"
  check "$down: the shift still works the step to its end" has "$W/tasks/j.md" "night-shift: failed 2 times"
  check "$down: the morning report says she was not told" has "$W/home/2026-12-23.md" "## Simone has NOT been told"
  check "$down: and so does the morning email section" sec "any('NOT been told about the failed night-shift step j s1' in x for x in d['lines'])"
done
listed; NIGHT_SHIFT_RING="$W/bin/ring-down" python3 "$NS" report --date 2026-12-24 > "$W/rep.out" 2>&1
check "a morning with only an owed ring is titled for it" sec "d['title']=='Night shift: Simone was not told of a failed step'"
check "…and the report job's log says one is owed" has "$W/rep.out" "RINGS owed=1 sent=0"
morning
check "the 06:30 report sends what is still owed" eq "$(rings)" "1"
check "…and its log says none is owed" has "$W/rep.out" "RINGS owed=0 sent=1"
check "…and no longer lists it" hasnt "$W/home/2026-12-23.md" "Simone has NOT been told"
morning
check "…and never twice" eq "$(rings)" "1"
ringing j "$S1"; echo fail > "$W/beh/j-s1"; owing
RING_SLOW=2 python3 "$NS" report > /dev/null 2>&1 & first=$!
RING_SLOW=2 python3 "$NS" report > /dev/null 2>&1; wait "$first"
check "two passes at once send one owed ring once" eq "$(rings)" "1"

# an owed ring is read against the step again before it is sent
ringing j "$S1"; echo fail > "$W/beh/j-s1"; owing; python3 "$NS" mark j s1 "done" --proof "fixed by hand" >/dev/null; morning
check "owed, then the step is done: dropped, never sent" eval '[ "$(rings)" = 0 ] && has "$W/rep.out" "RING_DROPPED j s1: now done" && ledger "not d[\"owed\"]"'
ringing j "$S1"; echo fail > "$W/beh/j-s1"; owing; python3 "$NS" mark j s1 parked --waits her --why "her click" >/dev/null; morning
check "owed, then the step waits on her: dropped, never sent" eval '[ "$(rings)" = 0 ] && ledger "not d[\"owed\"]"'
ringing j "$S1"; echo fail > "$W/beh/j-s1"; owing; rm "$W/tasks/j.md"; morning
check "a sheet that cannot be read still rings, as state unknown" alert "d[0]['subject']=='night-shift step j s1: state unknown'"
ringing j "$S1"; onerun; echo fail > "$W/beh/j-s1"; owing; holdlock; held=$!; sleep 1; morning
check "while a shift runs, a step it still holds is not rung" eval '[ "$(rings)" = 0 ] && ledger "len(d[\"owed\"])==1"'
kill "$held" 2>/dev/null; wait "$held" 2>/dev/null; morning
check "…and once no shift runs, the report rings it" eq "$(rings)" "1"

# an owed ring has an end: 72 hours, and it stays named
ringing j "$S1"; echo fail > "$W/beh/j-s1"; owing; NIGHT_SHIFT_NOW="2026-12-25T22:00:00" morning
check "71 hours old is still sent" eq "$(rings)" "1"
ringing j "$S1"; echo fail > "$W/beh/j-s1"; owing; NIGHT_SHIFT_NOW="2026-12-26T00:00:00" morning
check "73 hours old is not sent any more" eq "$(rings)" "0"
check "…and stays named as given up" eval 'has "$W/home/2026-12-23.md" "gave up after 3 days, not sent again" && has "$W/rep.out" "RINGS owed=1 sent=0"'

ringing j "$S1"; echo fail > "$W/beh/j-s1"; owing; rm "$W/tasks/j.md"; NIGHT_SHIFT_NOW="2027-01-01T20:00:00" morning
check "given up with its step gone: still named nine days on" eval 'has "$W/rep.out" "RINGS owed=1 sent=0"'
NIGHT_SHIFT_NOW="2027-01-02T00:00:00" morning
check "…and dropped after ten days, never sent" eval '[ "$(rings)" = 0 ] && has "$W/rep.out" "RING_DROPPED j s1: gave up" && has "$W/rep.out" "RINGS owed=0 sent=0"'

# a damaged ring list is set aside and named, never read as empty; a ring that breaks never costs the report
for bad in '{"sent": {}}' '{"sent": {"a' '{"sent": {}, "owed": {"k": {"job": "j"}}}'; do
  ringing j "$S1"; mkdir -p "$W/home"; printf '%s' "$bad" > "$W/home/rings.json"; listed; morning
  check "damaged ($bad): the report is written and names it" has "$W/home/2026-12-23.md" "the ring list was damaged and set aside as rings.json.bad-"
  check "damaged ($bad): the old list is kept aside" eval '[ "$(cat "$W"/home/rings.json.bad-*)" = "$bad" ]'
  check "damaged ($bad): the log does not say owed=0 alone" has "$W/rep.out" "RINGS damaged owed=0"
  check "damaged ($bad): the title says she was not told" sec "d['title']=='Night shift: Simone was not told of a failed step'"
done
echo fail > "$W/beh/j-s1"; shift_ j
check "a damaged list never stops the next ring" eq "$(rings)" "1"
ringing j "$S1"; mkdir -p "$W/home/rings.lock"; echo fail > "$W/beh/j-s1"; shift_ j
check "a ring that breaks is named, and the shift and its report go on" eval 'has "$W/run.out" "NAMED STOP [RING_BROKE]" && has "$W/tasks/j.md" "night-shift: failed 2 times" && has "$W/home/2026-12-23.md" "## Why the shift stopped"'
rmdir "$W/home/rings.lock"; morning
check "a ring that broke before it was written down is still on the report" eval 'has "$W/home/2026-12-23.md" "a ring broke before it was sent" && has "$W/rep.out" "RINGS damaged owed=0"'
check "…and on the morning email" sec "'Simone has NOT been told about the failed night-shift step (a ring broke)' in d['lines']"

# the real command: vault:run in ~/GitHub/boss-os (the fake npm above hands over the passcode), unlock, then the alert door
cat > "$W/fakeboss.py" <<'PY'
import http.server, json, os, sys
W = sys.argv[1]
class H(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["content-length"])))
        with open(W + "/boss.log", "a") as f:
            f.write(json.dumps({"path": self.path, "body": body, "cookie": self.headers.get("cookie"), "agent": self.headers.get("user-agent")}) + "\n")
        mode = open(W + "/boss.mode").read().strip()
        unlock = self.path == "/api/boss/auth/unlock"
        self.send_response(401 if mode == "401" and unlock else 500 if mode == "500" and not unlock else 200)
        if unlock:
            self.send_header("set-cookie", "boss_session=s3ss; Path=/; HttpOnly")
        self.end_headers()
        data = {"card": None if mode == "nullcard" else {"id": "t-1", "kind": "unclassified" if mode == "wrongkind" else "night-step"}}
        self.wfile.write(json.dumps({"ok": True, "data": {} if unlock or mode == "nocard" else data}).encode())
    def log_message(self, *a):
        pass
s = http.server.HTTPServer(("127.0.0.1", 0), H)
open(W + "/boss.port", "w").write(str(s.server_port))
s.serve_forever()
PY
rm -f "$W/boss.port"; python3 "$W/fakeboss.py" "$W" & boss=$!
for _ in $(seq 50); do [ -s "$W/boss.port" ] && break; sleep 0.1; done
ORIGIN_UP="http://127.0.0.1:$(cat "$W/boss.port")"
realring() { env -u NIGHT_SHIFT_RING -u NIGHT_SHIFT_MORNING HOME="$W/realhome" PATH="$W/fakenpm:$PATH" NIGHT_SHIFT_PUSH="$W/bin/push" BOSS_OS_ORIGIN="${1:-$ORIGIN_UP}" FAKE_PASSCODE="${2-test-pass}" python3 "$NS" report --date 2026-12-23 > "$W/rep.out" 2>&1; }
owed() { ledger "d['owed'] and not d['sent']"; }
ringing j "$S1"; echo fail > "$W/beh/j-s1"; owing
rm -f "$W/npm.log"; echo ok > "$W/boss.mode"; : > "$W/boss.log"
realring http://127.0.0.1:9; check "real path: Boss OS unreachable is not rung" eval 'owed && has "$W/rep.out" "RING_NOT_SENT"'
realring "" ""; check "real path: no passcode is not rung, and says why" eval 'owed && has "$W/rep.out" "no BOSS_PASSCODE in the vault"'
for mode in 401 500 nocard nullcard wrongkind; do
  echo "$mode" > "$W/boss.mode"; realring; check "real path: Boss OS answering $mode is not rung" owed
done
echo ok > "$W/boss.mode"; : > "$W/boss.log"; realring
check "real path: rung through vault:run in the boss-os checkout" eval 'has "$W/npm.log" "GitHub/boss-os run -s vault:run --" && has "$W/rep.out" "RANG Simone about j s1: card t-1"'
check "real path: unlock, then the alert door with the session cookie, never a message to Simone" python3 -c "
import json; u, m = [json.loads(x) for x in open('$W/boss.log')]
assert u['path']=='/api/boss/auth/unlock' and u['body']['passcode']=='test-pass', u
assert m['path']=='/api/boss/alarms/alert' and m['cookie']=='boss_session=s3ss' and m['agent']=='night-shift', m
assert m['body']['kind']=='night-step' and sorted(m['body'])==['key','kind','sender','subject','test'], m"
check "night-shift has no route to a message in Sequoia's name" eval '! grep -q "simone/message" "$NS"'
kill "$boss" 2>/dev/null; wait "$boss" 2>/dev/null
unset NIGHT_SHIFT_RING

ringing j "$S1"; echo fail > "$W/beh/j-s1"; HOME="$W/realhome" shift_ j
check "a scratch run with no ring stub tells nobody" eq "$(test -e "$W/home/rings.json" && echo wrote)/$(rings)" "/0"

if [ "$fails" -gt 0 ]; then echo "FAIL: $fails failed, $passes passed"; exit 1; fi
if [ "$passes" -lt 185 ]; then echo "FAIL: only $passes checks ran (expected 185+): a run that checks nothing is not a pass"; exit 1; fi
echo "PASS: $passes checks"

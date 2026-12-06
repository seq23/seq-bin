#!/bin/bash
# lessons-pass in a fake HOME against a fake ai-run and a fake gh, offline.
# Proves: the day's failure lines are gathered from every source (and only that Central day's); the same PR in two
# sources is one failure; emails are masked before the prompt and in the file; repeats are COUNTED BY CODE from the
# model's item numbers (a model's bad numbers cannot inflate a count); the model runs bare (AI_RUN_BARE=1, Haiku,
# 300 s, 2 runs, caller lessons-pass, no --network/--cwd); only the day's file is written and no rule file is touched;
# a model down, capped or answering junk is named in the file with every failure listed, never "no failures", and
# exits non-zero; a day with no failures still writes its file with its sources; nothing readable is exit 2; a
# complete day is not paid for twice; the day boundary is Central (18:00, midnight, the clock-change day); and
# post-land-check runs it on every nightly exit but never on --now or --dry-run, with its own exit code unchanged.
set -uo pipefail
HERE="$(cd "$(dirname "$0")/.." && pwd)"; LP="${LP_UNDER_TEST:-$HERE/lessons-pass}"; PLC="${PLC_UNDER_TEST:-$HERE/post-land-check}"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
H="$W/home"; T="$H/Work/tasks"; S="$W/store"; D=2026-11-26
mkdir -p "$W/bin" "$S"
fails=0; passes=0
check() { local label="$1"; shift; if "$@"; then passes=$((passes+1)); else echo "  FAIL $label"; fails=$((fails+1)); fi; }

cat > "$W/bin/ai-run" <<'AI'
#!/bin/bash
# Records how it was called; answers per FAKE_MODE into --out, as ai-run does.
S="$FAKE_STORE"; echo x >> "$S/ai-calls"; cat > "$S/prompt"
echo "cwd=$(pwd)" > "$S/ai-cwd"; echo "args=$* bare=${AI_RUN_BARE:-} model=${AI_RUN_CLAUDE_MODEL:-} secs=${AI_RUN_MAX_SECS:-} runs=${AI_RUN_MAX_RUNS:-} caller=${AI_RUN_CALLER:-} mcp=${AI_RUN_MCP:-}" > "$S/ai-how"
out=""; while [ $# -gt 0 ]; do [ "$1" = --out ] && out="$2"; shift; done
case "${FAKE_MODE:-ok}" in
  ok)   printf 'Here you go:\nGROUP 1, 2 | engineering check failed on a schedule change | CHECK: a test that fails a daily-to-weekly change\nGROUP 3 | a land stopped | CHECK: land names it\n' >> "$out" ;;
  bad)  printf 'GROUP 1,1,1,99 | inflated | CHECK: c\n' >> "$out" ;;
  down) echo "NAMED STOP [CLAUDE_LIMIT] resets 9am"; echo "NAMED STOP [CLAUDE_LIMIT] resets 9am" >> "$out"; exit 76 ;;
  junk) echo "I could not do that." >> "$out" ;;
  partial) printf 'GROUP 1 | x | CHECK: y\n' >> "$out"; exit 124 ;;
  chat) printf 'GROUP 1, 2, 6 | the same schedule mistake, and she corrected it in chat | CHECK: a schedule test\nGROUP 3 | a land stopped | CHECK: land names it\nSKIP 7, 8, 1, 4\n' >> "$out" ;;
esac
AI
cat > "$W/bin/free-read" <<'FR'
#!/bin/bash
# Stands in for boss-os free-read.mjs: records the source it was handed; answers per FAKE_FREE.
S="$FAKE_STORE"; echo x >> "$S/free-calls"; cat > "$S/free-src"; echo "args=$*" > "$S/free-how"
case "${FAKE_FREE:-down}" in
  ok)   printf 'GROUP 1, 2 | schedule mistake | CHECK: a schedule test\nGROUP 6, 3 | land stop | CHECK: land names it\n' ;;
  down) echo "NAMED STOP [FREE_ALLOWANCE_EXHAUSTED] both free days spent" >&2; exit 3 ;;
esac
FR
cat > "$W/bin/gh" <<'GH'
#!/bin/bash
[ -n "${FAKE_GH_DOWN:-}" ] && { echo "HTTP 502" >&2; exit 1; }
case "$2" in
  *comments/111) printf '**Engineering check: FAIL — weekly truth breaks the 3-day freshness check; ask someone@example.com**\nmore\n' ;;
  *comments/222) printf 'Engineering check: FAIL — weekly truth breaks the 3-day freshness check\n' ;;
  *) exit 1 ;;
esac
GH
chmod +x "$W/bin/ai-run" "$W/bin/gh" "$W/bin/free-read"
export FAKE_STORE="$S" LESSONS_AI_RUN="$W/bin/ai-run" LESSONS_GH="$W/bin/gh" LESSONS_FREE_READ="$W/bin/free-read" HOME="$H"
ctime() { TZ=America/Chicago touch -t "$1" "$2"; }   # $1 YYYYMMDDhhmm Central

fixture() {
  rm -rf "$H" "$S"; mkdir -p "$T/logs" "$H/.claude/skills/ship-ready" "$H/bin" "$S"
  printf 'rules\n' > "$H/.claude/CLAUDE.md"; printf 'history\n' > "$H/.claude/rules-history.md"; printf 'skill\n' > "$H/.claude/skills/ship-ready/SKILL.md"
  cat > "$T/logs/post-land-check.log" <<EOF
25 Nov 23:39 CT   FAIL seq23/old#9 https://github.com/seq23/old/pull/9#issuecomment-999
26 Nov 23:39 CT   FAIL seq23/app-a#5 https://github.com/seq23/app-a/pull/5#issuecomment-111
26 Nov 23:39 CT   FAIL seq23/app-b#6 https://github.com/seq23/app-b/pull/6#issuecomment-222
26 Nov 23:40 CT   PASS seq23/app-c#7 https://github.com/seq23/app-c/pull/7#issuecomment-333
26 Nov 23:41 CT form proof: seq23/app-c#7 (forms: contact)
27 Nov 00:10 CT   FAIL seq23/next#1 https://github.com/seq23/next/pull/1#issuecomment-444
EOF
  printf '# Post-land checks\n\n- ENG-CHECK FAIL seq23/app-a#5 abc — landed on green CI → link\n' > "$T/post-land-checks.md"
  printf 'STATUS: FAIL seq23/app-d#8 def 2026-11-26T10:00 — checks red: validate; mail owner@example.com\nGoal: g\n' > "$T/sheet-d.md"
  printf 'STATUS: FAIL seq23/app-e#9 def 2026-11-25T10:00 — old\n' > "$T/sheet-e.md"
  printf 'STATUS: DONE seq23/app-f#3 def 2026-11-26T10:00 — fine\n' > "$T/sheet-f.md"
  printf '=== land 12 (2026-11-25T09:00)\nSTOPPED: the run before, a day earlier\n=== land 12 (2026-11-26T13:00)\nmerging\nSTOPPED: main is failure after merging #12. Not deploying.\n=== land 12 (2026-11-27T08:00)\nSTOPPED: the next morning\n' > "$T/logs/land-12.log"; ctime 202611270800 "$T/logs/land-12.log"
  printf 'STOPPED: a log with no header takes its file date\n' > "$T/logs/land-11.log"; ctime 202611261500 "$T/logs/land-11.log"
  printf 'STOPPED: an old stop\n' > "$T/logs/land-10.log"; ctime 202611251400 "$T/logs/land-10.log"
  printf 'STATUS: TODO seq23/app-a#5 — fix the engineering FAIL\n' > "$T/engfix-app-a-5.md"; ctime 202611262340 "$T/engfix-app-a-5.md"
  find "$H" -type f | sort | while read -r f; do printf '%s %s\n' "$(cksum < "$f")" "$f"; done > "$W/before"
}
# shellcheck disable=SC2120  # lp --force and lp --frobnicate are called inside eval strings
lp() { LESSONS_DAY="${LESSONS_DAY-$D}" "$LP" "$@" > "$W/out" 2>&1; echo $?; }
# shellcheck disable=SC2034  # F is read inside the eval strings below
F="$T/lessons/$D.md"
calls() { [ -f "$S/ai-calls" ] && wc -l < "$S/ai-calls" | tr -d ' ' || echo 0; }

echo "=== a real day: every source, only that Central day, one failure per PR ==="
fixture; rc="$(FAKE_MODE=ok lp)"
check "exit 0 and the day's file is complete" eval '[ "$rc" = 0 ] && grep -q "^<!-- lessons-pass:complete -->$" "$F"'
check "the prompt holds both log FAILs with their verdict reasons (one gh GET each)" eval 'grep -q "app-a#5.*verdict: Engineering check: FAIL — weekly truth" "$S/prompt" && grep -q "app-b#6.*verdict:" "$S/prompt"'
check "…the FAIL sheet dated that day and the land log STOPPED line changed that day" eval 'grep -q "sheet-d.md.*STATUS: FAIL seq23/app-d#8" "$S/prompt" && grep -q "land-12.log.*STOPPED: main is failure" "$S/prompt"'
check "…never a PASS, a form-proof start, another day's log line, sheet or land log, or a DONE sheet" \
  eval '! grep -qE "app-c#7|seq23/old#9|seq23/next#1|app-e#9|app-f#3|an old stop|the run before|the next morning" "$S/prompt"'
check "…a land log's STOPPED line takes its run header's date; a log with no header, its file's date" grep -q "land-11.log.*no header takes its file date" "$S/prompt"
check "the same PR in the log, the list and an engfix sheet is ONE failure (5 in all)" eval '[ "$(grep -cE "^[0-9]+\. \[" "$S/prompt")" = 5 ] && grep -q "post-land-check.log, engfix sheet engfix-app-a-5.md" "$S/prompt"'
check "…and the list's FAIL line rides along as context" grep -q "checked: - ENG-CHECK FAIL seq23/app-a#5" "$S/prompt"
check "emails are masked in the prompt and in the file" eval '! grep -q "@example.com" "$S/prompt" "$F" && grep -q "\[email\]" "$S/prompt"'
check "repeats are counted by code: the 2-failure group reads 2×, first" eval 'grep -A1 "^1\. \*\*2×\*\* engineering check failed on a schedule change (failures 1, 2)" "$F" | grep -q "Draft check: a test that fails a daily-to-weekly change"'
check "…a failure the model left out is still a group of one, never dropped" eval 'grep -q "\*\*1×\*\* (the model did not group this one) (failures 4)" "$F" && grep -q "\*\*1×\*\* (the model did not group this one) (failures 5)" "$F"'
check "…and every failure line is in the file" eval '[ "$(grep -cE "^[0-9]+\. \[" "$F")" = 5 ]'
check "the model runs bare: no tools, Haiku, 300 s, 2 runs a day, named caller" \
  grep -q "bare=1 model=haiku secs=300 runs=2 caller=lessons-pass" "$S/ai-how"
check "…as a brain with no --network and no --cwd (it is handed text, never a folder)" eval 'grep -q "^args=--role brain --out " "$S/ai-how" && ! grep -qE -- "--network|--cwd" "$S/ai-how"'
check "…started from its own empty temp folder, never a repo (Claude Code would show the model that folder's files)" \
  eval 'grep -q "^cwd=.*/lessons-pass\.[A-Za-z0-9]*$" "$S/ai-cwd"'
check "only the day's file was written: every rule, skill, sheet and log is byte-for-byte unchanged" eval '
  find "$H" -type f | sort | while read -r f; do printf "%s %s\n" "$(cksum < "$f")" "$f"; done > "$W/after"
  d="$(diff "$W/before" "$W/after")"; [ "$(grep -c "^[<>]" <<<"$d")" = 1 ] && grep "^> " <<<"$d" | grep -qF " $F"'
check "no temp file is left beside it" eval '[ "$(find "$T/lessons" -type f | wc -l | tr -d " ")" = 1 ]'
check "a second run on a complete day pays for no second model call" eval '[ "$(FAKE_MODE=ok lp)" = 0 ] && [ "$(calls)" = 1 ] && grep -q "already complete" "$W/out"'
check "…--force writes it again (one more call)" eval '[ "$(FAKE_MODE=ok lp --force)" = 0 ] && [ "$(calls)" = 2 ]'
check "an unknown argument is a usage error, nothing written" eval 'rm -f "$F"; [ "$(lp --frobnicate)" = 64 ] && [ ! -f "$F" ]'

echo "=== the model's numbers cannot inflate a count ==="
fixture; FAKE_MODE=bad lp >/dev/null
check "GROUP 1,1,1,99 counts 1 (repeats and out-of-range numbers dropped)" eval 'grep -q "^1\. \*\*1×\*\* inflated (failures 1)" "$F" && ! grep -q "3×\|4×" "$F"'

echo "=== outage: never a blank 'nothing failed' ==="
fixture; rc="$(FAKE_MODE=down lp)"
check "model at its usage limit: ai-run's exit (76), the stop named, every failure listed, not complete" \
  eval '[ "$rc" = 76 ] && grep -q "MODEL DID NOT SORT THESE\*\* (NAMED STOP \[CLAUDE_LIMIT\] resets 9am; Free lane: NAMED STOP \[FREE_ALLOWANCE_EXHAUSTED\]" "$F" && [ "$(grep -cE "^[0-9]+\. \[" "$F")" = 5 ] && ! grep -q "lessons-pass:complete\|No failures" "$F"'
check "…and the next run tries again (an incomplete file is not 'already complete')" eval '[ "$(FAKE_MODE=ok lp)" = 0 ] && grep -q "lessons-pass:complete" "$F"'
fixture; rc="$(FAKE_MODE=junk lp)"
check "model answers junk: exit 1, named, unsorted list kept" eval '[ "$rc" = 1 ] && grep -q "the model answered nothing in the GROUP shape" "$F" && [ "$(grep -cE "^[0-9]+\. \[" "$F")" = 5 ]'
fixture; rc="$(FAKE_MODE=partial lp)"
check "model stopped by its time cap after a partial answer: exit 124, the partial groups are not trusted" \
  eval '[ "$rc" = 124 ] && grep -q "MODEL DID NOT SORT THESE\*\* (ai-run exit 124; Free lane:" "$F" && ! grep -q "Draft check" "$F"'
printf '#!/bin/bash\necho x >> "$FAKE_STORE/ai-calls"\n' > "$W/bin/old-ai-run"; chmod +x "$W/bin/old-ai-run"
fixture; rc="$(LESSONS_AI_RUN="$W/bin/old-ai-run" lp)"
check "an ai-run with no AI_RUN_BARE mode (it would start Claude WITH tools) is never run: exit 69, named" \
  eval '[ "$rc" = 69 ] && [ "$(calls)" = 0 ] && grep -q "NAMED STOP \[BARE_UNSUPPORTED\]" "$F" && ! grep -q "lessons-pass:complete" "$F"'
check "a missing ai-run is not a pass" eval 'fixture; [ "$(LESSONS_AI_RUN="$W/nope" lp)" != 0 ] && ! grep -q "lessons-pass:complete" "$F"'
fixture; rc="$(FAKE_GH_DOWN=1 FAKE_MODE=ok lp)"
check "gh down: the reason is named unreadable and the night still sorts" eval '[ "$rc" = 0 ] && grep -q "verdict: (its verdict comment could not be read)" "$S/prompt"'

echo "=== her chat: only her typed messages that Central day, masked before any model ==="
chat_fixture() {
  local P="$H/.claude/projects/proj"; mkdir -p "$P" "$H/.claude/projects/other"
  python3 - "$P/s1.jsonl" "$H/.claude/projects/other/s2.jsonl" <<'PY'
import json, sys
a, b = sys.argv[1], sys.argv[2]
def u(text, ts="2026-11-26T15:00:00.000Z", **kw):
    d = {"type": "user", "userType": "external", "isSidechain": False, "promptSource": "typed", "turnOrigin": "human",
         "entrypoint": "cli", "timestamp": ts, "message": {"role": "user", "content": text}}
    d.update(kw); return json.dumps(d)
L = [
  u("you forgot the dark mode screenshot AGAIN, i told u to check 320px"),                       # 6 correction
  u("can you start the reels build now"),                                                         # 7 instruction
  u("thanks", promptSource="queued"),                                                             # 8 queued, kept
  u("why did you ask me for a yes on a test email sk-ant-api03-AbCdEfGhIjKlMnOpQrStUvWx my password: hunter22 ghp_ABCDEFGHIJKLMNOPQRSTUVWXYZ0123 mail me at someone@example.com token 9f8e7d6c5b4a39281706f5e4d3c2b1a0ffee"),  # 9 masked
  u("SIDECHAIN agent prompt", isSidechain=True),
  u("META caveat", isMeta=True),
  u("SDK agent brief text", promptSource="sdk", turnOrigin="sdk", entrypoint="sdk-cli"),
  u("SUGGESTION accepted", promptSource="suggestion_accepted"),
  u("<command-name>/clear</command-name>"),
  u("[Image #1] pasted"),
  u("PASTE " + "x" * 3100),
  u("YESTERDAY in Central", ts="2026-11-26T05:00:00.000Z"),
  u("TOMORROW in Central", ts="2026-11-27T07:00:00.000Z"),
  json.dumps({"type": "user", "userType": "external", "timestamp": "2026-11-26T15:00:00Z", "message": {"content": [{"type": "tool_result", "content": "TOOLRESULT text"}]}}),
  json.dumps({"type": "assistant", "userType": "external", "timestamp": "2026-11-26T15:00:00Z", "message": {"content": "ASSISTANT words"}}),
  '{"type":"user","userType":"external", this line is broken',
]
open(a, "w").write("\n".join(L) + "\n")
open(b, "w").write(u("you forgot the dark mode screenshot AGAIN, i told u to check 320px") + "\n")   # a resumed copy: one message
PY
  ctime 202611262300 "$P/s1.jsonl"; ctime 202611262300 "$H/.claude/projects/other/s2.jsonl"
  printf '{"type":"user","userType":"external","promptSource":"typed","turnOrigin":"human","timestamp":"2026-11-26T15:00:00Z","message":{"content":"OLDFILE never read"}}\n' > "$P/old.jsonl"
  ctime 202611251200 "$P/old.jsonl"
}
fixture; chat_fixture; rc="$(FAKE_MODE=chat lp)"
check "4 of her messages that day are gathered after the 5 failures (typed and queued; a resumed copy is one)" \
  eval '[ "$(grep -c "^[0-9]*\. \[her chat\]" "$S/prompt")" = 4 ] && grep -q "^6\. \[her chat\] you forgot the dark mode" "$S/prompt" && grep -q "^8\. \[her chat\] thanks" "$S/prompt"'
check "…never a sidechain, isMeta, SDK prompt, suggestion, <command>, [Image], a 3000+ paste, a tool result, the assistant, another Central day or an old file" \
  eval '! grep -qE "SIDECHAIN|META caveat|SDK agent|SUGGESTION|command-name|Image #1|PASTE|YESTERDAY|TOMORROW|TOOLRESULT|ASSISTANT|OLDFILE" "$S/prompt"'
check "…a malformed line is skipped and counted, never fatal" grep -q "her chat (2 session logs changed since, 4 typed messages that day, 1 malformed lines skipped)" "$F"
check "keys, tokens, passwords, emails and long random strings are masked before the model sees them" \
  eval '! grep -qE "sk-ant-api03|hunter22|ghp_ABCD|someone@example|9f8e7d6c5b4a" "$S/prompt" "$F" && [ "$(grep "^9\. " "$S/prompt" | grep -o "\[secret\]" | wc -l | tr -d " ")" -ge 4 ]'
check "a chat correction counts in its group (3×), first, with code doing the count" \
  eval '[ "$rc" = 0 ] && grep -q "^1\. \*\*3×\*\* the same schedule mistake, and she corrected it in chat (failures 1, 2, 6)" "$F"'
check "…chat lines set aside as not a correction stay out of the file; a failure named in SKIP is never dropped" \
  eval '! grep -q "start the reels build\|^8\. \[her chat\]" "$F" && grep -q "\*\*1×\*\* (the model did not group this one) (failures 4)" "$F" && grep -q "2 chat message(s) set aside" "$F"'
check "…a chat line the model did not place is counted, never listed as a failure" \
  eval 'grep -q "1 chat message(s) the model did not place" "$F" && ! grep -q "^9\. \[her chat\]" "$F"'

echo "=== Claude down falls through to the free reader, which never sees her chat ==="
fixture; chat_fixture; rc="$(FAKE_MODE=down FAKE_FREE=ok lp)"
check "the free reader sorted the 5 failures and was handed no chat line" \
  eval '[ "$(grep -cE "^[0-9]+\. \[" "$S/free-src")" = 5 ] && ! grep -qE "^[0-9]+\. \[her chat\]|dark mode" "$S/free-src" && grep -q "^1\. \*\*2×\*\* schedule mistake" "$F"'
check "…a chat number in its answer is ignored (it never saw line 6): land stop counts 1×" grep -q "\*\*1×\*\* land stop (failures 3)" "$F"
check "…the file names the lane and that her chat was NOT read; exit 3, not complete, so the next run retries" \
  eval '[ "$rc" = 3 ] && grep -q "shared free reader.*NOT read today" "$F" && ! grep -q "lessons-pass:complete" "$F" && grep -q "LESSONS_CHAT_UNREAD" "$W/out"'
fixture; rc="$(FAKE_MODE=down FAKE_FREE=ok lp)"
check "with no chat that day, a free-lane sort is complete (exit 0)" eval '[ "$rc" = 0 ] && grep -q "lessons-pass:complete" "$F"'
fixture; chat_fixture; rc="$(FAKE_MODE=down FAKE_FREE=down lp)"
check "both lanes down: unsorted, both stops named, ai-run's exit, chat counted as not read" \
  eval '[ "$rc" = 76 ] && grep -q "CLAUDE_LIMIT.*Free lane: NAMED STOP \[FREE_ALLOWANCE_EXHAUSTED\].*Her 4 chat message(s) were not read" "$F" && ! grep -q "lessons-pass:complete" "$F"'
fixture; chat_fixture; FAKE_MODE=chat lp >/dev/null
check "Claude answering: the free reader is never called" eval '[ ! -f "$S/free-calls" ]'
fixture; FAKE_MODE=junk FAKE_FREE=ok lp >/dev/null
check "Claude answering junk (exit 0, no GROUP) also falls through" eval '[ -f "$S/free-calls" ] && grep -q "schedule mistake" "$F"'
check "LESSONS_MAX_RUNS raises ai-run's daily cap for a backfill" eval 'fixture; LESSONS_MAX_RUNS=9 FAKE_MODE=ok lp >/dev/null; grep -q "runs=9 " "$S/ai-how"'

echo "=== Rule 0: a clean day and an unreadable day ==="
fixture; rc="$(LESSONS_DAY=2026-11-20 FAKE_MODE=ok lp)"
check "no failures that day: exit 0, no model call, the file says so and lists each source read" \
  eval '[ "$rc" = 0 ] && [ "$(calls)" = 0 ] && grep -q "No failures and no chat messages on 2026-11-20" "$T/lessons/2026-11-20.md" && grep -q "logs/post-land-check.log (0 lines that day" "$T/lessons/2026-11-20.md" && grep -q "^- task sheets (5 read" "$T/lessons/2026-11-20.md"'
fixture; rm "$T/logs/post-land-check.log"; LESSONS_DAY=2026-11-20 lp >/dev/null
check "a missing source is named in the file" grep -q "^- logs/post-land-check.log (No such file or directory)" "$T/lessons/2026-11-20.md"
rm -rf "$H"; mkdir -p "$H"; export rc; rc="$(LESSONS_OUT="$W/out-dir" lp)"
check "nothing readable at all: exit 2, the file says the day is NOT known clean, not complete" \
  eval '[ "$rc" = 2 ] && grep -q "NOTHING COULD BE READ" "$W/out-dir/$D.md" && ! grep -q "No failures\|lessons-pass:complete" "$W/out-dir/$D.md"'

echo "=== the Central day ==="
fixture
day_at() { LESSONS_DAY="" LESSONS_NOW="$1" FAKE_MODE=ok "$LP" >/dev/null 2>&1; ls "$T/lessons" | sed 's/\.md$//' | tail -1; rm -rf "$T/lessons"; }
check "23:15 CT is that day" [ "$(day_at 2026-11-27T23:15)" = 2026-11-27 ]
check "18:00 CT is that day" [ "$(day_at 2026-11-27T18:00)" = 2026-11-27 ]
check "17:59 CT is the day before" [ "$(day_at 2026-11-27T17:59)" = 2026-11-26 ]
check "00:30 CT (a late catch-up) is the day before" [ "$(day_at 2026-11-28T00:30)" = 2026-11-27 ]
check "the clock-change day (1 Nov 2026, 25 hours) is still one day" [ "$(day_at 2026-11-01T23:15)" = 2026-11-01 ]
check "the first of the month looks back to the last day of the one before" [ "$(day_at 2026-12-01T07:00)" = 2026-11-30 ]

echo "=== post-land-check runs it on the way out, never changing its exit ==="
mkdir -p "$W/plc"
printf '#!/bin/bash\necho "called $*" >> "%s/lessons-calls"; exit "${FAKE_LESSONS_RC:-0}"\n' "$W/plc" > "$W/bin/lessons"; chmod +x "$W/bin/lessons"
printf '#!/bin/bash\necho "$1" >> "%s/banners"\n' "$W/plc" > "$W/bin/notify"; chmod +x "$W/bin/notify"
printf '#!/bin/bash\necho "$1 | $2" >> "%s/notices"\n' "$W/plc" > "$W/bin/fake-notice"; chmod +x "$W/bin/fake-notice"
plc() { POST_LAND_SKIP="$W/plc/no-skip" POST_LAND_DUE_FILE="$W/plc/due.md" POST_LAND_LOG="$W/plc/log" POST_LAND_LOCKS="$W/plc/locks" \
  POST_LAND_NOTIFY="$W/bin/notify" POST_LAND_NOTICE="$W/bin/fake-notice" POST_LAND_TODAY=2026-12-04 POST_LAND_TASKS="$W/plc/tasks" POST_LAND_LESSONS="$W/bin/lessons" POST_LAND_AI_RUN="$W/bin/ai-run" POST_LAND_SYNC=true \
  PATH="$W/bin:$PATH" "$PLC" "$@" </dev/null >/dev/null 2>&1; echo $?; }
lcalls() { [ -f "$W/plc/lessons-calls" ] && wc -l < "$W/plc/lessons-calls" | tr -d ' ' || echo 0; }
mkdir -p "$W/plc/tasks"; printf '# Post-land checks\n\n- nothing due here\n' > "$W/plc/due.md"
check "a nightly run with nothing due (exit 0) calls lessons-pass once" eval '[ "$(plc)" = 0 ] && [ "$(lcalls)" = 1 ]'
check "lessons-pass failing (exit 3) leaves post-land-check at 0, named in its log and a banner" \
  eval '[ "$(FAKE_LESSONS_RC=3 plc)" = 0 ] && [ "$(lcalls)" = 2 ] && grep -q "NAMED STOP \[LESSONS_NOT_WRITTEN\]" "$W/plc/log" && grep -q "^Lessons pass did not finish" "$W/plc/banners"'
check "the stop is one Notices line on her morning email, with the exit code, once that day" \
  eval 'grep -qx "lessons-not-written-2026-12-04 | The nightly lessons pass for 2026-12-04 did not finish (exit 3): no check lines were drafted from that day.s failures yet. The 05:00 lessons-adopt run tries the day again; see ~/Work/tasks/lessons/2026-12-04.md." "$W/plc/notices" && [ "$(FAKE_LESSONS_RC=3 plc)" = 0 ] && [ "$(wc -l < "$W/plc/notices" | tr -d " ")" = 1 ] && grep -q "did not finish (exit 3)" "$W/plc/log"'
check "a lessons-pass that finishes writes no Notices line" eval 'rm -rf "$W/plc/locks"; [ "$(plc)" = 0 ] && [ "$(wc -l < "$W/plc/notices" | tr -d " ")" = 1 ]'
check "--dry-run never calls it" eval '[ "$(plc --dry-run)" = 0 ] && [ "$(lcalls)" = 4 ]'
check "--now (land's single form proof) never calls it" eval 'plc --now o/x#1 >/dev/null; [ "$(lcalls)" = 4 ]'
printf '# Post-land checks\n\n- FORM-PROOF DUE o/site#1 abc123 — forms: contact form; deployed 26 Nov 2026 10:00 CT\n' > "$W/plc/due.md"
printf '#!/bin/bash\ncase "$1 $2" in "api user") echo me;; "api --paginate") echo "[]";; *) exit 1;; esac\n' > "$W/bin/gh"; chmod +x "$W/bin/gh"
check "a night with a line left unproved keeps its own exit 1 (lessons-pass ok or failing)" \
  eval '[ "$(plc)" = 1 ] && rm -rf "$W/plc/locks" && [ "$(FAKE_LESSONS_RC=5 plc)" = 1 ] && [ "$(lcalls)" = 6 ]'

echo "lessons-pass: $passes ok, $fails failed"
[ "$passes" -gt 0 ] && [ "$fails" -eq 0 ]

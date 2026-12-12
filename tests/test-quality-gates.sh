#!/bin/bash
# quality-gates.mjs: ASKED FOR → DONE and BUYER READ, as land runs them (her yes 6 Dec 2026).
cd "$(dirname "$0")/.." || exit 1
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT; fail=0
node quality-gates.mjs --self-test >/dev/null || { echo "FAIL self-test"; fail=1; }
mkdir -p "$T/p/proj"
printf '%s\n' '{"type":"user","message":{"role":"user","content":"yes do it all now - you yourself no subagents"}}' \
  '{"type":"user","message":{"role":"user","content":[{"type":"tool_result","content":"make everything perfect today"}]}}' > "$T/p/proj/s.jsonl"
printf '%s' '{"businesses":[{"key":"spry","units":[{"key":"wkys","aliases":["WKYS"],"offers":[{"name":"SPRY AI Blueprint","price":"$1,500","repos":["seq23/WKYS"]}]}]}]}' > "$T/map.json"
export QG_TRANSCRIPTS="$T/p" HER_WORDS_CACHE="$T/c" QG_MAP="$T/map.json"
q(){ printf '%s\n' "$2" > "$T/body.md"; out="$(node quality-gates.mjs pr --body-file "$T/body.md" --repo "${4:-seq23/seq-bin}" --created "${5:-2026-12-07T00:00:00Z}" --today 2026-12-07)"; got=$?
  [ "$got" = "$1" ] || { echo "FAIL want $1 got $got: $3 ($out)"; fail=1; }; }
good='## Asked for → done
| "yes do it all now - you yourself no subagents" | ✅ |'
q 0 "$good" "her exact words, marked ✅, pass"
q 1 '## Asked for → done
| "make everything perfect today" | ✅ |' "words only in tool output are not hers"
q 1 "no section at all" "no Asked for section stops"
q 0 "no section at all" "a PR opened before the checks is not asked" seq23/seq-bin 2026-12-01T00:00:00Z
q 1 "$good" "a selling repo with no Buyer read stops" seq23/WKYS
q 0 "$good
Buyer read: no — 2026-12-05 — one workflow, spreadsheet formulas sold as AI" "a dated buyer read passes" seq23/WKYS
grep -q 'yes do it all now' "$T/c/words.txt" && ! grep -q 'perfect today' "$T/c/words.txt" || { echo "FAIL the cache holds her words and nothing else"; fail=1; }
QG_TRANSCRIPTS="$T/none" HER_WORDS_CACHE="$T/c2" q 1 "$good" "no transcripts stops"; [ "$got" = 1 ] && grep -q ASKED_FOR_UNREAD <<<"$out" || { echo "FAIL no transcripts stops as UNREAD ($got $out)"; fail=1; }
# 10 Dec 2026: her sessions run under two profiles (~/.claude and ~/.claude-wp); a quote from the second is hers too.
mkdir -p "$T/p2/proj"; printf '%s\n' '{"type":"user","message":{"role":"user","content":"LAND #293 now please"}}' > "$T/p2/proj/s.jsonl"
QG_TRANSCRIPTS="$T/p:$T/p2" HER_WORDS_CACHE="$T/c3" q 0 '## Asked for → done
| "LAND #293 now please" | ✅ |' "a quote from the second profile is hers"
# engfix #268: her words are hers alone (0600) and a quote older than the window never matches.
mode(){ stat -c %a "$1" 2>/dev/null || stat -f %Lp "$1"; }   # GNU (CI) or BSD (her Mac)
[ "$(mode "$T/c/words.txt")" = 600 ] && [ "$(mode "$T/c")" = 700 ] || { echo "FAIL her words cache is not private"; fail=1; }
printf '2020-01-01\tan ancient ruling nobody said lately\n' >> "$T/c/words.txt"
node -e "import('$PWD/quality-gates.mjs').then(m=>process.exit(m.inHerWords('an ancient ruling nobody said lately')===false?0:1))" || { echo "FAIL a quote older than 30 days still matches"; fail=1; }
! grep -q 'ancient ruling' "$T/c/words.txt" || { echo "FAIL the expired line was not pruned"; fail=1; }
# 10 Dec 2026: a run read words.txt mid-rewrite and kept only that day's lines, while the offsets said everything older
# had been read, so her true quotes stopped matching. A words file that lost lines is read again from the transcripts.
: > "$T/c/words.txt"
node -e "import('$PWD/quality-gates.mjs').then(m=>process.exit(m.inHerWords('yes do it all now - you yourself no subagents')===true?0:1))" || { echo "FAIL a words file that lost its lines is trusted: her real quote no longer matches"; fail=1; }
grep -q 'yes do it all now' "$T/c/words.txt" || { echo "FAIL the lost lines were not read back into the cache"; fail=1; }
! ls "$T/c"/*.tmp >/dev/null 2>&1 || { echo "FAIL a temporary file was left in the cache"; fail=1; }
# 12 Dec 2026: a worktree folder name is not a product name ("touch no .wt-wkys-* worktree" read as the WKYS Blueprint).
node -e "import('$PWD/quality-gates.mjs').then(m=>{const L=[{name:'X Blueprint',price:'\$1,500',repos:[],aliases:['WKYS']}];process.exit(m.buyerBarProblem('BUYER BAR: n/a — internal page only. Do not touch .wt-wkys-* or ~/GitHub/.wt-wkys-intake.',L)===null&&m.buyerBarProblem('Fix the seq23/WKYS intake page',L)?0:1)})" || { echo "FAIL a worktree folder name counts as a product name, or a real repo name stopped counting"; fail=1; }
[ $fail = 0 ] && echo "quality-gates: all ok"; exit $fail

#!/usr/bin/env bash
# pov-gates: the land --reads stop, the CUSTOMER READ panel, the scored agent test sets and the buyer-reads runner
# (her words 11 Dec 2026: "what can we do to make sure u do the POVs and 5 lines and entails with and buyeer customer will
# pay for it"; "we have an open loop about that too cutomer ready ?"). brief-gate's own cases are in test-brief-gate.sh,
# ai-run's deliverable cases in test-ai-run.sh.
set -u; cd "$(dirname "$0")/.." || exit 1; ROOT="$PWD"; T=$(mktemp -d); trap 'kill $SRV 2>/dev/null; rm -rf "$T"' EXIT; fail=0; n=0
want(){ n=$((n+1)); [ "$1" = "$2" ] || { echo "FAIL want $1 got $2: $3"; fail=$((fail+1)); }; }
has(){ n=$((n+1)); grep -q -- "$1" <<<"$2" || { echo "FAIL $3 (no '$1' in: $(printf '%s' "$2" | head -c 300))"; fail=$((fail+1)); }; }
export QG_READ_LOG="$T/reads.jsonl" QG_MODEL_PRIVATE_OK=
node pov-gates.mjs --self-test >/dev/null; want 0 $? "the module's own self-test"

# ---- land --reads (item 9) ----
GOOD='expert: one shared module holds every gate, hard stops at launch land and run | buyer: she never has to ask whether the POVs ran | lawyer: n/a — internal tooling with no terms or data'
node pov-gates.mjs reads "$GOOD" 2>/dev/null; want 0 $? "full reads pass"
node pov-gates.mjs reads "${GOOD/lawyer: n\/a — internal tooling with no terms or data/lawyer: the terms page keeps the refund cap as it is}" 2>/dev/null; want 0 $? "a real lawyer read passes"
for bad in '' 'expert: one shared module holds every gate | buyer: she never has to ask whether' "${GOOD/| lawyer: n\/a — internal tooling with no terms or data/| lawyer: n/a}" "${GOOD/buyer: she never has to ask whether the POVs ran/buyer: n/a — internal tooling with no buyer}" "${GOOD/expert: one shared module holds every gate, hard stops at launch land and run/expert: fine}"; do
  node pov-gates.mjs reads "$bad" 2>/dev/null; want 2 $? "reads refused: '${bad:0:60}…'"
done
out="$(cd "$T" && "$ROOT/land" 5 2>&1)"; rc=$?; has 'NAMED STOP \[READS_MISSING\]' "$out" "land with no --reads stops by name"; want 1 $rc "land with no --reads exits 1"
out="$(cd "$T" && "$ROOT/land" 5 --reads="expert: fine | buyer: ok" 2>&1)"; has 'READS_MISSING.*no lawyer: read' "$out" "land names the missing lawyer read"
out="$(cd "$T" && "$ROOT/land" 5 --reads="$GOOD" 2>&1)"; n=$((n+1)); grep -q READS_MISSING <<<"$out" && { echo "FAIL land refused full reads: $out"; fail=$((fail+1)); }
out="$(cd "$T" && "$ROOT/land" 5 --reads="expert: fine read here | buyer: none" --owner="ship it" 2>&1)"; n=$((n+1)); grep -q "NAMED STOP \[READS_MISSING\]" <<<"$out" && { echo "FAIL her --owner words were stopped by a read wording: $out"; fail=$((fail+1)); }; has "WARNING \[READS_MISSING\]" "$out" "with her words a bad read only warns"
has 'not in a git repo' "$out" "with full reads land goes on to its next step"
out="$(cd "$T" && "$ROOT/land" --check 2>&1)"; n=$((n+1)); grep -q READS_MISSING <<<"$out" && { echo "FAIL land --check (read-only) asks for reads"; fail=$((fail+1)); }
out="$(LAND_AFTER_LAND=/bin/true "$ROOT/land-after" 5 --task t1 2>&1)"; has 'READS_MISSING' "$out" "land-after with no --reads refuses before anything starts"
# a buyer read may cite a customer-read run, which must exist and have passed
printf '%s\n' '{"id":"aaaa111111","verdict":"PASS"}' '{"id":"bbbb222222","verdict":"FAIL"}' > "$QG_READ_LOG"
node pov-gates.mjs reads "${GOOD/buyer: she/buyer: customer-read:aaaa111111 passed, she}" 2>/dev/null; want 0 $? "a buyer read citing a passed panel run passes"
node pov-gates.mjs reads "${GOOD/buyer: she/buyer: customer-read:bbbb222222 says she}" 2>/dev/null; want 2 $? "a buyer read citing a FAILED panel run is refused"
node pov-gates.mjs reads "${GOOD/buyer: she/buyer: customer-read:cccc333333 says she}" 2>/dev/null; want 2 $? "a buyer read citing a run not in the log is refused"
: > "$QG_READ_LOG"

# ---- the CUSTOMER READ panel ----
WORK="$T/work.txt"; printf 'Plan your wedding budget in ten minutes.\nThe tracker adds every vendor deposit for you.\nStart free, no card.\n' > "$WORK"
mk(){ printf '%s\n' "$2" > "$T/$1.sh"; echo "sh $T/$1.sh"; }
YES=$(mk yes 'echo "{\"worth_it\":\"yes\",\"gap\":\"none\",\"quote\":\"Start free, no card.\",\"where\":\"hero\",\"fix\":\"none\"}"')
# reader N answers by the persona named in its prompt: the skimmer sees one gap, the skeptic another
MIXED=$(mk mixed 'p=$(cat); case "$p" in *skims*) echo "{\"worth_it\":\"no\",\"gap\":\"no price on the first screen\",\"quote\":\"Start free, no card.\",\"where\":\"hero\",\"fix\":\"add the price beside Start free\"}";; *burned*) echo "{\"worth_it\":\"no\",\"gap\":\"the ten minutes claim has no proof\",\"quote\":\"Plan your wedding budget in ten minutes.\",\"where\":\"headline\",\"fix\":\"show a finished budget\"}";; *) echo "{\"worth_it\":\"yes\",\"gap\":\"none\",\"quote\":\"Start free, no card.\",\"where\":\"hero\",\"fix\":\"none\"}";; esac')
for s in copy:1 page:3 paid:5 launch:5; do
  out="$(QG_MODEL_CMD="$YES" node pov-gates.mjs customer-read --file "$WORK" --stakes "${s%:*}" --label 'Dream Wedding page')"; rc=$?
  want 0 $rc "stakes ${s%:*}: all worth it is PASS"; want "${s#*:}" "$(grep -c '^- ' <<<"$out")" "stakes ${s%:*} has ${s#*:} reader(s)"
done
out="$(QG_MODEL_CMD="$YES" node pov-gates.mjs customer-read --file "$WORK" --stakes internal)"; rc=$?
want 0 $rc "internal work is skipped (exit 0)"; has 'SKIPPED' "$out" "internal work says skipped"; want 0 "$(grep -c '^- ' <<<"$out")" "internal work has no readers"
out="$(QG_MODEL_CMD="$MIXED" node pov-gates.mjs customer-read --file "$WORK" --stakes page --label 'Dream Wedding page')"; rc=$?
want 1 $rc "a reader saying not worth it FAILs"; has 'later readers added a gap: skeptic' "$out" "the run names the reader who added a gap reader 1 missed"
has '"added_by_later_readers":\["skeptic"\]' "$(tail -1 "$QG_READ_LOG")" "the log records which later readers added a gap"
out="$(QG_MODEL_CMD='exit 1' node pov-gates.mjs customer-read --file "$WORK" --stakes page)"; want 75 $? "a model that does not answer is UNKNOWN (75), never a pass"
INVENT=$(mk invent 'echo "{\"worth_it\":\"yes\",\"gap\":\"none\",\"quote\":\"The best planner in the world.\",\"where\":\"hero\",\"fix\":\"none\"}"')
out="$(QG_MODEL_CMD="$INVENT" node pov-gates.mjs customer-read --file "$WORK" --stakes copy)"; want 75 $? "a reader quoting a line not in the work is unknown"
out="$(QG_MODEL_CMD='echo not json' node pov-gates.mjs customer-read --file "$WORK" --stakes copy)"; want 75 $? "an answer that is not the JSON is unknown"
out="$(QG_MODEL_CMD="$YES" node pov-gates.mjs customer-read --file "$WORK" --stakes copy --label 'Time-2-Read story page')"; rc=$?
want 75 $rc "children's text (Time-2-Read) never goes to another model command: refused, unknown"; has 'paid Claude route' "$out" "the refusal names the paid Claude route"
out="$(QG_MODEL_CMD="$YES" node pov-gates.mjs customer-read --file "$WORK" --stakes copy --private)"; want 75 $? "--private text is refused off the Claude route"
out="$(QG_MODEL_CMD="$YES" node pov-gates.mjs customer-read --file "$T/none.txt" --stakes copy)"; want 75 $? "unreadable work is unknown"
out="$(QG_MODEL_CMD="$YES" node pov-gates.mjs customer-read --file "$WORK" --stakes lots)"; want 75 $? "an unknown stakes word is unknown"

# ---- the SEND GATES (rule auto-send-after-gates): expert, quality, buyer, legal on the exact post, in order ----
mkdir -p "$T/cards"; for c in growth copy-outreach legal-counsel-panel; do echo "# the $c card" > "$T/cards/$c.md"; done
export QG_CARDS_DIR="$T/cards" SG_SEEN="$T/sg-seen" QG_BOSS_RUNTIME="$T/no-runtime"; printf 'photo one' > "$T/p.jpg"; P="$T/post.json"
export QG_MAP="$T/sg-map.json"
echo '{"businesses":[{"key":"porch-and-party","label":"Porch"},{"key":"spry-labs","label":"Spry","units":[{"key":"time-2-read","label":"Time-2-Read"}]},{"key":"brokerage","label":"Brokerage"}]}' > "$QG_MAP"
post(){ node -e 'const [f,photo,extra]=process.argv.slice(1);require("fs").writeFileSync(f,JSON.stringify({channel:"Facebook group post",business:"Porch",dest:"https://www.facebook.com/groups/a/",rules:"be kind",text:"We set up this porch in Lakeland last week.",photo,facts:"- true",expert:"THE-EXPERT",expert_card:"growth",buyer:"THE-BUYER",...JSON.parse(extra||"{}")}))' "$P" "$T/p.jpg" "${1:-}"; }
# the stand-in model names the gate it was asked to be, then answers what SG_<gate> says (default: a sound pass)
cat > "$T/sg.sh" <<'M'
p=$(cat); case "$p" in *THE-EXPERT*) g=expert;; *"copy chief"*) g=quality;; *THE-BUYER*) g=buyer;; *"general counsel on this card"*) g=legal;; *) g=other;; esac
echo "$g" >> "$SG_SEEN"; case "$p" in *"against the playbook and rulings"*OUR-PLAYBOOK*|*OUR-PLAYBOOK*"against the playbook and rulings"*) echo "$g" >> "$SG_SEEN.book";; esac; eval "v=\${SG_$g:-pass}"
q="We set up this porch in Lakeland"
case "$v" in die) exit 1;; empty) exit 0;; junk) echo 'looks good to me, pass';; noquote) echo '{"verdict":"pass","why":"fine","quote":"words that are not there"}';; *) printf '{"verdict":"%s","why":"the %s reason","quote":"%s"}\n' "$v" "$g" "$q";; esac
M
sg(){ : > "$SG_SEEN"; out="$(QG_MODEL_CMD="sh $T/sg.sh" node pov-gates.mjs send-gates --file "$P" --out "$T/rec.json")"; rc=$?; seen="$(tr '\n' ' ' < "$SG_SEEN")"; }
chk(){ out="$(node pov-gates.mjs send-gates-check --file "$P" --record "${1:-$T/rec.json}")"; rc=$?; }
post '{"playbook":"OUR-PLAYBOOK"}'; rm -f "$SG_SEEN.book"; sg; want 0 $rc "a post with a playbook runs"; want expert "$(cat "$SG_SEEN.book" 2>/dev/null)" "the expert judges against the business's own playbook"
post; sg; want 0 $rc "four passes is PASS"; want 'expert quality buyer legal ' "$seen" "the gates run in her order, each once"
chk; want 0 $rc "the passed post may go out"
for g in expert quality buyer legal; do
  for v in hold:1 unsure:75 die:75 empty:75 junk:75 noquote:75; do
    export "SG_$g=${v%:*}"; post; sg; want "${v#*:}" $rc "$g answering ${v%:*} is never a pass"; chk; want 1 $rc "a post $g answered ${v%:*} on may not go out"; unset "SG_$g"
  done
done
export SG_expert=hold; sg; want 'expert ' "$seen" "a hold stops there: later gates never run, and the held gate is not asked again"; has 'HELD — expert: the expert reason' "$out" "the hold carries its reason"; unset SG_expert
post; sg; post '{"text":"We set up this porch in Lakeland last week. Guaranteed!"}'; chk; want 1 $rc "text edited after passing is held"; has 'changed after the gates passed' "$out" "and says why"
post '{"dest":"https://www.facebook.com/groups/b/"}'; chk; want 1 $rc "a pass for one group is not a pass for another"
post; printf 'photo two' > "$T/p.jpg"; chk; want 1 $rc "a photo swapped after passing is held"; printf 'photo one' > "$T/p.jpg"; chk; want 0 $rc "(the same photo passes again)"
chk "$T/no-record.json"; want 1 $rc "a post with no record is held"
node -e 'const r=require(process.argv[1]);r.gates.pop();require("fs").writeFileSync(process.argv[2],JSON.stringify(r))' "$T/rec.json" "$T/short.json"; chk "$T/short.json"; want 1 $rc "a record with no legal read is held, whatever its verdict word says"; has 'legal' "$out" "and names the missing gate"
rm "$T/cards/legal-counsel-panel.md"; sg; want 75 $rc "no counsel card: the legal read did not happen, so the post is held"; echo "# card" > "$T/cards/legal-counsel-panel.md"
post '{"photo":"/nowhere/p.jpg"}'; sg; want 75 $rc "a photo that cannot be read holds the post"; want '' "$seen" "with no model asked"
post '{"buyer":""}'; sg; want 75 $rc "a post that names no buyer is held"
out="$(node pov-gates.mjs send-gates --file "$T/none.json")"; want 75 $? "an unreadable post file is held"
# the real path: ai-run is asked for Claude on the plan only, and the photo run may open that one file and nothing else
cat > "$T/airun" <<'M'
#!/bin/sh
cat > /dev/null; echo "$AI_RUN_CALLER max=$AI_RUN_MAX_RUNS" >> "$SG_SEEN.who"; echo "bare=$AI_RUN_BARE credit=$AI_RUN_NO_CREDIT mcp=$AI_RUN_MCP args=$AI_RUN_CLAUDE_ARGS" >> "$SG_SEEN"
echo '{"verdict":"pass","why":"ok","quote":"We set up this porch in Lakeland"}'
M
chmod +x "$T/airun"; post; : > "$SG_SEEN"; QG_AI_RUN="$T/airun" node pov-gates.mjs send-gates --file "$P" >/dev/null; want 0 $? "the ai-run path passes a sound post"
want 4 "$(grep -c "bare= credit=1 mcp=none args=--tools Read --allowedTools=Read(/$T/p.jpg) --setting-sources=\$" "$SG_SEEN")" "each read with a photo has the Read tool for that file alone, credit off"
post '{"photo":null}'; : > "$SG_SEEN"; QG_AI_RUN="$T/airun" node pov-gates.mjs send-gates --file "$P" >/dev/null; want 4 "$(grep -c '^bare=1 credit=1' "$SG_SEEN")" "with no photo each read is bare"
want "agent-send-gates max=0" "$(sort -u "$SG_SEEN.who")" "every send-gate read names itself as the agents' own, so neither the plan's reserve nor a daily run count holds a send"

# ---- WHEN CLAUDE IS OUT (30 Dec 2026): the plan's other lanes with tools off, else wait ----
export QG_AI_RUN="$T/lanes-airun" SG_ENV="$T/sg-env"
cat > "$T/lanes-airun" <<'M'
#!/bin/sh
p=$(cat); case "$p" in *THE-EXPERT*) g=expert;; *"copy chief"*) g=quality;; *THE-BUYER*) g=buyer;; *) g=legal;; esac
echo "$g plan=$AI_RUN_PLAN_FALLBACK notools=$AI_RUN_NO_TOOLS noseat=$AI_RUN_NO_CLAUDE_SEAT image=$AI_RUN_IMAGE credit=$AI_RUN_NO_CREDIT" >> "$SG_ENV"
case "$p" in *OUR-SECRET-LINE*) echo "$g plan=$AI_RUN_PLAN_FALLBACK" >> "$SG_ENV.secret";; esac
v=${AR:-pass}
[ -z "$AI_RUN_PLAN_FALLBACK" ] && [ -n "${AR_CLAUDE:-}" ] && v=$AR_CLAUDE
case "$v" in unsure-then-*) if [ -e "$SG_ENV.once" ]; then v=${v#unsure-then-}; if [ "$v" = other ]; then v=pass; AR_ENGINE=codex; fi; else : > "$SG_ENV.once"; v=unsure; fi;; esac
ans(){ printf '{"verdict":"%s","why":"the %s reason","quote":"%s"}\n' "$1" "$g" "${q:-We set up this porch in Lakeland}"; }
case "$v" in down) exit 1;; passfail) ans pass; exit 1;; slow) exec sleep 5;; holdfail) ans hold; exit 1;; junk) v='';; noquote) v=pass; q='words that are not there';; esac
e=claude; [ -z "$AI_RUN_PLAN_FALLBACK" ] || e=codex
[ -n "${AR_NOROW:-}" ] || printf 'now\trole=brain\tengine=%s\tcaller=x\texit=0\n' "${AR_ENGINE:-$e}" >> "$AI_RUN_LANE_FILE"
if [ -z "$v" ]; then echo 'looks good to me, pass'; else ans "$v"; fi
M
chmod +x "$T/lanes-airun"
lg(){ : > "$SG_ENV"; rm -f "$SG_ENV.once" "$SG_ENV.secret"; out="$(node pov-gates.mjs send-gates --file "$P" --out "$T/rec.json")"; rc=$?; }
lanes(){ node -e 'console.log(require(process.argv[1]).gates.map((g)=>g.lane||"-").join(" "))' "$T/rec.json"; }
reads(){ node -e 'console.log(require(process.argv[1]).gates.map((g)=>String(g.read)).join(" "))' "$T/rec.json"; }

post; AR_CLAUDE=down lg; want 0 $rc "Claude out, another plan lane reads all four"; want 4 "$(grep -c ' plan= notools= noseat= image= credit=1$' "$SG_ENV")" "Claude is asked alone first"; want 4 "$(grep -c " plan=1 notools=1 noseat=1 image=$T/p.jpg credit=1\$" "$SG_ENV")" "an open post may use the plan's other lanes, tools off, the photo attached, credit never on"
want 'codex codex codex codex' "$(lanes)" "the record says which lane read each gate"; has '(read by codex)' "$out" "and so does the one line the sender logs"; has 'expert: pass \[codex\]' "$out" "and each printed gate"

post '{"photo":null}'; AR=down lg; want 75 $rc "every lane down is unknown, never a pass"; has 'the model did not answer' "$out" "and says no model answered"; chk; want 1 $rc "so the post may not go out"

# only a lane that gave NO answer is passed on: an answer that did not pass is never shopped to another lane
for v in hold:1 holdfail:1 unsure:75 junk:75 noquote:75 passfail:75; do AR=${v%:*} lg; want "${v#*:}" $rc "a plan lane answering ${v%:*} is never a pass"; want 0 "$(grep -c 'plan=1' "$SG_ENV")" "and no other lane is asked after ${v%:*}"; done
AR=unsure-then-pass AR_NOROW=1 lg; want 75 $rc "two answers from a lane nobody can name count as two lanes: the unsure stands"
AR=unsure-then-other lg; want 75 $rc "unsure from one lane then a pass from another stays unknown"; has 'unsure' "$out" "and the first lane's answer stands"
AR=unsure-then-pass lg; want 0 $rc "(the same lane, asked once more, may still pass it)"

# "read" in each gate: true when a lane answered, false only when no lane did (the sender retries on an explicit false)
post '{"photo":null}'; lg; want 'true true true true' "$(reads)" "a passed post was read at every gate"
AR_CLAUDE=down lg; want 'true true true true' "$(reads)" "and read by another lane counts"
for v in hold holdfail unsure junk noquote passfail; do AR=$v lg; want true "$(reads)" "a lane answering $v has read it"; done
AR=down lg; want false "$(reads)" "no lane answering is not read"
AR=unsure-then-down lg; want 75 $rc "unsure, then nobody on the retry, stays unknown"; want true "$(reads)" "and a lane did read it"; has 'unsure' "$out" "with the first answer kept"
post '{"photo":null,"expert_card":"no-such-card"}'; lg; want false "$(reads)" "a card that cannot be read means no lane read it"
post '{"photo":null}'; QG_GATES_BUDGET_SECS=0 lg; want false "$(reads)" "nor did one when the walk had no time left"
post '{"photo":null,"text":"We set up this porch in Lakeland for our LP dinner last week."}'; AR_CLAUDE=down lg; want false "$(reads)" "a private post nobody read while Claude is out"

# private text stays on Claude
export AI_RUN_PLAN_FALLBACK=1 AI_RUN_IMAGE=/left/over.png
post '{"photo":null,"text":"We set up this porch in Lakeland for our LP dinner last week."}'; AR=down lg
want 75 $rc "a private post waits for Claude"; want 0 "$(grep -vc ' plan= notools= noseat= image= credit=1$' "$SG_ENV")" "never another plan lane, whatever the environment says"
has 'private text stays on Claude, so it waits' "$out" "and says why"
unset AI_RUN_PLAN_FALLBACK AI_RUN_IMAGE
claude_only(){ post "$1"; AR_CLAUDE=down lg; want 75 $rc "$2 waits for Claude"; want 0 "$(grep -c 'plan=1' "$SG_ENV")" "$2 is never read by another lane"; }
for b in Time-2-Read Brokerage "Nobody Known"; do claude_only "{\"photo\":null,\"business\":\"$b\"}" "a $b post, however it reads,"; done
claude_only '{"photo":null,"business_key":"time-2-read"}' "a post carrying a private business key"
for t in "Read with Time 2 Read" "We Keep You Spry is open" "A note for a Fund I investor" 'Your allocation in the $4M SpaceX secondary' "My son Jaden, 7, loved it"; do claude_only "{\"photo\":null,\"text\":\"$t\"}" "\"$t\""; done
claude_only '{"photo":null,"channel":"LP newsletter"}' "a private channel name"
M0="$QG_MAP"; export QG_MAP="$T/no-map.json"; claude_only '{"photo":null}' "a post whose business map cannot be read"; export QG_MAP="$M0"
BOOK='{"photo":null,"playbook":"OUR-PLAYBOOK\nOUR-SECRET-LINE: the LP deal terms stay here"}'
post "$BOOK"; lg; want 0 $rc "a playbook with a private line still runs on Claude"; want 4 "$(grep -c ' plan=$' "$SG_ENV.secret")" "Claude reads the whole playbook"; want 4 "$(grep -c . "$SG_ENV")" "once a gate"
post "$BOOK"; AR_CLAUDE=down lg; want 0 $rc "Claude out: the other lanes read it"; want 0 "$(grep -c 'plan=1' "$SG_ENV.secret")" "without the private line"; want 4 "$(grep -c ' plan=1 ' "$SG_ENV")" "(they were asked)"

# the whole walk fits the sender's limit: a stuck lane is cut off and the post waits
post '{"photo":null}'; t0=$SECONDS; AR=slow QG_GATES_BUDGET_SECS=2 lg; want 75 $rc "a stuck lane past the walk's time is unknown"; has 'ran out of time' "$out" "and says the walk ran out of time"
n=$((n+1)); [ $((SECONDS-t0)) -lt 5 ] || { echo "FAIL the walk waited $((SECONDS-t0))s on a 2s budget"; fail=$((fail+1)); }
unset QG_AI_RUN SG_ENV
unset QG_CARDS_DIR QG_MAP

# ---- scored agent test sets (Noelle, Simone) ----
for a in noelle simone; do out="$(./agent-score $a)"; want 0 $? "$a's test set scores 100%"; has "^$a: 5/5$" "$out" "$a prints her score"; done
node -e 'const d=require("./agent-tests/noelle.json");d.cases[2].expect="run";console.log(JSON.stringify(d))' > "$T/broken.json"
out="$(./agent-score "$T/broken.json")"; want 1 $? "a set whose gate verdict disagrees scores below 100% and exits 1"; has 'noelle: 4/5' "$out" "the broken set prints 4/5"
node -e 'const d=require("./agent-tests/simone.json");d.cases[1].because="EXPERT POV";console.log(JSON.stringify(d))' > "$T/reason.json"
./agent-score "$T/reason.json" >/dev/null; want 1 $? "a refusal for the wrong reason does not score"
./agent-score "$T/missing.json" >/dev/null; want 75 $? "a missing test set is unknown, not a score"

# ---- buyer-reads: dry run spends nothing, --go writes the fix list grouped by repo ----
mkdir -p "$T/site"; { echo '<html><head><title>Plan it</title><script>var x=1</script></head><body><h1>Plan your wedding budget in ten minutes.</h1>'; for i in 1 2 3 4 5 6 7 8; do echo "<p>The tracker adds every vendor deposit for you, line $i of the page.</p>"; done; echo '<p>Start free, no card.</p></body></html>'; } > "$T/site/index.html"
echo '<html><body><div id="root"></div></body></html>' > "$T/site/shell.html"
PORT=$((20000 + RANDOM % 20000)); node -e 'const h=require("http"),f=require("fs");h.createServer((q,r)=>{try{r.end(f.readFileSync(process.argv[1]+(q.url==="/"?"/index.html":q.url)))}catch{r.statusCode=404;r.end()}}).listen(+process.argv[2])' "$T/site" "$PORT" & SRV=$!; disown "$SRV" 2>/dev/null
for _ in 1 2 3 4 5 6 7 8 9 10; do curl -s "http://127.0.0.1:$PORT/" >/dev/null && break; sleep 0.2; done
printf '%s' '{"businesses":[{"key":"spry","units":[{"key":"dream-wedding","offers":[{"name":"PDF","price":"$9","repos":["seq23/dream-wedding-builder"]}]},{"key":"time-2-read","offers":[{"name":"P","price":"$1","repos":["seq23/dailystory"]}]}]}]}' > "$T/map.json"
printf '{"apps":[{"key":"dream-wedding","label":"Dream Wedding","url":"http://127.0.0.1:%s/"},{"key":"time-2-read","label":"Time-2-Read","url":"http://127.0.0.1:%s/shell.html"},{"key":"gone","label":"Gone","url":"http://127.0.0.1:%s/nope"}]}' "$PORT" "$PORT" "$PORT" > "$T/apps.json"
CALLS="$T/calls"; COUNT=$(mk count "echo x >> $CALLS; sh $T/mixed.sh")
out="$(QG_MAP="$T/map.json" QG_MODEL_CMD="$COUNT" node buyer-reads.mjs --config "$T/apps.json" --out "$T/fix.md")"; rc=$?
want 0 $rc "the dry run exits 0"; has 'ESTIMATE: 5 reads' "$out" "the dry run prints the estimate (5 readers, 1 judgeable app)"; has 'DRY RUN: no model ran' "$out" "the dry run says it stopped"
n=$((n+1)); [ ! -e "$CALLS" ] && [ ! -e "$T/fix.md" ] || { echo "FAIL the dry run called a model or wrote the fix list"; fail=$((fail+1)); }
out="$(QG_MAP="$T/map.json" QG_MODEL_CMD="$COUNT" node buyer-reads.mjs --config "$T/apps.json" --out "$T/fix.md" --go)"; rc=$?
want 75 $rc "--go with apps it could not judge ends 75 (unknown), never 0"; want 5 "$(grep -c . "$CALLS")" "--go ran 5 readers on the one judgeable page"
F="$(cat "$T/fix.md" 2>/dev/null)"
has '^## seq23/dream-wedding-builder' "$F" "the fix list has a section per repo (from the business map)"
has 'quoted: "Plan your wedding budget in ten minutes."' "$F" "each fix carries the reader's quoted line"
has 'change: add the price beside Start free' "$F" "each fix carries the concrete change"
has '\*\*hero\*\*' "$F" "each fix names its page or screen"
has 'Time-2-Read.*UNKNOWN.*too short to judge' "$F" "a JS-only page is unknown, with no readers"
has 'Gone.*UNKNOWN.*not fetched (HTTP 404)' "$F" "an unfetchable page is unknown"
n=$((n+1)); grep -qi 'file\|issue' <<<"$(grep -v '^#' "$T/fix.md" | grep -v 'quoted:')" && { echo "FAIL the fix list has a filing step"; fail=$((fail+1)); }

echo "pov-gates: $((n-fail))/$n ok"; [ "$n" -gt 0 ] || exit 3; exit $((fail>0))

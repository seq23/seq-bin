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

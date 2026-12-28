#!/usr/bin/env bash
# 28 Dec 2026, two "STUCK — NEEDS YOU" emails that did not need her (one on a report saying nothing was stuck, one asking
# for a builder). Her rule (stuck-alarm): one email per block, only when a model reads that nobody but her can act, or
# when no model can answer. The model is a fake here: what is tested is what the code does with each answer and each
# failure. No mail, no network, no live file.
set -u
here="$(cd "$(dirname "$0")/.." && pwd)"; fail=0
d="$(mktemp -d)"; trap 'rm -rf "$d"' EXIT
mkdir -p "$d/state" "$d/Work/tasks"
cat > "$d/ai-run" <<'FAKE'
#!/usr/bin/env bash
cat > "$HOME/prompt.seen"
echo "tail=${AI_RUN_TAIL:-} bare=${AI_RUN_BARE:-} caller=${AI_RUN_CALLER:-} dirs=${AI_RUN_ADD_DIRS:-} args=$*" > "$HOME/env.seen"
[ -f "$HOME/answer" ] || exit 75
cat "$HOME/answer"
FAKE
chmod +x "$d/ai-run"
bad() { echo "FAIL: $1"; fail=1; }
ledger="$d/state/stuck-emailed.jsonl"
report() { printf '%s\n' "$1" > "$d/report.txt"; }
STUCK='x
STUCK: TEST the letter is stopped
FRICTION_FIXED: 0'
CALM='x
Nothing is stuck.
FRICTION_FIXED: 0'
answer() { # <act_kind> <act> <urgent> <stuck> [same_as] [taken_by]
  python3 -c 'import json,sys;a=sys.argv[1:]+["",""];print(json.dumps({"act_kind":a[0],"act":a[1],"urgent":a[2],"stuck":a[3]=="true","same_as":a[4] or None,"taken_by":a[5] or None,"line":"TEST judged line","why":"TEST why"}))' "$@" > "$d/answer"; }
decide() { OUT="$(HOME="$d" AI_RUN_ADD_DIRS=/leak node "$here/scooter-watch-decide.mjs" "$d/report.txt" --state "$d/state" --ai-run "$d/ai-run" --subject "TEST subject" --failed "${1:-}")"
  VERDICT="$(printf '%s\n' "$OUT" | sed -n 1p)"; LINE="$(printf '%s\n' "$OUT" | sed -n 2p)"; ACT="$(printf '%s\n' "$OUT" | sed -n 4p)"; }
is() { [ "$VERDICT" = "$1" ] || bad "$2: wanted $1, got $VERDICT ($(printf '%s' "$OUT" | tr '\n' ' '))"; }

# Every kind of block only she can clear is sent, and the subject and first line name the act.
report "$STUCK"
for kind in pay sign-in code money-yes legal-yes partner-yes; do
  answer "$kind" "TEST do the $kind thing" none true; decide; is send "$kind"
  [ "$LINE" = "TEST do the $kind thing" ] && [ "$ACT" = "TEST do the $kind thing" ] || bad "$kind: the act was not named: $LINE / $ACT"
done
grep -q 'tail=1 bare=1 caller=scooter-watch-decide.mjs dirs= args=--role brain' "$d/env.seen" || bad "the judge was not a bare paid-lane call: $(cat "$d/env.seen")"
grep -q 'TEST the letter is stopped' "$d/prompt.seen" || bad "the judge was not given the report"
# What cannot wait reaches her with no act of hers.
for urgent in money outage wren-down security; do answer none "" "$urgent" true; decide; is send "urgent $urgent"; done
report "$CALM"; answer none "" outage false; decide; is send "an outage in a report that says nothing is stuck"

# A kind with no act named is not hers; developer work is Wren's; nothing stuck never sends.
report "$STUCK"; answer sign-in "" none true; decide; is wren "a kind with no act named"
answer none "" none true; decide; is wren "developer work"
report "$CALM"; answer none "" none false; decide; is quiet "nothing is stuck"
answer pay "TEST pay the renewal" none false; decide; is send "an act of hers in a report that says nothing is stuck"
answer none "" none false; decide "the tail was cut off"; is wren "a failed tail whose model sees nothing stuck"

# No model, or an answer of the wrong shape: she is told.
report "$STUCK"; rm -f "$d/answer"; decide; is send "no model could answer"
[ "$LINE" = "TEST the letter is stopped" ] || bad "with no model the subject lost the STUCK line: $LINE"
echo 'I cannot help with that' > "$d/answer"; decide; is send "an answer that is not JSON"
echo '{"act_kind":"none"}' > "$d/answer"; decide; is send "an answer with keys missing"
echo '{"act_kind":"vibes","urgent":"none","stuck":true}' > "$d/answer"; decide; is send "an act kind that does not exist"
echo '{"act_kind":"pay","act":{"x":1},"urgent":"none","stuck":true}' > "$d/answer"; decide; is send "an act that is not a sentence"; [ "$LINE" = "TEST the letter is stopped" ] || bad "a broken act became the subject: $LINE"
report "$CALM"; rm -f "$d/answer"; decide "the tail wrote no report"; is send "no model and a failed tail"
decide; is wren "no model, no STUCK line, nothing failed"

# One email per block: the ledger.
rec() { HOME="$d" node "$here/scooter-watch-decide.mjs" "$d/report.txt" --state "$d/state" --record "$1"; }
report "$STUCK"; : > "$ledger"; rec "TEST sign in to the mail account"
id="$(python3 -c 'import json,sys;print(json.loads(open(sys.argv[1]).readline())["id"])' "$ledger")"
[ -n "$id" ] || bad "no id was recorded"
rm -f "$d/answer"; decide; is quiet "no model, the same STUCK line already emailed"
report "$(printf 'x\nSTUCK: TEST mail is failing again under a new title\nFRICTION_FIXED: 0')"
answer sign-in "TEST sign in to mail" none true "$id"; decide; is quiet "the same block under a new title"
grep -q "$id .*TEST sign in to the mail account" "$d/prompt.seen" || bad "the judge was not shown what she already has"
answer none "" money true "$id"; decide; is quiet "the same urgent block again"
answer none "" none true "$id"; decide; is wren-emailed "developer work on a block already emailed"
answer pay "TEST pay the invoice" none true s00000000; decide; is send "an id that is not in the ledger"
# Two days on, a new outage or the same words with no model is told again; an act she already has is not.
python3 - "$ledger" <<'PY'
import datetime, json, sys
e = json.loads(open(sys.argv[1]).readline()); e["at"] = (datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(days=2)).strftime("%Y-%m-%dT%H:%M:%SZ")
open(sys.argv[1], "w").write(json.dumps(e) + "\n")
PY
answer none "" outage true "$id"; decide; is send "a new outage matched to an email two days old"
answer sign-in "TEST sign in to mail" none true "$id"; decide; is quiet "an act she was asked for two days ago"
report "$STUCK"; rm -f "$d/answer"; decide; is send "no model, the same words two days later"
python3 - "$ledger" <<'PY'
import json, sys
e = json.loads(open(sys.argv[1]).readline()); e["at"] = "2020-01-01T00:00:00Z"
open(sys.argv[1], "w").write(json.dumps(e) + "\n")
PY
answer sign-in "TEST sign in to mail" none true "$id"; decide; is send "an email older than the ledger keeps"
: > "$ledger"

# Work a live Claude session holds is not raised; only a live one, and never over her own act.
report "$STUCK"
printf 'STATUS: building - now\nGoal: West Peek: TEST fix the letter\n' > "$d/Work/tasks/test-letter.md"
printf 'STATUS: building - now\nGoal: TEST another business\n' > "$d/Work/tasks/test-other.md"
printf 'STATUS: PASS 1 abc\nGoal: West Peek TEST done\n' > "$d/Work/tasks/test-done.md"
printf 'STATUS: review 2 def\nGoal: West Peek TEST old\n' > "$d/Work/tasks/test-old.md"; touch -t 202001010000 "$d/Work/tasks/test-old.md"
answer none "" none true "" test-letter; decide; is quiet "a live session has it"
grep -q 'test-letter: STATUS: building.*TEST fix the letter' "$d/prompt.seen" || bad "the judge was not shown the live session"
grep -qE 'test-(done|old):' "$d/prompt.seen" && bad "a finished or stale sheet was shown as live"
grep -q 'TEST another business' "$d/prompt.seen" && bad "another business's sheet was shown to West Peek's model"
for gone in test-done test-old test-nobody; do answer none "" none true "" "$gone"; decide; is wren "taken by $gone, which is not live"; done
answer pay "TEST pay it" none true "" test-letter; decide; is send "her own act while a session works"
answer none "" outage true "" test-letter; decide; is send "an outage while a session works"

[ $fail = 0 ] && echo "test-scooter-watch-decide: OK (her six acts and four urgencies send; developer work, no-act, nothing stuck do not; no model sends; one per block; live sessions)"; exit $fail

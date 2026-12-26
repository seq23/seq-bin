#!/usr/bin/env bash
# The ask and reply checkpoints of the rules registry (boss-os src/shared/boss/rules.json).
set -euo pipefail
cd "$(dirname "$0")/.."
node ask-hook.mjs --self-test
node reply-check.mjs --self-test
out=$(printf '{"prompt":"make sure it works"}' | node ask-hook.mjs)
grep -q RULING <<<"$out" || { echo "FAIL ask-hook did not flag a ruling end to end"; exit 1; }
# Real hook, real stdin, several turns of one session: only what changed, and everything again after a compaction.
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
export ASK_HOOK_STATE_DIR="$tmp/state" HOME="$tmp"
: > "$tmp/t.jsonl"
turn() { printf '{"session_id":"s1","transcript_path":"%s","prompt":"%s"}' "$tmp/t.jsonl" "$1" | node ask-hook.mjs; }
one=$(turn "make sure the delete all button works")
for k in ENTAILS RULING LAST_LINE; do grep -q "$k" <<<"$one" || { echo "FAIL the first turn is missing $k"; exit 1; }; done
echo '{"type":"assistant"}' >> "$tmp/t.jsonl"
two=$(turn "make sure the delete all button works")
[ -z "$two" ] || { echo "FAIL the same notes were added again: $two"; exit 1; }
three=$(turn "lets discuss, no agents")
grep -q NOAGENTS <<<"$three" || { echo "FAIL a new note was held back"; exit 1; }
if grep -qE "DISCUSS|LAST_LINE" <<<"$three"; then echo "FAIL a keyword discussion flag or an unchanged line: $three"; exit 1; fi
echo '{"type":"system","subtype":"compact_boundary","content":"Conversation compacted"}' >> "$tmp/t.jsonl"
four=$(turn "go")
grep -q LAST_LINE <<<"$four" || { echo "FAIL the last-line note did not return after a compaction"; exit 1; }
log="$HOME/Library/Logs/ask-hook.log"
[ "$(grep -c ' added 0 of ' "$log")" = 1 ] || { echo "FAIL the log does not count the one turn that added nothing"; exit 1; }
if grep -qiE "delete all|discuss" "$log"; then echo "FAIL the log holds words from the chat"; exit 1; fi
rm -rf "$tmp/Library"; : > "$tmp/Library"
five=$(printf '{"session_id":"s2","transcript_path":"%s","prompt":"go"}' "$tmp/t.jsonl" | node ask-hook.mjs) || { echo "FAIL a log that cannot be written stopped the hook"; exit 1; }
grep -q LAST_LINE <<<"$five" || { echo "FAIL a log that cannot be written lost the notes"; exit 1; }
echo "rules-checkpoints: all ok"

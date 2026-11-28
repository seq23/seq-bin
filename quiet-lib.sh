#!/bin/bash
# quiet-lib.sh — the ONE picker of "the first failing line" in a test or CI log, sourced by pr-watch,
# ci-status and test-quiet (28 Nov 2026, token cuts: agents read one line, never the whole log).
#
#   first_failing_line < log   -> the first line that names a failure, cleaned and cut to 220 characters;
#                                 prints nothing when the log names none (the caller says so in its own words).
# Structure only: a test runner's failure markers, never a guess at what a person meant.
#
# In order (review of #216, 28 Nov 2026: on seq-bin job 140911410780 the old single pass picked
# "✔ PASS closes with the check's words; FAIL returns it …", a PASSING line, over "  FAIL …and gives the fix"):
#   1. a line that STARTS with a failure marker (not ok, FAIL, FAILED, ✗ ✖ ×, Error:, AssertionError, error TS…);
#   2. a marker anywhere in a line that is not itself a pass (a line starting ok, ✔, ✓ or PASS is never picked);
#   3. GitHub's own ##[error] line.
first_failing_line() {
  local log line
  log="$(perl -pe 's/\e\[[0-9;]*[A-Za-z]//g; s/^[0-9T:.-]+Z //')"
  line="$(grep -m1 -E '^[[:space:]]*(not ok |FAIL([: ]|$)|FAILED|✗|✖|×|Error: |AssertionError|error TS[0-9])' <<<"$log" \
    || grep -vE '^[[:space:]]*(ok( |$)|✔|✓|PASS)' <<<"$log" | grep -m1 -E 'not ok |FAIL[: ]|FAIL$|✗|✖|×|AssertionError|Error: |error TS|FAILED' \
    || grep -m1 '##\[error\]' <<<"$log")"
  printf '%s' "$line" | sed -E 's/^[[:space:]]+//' | cut -c1-220
}

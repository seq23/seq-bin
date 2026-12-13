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

# before_boot <epoch>: rc 0 when that moment is before this computer last started, so whatever process left it there is gone
# and its process number may belong to another program now (12 Dec 2026: the Mac restarted at 22:57 under the night pass).
# An unreadable start time answers no. BOOT_EPOCH stands in for it in tests.
boot_epoch() {
  if [ -n "${BOOT_EPOCH:-}" ]; then echo "$BOOT_EPOCH"
  elif [ -r /proc/stat ]; then awk '$1=="btime"{print $2}' /proc/stat
  else sysctl -n kern.boottime 2>/dev/null | sed -nE 's/^\{ sec = ([0-9]+),.*/\1/p'; fi
}
before_boot() { local b; b="$(boot_epoch)"; [[ "${1:-}" =~ ^[0-9]+$ && "$b" =~ ^[0-9]+$ ]] && [ "$1" -lt "$b" ]; }
file_epoch() { stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null; }

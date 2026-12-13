#!/bin/bash
# quiet-lib.sh — the ONE picker of "the first failing line" in a test or CI log, sourced by pr-watch,
# ci-status and test-quiet (28 Nov 2026, token cuts: agents read one line, never the whole log).
#
#   first_failing_line < log   -> the first line that names a failure, cleaned and cut to 220 characters;
#                                 prints nothing when the log names none (the caller says so in its own words).
# Structure only: a test runner's failure markers, never a guess at what a person meant.
# Also here, for the jobs that source it: before_boot, file_epoch, and ask_model (the one call to the shared free reader).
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

# ask_model <instruction> <source> <a literal the answer must carry> -> stdout the answer; rc 0 answered. Shared by
# post-land-check (the live verdicts) and land (does this Outcome prove anything). LOG: where its words go (default none);
# ASK_MODEL_SECS: the most seconds it may take (default: the reader's own bound); POST_LAND_FREE_READ stands in for it.
ask_model() {
  # THE SHARED FREE READER (27 Nov 2026, boss-os #584 Not built): a free model with NO tools reads the instruction
  # (system role) and the source (user role, evidence only) and answers in text, through boss-os
  # scripts/ops/free-read.mjs run in the vault. No shell, no files, no connectors, none of her settings or logins.
  # Its exit 3 (free reader down, allowance spent, no usable answer) prints nothing, so the line is COULDNT-CHECK.
  # --kind 3 (4 Dec 2026, model plan draft 3): the read walks THE ONE MODEL ORDER (boss-os chains.json kind 3: the free
  # lanes, then Antigravity, her Claude seat, the capped API last), so a spent free allowance falls through to the next
  # lane instead of ending the read (10 of 3 Dec's 47 unchecked lines were FREE_ALLOWANCE_EXHAUSTED).
  local LOG="${LOG:-/dev/null}" bound=() o i rc
  [ -z "${ASK_MODEL_SECS:-}" ] || bound=(timeout --kill-after=5 "$ASK_MODEL_SECS")
  o="$(mktemp)"; i="$(mktemp)"; printf '%s\n' "$1" > "$i"
  if [ -n "${POST_LAND_FREE_READ:-}" ]; then
    printf '%s\n' "$2" | ${bound[@]+"${bound[@]}"} "$POST_LAND_FREE_READ" --worker danielle --kind 3 --instruction-file "$i" --require "$3" > "$o" 2>>"$LOG"; rc=$?
  else
    printf '%s\n' "$2" | (cd "$HOME/.boss-os/runtime" && ${bound[@]+"${bound[@]}"} npm run --silent vault:run -- node scripts/ops/free-read.mjs \
      --worker danielle --kind 3 --instruction-file "$i" --require "$3") > "$o" 2>>"$LOG"; rc=$?
  fi
  cat "$o" >> "$LOG" 2>/dev/null; cat "$o"; rm -f "$o" "$i"; return "$rc"
}

#!/bin/bash
# The `validate` job of validate.yml: green only when every part of the lane passed. RESULTS is toJSON(needs).
# Failed, cancelled, skipped (did not run), empty or unreadable is red.
set -uo pipefail

[ -n "${RESULTS:-}" ] || { echo "NAMED STOP [NO_RESULTS] no part results were given, so nothing is proven."; exit 1; }
jq -r 'to_entries[] | "\(.key): \(.value.result)"' <<<"$RESULTS"
ok="$(jq -r 'type == "object" and length > 0 and all(.[]; .result == "success")' <<<"$RESULTS")"
[ "$ok" = "true" ] || { echo "NAMED STOP [PART_NOT_GREEN] a part failed, was cancelled, did not run or could not be read."; exit 1; }
echo "every part passed"

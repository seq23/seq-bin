#!/bin/bash
# The `validate` job of validate.yml: green only when every part of the lane passed. RESULTS is toJSON(needs).
# Failed, cancelled, skipped (did not run), empty or unreadable is red. One part may be "not needed": the Mac
# job, when it was skipped AND the job that decides it passed and said no file it reads changed.
set -uo pipefail

not_needed='(.["mac-needed"].result == "success" and .["mac-needed"].outputs.needed == "false"
             and .["mac-snapshot"].result == "skipped")'
jq -r "$not_needed as \$off | to_entries[] |
  if \$off and .key == \"mac-snapshot\" then \"mac-snapshot: not needed (no file it reads changed): it did not run\"
  else \"\(.key): \(.value.result)\" end" <<<"$RESULTS"
ok="$(jq -r "type == \"object\" and length > 0 and ($not_needed as \$off |
  all(to_entries[]; .value.result == \"success\" or (\$off and .key == \"mac-snapshot\")))" <<<"$RESULTS")"
[ "$ok" = "true" ] || { echo "NAMED STOP [PART_NOT_GREEN] a part failed, was cancelled, did not run or could not be read."; exit 1; }
echo "every part that was needed passed"

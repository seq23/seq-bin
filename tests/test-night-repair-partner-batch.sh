#!/usr/bin/env bash
# 23 Dec 2026: one repair field over 240 characters threw away a whole batch of confirmed partner repairs
# (PARTNER_BRIEF_INVALID). A long field is cut, a row with an address or card id is refused alone, the rest queue.
set -u
here="$(cd "$(dirname "$0")/.." && pwd)"; fail=0
d="$(mktemp -d)"; trap 'rm -rf "$d"' EXIT
long="$(python3 -c 'print("word " * 200)')"
python3 - "$d/batch.json" "$long" <<'PY'
import json, sys
ok = {"component": "src/a.ts", "observed": sys.argv[2].strip(), "expected": "y y y", "proof": "z z z"}
bad = {"component": "src/b.ts", "observed": "mail someone@realdomain.com about it", "expected": "y y y", "proof": "z z z"}
json.dump([ok, bad], open(sys.argv[1], "w"))
PY
out="$(NIGHT_REPAIR_DIR="$d/nr" "$here/night-repair" enqueue-partner "$d/batch.json" 2>&1)"; rc=$?
[ $rc = 0 ] || { echo "FAIL: a batch with one bad row was refused whole (rc $rc): $out"; fail=1; }
echo "$out" | grep -q 'PARTNER_ROW_REFUSED\] 1 of 2' || { echo "FAIL: the refused row was not named: $out"; fail=1; }
n="$(ls "$d/nr/partner-queue" 2>/dev/null | wc -l | tr -d ' ')"; [ "$n" = 1 ] || { echo "FAIL: expected 1 queued repair, got $n"; fail=1; }
f="$(ls "$d/nr/partner-queue"/*.md 2>/dev/null | head -1)"; [ -n "$f" ] && [ "$(grep '^Observed:' "$f" | wc -c)" -lt 640 ] || { echo "FAIL: the long field was not cut"; fail=1; }
[ $fail = 0 ] && echo "test-night-repair-partner-batch: OK (long field cut, bad row refused alone, rest queued)"; exit $fail

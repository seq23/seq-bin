#!/bin/bash
# shellcheck disable=SC2016,SC2034  # the single-quoted checks are read by eval later, RC inside them included
# The partner tail's lines for the daily work check, from the WHOLE script (scooter-watch.sh) in a scratch HOME:
# one OWED or NOTHING OWED line per run, and unknown (never 0 or done) when it could not count.
# No mail, no vault, no model, no launchd: node, sleep, stat, date and launchctl are stubs.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
W="$(mktemp -d)"; HOLDER=""
trap '[ -z "$HOLDER" ] || kill "$HOLDER" 2>/dev/null; rm -rf "$W"' EXIT
passes=0 fails=0
check() { local label="$1"; shift; if "$@"; then passes=$((passes+1)); else echo "  FAIL $label"; fails=$((fails+1)); sed 's/^/      /' "$OUT"; fi; }

BIN="$W/stubs"; H="$W/home"; STATE="$H/Library/Logs/scooter-watch/state"
mkdir -p "$BIN" "$H/bin" "$H/GitHub/west-peek-os" "$H/.config/seq-bin"
for s in scooter-watch-dead-lock.sh scooter-watch-run-fix.sh scooter-watch-watchdog.sh; do printf '#!/bin/bash\nexit 0\n' > "$H/bin/$s"; done
printf '#!/bin/bash\ncase "$*" in *"d1 execute"*) cat "%s/d1.json" ;; *) echo sent ;; esac\n' "$W" > "$BIN/node"
printf '#!/bin/bash\nexit 0\n' > "$BIN/sleep"
printf '#!/bin/bash\nexit 0\n' > "$BIN/launchctl"
printf '#!/bin/bash\n[ "$1" = -f ] && exec python3 -c "import os,sys; print(int(os.path.getmtime(sys.argv[1])))" "$3"\nexec /usr/bin/stat "$@"\n' > "$BIN/stat"
printf '#!/bin/bash\n[ -n "${FAKE_NOW:-}" ] && [ "$*" = "-u +%%s" ] && { echo "$FAKE_NOW"; exit 0; }\nexec /bin/date "$@"\n' > "$BIN/date"
chmod +x "$H/bin/"* "$BIN/"*
address() { printf 'OWNER_ADDR=owner@example.com\nPARTNER_ADDR=partner@example.com\n' > "$H/.config/seq-bin/addresses.env"; }

rows() { # ids -> the OS inbound table holding those partner emails
  python3 -c 'import json,sys; print(json.dumps([{"success": True, "results": [{"id": i, "date": "2026-12-01T10:00:00Z", "from": "partner@example.com", "subject": "TEST ask " + i, "work_card_id": ""} for i in sys.argv[1:]]}]))' "$@" > "$W/d1.json"
}
# Each run writes its own file: the script's tee can still be writing after it exits (slow CI runners), and a
# late write from the run before must never land in this run's record (red main 25 Dec 2026, run 51854194103).
N=0; OUT="$W/out.0"
# Opened for append: the script's account lines (fd 3) and its tee share this file, and on Linux a late tee
# write at its own offset overwrote the account line (run 51855617200); append puts every write at the end.
run() { N=$((N+1)); OUT="$W/out.$N"; : > "$OUT"; (cd "$W" && env HOME="$H" PATH="$BIN:$PATH" "$ROOT/scooter-watch.sh") >> "$OUT" 2>&1; RC=$?; }
owes() { [ "$(grep -cE '^(OWED|NOTHING OWED) ' "$OUT")" -eq 1 ] && grep -qx "$1" "$OUT"; }
out() { grep -qx "$1" "$OUT"; }
waits() { grep -qE '^WAITING until [0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z for '"$1"'$' "$OUT"; }
E="partner events handed to a tail"

address; rows m1 m2; run
check "two new partner emails: exit 0, both owed" eval '[ "$RC" -eq 0 ] && owes "OWED 2 $E"'
check "…and both handed to a tail" out "OUTPUT 2 $E"

run
check "nothing new: says nothing was owed, never a silent run" owes "NOTHING OWED because no new partner email reached the OS"

/bin/sleep 120 & HOLDER=$!
rows m1 m2 m3; mkdir -p "$STATE/.fix-lock"; echo "$HOLDER" > "$STATE/.fix-lock/pid"; run
check "an agent in flight: the new email is owed and not yet handed over" eval 'owes "OWED 1 $E" && out "OUTPUT 0 $E"'
check "…with the time it is waiting until" waits "the tail agent in flight to finish"
kill "$HOLDER" 2>/dev/null; wait "$HOLDER" 2>/dev/null; HOLDER=""; rm -rf "$STATE/.fix-lock"

echo "plan seat out of room" > "$STATE/codex-wait"; run
check "a stopped tail: owed, not handed over" eval 'owes "OWED 1 $E" && out "OUTPUT 0 $E"'
check "…with the hourly retry named" waits "the hourly retry of the stopped tail"
rm -f "$STATE/codex-wait"

/bin/sleep 120 & HOLDER=$!
mkdir -p "$H/Library/Logs/scooter-watch/.lock"; echo "$HOLDER" > "$H/Library/Logs/scooter-watch/.lock/pid"; run
check "a check already running: nothing owed by this one, exit 0" eval '[ "$RC" -eq 0 ] && owes "NOTHING OWED because another check is already running"'
kill "$HOLDER" 2>/dev/null; wait "$HOLDER" 2>/dev/null; HOLDER=""; rm -rf "$H/Library/Logs/scooter-watch/.lock"

printf '[{"success":false}]' > "$W/d1.json"; run
check "a failed inbox query: exit 1 and owed is unknown" eval '[ "$RC" -eq 1 ] && owes "OWED unknown $E"'
check "…never an OUTPUT count" eval '! grep -q "^OUTPUT " "$OUT"'

rm -f "$H/.config/seq-bin/addresses.env"; rows m1; run
check "no address file: owed is unknown, never nothing" eval '[ "$RC" -eq 1 ] && owes "OWED unknown $E"'
address

FAKE_NOW=1900000000 run
check "after the tail window: nothing owed, and why" eval '[ "$RC" -eq 0 ] && owes "NOTHING OWED because the 90-day tail window has ended"'

echo "test-scooter-watch-owed: $passes passed, $fails failed"
[ "$fails" -eq 0 ] && [ "$passes" -ge 12 ]

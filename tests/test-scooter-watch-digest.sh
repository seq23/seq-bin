#!/bin/bash
# Behaviour test for the lines scooter-watch-digest.sh gives the daily check: OWED and OUTPUT reach
# launchd's stdout (the script sends everything else to its own log). Fake HOME, fake node (no vault,
# no email), fixed clock: nothing is sent.
set -u
BIN="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
fail=0; bad(){ echo "FAIL: $1"; fail=1; }
S="$T/home/Library/Logs/scooter-watch/state"
mkdir -p "$S" "$T/home/GitHub/west-peek-os" "$T/stubbin"
: > "$S/mail-log.tsv"; : > "$S/fix-log.md"
REAL_DATE="$(command -v date)"
cat > "$T/stubbin/date" <<SH
#!/bin/bash
[ "\$*" = "-u +%s" ] && { cat "$T/now"; exit 0; }
exec "$REAL_DATE" "\$@"
SH
cat > "$T/stubbin/node" <<SH
#!/bin/bash
[ -f "$T/send-fails" ] && { echo "send refused"; exit 1; }
echo "sent"
SH
chmod +x "$T/stubbin/date" "$T/stubbin/node"
run(){ env HOME="$T/home" PATH="$T/stubbin:$PATH" bash "$BIN/scooter-watch-digest.sh" 2>&1; }
says(){ [ "$(grep -c '^OWED ' <<<"$out")" = 1 ] && grep -q "^OWED $1 weekly partner digests" <<<"$out" && grep -q "^OUTPUT $2 weekly partner digests sent" <<<"$out"; }

echo 1796000000 > "$T/now"   # 29 Nov 2026, inside the watch window
touch "$T/send-fails"; out=$(run); rc=$?
[ $rc -eq 1 ] && says 1 0 || bad "a failed send was not exit 1, OWED 1, OUTPUT 0: $rc $out"
rm "$T/send-fails"; out=$(run); rc=$?
[ $rc -eq 0 ] && says 1 1 || bad "a sent digest was not OWED 1, OUTPUT 1: $rc $out"
out=$(run); rc=$?
[ $rc -eq 0 ] && says 0 0 && grep -q "^NOTHING OWED because this week" <<<"$out" || bad "the retry slot was not OWED 0 with its reason: $rc $out"
echo 1800200000 > "$T/now"; rm -f "$S/digest-last-sent"   # 17 Jan 2027, after the window
out=$(run); rc=$?
[ $rc -eq 0 ] && says 0 0 && grep -q "^NOTHING OWED because the watch window" <<<"$out" || bad "after the window it was not OWED 0 with its reason: $rc $out"

[ $fail -eq 0 ] && echo "scooter-watch-digest: ok"
exit $fail

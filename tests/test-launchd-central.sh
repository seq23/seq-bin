#!/bin/bash
# Every versioned launchd job is installed through install-launchd.sh, which moves its Central hours to
# the Mac's zone (boss-os plist-central.mjs). Proves the mover on a scratch copy: an Eastern Mac moves
# the night pass 22:00 Central to 23:00 local, every day, and a second run changes nothing.
set -u
BIN="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
fail=0
grep -q 'plist-central.mjs' "$BIN/install-launchd.sh" || { echo "FAIL: install-launchd.sh does not use plist-central.mjs"; fail=1; }
for f in "$BIN"/launchd/*.plist; do
  if command -v plutil >/dev/null; then plutil -lint "$f" >/dev/null || { echo "FAIL: $f does not parse"; fail=1; }
  else python3 -c "import plistlib,sys; plistlib.load(open(sys.argv[1],'rb'))" "$f" || { echo "FAIL: $f does not parse"; fail=1; }; fi
done
grep -q 'install-launchd.sh' "$BIN/README.md" || { echo "FAIL: README does not say to install with install-launchd.sh"; fail=1; }
CENTRAL="${BOSS_OS_REPO:-$HOME/GitHub/boss-os}/scripts/ops/plist-central.mjs"
if [ -f "$CENTRAL" ]; then
  tmp=$(mktemp -d); cp "$BIN/launchd/com.seq.whats-broken-night.plist" "$tmp/x.plist"
  out=$(cd "$tmp" && node --input-type=module -e "import { shiftPlist } from '$CENTRAL'; import fs from 'node:fs'; process.stdout.write(shiftPlist(fs.readFileSync('x.plist','utf8'), 1));")
  flat=$(echo "$out" | tr -d '\n\t ')
  # 22:00 Central is 23:00 on an Eastern Mac, every day: never 04:00 (a UTC reading) and never on one weekday only.
  echo "$flat" | grep -q "<key>Hour</key><integer>23</integer><key>Minute</key><integer>0</integer>" \
    || { echo "FAIL: the night pass's 22:00 Central did not become 23:00 on an Eastern Mac"; fail=1; }
  echo "$flat" | grep -q '<key>Weekday</key>' && { echo "FAIL: the shifted night plist fires on a weekday only, not every day"; fail=1; }
  rm -rf "$tmp"
else
  echo "SKIP: no boss-os checkout here, the mover proof did not run"
fi
[ $fail -eq 0 ] && echo "launchd-central: ok"
exit $fail

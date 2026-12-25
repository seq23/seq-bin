#!/bin/bash
# Behaviour test for tz-watch.sh: a fake Mac moving Eastern -> Central -> Eastern gets its plists
# rewritten to the right local hour each time, through the real install-launchd.sh and the real
# boss-os mover; an unchanged zone rewrites nothing; a job mid-run defers the reinstall; a failing
# installer is a NAMED STOP with an Open Loops row, closed by the next success. Fake launchctl, fake
# LaunchAgents, stub intake: nothing on this machine is touched.
set -u
BIN="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
T=$(cd "$(mktemp -d)" && pwd -P)  # real path: the mover only runs as a CLI when argv[1] is its real path
export PAUSED_JOBS_FILE="$T/no-paused-list"   # never the Mac's real list (tests/test-paused-jobs.sh covers it)
fail=0; bad(){ echo "FAIL: $1"; fail=1; }

# The one mover, from boss-os (a local checkout, else main on GitHub; boss-os is public).
# The mover reads the Schedule manifest beside it (each Mac job's macWindow), so both come together.
BOSS="$T/boss"; mkdir -p "$BOSS/scripts/ops" "$BOSS/src/shared/boss/schedule"
for rel in scripts/ops/plist-central.mjs src/shared/boss/schedule/clock.mjs src/shared/boss/schedule/manifest.json; do
  src="${BOSS_OS_REPO:-$HOME/GitHub/boss-os}/$rel"
  if [ -f "$src" ]; then cp "$src" "$BOSS/$rel"
  else curl -fsSL --retry 5 "https://raw.githubusercontent.com/seq23/boss-os/main/$rel" -o "$BOSS/$rel" \
    || { echo "FAIL: could not fetch boss-os $rel; nothing was tested"; exit 1; }; fi
done

mkdir -p "$T/src" "$T/agents" "$T/state" "$T/stubbin"
cp "$BIN/launchd/com.seq.drive-backup.plist" "$BIN/launchd/com.seq.whats-broken-list.plist" "$BIN/launchd/retired.txt" "$T/src/"
# Fake launchctl: records bootstraps; `list` names every installed job, PID 123 for any in $T/busy.
cat > "$T/stubbin/launchctl" <<SH
#!/bin/bash
case "\$1" in
  bootstrap) echo "bootstrap \$3" >> "$T/lctl.log" ;;
  bootout) echo "bootout \$2" >> "$T/lctl.log" ;;
  list) for f in "$T"/agents/*.plist; do l=\$(basename "\$f" .plist); if grep -qx "\$l" "$T/busy" 2>/dev/null; then printf '123\t0\t%s\n' "\$l"; else printf -- '-\t0\t%s\n' "\$l"; fi; done ;;
esac
exit 0
SH
chmod +x "$T/stubbin/launchctl"
# Off macOS, a plutil on PATH is not Apple's (the Ubuntu runner has one that rejects every plist).
if [ "$(uname)" != Darwin ]; then
  cat > "$T/stubbin/plutil" <<'SH'
#!/bin/bash
[ "$1" = -lint ] && shift
for f; do python3 -c 'import plistlib, sys; plistlib.load(open(sys.argv[1], "rb"))' "$f" || exit 1; done
SH
  chmod +x "$T/stubbin/plutil"
fi

# Stub Open Loops intake: one JSON line per post.
cat > "$T/stub.mjs" <<'JS'
import http from "node:http"; import fs from "node:fs";
const dir = process.argv[2];
http.createServer((req, res) => { let b = ""; req.on("data", (d) => (b += d)); req.on("end", () => {
  fs.appendFileSync(`${dir}/posts.jsonl`, b + "\n"); res.writeHead(200, { "content-type": "application/json" }); res.end('{"ok":true}');
}); }).listen(0, "127.0.0.1", function () { fs.writeFileSync(`${dir}/port`, String(this.address().port)); });
JS
node "$T/stub.mjs" "$T" & STUB=$!
trap 'kill $STUB 2>/dev/null; rm -rf "$T"' EXIT
for _ in $(seq 1 300); do [ -s "$T/port" ] && break; sleep 0.1; done  # up to 30 s: a cold CI runner once took over 5 s to start node (6 Nov 2026)
[ -s "$T/port" ] || { echo "FAIL: stub intake did not start"; exit 1; }

OPEN_LOOPS_URL="http://127.0.0.1:$(cat "$T/port")/intake"
export LAUNCHD_RELOAD_STATE="$T/reload-state" PATH="$T/stubbin:$PATH" OPEN_LOOPS_URL BOSS_OS_REPO="$BOSS" LAUNCHCTL="$T/stubbin/launchctl" LAUNCH_AGENTS_DIR="$T/agents" LAUNCHD_SRC="$T/src" \
  TZ_WATCH_STATE="$T/state" TZ_WATCH_LOG="$T/tz.log" TZ_WATCH_NO_VAULT=1 BOSS_OPEN_LOOPS_TOKEN=olt_test
# A retired job still installed from before (4 Dec 2026: the CI sweep's three, launchd/retired.txt).
printf '<?xml version="1.0"?><plist version="1.0"><dict><key>Label</key><string>com.seq.ci-sweep</string></dict></plist>\n' > "$T/agents/com.seq.ci-sweep.plist"
export LAUNCHD_ARCHIVE="$T/archive"
INSTALL="seq-bin|$BIN/install-launchd.sh com.seq.drive-backup com.seq.whats-broken-list"
run(){ TZ_WATCH_ZONE="$1" TZ_WATCH_INSTALLERS="${2:-$INSTALL}" "$BIN/tz-watch.sh" > "$T/out" 2>&1; }
hour(){ tr -d '\n\t ' < "$T/agents/$1.plist" | grep -o '<key>Hour</key><integer>[0-9]*</integer>' | head -1 | grep -o '[0-9]*</integer>' | grep -o '[0-9]*'; }
boots(){ grep -c bootstrap "$T/lctl.log" 2>/dev/null || echo 0; }

run America/New_York || bad "first Eastern run exited non-zero: $(tail -8 "$T/out")"
[ "$(hour com.seq.drive-backup)" = 23 ] || bad "Eastern: 22:00 Central should be Hour 23, got $(hour com.seq.drive-backup)"
[ "$(hour com.seq.whats-broken-list)" = 7 ] || bad "Eastern: 06:25 Central should be Hour 7, got $(hour com.seq.whats-broken-list)"
[ ! -e "$T/agents/com.seq.ci-sweep.plist" ] && grep -q "bootout gui/.*/com.seq.ci-sweep$" "$T/lctl.log" && ls "$T/archive"/com.seq.ci-sweep.plist.* >/dev/null 2>&1 \
  || bad "the retired com.seq.ci-sweep was not booted out and archived by the installer"
"$BIN/install-launchd.sh" com.seq.ci-sweep-retry > "$T/ret.out" 2>&1 && bad "installing a retired job exited 0"
grep -q "NAMED STOP \[RETIRED_JOB\] com.seq.ci-sweep-retry" "$T/ret.out" || bad "installing a retired job was not NAMED STOP [RETIRED_JOB]: $(cat "$T/ret.out")"
[ "$(cat "$T/state/seq-bin")" = "America/New_York 1" ] || bad "zone not recorded: $(cat "$T/state/seq-bin" 2>/dev/null)"
b=$(boots); sum=$(cat "$T"/agents/*.plist | cksum)
# The lines the daily check reads: one OWED, then what was done (boss-os supervision/owed.mjs).
counts(){ [ "$(grep -c '^OWED ' "$T/out")" = 1 ] && grep -q "^OWED $1 installers" "$T/out" && grep -q "^OUTPUT $2 installers moved" "$T/out"; }
counts 1 1 || bad "a moving run did not say OWED 1, OUTPUT 1: $(cat "$T/out")"

run America/New_York || bad "unchanged zone exited non-zero"
[ "$(boots)" = "$b" ] || bad "unchanged zone reloaded jobs"
[ "$(cat "$T"/agents/*.plist | cksum)" = "$sum" ] || bad "unchanged zone rewrote a plist"
grep -q "in step" "$T/out" || bad "unchanged zone did not say it was in step"
counts 0 0 && grep -q '^NOTHING OWED because ' "$T/out" || bad "a quiet run did not say OWED 0 with its reason: $(cat "$T/out")"

run America/Chicago || bad "Central run exited non-zero"
[ "$(hour com.seq.drive-backup)" = 22 ] || bad "Central: drive-backup should be Hour 22, got $(hour com.seq.drive-backup)"
[ "$(hour com.seq.whats-broken-list)" = 6 ] || bad "Central: whats-broken-list should be Hour 6, got $(hour com.seq.whats-broken-list)"

echo com.seq.drive-backup > "$T/busy"; b=$(boots)
run America/New_York || bad "deferred run exited non-zero"
grep -q "TZ_WATCH_DEFERRED" "$T/out" || bad "a running job did not defer the reinstall"
[ "$(boots)" = "$b" ] && [ "$(hour com.seq.drive-backup)" = 22 ] || bad "reinstalled under a running job"
counts 1 0 && grep -qE '^WAITING until 20[0-9]{2}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}Z for ' "$T/out" || bad "a deferred run did not say what it waits for: $(cat "$T/out")"
rm -f "$T/busy"
run America/New_York || bad "back-to-Eastern run exited non-zero"
[ "$(hour com.seq.drive-backup)" = 23 ] || bad "back to Eastern: drive-backup should be Hour 23 again, got $(hour com.seq.drive-backup)"
[ "$(hour com.seq.whats-broken-list)" = 7 ] || bad "back to Eastern: whats-broken-list should be Hour 7 again"

run America/Chicago "broken|exit 7" && bad "a failing installer exited 0"
grep -q "NAMED STOP \[TZ_WATCH_INSTALL_FAILED\] broken" "$T/out" || bad "a failing installer was not a named stop"
counts 1 0 && ! grep -q '^WAITING ' "$T/out" || bad "a failed installer was not OWED 1, OUTPUT 0: $(cat "$T/out")"
grep -q '"stop":"TZ_WATCH_INSTALL_FAILED"' "$T/posts.jsonl" 2>/dev/null || bad "a failing installer opened no Open Loops row"
run America/Chicago "broken|true" || bad "the repaired installer exited non-zero"
grep -q '"cleared":true' "$T/posts.jsonl" 2>/dev/null || bad "success did not close the Open Loops row"

# Her zone reaches Boss OS on a change, even while jobs run (it moves no plist).
TZ_WATCH_ZONE=America/New_York "$BIN/tz-watch.sh" --list | grep -q "^boss-owner-zone|.*scripts/ops/owner-zone.mjs" || bad "the default list does not tell Boss OS her zone"
echo com.seq.drive-backup > "$T/busy"
run America/New_York "boss-owner-zone|echo told > '$T/told'" || bad "the owner-zone run exited non-zero"
[ -s "$T/told" ] || bad "the owner-zone run was deferred behind a running job"
run America/Chicago "boss-owner-zone|echo told-again > '$T/told'" || bad "the zone-change owner-zone run exited non-zero"
grep -q told-again "$T/told" || bad "a zone change did not tell Boss OS again"
rm -f "$T/busy"

[ $fail -eq 0 ] && echo "tz-watch: ok"
exit $fail

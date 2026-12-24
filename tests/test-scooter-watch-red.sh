#!/usr/bin/env bash
# 24 Dec 2026, her words: "i should have seen red urgency". A tail that could not fix something sends a subject that
# starts "🔴 STUCK — NEEDS YOU:" (its own STUCK line, or, failing that, nothing fixed with code repairs left open), and the
# email carries a red banner. A run that fixed it keeps the plain subject.
set -u
here="$(cd "$(dirname "$0")/.." && pwd)"; fail=0
d="$(mktemp -d)"; trap 'rm -rf "$d"' EXIT
mkdir -p "$d/GitHub/west-peek-os/scripts/vault" "$d/state" "$d/bin"
printf '#!/usr/bin/env bash\nexit 0\n' > "$d/ai-run"; chmod +x "$d/ai-run"
cat > "$d/GitHub/west-peek-os/scripts/vault/vault.mjs" <<'FAKE'
import { spawnSync } from "node:child_process";
const r = spawnSync(process.argv[4], process.argv.slice(5), { stdio: "inherit", env: { ...process.env, WP_CLAUDE_CODE_OAUTH_TOKEN: "wp-plan-token" } });
process.exit(r.status ?? 1);
FAKE
cat > "$d/bin/scooter-watch-report.mjs" <<'FAKE'
import { writeFileSync } from "node:fs"; writeFileSync(process.env.HOME + "/subject.seen", process.argv[3] ?? ""); console.log("sent id=x");
FAKE
# The repair launcher is faked: a test never starts a real worker. It records what it was asked for.
mkdir -p "$d/fake-repair"; printf '#!/bin/sh\necho "$*" >> "$HOME/partner-now.seen"\n' > "$d/fake-repair/night-repair"; chmod +x "$d/fake-repair/night-repair"
export SCOOTER_WATCH_NIGHT_REPAIR="$d/fake-repair/night-repair"
run() { mkdir -p "$d/lock"; echo prompt > "$d/prompt"; echo "<m1@x>" > "$d/lock/ids"; rm -f "$d/subject.seen"
  printf '%s\n' "$1" > "$d/state/report.txt"
  HOME="$d" bash "$here/scooter-watch-run-fix.sh" "$d/prompt" "$d/state/tail.log" "$d/lock" "$d/ai-run" "$d/state/report.txt" "West Peek: 2027 goals page" >/dev/null 2>&1; }
run "$(printf 'West Peek: 2027 goals page\nSTUCK: Porter cannot build /nye; the two-repo repair must go live\nFRICTION_FIXED: 0')"
grep -q '^🔴 STUCK — NEEDS YOU: Partner tail: Porter cannot build /nye' "$d/subject.seen" || { echo "FAIL: a STUCK line did not make the subject red: $(cat "$d/subject.seen")"; fail=1; }
echo '[{"component":"src/a.ts","observed":"x","expected":"y","proof":"z"}]' > "$d/state/tail.engineering.json"
run "$(printf 'West Peek: 2027 goals page\nFRICTION_FIXED: 0')"
grep -q '^🔴 STUCK — NEEDS YOU: .*1 code repair(s) not live' "$d/subject.seen" || { echo "FAIL: nothing fixed with a repair open stayed plain: $(cat "$d/subject.seen")"; fail=1; }
rm -f "$d/state/tail.engineering.json"
run "$(printf 'West Peek: 2027 goals page\nFRICTION_FIXED: 2')"
grep -q '🔴' "$d/subject.seen" && { echo "FAIL: a fixed run was marked red"; fail=1; }
grep -q '— 2 fixed$' "$d/subject.seen" || { echo "FAIL: a fixed run lost its plain subject: $(cat "$d/subject.seen")"; fail=1; }
# The banner: the real sender builds red HTML only for a red subject.
grep -q 'stuck = subject.startsWith("🔴")' "$here/scooter-watch-report.mjs" && grep -q 'background:#c62828' "$here/scooter-watch-report.mjs" || { echo "FAIL: the red banner is gone from the sender"; fail=1; }
[ $fail = 0 ] && echo "test-scooter-watch-red: OK (STUCK line red, repairs-open fallback red, fixed run plain, banner)"; exit $fail

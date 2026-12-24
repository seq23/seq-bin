#!/usr/bin/env bash
# The headless tail agent runs with background tasks off, so a wait can never end its turn and idle it
# to the 2h cap (17 Nov 2026, west-peek-os#494). Runs the real wrapper with a fake ai-run that records its env.
set -u
here="$(dirname "$0")/.."; fail=0
d="$(mktemp -d)"; trap 'rm -rf "$d"' EXIT
mkdir -p "$d/GitHub/west-peek-os/scripts/vault" "$d/state" "$d/lock"; echo "prompt" > "$d/prompt"
cat > "$d/ai-run" <<'FAKE'
#!/usr/bin/env bash
env > "$(dirname "$0")/env.seen"
cat > "$(dirname "$0")/state/tail.engineering.json" <<'JSON'
[{"component":"src/intake.ts","observed":"An empty input creates a duplicate card.","expected":"Skip empty inputs.","proof":"Run the empty fixture."}]
JSON
FAKE
chmod +x "$d/ai-run"
# A fake West Peek vault: runs the command after `run --` with the plan token (or none).
cat > "$d/GitHub/west-peek-os/scripts/vault/vault.mjs" <<'FAKE'
import { spawnSync } from "node:child_process";
const r = spawnSync(process.argv[4], process.argv.slice(5), { stdio: "inherit", env: { ...process.env, WP_CLAUDE_CODE_OAUTH_TOKEN: process.env.FAKE_WP_TOKEN ?? "wp-plan-token" } });
process.exit(r.status ?? 1);
FAKE
# The repair launcher is faked: a test never starts a real worker. It records what it was asked for.
mkdir -p "$d/fake-repair"; printf '#!/bin/sh\necho "$*" >> "$HOME/partner-now.seen"\n' > "$d/fake-repair/night-repair"; chmod +x "$d/fake-repair/night-repair"
export SCOOTER_WATCH_NIGHT_REPAIR="$d/fake-repair/night-repair"
HOME="$d" bash "$here/scooter-watch-run-fix.sh" "$d/prompt" "$d/state/tail.log" "$d/lock" "$d/ai-run" "" "" >/dev/null 2>&1
[ -f "$d/env.seen" ] || { echo "FAIL: the wrapper never launched the agent"; exit 1; }
grep -qx 'CLAUDE_CODE_DISABLE_BACKGROUND_TASKS=1' "$d/env.seen" || { echo "FAIL: the tail agent runs with background tasks on"; fail=1; }
grep -q 'West Peek engineering handoff accepted' "$d/state/report.log" || { echo "FAIL: the tail did not queue its engineering brief"; fail=1; }
[ "$(find "$d/Library/Logs/night-repair/partner-queue" -name '*.md' | wc -l | tr -d ' ')" = 1 ] || { echo "FAIL: expected one queued engineering brief"; fail=1; }
for _ in 1 2 3 4 5 6 7 8 9 10; do [ -s "$d/partner-now.seen" ] && break; sleep 0.3; done
grep -qx 'partner-now' "$d/partner-now.seen" 2>/dev/null || { echo "FAIL: the queued partner repair was not started at once"; fail=1; }
[ $fail = 0 ] && echo "test-scooter-watch-foreground: OK (background tasks off)"; exit $fail

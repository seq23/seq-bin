#!/bin/bash
# Sourced by every test that runs the real ai-run: points AI_RUN_CHAINS_MJS at THE ONE MODEL ORDER, boss-os
# src/shared/models/chains.mjs + chains.json — her runtime checkout on the Mac, else (CI) boss-os main's pair downloaded
# into "$1" (the test's own temp dir). A copy is never kept or typed in seq-bin. No plan = NAMED STOP, exit 3.
. "$(dirname "${BASH_SOURCE[0]}")/boss-file.sh"
model_plan() { # model_plan <temp dir>
  export AI_RUN_CHAINS_MJS="${AI_RUN_CHAINS_MJS:-$HOME/.boss-os/runtime/src/shared/models/chains.mjs}"
  [ -f "$AI_RUN_CHAINS_MJS" ] && [ -f "$(dirname "$AI_RUN_CHAINS_MJS")/chains.json" ] && return 0
  export AI_RUN_CHAINS_MJS="$1/model-plan/chains.mjs"; mkdir -p "$1/model-plan"
  local f; for f in chains.json chains.mjs; do
    boss_file "src/shared/models/$f" "$1/model-plan/$f" ||
      { echo "NAMED STOP [NO_PLAN] boss-os main's $f could not be downloaded."; exit 3; }
  done
}
# model_plan_codex_first <temp dir>: run after model_plan. boss-os #952 (her ruling 15 Dec 2026: "claude can be before codex
# for builds") put Claude's plan seat first in kind 2, so a worker run reaches Codex only when Claude is out. Tests that prove
# Codex's own lane (or a wrapper's own decisions around a Codex round) run on the live plan with kind 2 ROTATED to start at
# Codex: the lanes before codex_seat move to just before the credit, which stays last. Nothing is typed: every lane and model
# still comes from boss-os. LIVE_CHAINS_MJS keeps the live plan for the checks that read it as it is.
model_plan_codex_first() {
  export LIVE_CHAINS_MJS="$AI_RUN_CHAINS_MJS"; local d="$1/plan-codex-first"; mkdir -p "$d"; cp "$LIVE_CHAINS_MJS" "$d/chains.mjs"
  node -e 'const fs = require("fs"); const c = JSON.parse(fs.readFileSync(process.argv[1], "utf8")); const o = c.kinds["2"].order;
    const i = o.findIndex((s) => s.lane === "codex_seat"); if (i < 0) { console.log("NAMED STOP [NO_CODEX_LANE] kind 2 has no codex_seat"); process.exit(3); }
    const rest = o.slice(i), api = rest[rest.length - 1].lane === "claude_api" ? [rest.pop()] : [];
    c.kinds["2"].order = [...rest, ...o.slice(0, i), ...api];
    // Fixture-only selectors while a central plan release is in flight. All AI invocations in these tests are fakes.
    c.models.codex_seat ??= {routine: "fixture-routine", routine_escalation: "fixture-escalation"}; fs.writeFileSync(process.argv[2], JSON.stringify(c));' \
    "$(dirname "$LIVE_CHAINS_MJS")/chains.json" "$d/chains.json" || exit 3
  export AI_RUN_CHAINS_MJS="$d/chains.mjs"
}

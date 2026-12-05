#!/bin/bash
# Sourced by every test that runs the real ai-run: points AI_RUN_CHAINS_MJS at THE ONE MODEL ORDER, boss-os
# src/shared/models/chains.mjs + chains.json — her runtime checkout on the Mac, else (CI) boss-os main's pair downloaded
# into "$1" (the test's own temp dir). A copy is never kept or typed in seq-bin. No plan = NAMED STOP, exit 3.
model_plan() { # model_plan <temp dir>
  export AI_RUN_CHAINS_MJS="${AI_RUN_CHAINS_MJS:-$HOME/.boss-os/runtime/src/shared/models/chains.mjs}"
  [ -f "$AI_RUN_CHAINS_MJS" ] && [ -f "$(dirname "$AI_RUN_CHAINS_MJS")/chains.json" ] && return 0
  export AI_RUN_CHAINS_MJS="$1/model-plan/chains.mjs"; mkdir -p "$1/model-plan"
  local f; for f in chains.json chains.mjs; do
    curl -fsSL --retry 3 "https://raw.githubusercontent.com/seq23/boss-os/main/src/shared/models/$f" -o "$1/model-plan/$f" ||
      { echo "NAMED STOP [NO_PLAN] boss-os main's $f could not be downloaded."; exit 3; }
  done
}

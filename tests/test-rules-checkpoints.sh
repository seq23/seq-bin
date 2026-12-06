#!/usr/bin/env bash
# The ask and reply checkpoints of the rules registry (boss-os src/shared/boss/rules.json).
set -euo pipefail
cd "$(dirname "$0")/.."
node ask-hook.mjs --self-test
node reply-check.mjs --self-test
out=$(printf '{"prompt":"make sure it works"}' | node ask-hook.mjs)
grep -q RULING <<<"$out" || { echo "FAIL ask-hook did not flag a ruling end to end"; exit 1; }
echo "rules-checkpoints: all ok"

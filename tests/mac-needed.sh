#!/bin/bash
# Does this run need the Mac job? Writes needed=true|false for validate.yml.
# Only a pull request can say false, and only after git has read the changed files and matched none of them
# against tests/mac-reads.txt. Anything it cannot read stops with a red job.
#   EVENT  the workflow's event name      $1  the repository (default: the one this file is in)
set -euo pipefail

cd "${1:-$(dirname "$0")/..}"
needed=true
if [ "${EVENT:-}" = "pull_request" ]; then
  # actions/checkout gives a pull request its merge commit: parent 1 is the base, parent 2 the branch.
  git rev-parse -q --verify 'HEAD^2' >/dev/null \
    || { echo "NAMED STOP [NOT_A_MERGE_COMMIT] HEAD has no second parent, so the pull request's changes cannot be read."; exit 1; }
  changed=$(git -c core.quotePath=false diff --name-only --no-renames 'HEAD^1' HEAD)
  if [ -n "$changed" ]; then
    hit=$(git sparse-checkout check-rules --no-cone --rules-file tests/mac-reads.txt <<<"$changed")
    [ -n "$hit" ] || needed=false
  fi
  printf 'changed:\n%s\non the Mac list:\n%s\n' "$changed" "${hit:-(none)}"
fi
echo "needed=$needed" | tee -a "${GITHUB_OUTPUT:-/dev/null}"

#!/bin/bash
# tests/mac-needed.sh says whether a run needs the Mac job. Proven on throwaway repos shaped like the merge
# commit GitHub checks out for a pull request, with the real tests/mac-reads.txt.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
export GIT_CONFIG_GLOBAL=/dev/null
fails=0; cases=0

repo() { # a base commit on main and a checked-out branch `pr`
  rm -rf "$T/r"; git init -q -b main "$T/r"; mkdir -p "$T/r/tests" "$T/r/launchd"
  cp "$ROOT/tests/mac-reads.txt" "$T/r/tests/"
  echo a > "$T/r/mac-window"; echo a > "$T/r/README.md"; echo a > "$T/r/launchd/x.plist"
  git -C "$T/r" add -A; git -C "$T/r" commit -qm base; git -C "$T/r" checkout -qb pr
}
merge() { # commit the branch's edits, then merge it into main as GitHub does
  git -C "$T/r" add -A; git -C "$T/r" commit -qm change --allow-empty
  git -C "$T/r" checkout -q main; git -C "$T/r" merge -q --no-ff -m merge pr
}
expect() { # $1 name, $2 want: true | false | stop, $3 event
  cases=$((cases + 1)); rm -f "$T/out"
  GITHUB_OUTPUT="$T/out" EVENT="$3" bash "$ROOT/tests/mac-needed.sh" "$T/r" > "$T/log" 2>&1; rc=$?
  got=$(sed -n 's/^needed=//p' "$T/out" 2>/dev/null)
  [ "$rc" = 0 ] || got=stop
  [ "$got" = "$2" ] || { fails=$((fails + 1)); echo "  x $1: wanted $2, got '$got' (exit $rc)"; sed 's/^/      /' "$T/log"; }
}

repo; echo b > "$T/r/README.md"; merge;          expect "a file the Mac never reads" false pull_request
repo; echo b > "$T/r/mac-window"; merge;         expect "a listed file" true pull_request
repo; echo b > "$T/r/launchd/x.plist"; merge;    expect "a file in a listed folder" true pull_request
repo; echo b > "$T/r/launchd/new.plist"; merge;  expect "a new file in a listed folder" true pull_request
repo; rm "$T/r/mac-window"; merge;               expect "a listed file deleted" true pull_request
repo; mv "$T/r/mac-window" "$T/r/elsewhere"; merge; expect "a listed file renamed away" true pull_request
repo; echo b > "$T/r/README.md"; echo b > "$T/r/mac-window"; merge; expect "one listed file among others" true pull_request
repo; mkdir -p "$T/r/sub"; echo b > "$T/r/sub/mac-window"; merge; expect "the same name in another folder" false pull_request
repo; merge;                                     expect "a pull request with no changed file" true pull_request
repo; echo b > "$T/r/README.md"; merge;          expect "a push to main" true push
repo; echo b > "$T/r/README.md"; merge;          expect "a manual run" true workflow_dispatch
repo; echo b > "$T/r/README.md"; git -C "$T/r" commit -qam one
expect "a checkout that is not the merge commit" stop pull_request
repo; echo b > "$T/r/README.md"; merge; rm "$T/r/tests/mac-reads.txt"; expect "no list to read" stop pull_request

[ "$fails" = 0 ] || { echo "test-mac-needed: FAIL ($fails of $cases)"; exit 1; }
echo "test-mac-needed: PASS ($cases cases)"

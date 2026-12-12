#!/bin/bash
# 11 Dec 2026: `land 256 --repo …` hit the unknown-flag message, whose unescaped quotes turned its
# `|` into shell pipes and `<her words>` into a redirect: it ran `buyer:` and `her` as commands.
# An unknown flag must stop with the one named line and run nothing else.
set -uo pipefail
LAND="$(cd "$(dirname "$0")" && pwd)/../land"
d="$(mktemp -d)"; trap 'rm -rf "$d"' EXIT
out="$(cd "$d" && git init -q && bash "$LAND" 1 --bogus-flag 2>&1)"
fails=0
echo "$out" | grep -q 'unknown flag --bogus-flag' || { echo "FAIL: no named unknown-flag line"; fails=1; }
echo "$out" | grep -qiE 'command not found|No such file or directory' && { echo "FAIL: the message ran shell: $out"; fails=1; }
[ -e "$d/her words>\"]" ] || [ -e "$d/her" ] && { echo "FAIL: the message wrote a file"; fails=1; }
[ $fails = 0 ] && echo "PASS test-land-unknown-flag" ; exit $fails

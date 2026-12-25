#!/bin/bash
# Sourced by the tests that read a live file of boss-os (public). raw.githubusercontent.com answered 503 to every quick
# retry twice on 25 Dec 2026 and turned main red with nothing broken, so a file that cannot be had there is asked for
# from GitHub's API, a different server. Both down = exit 1 and no file; the caller names its own stop.
boss_file() { # boss_file <path in boss-os> <where to save it>
  curl -fsSL --retry 5 --retry-max-time 60 "https://raw.githubusercontent.com/seq23/boss-os/main/$1" -o "$2" && [ -s "$2" ] && return 0
  echo "NOTE [SECOND_SOURCE] raw.githubusercontent.com would not give $1; asking api.github.com" >&2
  curl -fsSL --retry 5 --retry-max-time 60 -H "Accept: application/vnd.github.raw" \
    "https://api.github.com/repos/seq23/boss-os/contents/$1?ref=main" -o "$2" && [ -s "$2" ] && return 0
  rm -f "$2"; return 1
}

#!/bin/bash
# shellcheck disable=SC2016,SC2034  # the single-quoted checks are read by eval, RC inside them included
# boss_file: the first server's file, else the second's, else a plain failure with no half file left behind. curl is a stub.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"; W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
mkdir -p "$W/bin"; fails=0
cat > "$W/bin/curl" <<'S'
#!/bin/bash
url="" out=""; while [ $# -gt 0 ]; do case "$1" in -o) out=$2; shift ;; https://*) url=$1 ;; esac; shift; done
host=${url#https://}; host=${host%%/*}; echo "$url" >> "$ASKED"
case " $UP " in *" $host "*) echo "from $host" > "$out" ;; *) : > "$out"; exit 22 ;; esac
S
chmod +x "$W/bin/curl"; . "$ROOT/tests/boss-file.sh"
export ASKED="$W/asked"
ask() { : > "$ASKED"; rm -f "$W/f"; UP="$1" PATH="$W/bin:$PATH" boss_file src/a.json "$W/f" 2>/dev/null; RC=$?; }
check() { if eval "$2"; then echo "  ok   $1"; else echo "  FAIL $1"; fails=1; fi; }
ask "raw.githubusercontent.com api.github.com"
check "the first server is enough" '[ $RC = 0 ] && grep -q "from raw" "$W/f" && [ "$(wc -l < "$ASKED")" -eq 1 ]'
ask "api.github.com"
check "the first server down: the second one's file is used" '[ $RC = 0 ] && grep -q "from api" "$W/f" && grep -q "contents/src/a.json?ref=main" "$ASKED"'
ask ""
check "both down: it fails and leaves no file" '[ $RC = 1 ] && [ ! -e "$W/f" ]'
[ $fails = 0 ] && echo "PASS boss_file"; exit $fails

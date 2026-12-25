#!/bin/bash
# 25 Dec 2026: every land left the copy of itself it runs from in the temp folder; 4,560 of them helped fill the disk.
# A run removes its own copy however it stops, and a --batch child never removes the copy its parent still runs from.
set -uo pipefail
LAND="$(cd "$(dirname "$0")" && pwd)/../land"
d="$(mktemp -d)"; trap 'rm -rf "$d"' EXIT
mkdir "$d/bin" "$d/repo" "$d/none" "$d/t"; git init -q "$d/repo"
# This mktemp puts every file under the test's own folder and writes down what it made.
cat > "$d/bin/mktemp" <<SHIM
#!/bin/bash
f="$d/t/\${!###*/}.\$\$"; case " \$* " in *" -d "*) mkdir "\$f" ;; *) : > "\$f" ;; esac
echo "\$f" >> "$d/made"; echo "\$f"
SHIM
chmod +x "$d/bin/mktemp"
fails=0
gone() { # $1 case: the run made a copy, and none is left
  grep -q '/land\.XXXXXX' "$d/made" 2>/dev/null || { echo "FAIL: $1: no copy was made, so this proves nothing"; fails=1; }
  ls "$d/t" | grep -q '^land' && { echo "FAIL: $1 left: $(ls "$d/t" | tr '\n' ' ')"; fails=1; }
  : > "$d/made"; mv "$d/t" "$d/t.$RANDOM$RANDOM"; mkdir "$d/t"; }
(cd "$d/repo" && PATH="$d/bin:$PATH" bash "$LAND" 1 --bogus-flag >/dev/null 2>&1); gone "a stop on an unknown flag"
(cd "$d/none" && PATH="$d/bin:$PATH" bash "$LAND" 1 >/dev/null 2>&1); gone "a stop outside a repo"
cp "$LAND" "$d/parent-copy"
(cd "$d/repo" && LAND_DIR="$(dirname "$LAND")" LAND_RUNNING_FROM_COPY=1 bash "$d/parent-copy" 1 --bogus-flag >/dev/null 2>&1)
[ -e "$d/parent-copy" ] || { echo "FAIL: a --batch child removed its parent's copy"; fails=1; }
[ $fails = 0 ] && echo "PASS test-land-temp-copy"; exit $fails

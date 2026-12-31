#!/bin/bash
# Behaviour test for disk-sweep.sh against fake temp, clone and GitHub folders (no network, no mail).
# Proves: old Chrome clones go but the newest stays even when old; fresh ones stay; old
# repair-fixture-* go, fresh stay; a merged clean worktree goes; dirty, unpushed and unmerged ones
# stay and are listed; --dry-run removes nothing; low space sends ONE alert a day; a refused alert
# is NAMED STOP exit 9; the last line is the OUTPUT census.
set -u
S="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/disk-sweep.sh"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
# A run that loses a setting must stop, never fall back to this Mac's real temp, GitHub or browser folders.
export DISK_SWEEP_TEMP=/nonexistent DISK_SWEEP_CLONES=/nonexistent DISK_SWEEP_GITHUB=/nonexistent DISK_SWEEP_BROWSERS=/nonexistent DISK_SWEEP_STATE=/nonexistent DISK_SWEEP_NOTIFY=/usr/bin/false
G=(git -c user.name=test -c user.email=test@example.invalid -c init.defaultBranch=main -c commit.gpgsign=false)
fail=0; bad(){ echo "FAIL: $1"; fail=1; }
counts() { grep -E '^(OWED|NOTHING OWED|OUTPUT [0-9])' "$T/out" | tr '\n' '|'; }
old(){ touch -t 202601010000 "$1"; }

copy() { # name [bundle id]: one code-sign clone, shaped as Chrome leaves it
  local d="$T/w/X/clones/code_sign_clone.$1"
  mkdir -p "$d/Chrome.app/Contents"; head -c 2048 /dev/zero >"$d/Chrome.app/bin"
  printf '<plist><dict><key>CFBundleIdentifier</key><string>%s</string></dict></plist>\n' "${2:-com.google.Chrome}" >"$d/Chrome.app/Contents/Info.plist"; }

setup() {
  rm -rf "$T/w"; mkdir -p "$T/w/temp" "$T/w/X/clones" "$T/w/gh" "$T/w/state"
  for c in a b c; do copy "$c"; done
  old "$T/w/X/clones/code_sign_clone.a"; touch -t 202601020000 "$T/w/X/clones/code_sign_clone.b"   # both old; b newest
  printf '#!/bin/sh\necho "  01:00 /bin/zsh"\n' >"$T/w/ps-ok"; printf '#!/bin/sh\nexit 1\n' >"$T/w/ps-fail"; chmod +x "$T/w/ps-ok" "$T/w/ps-fail"
  mkdir -p "$T/w/temp/repair-fixture-old/tree" "$T/w/temp/repair-fixture-new" "$T/w/temp/other-old"
  old "$T/w/temp/repair-fixture-old"; old "$T/w/temp/other-old"
  # A repo, its origin, and four worktrees.
  "${G[@]}" init -q --bare "$T/w/origin.git"
  "${G[@]}" clone -q "$T/w/origin.git" "$T/w/gh/repo" 2>/dev/null
  echo base >"$T/w/gh/repo/a"; "${G[@]}" -C "$T/w/gh/repo" add a; "${G[@]}" -C "$T/w/gh/repo" commit -qm base; "${G[@]}" -C "$T/w/gh/repo" push -q origin main
  for b in merged dirty unpushed unmerged; do "${G[@]}" -C "$T/w/gh/repo" worktree add -q "$T/w/gh/.wt-$b" -b "$b" origin/main 2>/dev/null; done
  echo x >"$T/w/gh/.wt-dirty/a"
  echo y >"$T/w/gh/.wt-unpushed/b"; "${G[@]}" -C "$T/w/gh/.wt-unpushed" add b; "${G[@]}" -C "$T/w/gh/.wt-unpushed" commit -qm local
  echo z >"$T/w/gh/.wt-unmerged/c"; "${G[@]}" -C "$T/w/gh/.wt-unmerged" add c; "${G[@]}" -C "$T/w/gh/.wt-unmerged" commit -qm pushed; "${G[@]}" -C "$T/w/gh/.wt-unmerged" push -q origin unmerged 2>/dev/null
  for b in merged dirty unpushed unmerged; do old "$("${G[@]}" -C "$T/w/gh/.wt-$b" rev-parse --path-format=absolute --git-path index)"; done
  printf '#!/bin/sh\nexit 0\n' >"$T/w/gh-stub"; chmod +x "$T/w/gh-stub"
  printf '#!/bin/sh\necho "$@" >>"%s/w/gh-calls"\nexit 0\n' "$T" >"$T/w/gh-stub"
  printf '#!/bin/sh\necho "n/somewhere/else"\n' >"$T/w/lsof-ok"; chmod +x "$T/w/lsof-ok"
  printf '#!/bin/sh\necho "n%s/w/gh/.wt-merged/sub"\n' "$T" >"$T/w/lsof-inside"; chmod +x "$T/w/lsof-inside"
  printf '#!/bin/sh\nexit 1\n' >"$T/w/lsof-fail"; chmod +x "$T/w/lsof-fail"
  printf '#!/bin/sh\necho "$1" >>"%s/w/sent"\nexit "${NOTIFY_RC:-0}"\n' "$T" >"$T/w/notify-stub"; chmod +x "$T/w/notify-stub"
}
run() { DISK_SWEEP_CRIT_GB="${DISK_SWEEP_CRIT_GB:-0}" DISK_SWEEP_NM_GB="${DISK_SWEEP_NM_GB:-0}" DISK_SWEEP_BROWSERS="$T/w/browser" DISK_SWEEP_TEMP="$T/w/temp" DISK_SWEEP_CLONES="$T/w/X/clones" DISK_SWEEP_GITHUB="$T/w/gh" \
  DISK_SWEEP_STATE="$T/w/state" DISK_SWEEP_DF_PATH="${DF_OVERRIDE:-$T}" DISK_SWEEP_GH="$T/w/gh-stub" \
  DISK_SWEEP_NOTIFY="$T/w/notify-stub" DISK_SWEEP_LSOF="${LSOF_STUB:-$T/w/lsof-ok}" DISK_SWEEP_PS="${PS_STUB:-$T/w/ps-ok}" DISK_SWEEP_TODAY=2026-11-07 bash "$S" "$@" >"$T/out" 2>&1; echo $? >"$T/rc"; }

# Dry run: nothing removed, but it names what it would remove.
setup; DISK_SWEEP_LOW_GB=0 run --dry-run
[ -z "$(counts)" ] || bad "a dry run printed count lines: $(counts)"
[ "$(cat "$T/rc")" = 0 ] || bad "dry run exit $(cat "$T/rc"): $(tail -3 "$T/out")"
[ -d "$T/w/X/clones/code_sign_clone.a" ] && [ -d "$T/w/temp/repair-fixture-old" ] && [ -d "$T/w/gh/.wt-merged" ] || bad "dry run removed something"
grep -q "would remove (Chrome clone" "$T/out" || bad "dry run did not name the old clone"
tail -1 "$T/out" | grep -q '^OUTPUT freed .* GB, free .* GB.*DRY RUN' || bad "dry run last line is not the OUTPUT census: $(tail -1 "$T/out")"

# Real run, space fine.
setup; DISK_SWEEP_LOW_GB=0 run
[ "$(cat "$T/rc")" = 0 ] || bad "real run exit $(cat "$T/rc"): $(tail -3 "$T/out")"
[ ! -d "$T/w/X/clones/code_sign_clone.a" ] || bad "old non-newest clone a was kept"
[ -d "$T/w/X/clones/code_sign_clone.c" ] || bad "the newest clone (c) was removed"
[ ! -d "$T/w/X/clones/code_sign_clone.b" ] || bad "old non-newest clone b was kept"
[ ! -d "$T/w/temp/repair-fixture-old" ] || bad "old repair-fixture folder was kept"
[ -d "$T/w/temp/repair-fixture-new" ] || bad "fresh repair-fixture folder was removed"
[ -d "$T/w/temp/other-old" ] || bad "an unrelated temp folder was removed"
[ ! -d "$T/w/gh/.wt-merged" ] || bad "merged clean worktree was kept"
for b in dirty unpushed unmerged; do
  [ -d "$T/w/gh/.wt-$b" ] || bad "$b worktree was removed"
  grep -q "left alone: .wt-$b (" "$T/out" || bad "$b worktree not listed"
  if grep -q "left alone: .wt-$b (used" "$T/out"; then bad "$b worktree was kept only for being recent, so its own rule went untested"; fi
done
[ ! -s "$T/w/sent" ] || bad "an alert was sent while space was fine"
tail -1 "$T/out" | grep -q '^OUTPUT freed .* GB, free .* GB (clones 2, fixtures 1, test leftovers 0, worktrees 1 removed; 3 left alone)$' || bad "census wrong: $(tail -1 "$T/out")"
[ "$(counts)" = "OWED 1 disk sweeps|OUTPUT 1 disk sweeps run|" ] || bad "a full sweep's count lines are wrong: $(counts)"

# Only what is clearly a Chrome copy with no sign-in in it goes.
setup
for c in profile stray other bare empty real; do copy "$c"; done
mkdir -p "$T/w/X/clones/code_sign_clone.profile/Chrome.app/Contents/Default"; echo x >"$T/w/X/clones/code_sign_clone.profile/Chrome.app/Contents/Default/Login Data"
echo x >"$T/w/X/clones/code_sign_clone.stray/notes.txt"
copy other com.example.editor
rm "$T/w/X/clones/code_sign_clone.bare/Chrome.app/Contents/Info.plist"
rm -rf "$T/w/X/clones/code_sign_clone.empty/Chrome.app"
for c in profile stray other bare empty real; do old "$T/w/X/clones/code_sign_clone.$c"; done
DISK_SWEEP_LOW_GB=0 run
[ ! -d "$T/w/X/clones/code_sign_clone.real" ] || bad "a plain old Chrome copy was kept: $(grep code_sign_clone.real "$T/out")"
grep -q "left alone: code_sign_clone.profile (holds browser profile files)" "$T/out" && [ -d "$T/w/X/clones/code_sign_clone.profile" ] || bad "a copy holding a sign-in file was not left alone"
for c in stray other bare empty; do
  [ -d "$T/w/X/clones/code_sign_clone.$c" ] && grep -q "left alone: code_sign_clone.$c (not clearly a Chrome copy)" "$T/out" || bad "$c: a folder that is not clearly a Chrome copy was not left alone"
done
# An lsof that hangs is "could not check", not a hung sweep.
setup; printf '#!/bin/sh\nexec sleep 30\n' >"$T/w/lsof-hangs"; chmod +x "$T/w/lsof-hangs"
began=$(date +%s); LSOF_STUB="$T/w/lsof-hangs" DISK_SWEEP_LOW_GB=0 DISK_SWEEP_LSOF_SECS=1 run; took=$(($(date +%s) - began))
[ -d "$T/w/X/clones/code_sign_clone.a" ] && grep -q "left alone: Chrome clones (could not check which are in use)" "$T/out" && [ "$took" -lt 25 ] || bad "a hung lsof did not leave the clones (took ${took}s)"

# A merged worktree an agent touched recently stays.
setup; touch "$("${G[@]}" -C "$T/w/gh/.wt-merged" rev-parse --path-format=absolute --git-path index)"; DISK_SWEEP_LOW_GB=0 run
[ -d "$T/w/gh/.wt-merged" ] && grep -q "left alone: .wt-merged (used" "$T/out" || bad "a merged worktree used minutes ago was removed"

# Newest clone survives even when it is old.
setup; old "$T/w/X/clones/code_sign_clone.c"; touch -t 202601030000 "$T/w/X/clones/code_sign_clone.c"; DISK_SWEEP_LOW_GB=0 run
[ -d "$T/w/X/clones/code_sign_clone.c" ] || bad "the newest clone was removed because it was old"

# Low space: one alert, then none the same day; a refused alert is exit 9.
setup; DISK_SWEEP_LOW_GB=999999 run
[ "$(cat "$T/rc")" = 0 ] && [ "$(wc -l <"$T/w/sent")" -eq 1 ] || bad "low space did not send exactly one alert (rc $(cat "$T/rc"))"
DISK_SWEEP_LOW_GB=999999 run
[ "$(wc -l <"$T/w/sent")" -eq 1 ] || bad "a second alert was sent the same day"
setup; NOTIFY_RC=5 DISK_SWEEP_LOW_GB=999999 run
[ "$(cat "$T/rc")" = 9 ] && grep -q "NAMED STOP \[UPDATE_REFUSED\]" "$T/out" || bad "a refused alert was not NAMED STOP exit 9 (rc $(cat "$T/rc"))"

# --- 22 Dec 2026: low-space guard, node_modules symlink worktrees, critical space ---
# A merged worktree <name> that also has a node_modules symlink (to a shared folder with a file in it).
addlink() { # name [extra]
  "${G[@]}" -C "$T/w/gh/repo" worktree add -q "$T/w/gh/.wt-$1" -b "$1" origin/main 2>/dev/null
  mkdir -p "$T/w/shared-nm"; echo keep >"$T/w/shared-nm/pkg"; ln -s "$T/w/shared-nm" "$T/w/gh/.wt-$1/node_modules"
  old "$("${G[@]}" -C "$T/w/gh/.wt-$1" rev-parse --path-format=absolute --git-path index)"
}
alive() { [ -d "$T/w/gh/.wt-$1" ]; }

# --if-low with space fine: one df, nothing swept, no gh call, no alert, exit 0.
setup; DISK_SWEEP_LOW_GB=0 run --if-low
[ "$(cat "$T/rc")" = 0 ] && tail -1 "$T/out" | grep -q '^OUTPUT freed 0.0 GB, free .* GB (low-space check: .*nothing done)$' || bad "--if-low with space fine: $(cat "$T/rc") $(tail -1 "$T/out")"
[ -d "$T/w/X/clones/code_sign_clone.a" ] && [ -d "$T/w/temp/repair-fixture-old" ] && alive merged || bad "--if-low removed something while space was fine"
[ ! -e "$T/w/gh-calls" ] && [ ! -s "$T/w/sent" ] || bad "--if-low with space fine called gh or sent an alert"
[ "$(counts)" = "OWED 0 disk sweeps|NOTHING OWED because free space is at or above 0 GB|OUTPUT 0 disk sweeps run|" ] || bad "--if-low with space fine: count lines $(counts)"
# --if-low with space low: the full sweep runs.
setup; DISK_SWEEP_LOW_GB=999999 run --if-low
[ "$(cat "$T/rc")" = 0 ] && [ ! -d "$T/w/X/clones/code_sign_clone.a" ] && [ ! -d "$T/w/temp/repair-fixture-old" ] && ! alive merged || bad "--if-low with space low did not sweep"
[ "$(wc -l <"$T/w/sent")" -eq 1 ] || bad "--if-low low sweep did not send its one alert"
# A guard run that had to sweep still says it was the guard (the live check greps for that), a daily run never does.
tail -1 "$T/out" | grep -q '^OUTPUT .*(low-space check: under 999999 GB)$' || bad "--if-low sweep's OUTPUT line does not say it was the low-space check: $(tail -1 "$T/out")"
setup; DISK_SWEEP_LOW_GB=999999 run; grep -q 'low-space check' "$T/out" && bad "a daily sweep was reported as the low-space check"
setup; mkdir "$T/w/state/lock"; DISK_SWEEP_LOW_GB=999999 run --if-low
tail -1 "$T/out" | grep -q '^OUTPUT .*another sweep is running.*(low-space check: under 999999 GB)$' || bad "--if-low behind a lock does not say it was the low-space check: $(tail -1 "$T/out")"
[ "$(counts)" = "OWED 0 disk sweeps|NOTHING OWED because another sweep is running|OUTPUT 0 disk sweeps run|" ] || bad "a sweep behind a lock: count lines $(counts)"
# df unreadable is unknown: NAMED STOP exit 2, nothing swept (never read as low, never as fine).
for m in --if-low ""; do
  setup; DF_OVERRIDE="$T/no-such-volume" DISK_SWEEP_LOW_GB=999999 run $m
  [ "$(cat "$T/rc")" = 2 ] && grep -q "NAMED STOP \[DF_UNREADABLE\]" "$T/out" && [ -d "$T/w/X/clones/code_sign_clone.a" ] && alive merged || bad "df unreadable ($m) was not an untouched NAMED STOP exit 2 (rc $(cat "$T/rc"))"
  [ "$(counts)" = "OWED unknown disk sweeps|" ] || bad "df unreadable ($m): count lines $(counts)"
done
# An unknown flag is refused (a typo never turns into a full sweep).
setup; run --iflow; [ "$(cat "$T/rc")" = 2 ] && grep -q "NAMED STOP \[BAD_ARG\]" "$T/out" && alive merged || bad "unknown flag was not refused"
# One sweep at a time: a live lock means nothing is done; a stale (3 h+) lock is cleared; the lock is released after a run.
setup; mkdir "$T/w/state/lock"; DISK_SWEEP_LOW_GB=0 run
[ "$(cat "$T/rc")" = 0 ] && grep -q "another sweep is running" "$T/out" && alive merged && [ -d "$T/w/X/clones/code_sign_clone.a" ] || bad "a live lock did not stop a second sweep"
setup; mkdir "$T/w/state/lock"; old "$T/w/state/lock"; DISK_SWEEP_LOW_GB=0 run
! alive merged && [ ! -d "$T/w/state/lock" ] || bad "a stale lock blocked the sweep or the lock was left behind"

# node_modules symlink worktrees count as clean: removed (no --force), the link's target untouched.
setup; addlink linked; DISK_SWEEP_LOW_GB=0 run
! alive linked || bad "merged worktree with only a node_modules symlink was kept ($(grep 'wt-linked' "$T/out" | head -1))"
[ -f "$T/w/shared-nm/pkg" ] || bad "removing the worktree deleted the symlink's TARGET"
# ...but a symlink plus a real untracked file, a real node_modules folder, or a tracked change keep it.
setup; addlink linkfile; echo w >"$T/w/gh/.wt-linkfile/notes.txt"; DISK_SWEEP_LOW_GB=0 run
alive linkfile && grep -q "left alone: .wt-linkfile (uncommitted" "$T/out" && [ -L "$T/w/gh/.wt-linkfile/node_modules" ] || bad "a symlink plus a real untracked file was not kept intact"
setup; "${G[@]}" -C "$T/w/gh/repo" worktree add -q "$T/w/gh/.wt-realnm" -b realnm origin/main 2>/dev/null; mkdir "$T/w/gh/.wt-realnm/node_modules"; echo d >"$T/w/gh/.wt-realnm/node_modules/f"
old "$("${G[@]}" -C "$T/w/gh/.wt-realnm" rev-parse --path-format=absolute --git-path index)"; DISK_SWEEP_LOW_GB=0 run
alive realnm && [ -f "$T/w/gh/.wt-realnm/node_modules/f" ] || bad "a REAL untracked node_modules folder was removed"
setup; addlink linkunm; echo y >"$T/w/gh/.wt-linkunm/c"; "${G[@]}" -C "$T/w/gh/.wt-linkunm" add c; "${G[@]}" -C "$T/w/gh/.wt-linkunm" commit -qm local
old "$("${G[@]}" -C "$T/w/gh/.wt-linkunm" rev-parse --path-format=absolute --git-path index)"; DISK_SWEEP_LOW_GB=0 run
alive linkunm && [ -L "$T/w/gh/.wt-linkunm/node_modules" ] || bad "an unpushed worktree with a node_modules symlink was removed or touched"
# Dry run never deletes the link.
setup; addlink drylink; DISK_SWEEP_LOW_GB=0 run --dry-run
alive drylink && [ -L "$T/w/gh/.wt-drylink/node_modules" ] && grep -q "would remove (merged worktree.*wt-drylink" "$T/out" || bad "dry run touched or missed the symlink worktree"

# Critical space (under 5 GB): a worktree used 20 min ago goes, with the 6 h rule skipped...
ago20() { date -v-20M +%Y%m%d%H%M 2>/dev/null || date -d "20 minutes ago" +%Y%m%d%H%M; } # BSD (Mac) or GNU (CI) date
[ -n "$(ago20)" ] || { echo "FAIL: this machine cannot compute a time 20 min ago; the recent-worktree cases would prove nothing"; exit 1; }
recent() { touch -t "$(ago20)" "$("${G[@]}" -C "$T/w/gh/.wt-merged" rev-parse --path-format=absolute --git-path index)"; }
setup; recent; DISK_SWEEP_CRIT_GB=999999 DISK_SWEEP_LOW_GB=0 run
! alive merged || bad "under 5 GB a clean merged worktree used 20 min ago was kept ($(grep wt-merged "$T/out" | head -1))"
# ...with space fine the same worktree stays (6 h rule kept)...
setup; recent; DISK_SWEEP_CRIT_GB=0 DISK_SWEEP_LOW_GB=0 run
alive merged || bad "with space fine the 6 h rule stopped holding a worktree used 20 min ago"
# ...touched seconds ago it stays even when critical (grace)...
setup; touch "$("${G[@]}" -C "$T/w/gh/.wt-merged" rev-parse --path-format=absolute --git-path index)"; DISK_SWEEP_CRIT_GB=999999 DISK_SWEEP_LOW_GB=0 run
alive merged && grep -q "left alone: .wt-merged (used in the last 10 min)" "$T/out" || bad "critical run removed a worktree touched seconds ago"
# ...a process with its cwd inside, or an unreadable process list, keeps it...
setup; recent; LSOF_STUB="$T/w/lsof-inside" DISK_SWEEP_CRIT_GB=999999 DISK_SWEEP_LOW_GB=0 run
alive merged && grep -q "a running process is inside it" "$T/out" || bad "critical run removed a worktree a process is inside"
setup; recent; LSOF_STUB="$T/w/lsof-fail" DISK_SWEEP_CRIT_GB=999999 DISK_SWEEP_LOW_GB=0 run
alive merged && grep -q "could not check running processes" "$T/out" || bad "critical run removed a worktree while lsof was unreadable"
# ...a running command that names a script inside it keeps it, though its cwd is elsewhere (27 Dec 2026)...
psline() { printf '#!/bin/sh\necho "node %s --out x"\n' "$1" >"$T/w/ps-names"; chmod +x "$T/w/ps-names"; }
setup; recent; psline "$T/w/gh/.wt-merged/scripts/run.mjs"; PS_STUB="$T/w/ps-names" DISK_SWEEP_CRIT_GB=999999 DISK_SWEEP_LOW_GB=0 run
alive merged && grep -q "left alone: .wt-merged (a running command names it)" "$T/out" || bad "critical run removed a worktree a running command names"
# ...and still when the list is long: the match comes first, then 200 KB more (a pipe would break on the early
# exit and, under pipefail, read the match as a miss; 28 Dec 2026)...
bigps() { psline "$1"; awk 'BEGIN { for (i = 0; i < 4000; i++) printf "filler process %0200d\n", i }' >"$T/w/ps-filler"; printf 'cat "%s"\n' "$T/w/ps-filler" >>"$T/w/ps-names"; }
setup; recent; bigps "$T/w/gh/.wt-merged/scripts/run.mjs"; PS_STUB="$T/w/ps-names" DISK_SWEEP_CRIT_GB=999999 DISK_SWEEP_LOW_GB=0 run
alive merged && grep -q "left alone: .wt-merged (a running command names it)" "$T/out" || bad "critical run removed a worktree a running command names when the process list is long"
# ...but a command naming a worktree with a longer name does not...
setup; recent; psline "$T/w/gh/.wt-merged-two/scripts/run.mjs"; PS_STUB="$T/w/ps-names" DISK_SWEEP_CRIT_GB=999999 DISK_SWEEP_LOW_GB=0 run
! alive merged || bad "a command naming .wt-merged-two kept .wt-merged"
# ...and an unreadable command list keeps it.
setup; recent; PS_STUB="$T/w/ps-fail" DISK_SWEEP_CRIT_GB=999999 DISK_SWEEP_LOW_GB=0 run
alive merged && grep -q "could not check running processes" "$T/out" || bad "critical run removed a worktree while ps was unreadable"
# ...and critical never touches dirty, unpushed or unmerged work.
setup; for b in dirty unpushed unmerged; do touch -t "$(ago20)" "$("${G[@]}" -C "$T/w/gh/.wt-$b" rev-parse --path-format=absolute --git-path index)"; done
DISK_SWEEP_CRIT_GB=999999 DISK_SWEEP_LOW_GB=0 run
for b in dirty unpushed unmerged; do alive "$b" || bad "critical run removed the $b worktree"; done

# Chrome clones: the age limit is 1 h, and a clone in use stays however old it is.
ago() { date -v-"$1"M +%Y%m%d%H%M 2>/dev/null || date -d "$1 minutes ago" +%Y%m%d%H%M; }
A="code_sign_clone.a"; C="code_sign_clone.c"
two() { setup; touch -t "$(ago "$1")" "$T/w/X/clones/$A"; touch "$T/w/X/clones/$C"; } # a is $1 min old, c newest
two 90; DISK_SWEEP_LOW_GB=0 run
[ ! -d "$T/w/X/clones/$A" ] || bad "a 90-minute-old clone nothing uses was kept"
two 30; DISK_SWEEP_LOW_GB=0 run
[ -d "$T/w/X/clones/$A" ] || bad "a 30-minute-old clone was removed"
two 90; printf '#!/bin/sh\necho "n%s/w/X/clones/%s/Chrome.app/bin"\n' "$(cd "$T" && pwd -P)" "$A" >"$T/w/lsof-open"; echo 'i=0; while [ $i -lt 20000 ]; do echo "n/private/var/filler/$i"; i=$((i+1)); done' >>"$T/w/lsof-open"; chmod +x "$T/w/lsof-open"
LSOF_STUB="$T/w/lsof-open" DISK_SWEEP_LOW_GB=0 run
[ -d "$T/w/X/clones/$A" ] && grep -q "$A (a process has it open)" "$T/out" || bad "a clone a process has open was removed"
two 90; printf '#!/bin/sh\necho "01:30:00 /Applications/Google Chrome.app/Contents/MacOS/Google Chrome"\n' >"$T/w/ps-chrome"; chmod +x "$T/w/ps-chrome"
PS_STUB="$T/w/ps-chrome" DISK_SWEEP_LOW_GB=0 run
[ -d "$T/w/X/clones/$A" ] && grep -q "$A (a running Chrome made it)" "$T/out" || bad "the clone of a running Chrome was removed"
two 90; LSOF_STUB="$T/w/lsof-fail" DISK_SWEEP_LOW_GB=0 run
[ -d "$T/w/X/clones/$A" ] && grep -q "could not check which are in use" "$T/out" || bad "a clone was removed while lsof was unreadable"
two 90; PS_STUB="$T/w/ps-fail" DISK_SWEEP_LOW_GB=0 run
[ -d "$T/w/X/clones/$A" ] || bad "a clone was removed while ps was unreadable"

# "freed" is what df says changed, never the du size of what was removed. This df gains 2 GB after the first look.
setup; mkdir -p "$T/w/bin"; cat >"$T/w/bin/df" <<EOF
#!/bin/sh
n=\$(cat "$T/w/df-calls" 2>/dev/null || echo 0); echo \$((n + 1)) >"$T/w/df-calls"
[ "\$n" = 0 ] && free=20971520 || free=23068672
printf 'Filesystem 1024-blocks Used Available Capacity Mounted\nx 1 1 %s 1%% /\n' "\$free"
EOF
chmod +x "$T/w/bin/df"; PATH="$T/w/bin:$PATH" DISK_SWEEP_LOW_GB=0 run
tail -1 "$T/out" | grep -q '^OUTPUT freed 2.0 GB, free 22.0 GB ' || bad "freed space is not df after minus df before: $(tail -1 "$T/out")"
grep -q "removed (Chrome clone): " "$T/out" || bad "a removed clone still claims a du size"

# No temp folder: named stop, never a green run.
DISK_SWEEP_DF_PATH="$T" DISK_SWEEP_TEMP="$T/nope" bash "$S" >"$T/out" 2>&1; rc=$?
[ "$rc" = 2 ] && grep -q "NAMED STOP \[NO_TEMP_DIR\]" "$T/out" || bad "missing temp dir was not NAMED STOP exit 2 (rc $rc)"
[ "$(counts)" = "OWED 1 disk sweeps|" ] || bad "a stopped sweep must show owed and not done: $(counts)"

# Chrome's downloaded AI model: only while space is low, never the profile beside it, never one in use, none if lsof cannot say.
model() { mkdir -p "$T/w/browser/shared/OptGuideOnDeviceModel/v1" "$T/w/browser/shared/Default"; echo x >"$T/w/browser/shared/OptGuideOnDeviceModel/v1/weights.bin"; echo x >"$T/w/browser/shared/Default/Cookies"; }
M="$T/w/browser/shared/OptGuideOnDeviceModel"
setup; model; DISK_SWEEP_LOW_GB=999999 run
[ ! -e "$M" ] || bad "the AI model was kept while space is low"; [ -f "$T/w/browser/shared/Default/Cookies" ] || bad "a browser profile file was removed"
setup; model; DISK_SWEEP_LOW_GB=0 run; [ -e "$M" ] || bad "the AI model was removed with space to spare"
setup; model; DISK_SWEEP_LOW_GB=999999 run --dry-run; [ -e "$M" ] || bad "a dry run removed the AI model"
setup; model; LSOF_STUB="$T/w/lsof-fail" DISK_SWEEP_LOW_GB=999999 run; [ -e "$M" ] || bad "the AI model was removed though its use could not be checked"
setup; model; printf '#!/bin/sh\necho "n%s/v1/weights.bin"\n' "$M" >"$T/w/lsof-model"; chmod +x "$T/w/lsof-model"
LSOF_STUB="$T/w/lsof-model" DISK_SWEEP_LOW_GB=999999 run; [ -e "$M" ] || bad "an AI model in use was removed"

# Our own test runs' leftovers: only the named kinds, only over six hours old, never one in use, none if lsof cannot say.
leftovers() { local k; for k in miniflare-old wpos-d1-old pbs-render-old mine-old miniflare-open; do mkdir -p "$T/w/temp/$k/d"; old "$T/w/temp/$k"; done; mkdir -p "$T/w/temp/miniflare-new"; }
setup; leftovers; printf '#!/bin/sh\necho "n%s/w/temp/miniflare-open/d/db.sqlite"\n' "$T" >"$T/w/lsof-left"; chmod +x "$T/w/lsof-left"
DISK_SWEEP_LOW_GB=0 run --dry-run; [ -d "$T/w/temp/miniflare-old" ] && grep -q "would remove (test leftover" "$T/out" || bad "dry run removed or did not name a test leftover"
LSOF_STUB="$T/w/lsof-left" DISK_SWEEP_LOW_GB=0 run
for k in miniflare-old wpos-d1-old pbs-render-old; do [ ! -d "$T/w/temp/$k" ] || bad "$k was kept"; done
[ -d "$T/w/temp/miniflare-new" ] || bad "a fresh test folder was removed"
[ -d "$T/w/temp/mine-old" ] && [ -d "$T/w/temp/other-old" ] || bad "a folder of no named kind was removed"
[ -d "$T/w/temp/miniflare-open" ] || bad "a test folder in use was removed"
setup; leftovers; LSOF_STUB="$T/w/lsof-fail" DISK_SWEEP_LOW_GB=0 run
[ -d "$T/w/temp/miniflare-old" ] && grep -q "test leftovers (could not check" "$T/out" || bad "test leftovers went although nobody could say what is in use"

# Closed PRs: a worktree whose PR was closed unmerged goes after 3 idle days; open, unreadable or recent stays.
prstate() { printf '#!/bin/sh\ncase "$*" in *"--state open"*) echo "%s";; *"--state closed"*) echo "%s";; esac\nexit 0\n' "$1" "$2" >"$T/w/gh-stub"; }
idxof() { "${G[@]}" -C "$T/w/gh/.wt-$1" rev-parse --path-format=absolute --git-path index; }
setup; prstate "" abc; DISK_SWEEP_LOW_GB=0 run
! alive unmerged && grep -q "removed (closed-PR worktree.*wt-unmerged" "$T/out" || bad "an idle worktree with a closed PR was kept ($(grep wt-unmerged "$T/out" | head -1))"
"${G[@]}" -C "$T/w/gh/repo" rev-parse -q --verify unmerged >/dev/null || bad "removing a closed-PR worktree deleted its branch"
alive dirty || bad "a closed PR removed a dirty worktree"
setup; prstate 12 abc; DISK_SWEEP_LOW_GB=0 run
alive unmerged || bad "a worktree with an OPEN PR on its branch was removed"
setup; printf '#!/bin/sh\nexit 1\n' >"$T/w/gh-stub"; DISK_SWEEP_LOW_GB=0 run
alive unmerged || bad "gh failing was read as a closed PR"
setup; prstate "" abc; touch -t "$(ago 1440)" "$(idxof unmerged)"; DISK_SWEEP_LOW_GB=0 run
alive unmerged || bad "a closed-PR worktree used yesterday was removed (3 day rule)"
# A file held open inside keeps a worktree at ANY free space, and so does an unreadable process list.
setup; LSOF_STUB="$T/w/lsof-inside" DISK_SWEEP_LOW_GB=0 run
alive merged && grep -q "a running process is inside it" "$T/out" || bad "with space fine a worktree a process is inside was removed"
setup; LSOF_STUB="$T/w/lsof-fail" DISK_SWEEP_LOW_GB=0 run
alive merged && grep -q "could not check running processes" "$T/out" || bad "with space fine a worktree was removed while lsof was unreadable"
# An ignored .env is someone's only copy of a key.
setup; echo .env >>"$T/w/gh/repo/.git/info/exclude"; echo K=1 >"$T/w/gh/.wt-merged/.env"; DISK_SWEEP_LOW_GB=0 run
[ -f "$T/w/gh/.wt-merged/.env" ] && grep -q "holds an untracked .env" "$T/out" || bad "a worktree holding an ignored .env was removed"
# Under NM_GB: idle kept worktrees lose their ignored node_modules, and only those.
nm() { setup; echo node_modules/ >>"$T/w/gh/repo/.git/info/exclude"; mkdir -p "$T/w/gh/.wt-dirty/node_modules/p"; echo 1 >"$T/w/gh/.wt-dirty/node_modules/p/i.js"; }
M_NM="$T/w/gh/.wt-dirty/node_modules"
nm; DISK_SWEEP_NM_GB=999999 DISK_SWEEP_LOW_GB=0 run
[ ! -e "$M_NM" ] && alive dirty && grep -q "removed (node_modules of an idle worktree.*wt-dirty/node_modules" "$T/out" || bad "under NM_GB an idle worktree kept its node_modules"
nm; DISK_SWEEP_NM_GB=0 DISK_SWEEP_LOW_GB=0 run
[ -e "$M_NM" ] || bad "node_modules removed with space fine"
nm; DISK_SWEEP_NM_GB=999999 DISK_SWEEP_LOW_GB=0 run --dry-run
[ -e "$M_NM" ] && grep -q "would remove (node_modules" "$T/out" || bad "dry run removed or did not name node_modules"
nm; touch -t "$(ago 1440)" "$(idxof dirty)"; DISK_SWEEP_NM_GB=999999 DISK_SWEEP_LOW_GB=0 run
[ -e "$M_NM" ] || bad "node_modules of a worktree used yesterday was removed"
nm; printf '#!/bin/sh\necho "n%s/w/gh/.wt-dirty/node_modules/p/i.js"\n' "$T" >"$T/w/lsof-nm"; chmod +x "$T/w/lsof-nm"
LSOF_STUB="$T/w/lsof-nm" DISK_SWEEP_NM_GB=999999 DISK_SWEEP_LOW_GB=0 run
[ -e "$M_NM" ] || bad "node_modules with an open file inside was removed"
nm; : >"$T/w/gh/repo/.git/info/exclude"; DISK_SWEEP_NM_GB=999999 DISK_SWEEP_LOW_GB=0 run
[ -e "$M_NM" ] || bad "an unignored node_modules (someone's files) was removed"
# The sweep's own git status must not reset a worktree's idle clock.
setup; f="$("${G[@]}" -C "$T/w/gh/.wt-unmerged" ls-files | head -1)"; touch "$T/w/gh/.wt-unmerged/$f"; DISK_SWEEP_LOW_GB=0 run
[ -n "$f" ] && [ -z "$(find "$(idxof unmerged)" -mmin -60)" ] || bad "the sweep rewrote a worktree's index and reset its idle time"
# Still critically full after the sweep: a named stop and a failing exit, so the job reads failed.
setup; DISK_SWEEP_CRIT_GB=999999 DISK_SWEEP_LOW_GB=0 run
[ "$(cat "$T/rc")" = 3 ] && grep -q "NAMED STOP \[DISK_CRITICAL\]" "$T/out" && grep -q "^OUTPUT freed" "$T/out" || bad "still critically full did not stop by name (exit $(cat "$T/rc"))"
setup; DISK_SWEEP_CRIT_GB=999999 DISK_SWEEP_LOW_GB=0 run --dry-run
[ "$(cat "$T/rc")" = 0 ] || bad "a dry run stopped on DISK_CRITICAL"

# A main checkout whose packages were wiped is a named stop; one never installed, or being installed now, is not.
wiped() { setup; echo '{}' >"$T/w/gh/repo/package-lock.json"; mkdir -p "$T/w/gh/repo/node_modules"; touch -t "$(date -v-"$1"M +%Y%m%d%H%M)" "$T/w/gh/repo/node_modules"; }
wiped 30; DISK_SWEEP_LOW_GB=0 run --if-low
[ "$(cat "$T/rc")" = 4 ] && grep -q 'NAMED STOP \[PACKAGES_EMPTY\].*: repo\.' "$T/out" || bad "an emptied main checkout was not named (exit $(cat "$T/rc"))"
wiped 2; DISK_SWEEP_LOW_GB=0 run --if-low; [ "$(cat "$T/rc")" = 0 ] || bad "an install running now was called emptied"
wiped 30; rmdir "$T/w/gh/repo/node_modules"; DISK_SWEEP_LOW_GB=0 run --if-low; [ "$(cat "$T/rc")" = 0 ] || bad "a checkout never installed was called emptied"

[ "$fail" = 0 ] && echo "PASS: disk-sweep.sh behaviour (dry run, clones, fixtures, worktrees, alert once, refused alert)"
exit "$fail"

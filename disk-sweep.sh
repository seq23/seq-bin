#!/bin/bash
# disk-sweep.sh — remove the two known disk leaks and finished worktrees, then check free space.
#
# WHY (6 Nov 2026, ~17:45 CT). Her 228 GB data disk had 1.2 GB free. Two leaks:
#   · Chrome code-sign clones: /var/folders/<..>/X/com.google.Chrome.code_sign_clone held 15 copies of
#     ~1.4 GB (21 GB), one per Chrome launch that day; Chrome leaves them after force-quits.
#   · repair-fixture-* scratch worktrees (~500 MB each) from killed sprylabs-hpc-site validator runs
#     (fixed at source in sprylabs-hpc-site #221; this catches anything older or anything else).
# Boss OS's Kendra duty (boss-os scripts/ops/mac-cleanup.mjs, 11:05 CT) cleans caches and old
# renders; this runs after it (11:25 CT) and owns only what is listed below.
#
# What it removes, and only this:
#   · code_sign_clone folders older than 1 h, never the newest one, never one a process has a file open in,
#     never one made within 5 min of a Chrome that is still running (lsof cannot see that use: the clone's
#     main program is a hard link to the installed Chrome). If lsof or ps cannot be read (or lsof hangs), none go.
#     And only one that is clearly a Chrome copy: nothing in it but *.app bundles whose Info.plist names
#     com.google.Chrome, and no profile file (Cookies, Login Data, Local State, Web Data, History) anywhere.
#     Anything else is LISTED and left alone.
#     They are APFS clones that share disk blocks, so `du` overstates them;
#   · $TMPDIR/repair-fixture-* folders older than 24 h (then `git worktree prune` in sprylabs-hpc-site);
#   · $TMPDIR/<prefix>* folders over 6 h old that our own test runs make and never clear (TEST_LEFTOVERS below;
#     26 Dec 2026: 15,000 folders, 6.6 GB, the disk at 1.2 GB free and a deploy refused). Test databases and render
#     scratch only. One a process has open is kept; if lsof cannot be read, none go;
#   · ~/GitHub/.wt-* worktrees whose `git status --short` is empty, nothing is unpushed and the branch
#     is merged (HEAD on origin/main, or a merged PR whose head is exactly HEAD), and whose git index
#     has not changed in 6 h (a running agent may still be in it). Also one whose PR was CLOSED unmerged
#     (head exactly HEAD, no open PR; the branch stays), after 3 idle days. A worktree a process has a file
#     or cwd in, a command names, or that holds an untracked .env / .dev.vars file is kept; process list
#     unreadable = no worktree goes. Anything else is LISTED and left alone.
#   · under 10 GB free: the ignored node_modules of kept worktrees idle 3+ days (a reinstall brings them back).
#   · ~/.boss-os/browser/<profile>/OptGuideOnDeviceModel, only while space is low: the AI model Chrome downloads by itself
#     into our agents' own browser profiles (27 Dec 2026: 4 GB, the disk at 6.5 GB free). No agent uses it, Chrome can
#     fetch it again, and nothing else in a profile is touched. Kept while a process has it open or lsof cannot be read.
# Never: how-we-know renders/audio, ~/.cache/huggingface, ~/.colima, Documents, Desktop, Downloads,
# Pictures, Photos, Movies, ~/.Trash. `allowed()` refuses any path outside the classes above.
#
# Under 15 GB free after the sweep: ONE row a day on Boss OS's Updates page (never an email, 7 Nov 2026), through
# (`npm run notify` in boss-os, from Simone; the same path mac-cleanup uses). A refused send is
# NAMED STOP [SEND_REFUSED], exit 9. Still under 5 GB free after the sweep: NAMED STOP [DISK_CRITICAL], exit 3,
# so the job reads failed in Boss OS (mac-window records it), where a failed job is Simone's first.
#
#   ~/bin/disk-sweep.sh            # sweep, check, alert if low
#   ~/bin/disk-sweep.sh --dry-run  # say what it would remove; remove and send nothing
#   ~/bin/disk-sweep.sh --if-low   # the 30-minute guard (com.seq.disk-sweep-low): free space under LOW_GB runs the
#                                  # full sweep, otherwise ONE df and exit 0 doing nothing. df unreadable = NAMED STOP
#                                  # [DF_UNREADABLE] exit 2 (unknown is never "low"). A lock keeps two sweeps apart.
#
# Added 22 Dec 2026 (free fell 27 GB -> 2.7 GB in one day of heavy worktree use; the sweep ran once a day):
#   · the --if-low guard above;
#   · a merged worktree whose only untracked item is a node_modules SYMLINK counts as clean (git's `node_modules/`
#     ignore pattern does not match a symlink, so `git status` lists it and `git worktree remove` refused). The sweep
#     deletes just that link (never its target), then removes the worktree WITHOUT --force;
#   · under CRIT_GB (5) free the 6 h "used lately" rule is skipped, but a worktree is still kept when its index
#     changed in the last 10 min or any process has its cwd inside it (if lsof cannot be read, none is removed).
#
# Last line, always: `OUTPUT freed <X> GB, free <Y> GB …` (floor 0: a clean disk needs nothing done).
# Every --if-low run that reaches that line says "low-space check" in it, swept or not (24 Dec 2026: the live
# check of the 30-minute guard read 0 on every run that had to sweep).
# Env overrides exist for tests/test-disk-sweep.sh only.
set -uo pipefail

DRY=0; IF_LOW=0
for a in "$@"; do
  case "$a" in
    --dry-run) DRY=1 ;;
    --if-low) IF_LOW=1 ;;
    *) echo "NAMED STOP [BAD_ARG] unknown argument '$a' (use --dry-run or --if-low); nothing swept." >&2; exit 2 ;;
  esac
done
DAY_MIN=1440
# What makes each: miniflare and wpos-d1 (West Peek OS and Boss OS test databases, tests/helpers/db.ts), pbs-render
# (Peace Be Still render-build.mjs), srnet-run and noelle-gh (Boss OS tests). Add a prefix only after finding its maker.
LEFT_MIN=360 # six hours: no test run lasts that long, and a busy day alone leaves more than a day-old limit would catch
TEST_LEFTOVERS=(miniflare- wpos-d1- pbs-render- srnet-run- noelle-gh-)
CLONE_MIN=60
PS="${DISK_SWEEP_PS:-ps}"
IN_USE_MIN="${DISK_SWEEP_IN_USE_MIN:-360}" # a worktree whose git index changed in the last 6 h may belong to a running agent
LOW_GB="${DISK_SWEEP_LOW_GB:-15}"
CRIT_GB="${DISK_SWEEP_CRIT_GB:-5}"          # under this the 6 h rule is skipped (a short grace and a cwd check remain)
NM_GB="${DISK_SWEEP_NM_GB:-10}"             # under this, idle worktrees lose their node_modules
CLOSED_IDLE_MIN="${DISK_SWEEP_CLOSED_IDLE_MIN:-4320}" # 3 days: closed-PR worktrees and node_modules
GRACE_MIN="${DISK_SWEEP_GRACE_MIN:-10}"
LSOF="${DISK_SWEEP_LSOF:-lsof}"
LSOF_SECS="${DISK_SWEEP_LSOF_SECS:-120}"     # a hung lsof is "could not check", never a hung sweep
GITHUB="${DISK_SWEEP_GITHUB:-$HOME/GitHub}"
STATE="${DISK_SWEEP_STATE:-$HOME/.boss-os/disk-sweep}"
DF_PATH="${DISK_SWEEP_DF_PATH:-/System/Volumes/Data}"
GH="${DISK_SWEEP_GH:-gh}"
BROWSERS="${DISK_SWEEP_BROWSERS:-$HOME/.boss-os/browser}"
MODEL=OptGuideOnDeviceModel
TODAY="${DISK_SWEEP_TODAY:-$(TZ=America/Chicago date +%F)}"

lsof_bounded() { perl -e 'alarm shift; exec @ARGV' "$LSOF_SECS" "$LSOF" "$@"; }
free_kb() { df -Pk "$DF_PATH" 2>/dev/null | awk 'NR==2 {print $4}'; }
gb() { awk -v k="$1" 'BEGIN { printf "%.1f", k / 1048576 }'; }
size_kb() { du -sk "$1" 2>/dev/null | awk '{print $1+0}'; }
num() { case "$1" in ''|*[!0-9]*) return 1 ;; *) return 0 ;; esac; }
below() { awk -v f="$1" -v l="$2" 'BEGIN { exit !(f < l) }'; } # GB values: f < l

before_kb="$(free_kb)"
if ! num "$before_kb"; then
  [ "$DRY" = 1 ] || echo "OWED unknown disk sweeps"
  echo "NAMED STOP [DF_UNREADABLE] could not read free space on $DF_PATH; nothing swept." >&2; exit 2
fi
# OWED and OUTPUT <n> are what the daily check reads (boss-os supervision/owed.mjs); a dry run is a hand run and prints none.
not_owed() { [ "$DRY" = 1 ] || printf '%s\n' "OWED 0 disk sweeps" "NOTHING OWED because $1" "OUTPUT 0 disk sweeps run"; }
# A main checkout whose packages were wiped (30 Dec 2026: an install through a linked node_modules emptied boss-os's
# and Mac jobs that run from it crashed). Empty, not absent: absent was never installed. Ten minutes' grace, because
# an install that is running empties the folder first.
empty=""
if [ "$IF_LOW" = 1 ]; then
  for nm in "$GITHUB"/*/node_modules; do
    [ -d "$nm" ] && [ ! -L "$nm" ] && [ -f "${nm%/*}/package-lock.json" ] || continue
    [ -z "$(ls -A "$nm" 2>/dev/null)" ] && [ -n "$(find "$nm" -maxdepth 0 -mmin +10 2>/dev/null)" ] || continue
    r="${nm%/*}"; empty="$empty ${r##*/}"
  done
  [ -z "$empty" ] || echo "NAMED STOP [PACKAGES_EMPTY] no packages installed in the main checkout of:$empty. Mac jobs that run from there crash. Run npm ci in each." >&2
fi
if [ "$IF_LOW" = 1 ] && ! below "$(gb "$before_kb")" "$LOW_GB"; then
  if [ -n "$empty" ]; then printf '%s\n' "OWED 1 package checks" "OUTPUT 0 package checks passed"; exit 4; fi
  not_owed "free space is at or above ${LOW_GB} GB"
  echo "OUTPUT freed 0.0 GB, free $(gb "$before_kb") GB (low-space check: at or above ${LOW_GB} GB, nothing done)"; exit 0
fi
GUARD=""; [ "$IF_LOW" = 1 ] && GUARD=" (low-space check: under ${LOW_GB} GB)"

if [ -n "${DISK_SWEEP_TEMP:-}" ]; then TEMP="$DISK_SWEEP_TEMP"
else TEMP="$(getconf DARWIN_USER_TEMP_DIR 2>/dev/null)"; TEMP="${TEMP%/}"; fi
if [ -n "${DISK_SWEEP_CLONES:-}" ]; then CLONES="$DISK_SWEEP_CLONES"
else CLONES="$(dirname "$TEMP")/X/com.google.Chrome.code_sign_clone"; fi
[ -n "$TEMP" ] && [ -d "$TEMP" ] || { [ "$DRY" = 1 ] || echo "OWED 1 disk sweeps"; echo "NAMED STOP [NO_TEMP_DIR] the per-user temp folder could not be found ('$TEMP'); nothing swept. Run getconf DARWIN_USER_TEMP_DIR." >&2; exit 2; }


allowed() {
  local p="$1" pre
  for pre in "${TEST_LEFTOVERS[@]}"; do
    case "$p" in "$TEMP/$pre"*/*) ;; "$TEMP/$pre"*) return 0 ;; esac
  done
  case "$p" in "$BROWSERS"/*/*/*) ;; "$BROWSERS"/*/"$MODEL") return 0 ;; esac
  case "$p" in
    "$CLONES"/*|"$TEMP"/repair-fixture-*|"$GITHUB"/.wt-*) ;;
    *) return 1 ;;
  esac
  case "$p" in
    *how-we-know/renders*|*how-we-know/audio*|*/.cache/huggingface*|*/.colima*|*/Documents*|*/Desktop*|*/Downloads*|*/Pictures*|*/Photos*|*/Movies*|*/.Trash*) return 1 ;;
  esac
  return 0
}

# One sweep at a time (the daily run and the 30-minute guard can meet). A lock older than 3 h is a dead run's.
if [ "$DRY" = 0 ]; then
  mkdir -p "$STATE"
  [ -n "$(find "$STATE/lock" -maxdepth 0 -mmin +180 2>/dev/null)" ] && rmdir "$STATE/lock" 2>/dev/null
  if ! mkdir "$STATE/lock" 2>/dev/null; then
    not_owed "another sweep is running"
    echo "OUTPUT freed 0.0 GB, free $(gb "$before_kb") GB (another sweep is running; nothing done)${GUARD}"; exit 0
  fi
  trap 'rmdir "$STATE/lock" 2>/dev/null' EXIT
  echo "OWED 1 disk sweeps"
fi

n_clones=0; n_fix=0; n_wt=0; kept=()
remove() { # path label
  local p="$1" k
  allowed "$p" || { echo "REFUSED (outside the sweep's paths): $p" >&2; return 1; }
  k="$(size_kb "$p")"; k="${k:-0}"
  local size
  size=", $(gb "$k") GB"
  [ "$2" = "Chrome clone" ] && size="" # it shares blocks: its `du` size is not space
  if [ "$DRY" = 1 ]; then echo "would remove ($2$size): $p"
  else rm -rf "$p" && echo "removed ($2$size): $p"; fi
}

# 1. Chrome code-sign clones: keep the newest and any in use, remove the rest that are over 1 h old.
# Minutes each running Chrome browser process has been up, one per line. Fails when ps cannot be read.
chrome_ages() {
  local out
  out="$("$PS" -axo etime=,comm= 2>/dev/null)" && [ -n "$out" ] || return 1
  printf '%s\n' "$out" | awk '/\/Contents\/MacOS\/Google Chrome$/ {
    t = $1; d = 0; if (split(t, a, "-") == 2) { d = a[1]; t = a[2] }
    n = split(t, b, ":"); s = 0; for (i = 1; i <= n; i++) s = s * 60 + b[i]
    print int((d * 86400 + s) / 60) }'
}
# Made within 5 minutes of the start of a Chrome that is still running?
of_running_chrome() { # clone ages
  local age lo
  for age in $2; do
    lo=$((age - 5)); [ "$lo" -lt 0 ] && lo=0
    [ -n "$(find "$1" -maxdepth 0 -mmin -"$((age + 5))" -mmin +"$lo" 2>/dev/null)" ] && return 0
  done
  return 1
}
# Why this folder is not to be removed as a browser copy; nothing when it clearly is one.
not_a_chrome_copy() { # clone
  local app found n=0
  while IFS= read -r -d '' app; do
    case "$app" in *.app|*.app.bundle) ;; *) echo "not clearly a Chrome copy"; return ;; esac
    { [ -d "$app" ] && [ ! -L "$app" ] && grep -q 'com\.google\.Chrome' "$app/Contents/Info.plist" 2>/dev/null; } || { echo "not clearly a Chrome copy"; return; }
    n=$((n + 1))
  done < <(find "$1" -mindepth 1 -maxdepth 1 -print0 2>/dev/null)
  [ "$n" -gt 0 ] || { echo "not clearly a Chrome copy"; return; }
  found="$(find "$1" \( -name Cookies -o -name 'Login Data*' -o -name 'Local State' -o -name 'Web Data' -o -name History \) -print 2>/dev/null)" || { echo "could not look inside it"; return; }
  [ -z "$found" ] || echo "holds browser profile files"
}
if [ -d "$CLONES" ]; then
  newest="$(ls -1td "$CLONES"/*/ 2>/dev/null | head -1)"; newest="${newest%/}"
  old_clones="$(find "$CLONES" -mindepth 1 -maxdepth 1 -type d -mmin +"$CLONE_MIN" ! -path "$newest" 2>/dev/null)"
  if [ -n "$old_clones" ]; then
    if ! ages="$(chrome_ages)" || ! open_files="$(lsof_bounded -n -P -Fn 2>/dev/null)" || [ -z "$open_files" ]; then
      kept+=("Chrome clones (could not check which are in use)")
    else
      real="$(cd "$CLONES" && pwd -P)" # lsof prints real paths (/var is a link to /private/var)
      while IFS= read -r d; do
        # The whole pipe is read (no grep -q): an early hit would SIGPIPE printf and, under pipefail, read as "not open".
        if printf '%s\n' "$open_files" | grep -F -e "n$real/${d##*/}/" -e "n$d/" >/dev/null; then kept+=("${d##*/} (a process has it open)")
        elif of_running_chrome "$d" "$ages"; then kept+=("${d##*/} (a running Chrome made it)")
        elif why="$(not_a_chrome_copy "$d")" && [ -n "$why" ]; then kept+=("${d##*/} ($why)")
        else remove "$d" "Chrome clone" && n_clones=$((n_clones + 1)); fi
      done <<<"$old_clones"
    fi
  fi
fi

# 2. Leaked repair-fixture scratch worktrees.
while IFS= read -r d; do
  [ -n "$d" ] || continue
  remove "$d" "repair fixture" && n_fix=$((n_fix + 1))
done < <(find "$TEMP" -mindepth 1 -maxdepth 1 -type d -name 'repair-fixture-*' -mmin +"$DAY_MIN" 2>/dev/null)
if [ "$n_fix" -gt 0 ] && [ "$DRY" = 0 ] && [ -d "$GITHUB/sprylabs-hpc-site/.git" ]; then
  git -C "$GITHUB/sprylabs-hpc-site" worktree prune 2>/dev/null || true
fi

# 2b. Test leftovers.
n_left=0; left=""
for pre in "${TEST_LEFTOVERS[@]}"; do
  left+="$(find "$TEMP" -mindepth 1 -maxdepth 1 -type d -name "$pre*" -mmin +"$LEFT_MIN" 2>/dev/null)"$'\n'
done
left="$(grep . <<<"$left" || true)" # never ${left//…}: on the Mac's bash 3.2 that took over 10 minutes on 1,850 names
if [ -n "$left" ]; then
  if ! open_files="$(lsof_bounded -n -P -Fn 2>/dev/null)" || [ -z "$open_files" ]; then
    kept+=("test leftovers (could not check which are in use)")
  else
    real="$(cd "$TEMP" && pwd -P)"
    open_files="$(printf '%s\n' "$open_files" | grep -F -e "n$real/" -e "n$TEMP/" || true)"
    while IFS= read -r d; do
      [ -n "$d" ] || continue
      if printf '%s\n' "$open_files" | grep -F -e "n$real/${d##*/}/" -e "n$d/" >/dev/null; then kept+=("${d##*/} (a process has it open)"); continue; fi
      remove "$d" "test leftover" && n_left=$((n_left + 1))
    done <<<"$left"
  fi
fi

# 2c. Chrome's own downloaded AI model in our agents' browser profiles, only while space is low.
now_kb="$(free_kb)"
if num "$now_kb" && below "$(gb "$now_kb")" "$LOW_GB"; then
  for d in "$BROWSERS"/*/"$MODEL"; do
    [ -d "$d" ] && [ ! -L "$d" ] || continue
    real="$(cd "$d" && pwd -P)"
    if ! open_files="$(lsof_bounded -n -P -Fn 2>/dev/null)" || [ -z "$open_files" ]; then kept+=("Chrome's AI model (could not check if it is in use)")
    elif printf '%s\n' "$open_files" | grep -F -e "n$real/" -e "n$d/" >/dev/null; then kept+=("Chrome's AI model (a process has it open)")
    else remove "$d" "Chrome's downloaded AI model"; fi
  done
fi

# 3. Finished worktrees.
merged() { # worktree path; HEAD on origin/main, or a merged PR whose head is exactly HEAD
  local wt="$1" head branch repo
  head="$(git -C "$wt" rev-parse HEAD 2>/dev/null)" || return 1
  git -C "$wt" merge-base --is-ancestor "$head" origin/main 2>/dev/null && return 0
  branch="$(git -C "$wt" symbolic-ref --short -q HEAD)" || return 1
  repo="$(git -C "$wt" remote get-url origin 2>/dev/null)" || return 1
  [ -n "$("$GH" pr list -R "$repo" --head "$branch" --state merged --json headRefOid -q ".[] | select(.headRefOid == \"$head\") | .headRefOid" 2>/dev/null)" ]
}
closed() { # worktree path; a PR closed unmerged whose head is exactly HEAD, and no open PR for the branch
  local wt="$1" head branch repo open
  head="$(git -C "$wt" rev-parse HEAD 2>/dev/null)" || return 1
  branch="$(git -C "$wt" symbolic-ref --short -q HEAD)" || return 1
  repo="$(git -C "$wt" remote get-url origin 2>/dev/null)" || return 1
  open="$("$GH" pr list -R "$repo" --head "$branch" --state open --json number -q '.[].number' 2>/dev/null)" || return 1
  [ -z "$open" ] || return 1
  [ -n "$("$GH" pr list -R "$repo" --head "$branch" --state closed --json headRefOid -q ".[] | select(.headRefOid == \"$head\") | .headRefOid" 2>/dev/null)" ]
}
# An untracked .env / .dev.vars file is someone's only copy of a key: removal would lose it.
secret_file() { # worktree path
  find "$1" -name node_modules -prune -o -type f \( -name .env -o -name '.env.*' -o -name '.dev.vars*' \) -print 2>/dev/null |
    while IFS= read -r f; do git -C "$1" ls-files --error-unmatch -- "${f#"$1"/}" >/dev/null 2>&1 || echo "$f"; done
}
# Under CRIT_GB free the 6 h rule is skipped: only a short grace and a running-process check remain.
CRIT=0; IN_USE="$IN_USE_MIN"
cur_kb="$(free_kb)"
if num "$cur_kb" && below "$(gb "$cur_kb")" "$CRIT_GB"; then CRIT=1; IN_USE="$GRACE_MIN"; fi
# Every open file and cwd, at any free space. Unreadable is "could not check", and then no worktree is touched.
cwds_ok=1
cwds="$(lsof_bounded -Fn 2>/dev/null)" || cwds_ok=0
[ -n "$cwds" ] || cwds_ok=0
# A job started from elsewhere on a script INSIDE the worktree has its cwd elsewhere (27 Dec 2026: a run lost its
# worktree at minute 45): its command line names the path. ps unreadable is "could not check", like lsof.
cmds="$("$PS" -axww -o command= 2>/dev/null)" || cwds_ok=0
[ -n "$cmds" ] || cwds_ok=0
cwds="$(printf '%s\n' "$cwds" | awk -v p="n$GITHUB/.wt-" 'index($0, p) == 1')"
idle_min() { # worktree path, minutes; true only when the git index is readable and older than that
  local i; i="$(cd "$1" && git rev-parse --path-format=absolute --git-path index 2>/dev/null)"
  [ -n "$i" ] && [ -f "$i" ] && [ -z "$(find "$i" -mmin -"$2" 2>/dev/null)" ]
}
gone="|"
# The whole path, or something under it: .wt-a never matches .wt-ab.
# Read the whole pipe: never awk `exit` or `grep -q` on a match. With pipefail an early exit SIGPIPEs printf and
# the match reads as a miss (28 Dec 2026: a running paid run's worktree was removed at the "Broken pipe" line).
# Not a here-string either: bash 3.2 writes it to a temp file, which fails on the full disk this mode runs on.
cmd_names() { printf '%s\n' "$cmds" | awk -v p="$1" 'f { next } { s = $0; while ((i = index(s, p)) > 0) { c = substr(s, i + length(p), 1); if (c !~ /[A-Za-z0-9._-]/) { f = 1; break } s = substr(s, i + length(p)) } } END { exit !f }'; }
cwd_inside() { printf '%s\n' "$cwds" | awk -v p="n$1" '$0 == p || index($0, p "/") == 1 { f = 1 } END { exit !f }'; }
# git status lines on stdin -> "LINK <path>" for an untracked node_modules SYMLINK (git's `node_modules/` ignore
# pattern does not match a link, so it is listed), "DIRTY <line>" for everything else.
classify() { # worktree path
  local line path
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    path=""
    case "$line" in "?? "*) path="${line#\?\? }"; path="${path%/}" ;; esac
    case "$path" in \"*) path="" ;; esac
    if [ -n "$path" ] && [ "$(basename "$path")" = node_modules ] && [ -L "$1/$path" ]; then echo "LINK $path"; else echo "DIRTY $line"; fi
  done
}
for wt in "$GITHUB"/.wt-*; do
  [ -d "$wt" ] || continue
  if ! git -C "$wt" rev-parse --is-inside-work-tree >/dev/null 2>&1; then kept+=("$(basename "$wt") (not a git worktree)"); continue; fi
  # Read before `git status`, which itself rewrites the index.
  idx="$(cd "$wt" && git rev-parse --path-format=absolute --git-path index 2>/dev/null)"
  if [ -n "$idx" ] && [ -n "$(find "$idx" -mmin -"$IN_USE" 2>/dev/null)" ]; then
    if [ "$CRIT" = 1 ]; then kept+=("$(basename "$wt") (used in the last ${IN_USE} min)"); else kept+=("$(basename "$wt") (used in the last $((IN_USE / 60)) h)"); fi
    continue
  fi
  if [ "$cwds_ok" = 0 ]; then kept+=("$(basename "$wt") (could not check running processes)"); continue; fi
  if cwd_inside "$wt"; then kept+=("$(basename "$wt") (a running process is inside it)"); continue; fi
  if cmd_names "$wt"; then kept+=("$(basename "$wt") (a running command names it)"); continue; fi
  git -C "$wt" fetch -q origin 2>/dev/null || true
  # No optional locks: a plain `status` rewrites the index, and the sweep would reset its own idle clock.
  status="$(GIT_OPTIONAL_LOCKS=0 git -C "$wt" status --short 2>&1)" || { kept+=("$(basename "$wt") (git status failed)"); continue; }
  classed="$(printf '%s\n' "$status" | classify "$wt")"
  if printf '%s\n' "$classed" | grep '^DIRTY ' >/dev/null; then kept+=("$(basename "$wt") (uncommitted changes)"); continue; fi
  if merged "$wt"; then why="merged"
  elif idle_min "$wt" "$CLOSED_IDLE_MIN" && closed "$wt"; then why="closed-PR"
  else kept+=("$(basename "$wt") (not merged, or commits not pushed)"); continue; fi
  secrets="$(secret_file "$wt")" || { kept+=("$(basename "$wt") (could not look for .env files)"); continue; }
  if [ -n "$secrets" ]; then kept+=("$(basename "$wt") (holds an untracked .env or .dev.vars file)"); continue; fi
  common="$(cd "$wt" && cd "$(git rev-parse --git-common-dir)" && pwd)"
  k="$(size_kb "$wt")"; k="${k:-0}"
  if [ "$DRY" = 0 ]; then # only the link goes (rm on a symlink never touches its target); no --force below
    while IFS= read -r l; do [ -n "$l" ] && [ -L "$wt/${l#LINK }" ] && rm -f "$wt/${l#LINK }"; done < <(printf '%s\n' "$classed" | grep '^LINK ')
  fi
  if [ "$DRY" = 1 ]; then echo "would remove ($why worktree, $(gb "$k") GB): $wt"; n_wt=$((n_wt + 1)); gone="$gone$wt|"
  elif git --git-dir="$common" worktree remove "$wt" 2>/dev/null; then echo "removed ($why worktree, $(gb "$k") GB): $wt"; n_wt=$((n_wt + 1))
  else kept+=("$(basename "$wt") (git worktree remove refused)"); fi
done
for k in ${kept[@]+"${kept[@]}"}; do echo "left alone: $k"; done

# 3b. Under NM_GB free: the ignored node_modules of worktrees idle 3+ days that nothing is using.
n_nm=0
cur_kb="$(free_kb)"
if [ "$cwds_ok" = 1 ] && num "$cur_kb" && below "$(gb "$cur_kb")" "$NM_GB"; then
  for wt in "$GITHUB"/.wt-*; do
    [ -d "$wt" ] && [ ! -L "$wt" ] || continue
    case "$gone" in *"|$wt|"*) continue ;; esac
    git -C "$wt" rev-parse --is-inside-work-tree >/dev/null 2>&1 || continue
    idle_min "$wt" "$CLOSED_IDLE_MIN" || continue
    if cwd_inside "$wt" || cmd_names "$wt"; then continue; fi
    while IFS= read -r nm; do
      [ -n "$nm" ] || continue
      git -C "$wt" check-ignore -q -- "${nm#"$wt"/}" 2>/dev/null || continue
      tracked="$(git -C "$wt" ls-files -- "${nm#"$wt"/}" 2>/dev/null)" || continue
      [ -z "$tracked" ] || continue
      k="$(size_kb "$nm")"; k="${k:-0}"
      if [ "$DRY" = 1 ]; then echo "would remove (node_modules of an idle worktree, $(gb "$k") GB): $nm"; n_nm=$((n_nm + 1))
      elif rm -rf "$nm"; then echo "removed (node_modules of an idle worktree, $(gb "$k") GB): $nm"; n_nm=$((n_nm + 1)); fi
    done < <(find "$wt" -name node_modules -type d -prune 2>/dev/null)
  done
fi
[ "$n_nm" -eq 0 ] || GUARD=" · node_modules cleared: $n_nm${GUARD}"

# 4. Free space, and one alert a day when low.
after_kb="$(free_kb)"; [ -n "$after_kb" ] || after_kb="$before_kb"
free_gb="$(gb "$after_kb")"
# What was really freed: the disk's free space before and after (never `du`, which counts shared blocks).
freed_kb=$((after_kb - before_kb)); [ "$freed_kb" -gt 0 ] || freed_kb=0
low=0; awk -v f="$free_gb" -v l="$LOW_GB" 'BEGIN { exit !(f < l) }' && low=1
note=""
if [ "$low" = 1 ]; then
  mkdir -p "$STATE"
  if [ "$DRY" = 1 ]; then note=" · LOW (dry run: no alert sent)"
  elif [ "$(cat "$STATE/alerted-on" 2>/dev/null)" = "$TODAY" ]; then note=" · LOW (already alerted today)"
  else
    body="Your Mac has ${free_gb} GB free after the disk sweep, which freed $(gb "$freed_kb") GB by removing leftover files. Below ${LOW_GB} GB the Mac slows down and scheduled jobs start failing. Nothing to do: if this shows again tomorrow, the space is going somewhere new and the team looks for it."
    if [ -n "${DISK_SWEEP_NOTIFY:-}" ]; then "$DISK_SWEEP_NOTIFY" "Mac disk: ${free_gb} GB free" "$body"; rc=$?
    else
      BOSS="$HOME/.boss-os/runtime"; [ -f "$BOSS/scripts/ops/notify.mjs" ] || BOSS="$GITHUB/boss-os"
      # On the Updates page, never an email (owner, 7 Nov 2026: the team fixes disk, she does not).
      (cd "$BOSS" && npm run -s update:post -- --key "mac-disk:${TODAY}" --from Simone --subject "Mac disk: ${free_gb} GB free" --body "$body"); rc=$?
    fi
    if [ "$rc" -ne 0 ]; then
      echo "OUTPUT 1 disk sweeps run"
      echo "OUTPUT freed $(gb "$freed_kb") GB, free ${free_gb} GB (clones $n_clones, fixtures $n_fix, test leftovers $n_left, worktrees $n_wt removed; ${#kept[@]} left alone)${GUARD}"
      echo "NAMED STOP [UPDATE_REFUSED] free space is ${free_gb} GB (< ${LOW_GB}) and the line did not reach the Updates page (exit $rc)." >&2
      exit 9
    fi
    echo "$TODAY" >"$STATE/alerted-on"; note=" · LOW: on the Updates page"
  fi
fi
[ "$DRY" = 1 ] && note="${note} · DRY RUN"
[ "$DRY" = 1 ] || echo "OUTPUT 1 disk sweeps run"
echo "OUTPUT freed $(gb "$freed_kb") GB, free ${free_gb} GB (clones $n_clones, fixtures $n_fix, test leftovers $n_left, worktrees $n_wt removed; ${#kept[@]} left alone)${note}${GUARD}"
if [ "$DRY" = 0 ] && below "$free_gb" "$CRIT_GB"; then
  echo "NAMED STOP [DISK_CRITICAL] ${free_gb} GB free after the sweep (< ${CRIT_GB}). Scheduled jobs and builds will fail until space is made." >&2
  exit 3
fi

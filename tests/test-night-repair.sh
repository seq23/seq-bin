#!/bin/bash
# night-repair, driven for real: real git repos, worktrees, commits and pushes (github.com is a folder here), the real
# lock, records and morning lines; a fake gh, worker (ai-run), ci-status, audit and mac-window. Each case is one way the
# night breaks (13 Dec 2026 brief) and goes red when its guard is undone (the PR's Mutation proof). Each case gets its own
# fresh folder under one temp directory.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; NR="$HERE/../night-repair"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
export HOME="$W/home" PATH="$W/bin:$PATH" PYTHONDONTWRITEBYTECODE=1 GH_TOKEN=her-login CLOUDFLARE_API_TOKEN=her-cloud
mkdir -p "$HOME" "$W/bin"
export NIGHT_REPAIR_AI_RUN="$W/bin/ai-run" NIGHT_REPAIR_MAC_WINDOW="$W/bin/mac-window" NIGHT_REPAIR_CI_STATUS="$W/bin/ci-status" NIGHT_REPAIR_AUDIT="$W/bin/audit"
pass=0; failn=0; cases=0
# No real plan usage is read, and the run never sits waiting for a check that a fake will not change.
export AI_RUN_CLAUDE_USAGE_FILE="$W/no-usage" AI_RUN_AGY_BIN="$W/no-agy" NIGHT_REPAIR_CONFIG="$W/config.json"
config() { # [json]: settings on top of the real config, for the case that follows
  local extra="${1:-}"; [ -n "$extra" ] || extra='{}'
  jq --argjson x "$extra" '. + {watch_seconds: 0, check_wait_seconds: 0, check_every_seconds: 0, tick_seconds: 0.05} + $x' "$HERE/../night-repair.json" > "$NIGHT_REPAIR_CONFIG"
}
config
check() { local d="$1"; shift; if "$@"; then pass=$((pass + 1)); echo "  ok  $d"; else failn=$((failn + 1)); echo "  FAIL $d"; tail -5 "$W/out" | sed 's/^/       /'; fi; }
has() { grep -qF -- "$1" "$W/out"; }
hasnt() { ! has "$1"; }
state() { [ "$(jq -r --arg s "$1" '.[$s].state' "$NIGHT_REPAIR_DIR/tries.json" 2>/dev/null)" = "$2" ]; }
workers() { [ "$(grep -c . "$FAKE/worker-log" 2>/dev/null)" = "$1" ] || { [ "$1" = 0 ] && [ ! -e "$FAKE/worker-log" ]; }; }
remote() { git -C "$C/remotes/seq23/shop.git" "$@"; }

cat > "$W/bin/mac-window" <<'SH'
#!/bin/bash
exit "$(cat "$FAKE/window" 2>/dev/null || echo 0)"
SH
cat > "$W/bin/gh" <<'SH'
#!/bin/bash
echo "$*" >> "$FAKE/gh-log"
[ "$(cat "$FAKE/gh-down" 2>/dev/null)" = yes ] && { echo "error connecting to api.github.com" >&2; exit 1; }
case "$1 $2" in
  "pr view") case "$*" in *mergeCommit*) echo '{"title":"old","body":"Outcome: x","mergeCommit":{"oid":"abc"}}' ;;
    *) printf '{"state":"%s"}\n' "$(cat "$FAKE/state-$3" 2>/dev/null || echo OPEN)" ;; esac ;;
  "pr list") case "$*" in *--head*) echo '[]' ;; *) cat "$FAKE/open-prs" 2>/dev/null || echo '[]' ;; esac ;;
  "pr create") [ "$(cat "$FAKE/create-down" 2>/dev/null)" = yes ] && { echo "HTTP 502" >&2; exit 1; }
    n=$(($(cat "$FAKE/n" 2>/dev/null || echo 900) + 1)); echo $n > "$FAKE/n"; cat > "$FAKE/body-$n"; echo "https://github.com/$4/pull/$n" ;;
  "api "*) echo '{"user":{"login":"seq23"},"body":"Engineering check: FAIL"}' ;;
  *) echo "FORBIDDEN $*" >> "$FAKE/forbidden"; exit 1 ;;
esac
SH
cat > "$W/bin/ai-run" <<'SH'
#!/bin/bash
overnight=0; role=""; while [ $# -gt 0 ]; do case "$1" in --role) role="$2"; shift ;; --overnight-build) overnight=1 ;; --cwd) cd "$2"; shift ;; --out) out="$2"; shift ;; --) break ;; esac; shift; done
slug="$(basename "$PWD")"; slug="${slug#.wt-}"; box="$AI_RUN_ADD_DIRS"; FAKE="$(cat "$(dirname "$0")/../fake-path")"
echo "$slug" >> "$FAKE/worker-log"; env > "$FAKE/env-$slug"
if [ "${AI_RUN_CALLER:-}" = night-repair-partner ]; then
  [ "$role" = brain ] && [ "${CLAUDE_CODE_OAUTH_TOKEN:-}" = fake-west-peek-plan ] || exit 64
else
  [ "$overnight" = 1 ] || exit 64
fi
mode="$(cat "$FAKE/mode-$slug" 2>/dev/null || echo fixed)"
say() { printf '{"result":"%s","title":"Fix it","summary":"%s","proof":%s,"paths":%s}' "$1" "$2" "$3" "${4:-[]}" > "$box/result.json"; echo "## What changed" > "$box/pr-body.md"; }
save() { echo "${1:-x}" >> fix.txt; }
case "$mode" in
  fixed) save; say fixed "The page works again." '["npm test -> 3 passed"]' '["fix.txt"]' ;;
  extra) save; echo unrelated >> a.txt; say fixed "Done." '[]' '["fix.txt"]' ;;
  empty) say fixed "All done." '["x -> y"]' ;;
  cannot) say cannot "It needs a price change, which is hers." '[]' ;;
  clear) say clear "It was fixed last week." '["curl -> 200"]' ;;
  clear-noproof) say clear "Looks fine." '[]' ;;
  leak) save "write to real.person@gmail.com"; say fixed "Done." '[]' '["fix.txt"]' ;;
  settings) git config core.hooksPath /tmp/evil; save; say fixed "Done." '[]' ;;
  silent) save ;;
  hang) save; sleep 60 & echo $! > "$FAKE/child"; touch "$FAKE/hanging"; wait ;;
  down) echo "NAMED STOP [CODEX_LIMIT] resets Dec 18th" >> "$out"; exit 75 ;;
esac
SH
cat > "$W/bin/ci-status" <<'SH'
#!/bin/bash
m="$(cat "$FAKE/ci" 2>/dev/null || echo 0)"
case "$m" in 0) echo "3/3 green" ;; 1) echo "first red: test" ;; 2) echo "pending" ;; *) cat "$FAKE/ci-detail" 2>/dev/null || echo "couldn't check: no checks" ;; esac; exit "$m"
SH
cat > "$W/bin/audit" <<'SH'
#!/bin/bash
m="$(cat "$FAKE/audit" 2>/dev/null)"
for b in "$FAKE"/body-*; do n="${b##*-}"; case "$m" in weak) echo "  ✗ FATAL $CI_SWEEP_AUDIT_REPOS#$n — a test was skipped" ;; mute) ;; *) echo "  ✓ $CI_SWEEP_AUDIT_REPOS#$n — no weakening" ;; esac; done
SH
chmod +x "$W/bin/"*

repo() { # name: a checkout whose origin is a bare folder
  git init -q --bare "$C/remotes/seq23/$1.git"; git clone -q "https://github.com/seq23/$1.git" "$C/github/$1" 2>/dev/null
  ( cd "$C/github/$1" && echo a > a.txt && git add a.txt && git commit -qm a && git push -q origin HEAD:main && git fetch -q )
}
map() { ( cd "$C/github/boss-os" && mkdir -p src/shared/boss && echo "$1" > src/shared/boss/business-map.json && git add . && git commit -qm map && git push -q origin HEAD:main && git fetch -q ); }
note() { # slug repo pr "DD Mon" [line 1] [kind]
  printf '%s\n# t on seq23/%s#%s\n\nWritten by post-land-check %s 2026 23:20 CT. Evidence: https://github.com/seq23/%s/pull/%s#issuecomment-1\nsaw 0\n%s\n' \
    "${5:-STATUS: TODO Fix it}" "$2" "$3" "$4" "$2" "$3" "${6:+Kind: $6}" > "$NIGHT_REPAIR_TASKS/$1.md"
}
fresh() { # a new case in a new folder
  cases=$((cases + 1)); C="$W/case$cases"; export FAKE="$C/fake" NIGHT_REPAIR_DIR="$C/logs" NIGHT_REPAIR_TASKS="$C/tasks" NIGHT_REPAIR_GITHUB_DIR="$C/github"
  mkdir -p "$FAKE" "$C/tasks" "$C/github" "$C/remotes/seq23"; echo "$FAKE" > "$W/fake-path"
  printf '[user]\n\tname = t\n\temail = t@example.com\n[init]\n\tdefaultBranch = main\n[url "%s/remotes/"]\n\tinsteadOf = https://github.com/\n' "$C" > "$HOME/.gitconfig"
  repo shop; repo boss-os
  map '{"businesses":[{"key":"shop","label":"Shop","status":"live"},{"key":"old","label":"Old","status":"live","units":[{"key":"channel","label":"C","status":"parked","repos":["seq23/parked-repo"]}]}]}'
}
one() { fresh; note livefix-shop-1 shop 1 "12 Dec"; }
mode() { echo "$2" > "$FAKE/mode-livefix-shop-$1"; }
night() { NIGHT_REPAIR_NOW="${1:-2026-12-13T23:30}" "$NR" run --check-rc "${2:-0}" > "$W/out" 2>&1; RC=$?; }
morning() { NIGHT_REPAIR_NOW="${1:-2026-12-14T06:25}" "$NR" morning > "$W/out" 2>&1; RC=$?; }
rc() { [ "$RC" = "$1" ]; }
start_hanging() { # a night whose worker hangs; $first is its pid
  mode 1 hang; NIGHT_REPAIR_NOW=2026-12-13T23:30 "$NR" run --check-rc 0 > "$W/first" 2>&1 & first=$!
  for _ in $(seq 200); do [ -e "$FAKE/hanging" ] && break; sleep 0.1; done
}
NEXT=2026-12-14T23:30

echo "no notes"; fresh; night
check "no worker starts, and it says 0" eval 'rc 0 && workers 0 && has "OUTPUT night-repair: 0 open"'
morning; check "the list says 0 open, exit 0" eval 'rc 0 && has "0 problems open"'

echo "a check that could not look is not a break"; fresh; note livefix-shop-1 shop 1 "12 Dec"; note livefix-shop-2 shop 2 "12 Dec" "" unread
mode 1 down; night; morning
check "unread proofs are named apart, never counted as broken" eval 'has "1 problems open" && has "1 still broken" && has "Not known to be broken: 1 landed change our own check could not look at"'

echo "one fixed"; one; night
check "a green PR waits for the hand read" eval 'rc 0 && state livefix-shop-1 ready && has "1 fixed tonight, 1 wait for the hand read, 0 still broken"'
check "the commit really is at the remote" eval '[ "$(remote log --format=%s --all | grep -cx "Fix it")" -ge 1 ]'
check "main is untouched: it never merges" eval '[ "$(remote log --format=%s main)" = a ] && [ ! -e "$FAKE/forbidden" ]'
check "the worker got none of her logins" eval '! grep -qE "her-login|her-cloud" "$FAKE/env-livefix-shop-1" && ! grep -qx "HOME=$HOME" "$FAKE/env-livefix-shop-1"'
check "never the credit" eval 'grep -qx AI_RUN_NO_CREDIT=1 "$FAKE/env-livefix-shop-1"'
# Her words 17 Dec 2026 ("i dont want codex to be the hard rule default"): the overnight worker prefers Codex. Claude remains available in the fence.
check "no switch removes Claude from the overnight fallback" eval '! grep -q "^AI_RUN_NO_CLAUDE_SEAT=" "$FAKE/env-livefix-shop-1" && ! grep -q "^AI_RUN_NO_CLAUDE_FALLBACK=" "$FAKE/env-livefix-shop-1"'
check "Claude runs inside the fence" eval 'grep -qx "AI_RUN_CLAUDE_BIN=$NIGHT_REPAIR_DIR/work/livefix-shop-1/claude" "$FAKE/env-livefix-shop-1" && grep -q "^AI_RUN_VAULT_REPO=" "$FAKE/env-livefix-shop-1"'
check "its worktree is gone" [ ! -e "$C/github/.wt-livefix-shop-1" ]
morning; check "the list names the fix first, with its link" eval 'rc 0 && head -1 "$W/out" | grep -q "1 problems open, 1 fixed overnight, 1 waiting" && has "pull/901"'
night $NEXT; check "the next night does not take it again" workers 1
echo MERGED > "$FAKE/state-901"; morning 2026-12-15T06:25; check "once landed, the list says to close the note" has "shop, landed"

echo "order, and what is left alone"; fresh
note engfix-shop-1 shop 1 "12 Dec"; note livefix-shop-2 shop 2 "01 Dec"; note livefix-shop-3 shop 3 "12 Dec"; note livefix-shop-4 shop 4 "12 Dec" "" unread
note livefix-WKYS-5 WKYS 5 "12 Dec"; note livefix-parked-repo-6 parked-repo 6 "12 Dec"; note livefix-shop-8 shop 8 "12 Dec" "STATUS: building"
note livefix-shop-9 shop 9 "11 Dec"; echo '[{"number":5,"url":"u","body":"fixes livefix-shop-9.","headRefName":"b","createdAt":"t"}]' > "$FAKE/open-prs"; night
check "the first batch takes newest live failures then engineering, and carries unread proofs" eval '[ "$(paste -sd" " "$FAKE/worker-log")" = "livefix-shop-3 livefix-shop-2 engfix-shop-1" ] && has "repair batch checked: 3/3"'
morning; check "another session's, a parked business's, a taken and an already-open one are counted" eval 'has "1 in WKYS: another session" && has "1 in parked-repo: parked business" && has "shop: someone is on it" && has "shop: an open PR already names it"'
night 2026-12-14T00:10
check "restarting the same night does not open a fresh allowance" workers 3
night $NEXT
check "the next batch takes the deferred unread proof" eval 'workers 4 && state livefix-shop-4 ready'

echo "unfixable, and claims with nothing behind them"; fresh; i=0
for m in cannot empty clear-noproof leak settings clear; do i=$((i + 1)); note livefix-shop-$i shop $i "12 Dec"; mode $i $m; done; night
check "cannot: still broken, with why" eval 'state livefix-shop-1 cannot && has "6 still broken"'
check "said fixed, changed nothing: still broken, no PR" eval 'state livefix-shop-2 cannot && has "it said fixed and changed nothing"'
check "said nothing is broken with no proof: still broken" state livefix-shop-3 cannot
night $NEXT
check "an address in its commits: never pushed, never printed" eval 'state livefix-shop-4 held && [ "$(remote log -p --all | grep -c real.person)" = 0 ] && hasnt real.person'
check "changed git settings: put back, not sent" eval 'state livefix-shop-5 held && ! git -C "$C/github/shop" config core.hooksPath'
check "nothing broken, with proof: waits for the hand read, not counted fixed" eval 'state livefix-shop-6 clear && has "0 fixed tonight, 1 wait"'
night 2026-12-15T23:30; check "tried and unchanged: no worker the next night" workers 6
echo more >> "$C/tasks/livefix-shop-1.md"; mode 1 fixed; night 2026-12-16T23:30
check "a changed note is taken again" eval 'workers 7 && state livefix-shop-1 ready'

echo "the worktree contains an unrelated edit"; one; mode 1 extra; night
check "only a fully accounted tracked diff can be sent" eval 'state livefix-shop-1 held && has "tracked changes outside its list" && ! grep -q "pr create" "$FAKE/gh-log"'

echo "the PR's checks"; one; echo 1 > "$FAKE/ci"; night
check "red gets one more worker, then is still broken, never fixed" eval 'workers 2 && state livefix-shop-1 red && has "0 fixed tonight"'
fresh
for i in 1 2 3 4; do note livefix-shop-$i shop "$i" "12 Dec"; done
echo 2 > "$FAKE/ci"; night
check "the first three attempts are recorded even with pending CI" eval 'workers 3 && state livefix-shop-1 checks'
night $NEXT
check "pending prior checks hold the next batch" eval 'workers 3 && has "prior PR checks are unresolved"'
echo 0 > "$FAKE/ci"; night $NEXT
check "once the prior results are verified, the next repair starts" eval 'workers 4 && state livefix-shop-1 ready && state livefix-shop-4 ready'
one; echo 75 > "$FAKE/ci"; night; check "checks nobody can read: couldn't check, never fixed" eval 'rc 2 && has "0 fixed tonight" && has "1 couldn"'
one; echo 75 > "$FAKE/ci"; echo "couldn't check: no checks reported on seq23/shop#901" > "$FAKE/ci-detail"; night
check "a new PR gets until the next batch for checks to appear" state livefix-shop-1 checks
night $NEXT
check "a PR with verified missing checks stays open for hand review without blocking the queue" eval 'workers 1 && state livefix-shop-1 held && has "GitHub still reports no checks"'
one; echo weak > "$FAKE/audit"; night; check "green but a weakened test: held, never fixed" eval 'state livefix-shop-1 held && has "0 fixed tonight"'
one; echo mute > "$FAKE/audit"; night; check "an audit that never named the PR is not a pass" eval 'rc 2 && has "0 fixed tonight"'

echo "outages"; one; note livefix-shop-2 shop 2 "11 Dec"; mode 1 down; night
check "the worker lane is out of usage: a named stop, and no second try" eval 'rc 75 && workers 1 && has "NAMED STOP [CODEX_LIMIT]"'
morning; check "the list names the stop and calls both still broken" eval 'rc 2 && has "stopped early" && has "CODEX_LIMIT" && has "2 still broken"'
mode 1 fixed; night $NEXT; check "the next night takes both: an outage is not a try" eval 'state livefix-shop-1 ready && state livefix-shop-2 ready'
one; echo yes > "$FAKE/gh-down"; night; check "GitHub down: couldn't check, no worker" eval 'rc 2 && workers 0 && has "1 couldn"'
one; echo yes > "$FAKE/create-down"; night; check "the PR could not be opened: kept, not counted fixed" eval 'state livefix-shop-1 unsent && has "0 fixed tonight"'
echo no > "$FAKE/create-down"; night $NEXT; check "the next night opens it without a new worker" eval 'workers 1 && state livefix-shop-1 ready'
one; map '{"businesses":[]}'; night
check "which businesses are paused is unknown: no worker, a named stop" eval 'rc 3 && workers 0 && has "NAMED STOP [BUSINESS_MAP_UNREADABLE]"'

echo "live repair routing"; one; note livefix-shop-2 shop 2 "12 Dec"; note livefix-shop-3 shop 3 "12 Dec"
printf '%s\n' \
  '- OUTCOME-CHECK FAIL seq23/shop#1 aabbcc1 — fixture → https://github.com/seq23/shop/pull/1#issuecomment-1' \
  '- OUTCOME-CHECK FAIL seq23/shop#2 aabbcc2 — fixture → https://github.com/seq23/shop/pull/2#issuecomment-2' \
  > "$NIGHT_REPAIR_TASKS/post-land-checks-archive.md"
printf '%s\n' '- OUTCOME-CHECK DUE seq23/shop#3 aabbcc3 — fixture → https://github.com/seq23/shop/pull/3#issuecomment-1' \
  > "$NIGHT_REPAIR_TASKS/post-land-checks.md"
night; morning
check "an accepted receipt for the exact live verdict starts no duplicate worker" eval 'workers 2 && ! grep -qx livefix-shop-1 "$FAKE/worker-log" && has "live verdict already handed to Boss OS"'

echo "West Peek partner handoff"; fresh; repo west-peek-os
mkdir -p "$C/github/west-peek-os/scripts/vault"
echo 'process.stdout.write("fake-west-peek-plan");' > "$C/github/west-peek-os/scripts/vault/vault.mjs"
printf '%s\n' '[{"component":"src/intake.ts","observed":"An empty fixture produces an extra card.","expected":"An empty fixture creates no card.","proof":"Run the empty intake fixture."}]' > "$C/brief.json"
"$NR" enqueue-partner "$C/brief.json" > "$W/out"
check "enqueuing a code-only brief launches no worker" eval 'has "West Peek engineering handoff accepted" && workers 0'
"$NR" enqueue-partner "$C/brief.json" > "$W/out"
slug="partnerfix-$(awk '{print $NF}' "$W/out")"
printf '%s\n' '[{"component":"src/intake.ts","observed":"contact private@example.invalid","expected":"x","proof":"y"}]' > "$C/rejected.json"
"$NR" enqueue-partner "$C/rejected.json" > "$W/out"; RC=$?
check "a handoff containing a private address is refused" eval 'rc 3 && has "PARTNER_BRIEF_INVALID" && hasnt "private@example.invalid"'
night
check "repeat submissions produce one repair" eval 'rc 0 && workers 1 && state "$slug" ready'
check "the repair uses the West Peek seat" grep -qx "CLAUDE_CODE_OAUTH_TOKEN=fake-west-peek-plan" "$FAKE/env-$slug"
check "the code worker receives just the brief and publishes its normal repair PR" eval 'grep -q "empty intake fixture" "$NIGHT_REPAIR_DIR/work/$slug/note.md" && ! grep -q "empty intake fixture" "$FAKE/body-901"'

echo "the check itself failed"; fresh; night 2026-12-13T23:30 2; morning
check "never 'nothing to fix': the list says the check failed and new problems are unknown" eval 'rc 2 && has "the nightly check itself failed" && has "unknown"'
fresh; morning; check "no pass last night: NOT READ, exit 3" eval 'rc 3 && has "NOT READ"'

echo "time"; one; night 2026-12-14T05:30; check "past the last start: no worker, the note waits" eval 'workers 0 && has "1 still broken"'
echo 1 > "$FAKE/window"; night 2026-12-14T11:00; check "outside the Mac's window nothing starts" eval 'rc 0 && has "outside the window"'
one; mode 1 silent; night; check "a worker that ends with no report is not called fixed" state livefix-shop-1 cut
night $NEXT; check "after a second night it waits for a person" state livefix-shop-1 cannot

echo "cut off, overlapping, stale lock"; one; start_hanging; night
check "two at once: the second steps aside and starts no worker" eval 'rc 0 && has "ALREADY_RUNNING" && workers 1'
kill -9 "$first"; wait "$first" 2>/dev/null; pkill -f "$W/bin/ai-run"; kill "$(cat "$FAKE/child")" 2>/dev/null
morning; check "killed partway (a restart): the list says the Mac stopped it" eval 'rc 2 && has "stopped it partway"'
mode 1 fixed; night 2026-12-14T00:10
check "the same night takes the note up again: the dead run's lock does not block it" eval 'state livefix-shop-1 ready && workers 2 && [ "$(jq .restarts "$NIGHT_REPAIR_DIR/2026-12-13/record.json")" = 1 ]'
one; start_hanging; kill -TERM "$first"; wait "$first"; RC=$?
check "the window's stop ends its worker too and is recorded" eval 'rc 75 && ! kill -0 "$(cat "$FAKE/child")" 2>/dev/null && jq -e ".phase == \"cut\"" "$NIGHT_REPAIR_DIR/2026-12-13/record.json" >/dev/null'

echo "the fence"; one; night   # the last rule that matches wins, so the deny must come after the allow
check "a worker cannot leave a git hook that would run later with her logins" grep -qE 'allow file-write\*.*deny file-write\* \(subpath "[^"]*/shop/\.git/hooks"\)' "$NIGHT_REPAIR_DIR/work/livefix-shop-1/agy"
check "Claude gets the same fence: no hook, and her login folders unreadable" eval 'grep -qE "allow file-write\\*.*deny file-write\\* \\(subpath \"[^\"]*/shop/\\.git/hooks\"\\)" "$NIGHT_REPAIR_DIR/work/livefix-shop-1/claude" && grep -q "deny file-read\\*.*/\\.ssh" "$NIGHT_REPAIR_DIR/work/livefix-shop-1/claude"'

echo "OUTPUT test-night-repair: $pass passed, $failn failed"
[ "$failn" -eq 0 ] && [ "$pass" -ge 40 ]

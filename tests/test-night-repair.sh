#!/usr/bin/env bash
# The repair assembly line (night-repair), with fake workers, fake GitHub and a temporary queue. Nothing real
# is started: NIGHT_REPAIR_DIR is a temp folder and every outside program is a fake.
set -u
B="$(cd "$(dirname "$0")/.." && pwd)"; NR="$B/night-repair"
W="$(mktemp -d)"; trap 'kill $(cat "$W"/*/fake/child 2>/dev/null) 2>/dev/null; rm -rf "$W"' EXIT
P=0; F=0
# Nothing outside the temp folder may change. The test stands in an empty folder of its own, so a write to
# "wherever I was started" lands there; the fake worker refuses any folder outside its case's checkouts; and
# the folder the test was started from and the checkout under test are compared before and after.
START="$(pwd -P)"
outside() { local d; for d in "$START" "$B"; do git -C "$d" status --porcelain --untracked-files=all 2>/dev/null; done; }
# shellcheck disable=SC2034  # read by the last check, inside its quoted condition
BEFORE="$(outside)"
mkdir -p "$W/cwd"; cd "$W/cwd" || exit 1
export HOME="$W/home" PATH="$W/bin:$PATH" GH_TOKEN=her-login CLOUDFLARE_API_TOKEN=her-cloud
mkdir -p "$HOME"
export PYTHONDONTWRITEBYTECODE=1
unset AI_RUN_WP_VAULT_REPO AI_RUN_VAULT_HOME AI_RUN_LANE_FILE
export AI_RUN_CLAUDE_USAGE_FILE="$W/no-usage" AI_RUN_AGY_BIN="$W/no-agy" NIGHT_REPAIR_CONFIG="$W/config.json"

config() { # config '{"waiting_limit":1}': the real night-repair.json with the test's quick clocks on top
  python3 -c 'import json,sys
c=json.load(open(sys.argv[1]))
c.update(watch_seconds=0, check_wait_seconds=0, check_every_seconds=0, tick_seconds=0.05, max_nightly_attempts=99)
c.update(json.loads(sys.argv[2] or "{}"))
json.dump(c,open(sys.argv[3],"w"))' "$B/night-repair.json" "${1:-}" "$W/config.json"
}
check() { if eval "$2" >/dev/null 2>&1; then P=$((P+1)); else F=$((F+1)); echo "  FAIL: $1"; [ -s "$D/out" ] && tail -3 "$D/out" | cut -c1-200 | sed 's/^/    /'; fi; }
has() { check "$1" "grep -qF -- $(printf '%q' "$3") $(printf '%q' "$2")"; }
hasnt() { check "$1" "! grep -qF -- $(printf '%q' "$3") $(printf '%q' "$2")"; }
state() { check "$1 is $2" "[ \"\$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))[sys.argv[2]][\"state\"])' $NIGHT_REPAIR_DIR/tries.json $1)\" = $2 ]"; }
workers() { check "$1 worker run(s), saw $(grep -c . "$FAKE/worker-log" 2>/dev/null)" "[ \$(grep -c . $FAKE/worker-log) -eq $1 ]"; }
remote() { git -C "$D/remote-$1.git" for-each-ref --format='%(refname:short)' refs/heads; }

usage() { python3 -c 'import json,sys,time
now=time.time(); u={"used_percentage":float(sys.argv[2]),"resets_at":now+9000}
json.dump({"saved_at":now,"rate_limits":{"five_hour":u,"seven_day":u}},open(sys.argv[1],"w"))' "$D/usage.json" "$1"; }
two() { fresh; repo shop; repo mill; note livefix-shop-1 shop 1 "12 Dec"; note livefix-mill-1 mill 1 "11 Dec"; mode clear; }
mkdir -p "$W/bin"
echo "$B/ai-run" > "$W/real-ai-run"
export REAL_MAC_WINDOW="$B/mac-window"
cat > "$W/bin/mac-window" <<'EOF'
#!/bin/bash
# take/give go to the real mac-window on this case's own slot folder. "slots-full": two other jobs hold both, so the
# wait asked for is logged and then not sat out. "take-broken": mac-window itself fails.
case "$1" in take|give)
  F="$(cat "$(dirname "$0")/../fake-path")"; echo "$*" >> "$F/mw-log"
  [ -e "$F/take-broken" ] && exit 1
  export MAC_WINDOW_STATE="$F/mw-state"
  [ -e "$F/slots-full" ] && [ "$1" = take ] && exec "$REAL_MAC_WINDOW" take "$2" "$3" --wait 0
  [ -e "$F/step-waited" ] && [ "$1" = take ] && echo "2026-01-01 00:00:00 HEAVY_STEP_STARTED $2 after 60s in line, ahead of 1 background command(s) that asked later"
  exec "$REAL_MAC_WINDOW" "$@" ;;
esac
exit 0
EOF
cat > "$W/bin/gh" <<'EOF'
#!/bin/bash
F="$(cat "$(dirname "$0")/../fake-path")"; echo "$*" >> "$F/gh-log"
[ -f "$F/gh-down" ] && { echo "gh: down" >&2; exit 1; }
case "$1 $2" in
  "pr view") case "$*" in *mergeCommit*) echo '{"title":"old","body":"Outcome: x","mergeCommit":{"oid":"abc"}}' ;;
    *) printf '{"state":"%s"}\n' "$(cat "$F/state-$3" 2>/dev/null || echo OPEN)" ;; esac ;;
  "pr list") case "$*" in *--head*) echo '[]' ;; *) cat "$F/open-prs" 2>/dev/null || echo '[]' ;; esac ;;
  "pr create") [ -f "$F/create-down" ] && { echo "gh: create refused" >&2; exit 1; }
    n=901; while ! mkdir "$F/pr-$n" 2>/dev/null; do n=$((n + 1)); done   # making the folder claims the number: nothing read back
    cat > "$F/body-$n"; echo "https://github.com/$4/pull/$n" ;;
  api\ *) printf '{"user":{"login":"seq23"},"body":"Post-land check of this PR. Engineering check: FAIL. %s"}\n' "$(cat "$F/comment-${2##*/}")" ;;
esac
EOF
cat > "$W/bin/ai-run" <<'EOF'
#!/bin/bash
F="$(cat "$(dirname "$0")/../fake-path")"
role="" night=0 out=""
while [ $# -gt 0 ]; do case "$1" in --role) role="$2"; shift ;; --overnight-build) night=1 ;; --cwd) cd "$2" || exit 1; shift ;; --out) out="$2"; shift ;; --) break ;; esac; shift; done
[ "${1:-}" = -- ] && shift; prompt="$*"
case "$(pwd -P)/" in "$(cd "$F/../repos" && pwd -P)"/*) ;; *) echo "$PWD" >> "$(dirname "$0")/../escapes"; exit 70 ;; esac
slug="$(basename "$PWD")"; slug="${slug#.wt-}"; box="${AI_RUN_ADD_DIRS:-}"
echo "$slug" >> "$F/worker-log"; printf '%s' "$prompt" > "$F/prompt-$slug"
ls "$F/mw-state/heavy" > "$F/slot-$slug" 2>/dev/null   # the heavy slots held while this worker runs
echo "$slug role=$role overnight=$night token=${CLAUDE_CODE_OAUTH_TOKEN:-none} hers=${GH_TOKEN:-}${GITHUB_TOKEN:-} fence=$([ "${AI_RUN_CLAUDE_BIN:-}" = "$box/claude" ] && echo 1) box=$box cwd=$PWD" >> "$F/env-log"
echo "$slug vaulthome=${AI_RUN_VAULT_HOME:-} wprepo=${AI_RUN_WP_VAULT_REPO:-}" >> "$F/vault-log"
grep -o '(deny file-read.*' "$box/claude" >> "$F/fence-read" 2>/dev/null
real="$(cat "$(dirname "$0")/../real-ai-run")"
eval "$(sed -n -e '/^claude_reserve()/,/^}/p' -e '/^COOLDOWN_DIR=/p' -e '/^cooldown_enabled()/,/^}/p' -e '/^cooldown_active()/,/^}/p' "$real")"
claude_reserve >> "$F/reserve-log"
echo "cooled: $(cooldown_active claude)" >> "$F/cooled-log"
echo "usage=${AI_RUN_CLAUDE_USAGE_FILE:-unset} cooldown=${AI_RUN_COOLDOWN_DIR:-unset} reserve=${AI_RUN_CLAUDE_RESERVE:-unset}" >> "$F/usage-log"
# ai-run's usage lines for this run, where night-repair asked for them: a fall from Codex, then the lane that answered.
row="$(cat "$F/lane-$slug" 2>/dev/null || cat "$F/lane" 2>/dev/null)"
if [ -n "$row" ] && [ -n "${AI_RUN_LANE_FILE:-}" ]; then
  printf 't\trole=worker\tengine=codex\texit=75\tlane=codex\tnext=wp-claude\n' >> "$AI_RUN_LANE_FILE"
  printf 't\trole=worker\t%s\n' "$(printf '%s' "$row" | tr ' ' '\t')" >> "$AI_RUN_LANE_FILE"
fi
mkdir -p "$F/running" "$F/arrived"; mkdir "$F/running/$slug" "$F/arrived/$slug" 2>/dev/null
ls "$F/running" | grep -c . >> "$F/peaks"
if [ -f "$F/barrier" ]; then
  i=0; while [ "$(ls "$F/arrived" | grep -c .)" -lt "$(cat "$F/barrier")" ] && [ $i -lt 100 ]; do sleep 0.1; i=$((i+1)); done
  [ "$(ls "$F/arrived" | grep -c .)" -ge "$(cat "$F/barrier")" ] || echo "$slug" >> "$F/alone"
fi
[ -f "$F/sleep" ] && sleep "$(cat "$F/sleep")"
mode="$(cat "$F/mode-$slug" 2>/dev/null || cat "$F/mode" 2>/dev/null || echo fixed)"
done_() { rmdir "$F/running/$slug" 2>/dev/null; exit "${1:-0}"; }
say() { # say <result> <summary> <proof>
  python3 - "$box" "$1" "$2" "$3" "$F" "$prompt" <<'PY'
import json, os, re, sys
box, result, summary, proof, fake, prompt = sys.argv[1:]
data = {"result": result, "title": "Repair the broken thing", "summary": summary, "proof": proof, "paths": ["app.txt"] if result == "fixed" else []}
if os.path.exists(os.path.join(fake, "paths")):
    data["paths"] = json.load(open(os.path.join(fake, "paths")))
if "SEPARATE PROBLEMS" in prompt:
    notes = {}
    for slug in re.findall(r"^- ([A-Za-z0-9._-]+): /", prompt, re.M):
        try:
            notes[slug] = open(os.path.join(fake, "verdict-" + slug)).read().strip()
        except OSError:
            notes[slug] = result
    data["notes"] = notes
open(os.path.join(box, "result.json"), "w").write(json.dumps(data))
try:
    own = open(os.path.join(fake, "class-line")).read()
except OSError:
    own = ""
open(os.path.join(box, "pr-body.md"), "w").write("## What broke\n" + summary + "\n" + own)
PY
}
case "$mode" in
  fixed) echo "repaired by $slug" >> app.txt; say fixed "The page answers again." "ran the check: 200" ;;
  extra) echo "repaired by $slug" >> app.txt; echo stray > stray.txt; say fixed "The page answers again." "ran the check: 200" ;;
  cannot) say cannot "It needs a person to sign in." "tried the check" ;;
  clear) say clear "Nothing is broken now." "curl printed 200" ;;
  clear-noproof) say clear "Nothing is broken now." "" ;;
  leak) echo "write to real.person@gmail.com" >> app.txt; say fixed "Fixed." "ran it" ;;
  tomain|tomain-own) # main moves while the worker runs, and the worker moves its branch up to it
    u="$F/upstream"; git clone -q "$(git remote get-url origin)" "$u" && (cd "$u" && echo new > landed.txt && git add landed.txt && git -c user.name=t -c user.email=t@example.com commit -qm "landed meanwhile" && git push -q origin HEAD:main)
    git fetch -q origin && git reset -q --hard origin/main
    [ "$mode" = tomain-own ] && { echo mine > own.txt; git add own.txt; git -c user.name=t -c user.email=t@example.com commit -qm "my own commit"; }
    echo "repaired by $slug" >> app.txt; say fixed "The page answers again." "ran the check: 200" ;;
  refused) echo "NAMED STOP [NO_CWD] the folder is not a directory."; done_ 64 ;;
  refused-err) echo "ai-run: AI_RUN_SEAT must be unset, token or login" >&2; done_ 64 ;;
  settings) git config core.hooksPath /tmp/evil; echo x >> app.txt; say fixed "Done." "ran it" ;;
  neighbour) git config branch.work/other.remote origin; git config branch.work/other.merge refs/heads/work/other   # another session makes a branch
    echo x >> app.txt; say fixed "Done." "ran it" ;;
  neighbour-evil) git config branch.work/other.remote origin; git config branch.work/other.merge refs/heads/work/other
    git config branch.work/bad.remote https://evil.example/x.git; echo x >> app.txt; say fixed "Done." "ran it" ;;
  own-branch) git config "branch.$(git branch --show-current).merge" refs/heads/elsewhere; echo x >> app.txt; say fixed "Done." "ran it" ;;
  hang) sleep 600 & echo $! >> "$F/child"; touch "$F/hanging"; wait ;;
  cutdel) rm app.txt; echo half > half.txt; sleep 600 & echo $! >> "$F/child"; wait ;;
  cut) echo "half done by $slug" >> app.txt; echo half > half.txt; sleep 600 & echo $! >> "$F/child"; wait ;;
  cutleak) printf 'write to someone@%s\n' "a-real-domain.co" >> app.txt; sleep 600 & echo $! >> "$F/child"; wait ;;
  undo) rm half.txt; echo "finished by $slug" >> app.txt; say fixed "The page answers again." "ran the check: 200" ;;
  asis) say fixed "The page answers again." "ran the check: 200" ;;
  down) echo "NAMED STOP [CODEX_LIMIT] the plan is used up" > "$out"; done_ 75 ;;
esac
done_ 0
EOF
cat > "$W/bin/ci-status" <<'EOF'
#!/bin/sh
F="$(cat "$(dirname "$0")/../fake-path")"
n="$(cat "$F/ci-${1##*/}" 2>/dev/null || cat "$F/ci" 2>/dev/null || echo 0)"
[ "$n" = 1 ] && cat "$F/ci-detail" 2>/dev/null
exit "$n"
EOF
cat > "$W/bin/audit" <<'EOF'
#!/bin/sh
# Like ci-sweep-audit.sh, names every PR it looked at; audit-silent and audit-fatal are the two bad answers.
F="$(cat "$(dirname "$0")/../fake-path")"
[ -f "$F/audit-silent" ] && exit 0
echo "$CI_SWEEP_AUDIT_REPOS#$CI_SWEEP_AUDIT_PR" >> "$F/audit-asked"
[ -f "$F/audit-slow" ] && sleep 5
word=OK; [ -f "$F/audit-fatal" ] && word=FATAL
for i in $(seq 900 960); do echo "$word $CI_SWEEP_AUDIT_REPOS#$i"; done
EOF
chmod +x "$W"/bin/*
export NIGHT_REPAIR_AI_RUN="$W/bin/ai-run" NIGHT_REPAIR_CI_STATUS="$W/bin/ci-status" NIGHT_REPAIR_AUDIT="$W/bin/audit" NIGHT_REPAIR_MAC_WINDOW="$W/bin/mac-window"

repo() { # repo <name>: a local checkout with a bare remote
  git init -q --bare -b main "$D/remote-$1.git"; git init -q -b main "$D/repos/$1"
  git -C "$D/repos/$1" config user.email t@t; git -C "$D/repos/$1" config user.name t
  echo "start" > "$D/repos/$1/app.txt"; git -C "$D/repos/$1" add app.txt; git -C "$D/repos/$1" commit -qm start
  git -C "$D/repos/$1" remote add origin "$D/remote-$1.git"; git -C "$D/repos/$1" push -q origin main
  git -C "$D/repos/$1" fetch -q origin
}
westpeek() { # the West Peek checkout partner notes repair, with a fake vault that hands out a fake plan token
  repo west-peek-os; mkdir -p "$D/repos/west-peek-os/scripts/vault"
  printf 'const a=process.argv.slice(2); if (a[0]==="run") { process.stdout.write("fake-west-peek-plan"); }\n' > "$D/repos/west-peek-os/scripts/vault/vault.mjs"
}
fresh() { # a new empty night
  D="$W/$((P+F))-$RANDOM"; mkdir -p "$D/repos" "$D/fake" "$D/notes" "$D/state"; echo "$D/fake" > "$W/fake-path"; FAKE="$D/fake"
  export NIGHT_REPAIR_DIR="$D/state" NIGHT_REPAIR_TASKS="$D/notes" NIGHT_REPAIR_GITHUB_DIR="$D/repos"
  # a push to github.com lands in this case's bare remotes; nothing here can reach the real GitHub
  printf '[user]\n\tname = t\n\temail = t@t\n[init]\n\tdefaultBranch = main\n[url "%s/remote-"]\n\tinsteadOf = https://github.com/seq23/\n' "$D" > "$HOME/.gitconfig"
  repo boss-os
  ( cd "$D/repos/boss-os" && mkdir -p src/shared/boss && echo '{"businesses":[{"key":"shop","label":"Shop","status":"live"}]}' > src/shared/boss/business-map.json && git add . && git commit -qm map && git push -q origin main && git fetch -q )
  config
}
note() { # note <slug> <repo> <pr> "DD Mon" [first line] [kind: live|engineering|unread]; written as post-land-check writes one
  CN=$((${CN:-0} + 1)); printf '%s' "${5:-Page number $CN answers 500 on every product on sale.}" > "$FAKE/comment-$CN"
  printf '%s\n# t on seq23/%s#%s\n\nWritten by post-land-check %s 2026 23:20 CT. Evidence: https://github.com/seq23/%s/pull/%s#issuecomment-%s\n%s\n%s\n' \
    "STATUS: TODO Fix it" "$2" "$3" "$4" "$2" "$3" "$CN" "${5:-The $1 page answers 500.}" "${6:+Kind: $6}" > "$D/notes/$1.md"
}
mode() { echo "$1" > "$FAKE/mode${2:+-$2}"; }
night() { NIGHT_REPAIR_NOW="${NOW:-2026-12-13T23:30}" timeout 120 python3 "$NR" run >"$D/out" 2>&1; rc=$?; [ $rc -ne 124 ] || check "the night run ends by itself" false; [ -z "${1:-}" ] || check "night exit $1, saw $rc" "[ $rc -eq $1 ]"; }
morning() { NIGHT_REPAIR_NOW="${NOW:-2026-12-14T06:25}" python3 "$NR" morning >"$D/morning" 2>"$D/morning.err"; rc=$?; }
partner() { # partner <component> <observed>: enqueue one partner finding, print its slug
  printf '[{"component":"%s","observed":"%s","expected":"it works","proof":"ran it"}]' "$1" "$2" > "$D/brief.json"
  k="$(python3 "$NR" enqueue-partner "$D/brief.json" 2>/dev/null | tail -1 | grep -oE '[0-9a-f]{24}')"; echo "partnerfix-$k"
}
NEXT=2026-12-14T23:30

# 1. No notes: says so, starts nothing.
fresh; repo shop
night 0; check "no worker without notes" "[ ! -s $FAKE/worker-log ]"
morning; has "morning counts zero" "$D/morning" "0 problems open"

# 2. A note that cannot be read is unknown, never clean.
fresh; repo shop; note livefix-shop-1 shop 1 "12 Dec"; chmod 000 "$D/notes/livefix-shop-1.md"
night 2; chmod 644 "$D/notes/livefix-shop-1.md"; morning
check "unread note makes the morning exit 2, saw $rc" "[ $rc -eq 2 ]"

# 3. One fixed: branch pushed, PR opened, worker fenced and without her logins.
fresh; repo shop; note livefix-shop-1 shop 1 "12 Dec"
night 0; workers 1
check "the repair branch is on the remote" "remote shop | grep -q '^night-repair/'"
state livefix-shop-1 ready
has "worker is the worker role, overnight" "$FAKE/env-log" "role=worker overnight=1"
has "worker gets none of her GitHub logins" "$FAKE/env-log" "hers= "
has "worker writes are fenced" "$FAKE/env-log" "fence=1"
has "worker works in its own worktree" "$FAKE/env-log" "cwd=$D/repos/.wt-livefix-shop-1"
hasnt "nothing is ever merged" "$FAKE/gh-log" "pr merge"
morning; has "morning says the line fixed one" "$D/morning" "1 (1 live) started, 1 (1 live) fixed with a green PR, 0 left"

# 4. ONE PR PER REPO: live before engineering, newest first, unread never given.
fresh; repo shop
note livefix-shop-2 shop 2 "11 Dec" "Basket loses items."; note livefix-shop-3 shop 3 "12 Dec" "Checkout answers 500."
note engfix-shop-1 shop 1 "13 Dec" "A lint rule is red." engineering; note livefix-shop-4 shop 4 "13 Dec" "Maybe broken." unread
night 0; workers 1
check "rows are live newest first, then engineering" "[ \"\$(grep -oE '^- [a-z0-9-]+: /' $FAKE/prompt-livefix-shop-3 | awk '{print \$2}' | tr -d '\n')\" = 'livefix-shop-3:livefix-shop-2:engfix-shop-1:' ]"
hasnt "the unread note is never given to a worker" "$FAKE/prompt-livefix-shop-3" "livefix-shop-4"
check "one PR for the repo" "[ \$(grep -c 'pr create' $FAKE/gh-log) -eq 1 ]"
has "the PR body names a review class, so land can read it" "$FAKE/body-901" "Review class: private-data — a night repair"
state livefix-shop-3 ready; state livefix-shop-2 ready; state engfix-shop-1 ready
# A worker that named its own class keeps it: one line, never two.
fresh; repo shop; note livefix-shop-1 shop 1 "12 Dec" "One thing."
echo "Review class: money — it changes a price" > "$FAKE/class-line"
night 0; has "the worker's own class stands" "$FAKE/body-901" "Review class: money"
check "and no second class line is added" "[ \$(grep -c '^Review class:' $FAKE/body-901) -eq 1 ]"

# 5. Mixed answers inside one job: each note gets its own.
fresh; repo shop; note livefix-shop-1 shop 1 "12 Dec" "One thing."; note livefix-shop-2 shop 2 "11 Dec" "Another thing."; note livefix-shop-3 shop 3 "10 Dec" "A third thing."
echo cannot > "$FAKE/verdict-livefix-shop-2"; echo clear > "$FAKE/verdict-livefix-shop-3"
night 0; workers 1; state livefix-shop-1 ready; state livefix-shop-2 cannot; state livefix-shop-3 clear

# 6. Priority across repos with one worker at a time: live before engineering.
fresh; repo shop; repo mill; config '{"concurrency":1}'
note engfix-mill-1 mill 1 "13 Dec" "A lint rule is red." engineering; note livefix-shop-1 shop 1 "11 Dec"
night 0; check "live repair starts first" "[ \"\$(tr '\n' ' ' < $FAKE/worker-log)\" = 'livefix-shop-1 engfix-mill-1 ' ]"

# 7. DEDUPE: the same finding twice is one job, and the twin says which one it rode on.
fresh; repo shop
same="The order form drops every answer after the second page of the booking flow."
note livefix-shop-1 shop 1 "12 Dec" "$same"; note livefix-shop-2 shop 2 "11 Dec" "$same"
night 0; workers 1
hasnt "one note, so no list of separate problems" "$FAKE/prompt-livefix-shop-1" "SEPARATE PROBLEMS"
check "the twin is recorded as the same job" "python3 -c 'import json,sys;d=json.load(open(sys.argv[1]));sys.exit(0 if d[\"livefix-shop-2\"][\"same_as\"]==\"livefix-shop-1\" and d[\"livefix-shop-2\"][\"state\"]==\"ready\" else 1)' $NIGHT_REPAIR_DIR/tries.json"
fresh; repo shop
note livefix-shop-1 shop 1 "12 Dec" "The order form drops every answer after page two."; note livefix-shop-2 shop 2 "11 Dec" "The receipt email is never sent to the buyer."
night 0; has "different findings stay different" "$FAKE/prompt-livefix-shop-1" "SEPARATE PROBLEMS"

# 8. Different repos run at once, up to the limit.
fresh; for r in a b c d e f; do repo $r; note livefix-$r-1 $r 1 "12 Dec" "The $r site is down in a way of its own."; done
echo 4 > "$FAKE/barrier"
night 0; workers 6
check "four ran together" "[ ! -s $FAKE/alone ]"
check "never more than four" "[ \$(sort -n $FAKE/peaks | tail -1) -le 4 ]"

# The real nightly cap is separate from batch width. All three slots may start, a fourth cannot;
# a restart in the same night must not reset the persisted counter. Deferred notes stay queued.
fresh; for r in a b c d e; do repo $r; note livefix-$r-1 $r 1 "12 Dec" "Site $r is down in its own way."; done
config '{"max_nightly_attempts":3,"concurrency":4,"waiting_limit":50}'
echo 3 > "$FAKE/barrier"
night 0; workers 3
has "budget says three starts" "$D/out" "routine nightly worker budget: 3/3 attempt(s); 2 carried"
check "three is the installed production default, not notes per worker" "python3 -c 'import json,sys; c=json.load(open(sys.argv[1])); assert c[\"max_nightly_attempts\"]==3' $B/night-repair.json"
check "the cap leaves two notes queued, and neither is called failed" "python3 -c 'import json,sys; r=json.load(open(sys.argv[1])); assert r[\"attempts\"]==3 and r[\"carried\"]==2' $NIGHT_REPAIR_DIR/2026-12-13/record.json"
rm "$FAKE/barrier"
night 0; workers 3
has "same-night restart does not refill the budget" "$D/out" "routine nightly worker budget: 3/3 attempt(s); 2 carried"
NOW=$NEXT night 0; workers 5

# A red PR consumes a retry only when another worker is actually admitted.
fresh; repo shop; note livefix-shop-1 shop 1 "12 Dec"; echo 1 > "$FAKE/ci-shop"
config '{"max_nightly_attempts":1}'
night 0; workers 1; state livefix-shop-1 checks
night 0; workers 1; state livefix-shop-1 checks
check "unspent red retry was not marked used" "python3 -c 'import json,sys; assert json.load(open(sys.argv[1]))[\"livefix-shop-1\"].get(\"rounds\",0)==0' $NIGHT_REPAIR_DIR/tries.json"
echo 0 > "$FAKE/ci-shop"; night 0; state livefix-shop-1 ready; workers 1

# 9. Twelve repos late in the night: far more than three start, together, and it stops at morning.
fresh; for r in 01 02 03 04 05 06 07 08 09 10 11 12; do repo r$r; note livefix-r$r-1 r$r 1 "12 Dec" "Site r$r is down in its own way."; done
# The 30 faked minutes to last start are 9 real seconds and a worker takes 5, so a slot starts two at most
# (8 in four slots) however fast the machine is: it was 2.5 s in 6 s and a fast runner started all 12.
echo 5 > "$FAKE/sleep"; config '{"waiting_limit":50,"headroom_seconds":0}'
NIGHT_REPAIR_NOW=2026-12-14T05:30 NIGHT_REPAIR_NOW_RATE=200 python3 "$NR" run >"$D/out" 2>&1
n=$(grep -c . "$FAKE/worker-log")
check "more than three started, saw $n" "[ $n -gt 4 ]"
check "it stops at morning with some unstarted, saw $n" "[ $n -lt 12 ]"
check "they ran together" "[ \$(sort -n $FAKE/peaks | tail -1) -gt 3 ]"
has "says it ran out of night" "$D/out" "out of time"
morning; has "morning says how many started" "$D/morning" "$n ($n live) started"

# 10. Past the last start nothing is started.
fresh; repo shop; note livefix-shop-1 shop 1 "12 Dec"
NOW=2026-12-14T06:05 night 0; check "no worker after the last start" "[ ! -s $FAKE/worker-log ]"
has "says why" "$D/out" "out of time"

# 10b. A green PR the audit cannot vouch for is never called ready.
fresh; repo shop; note livefix-shop-1 shop 1 "12 Dec"; touch "$FAKE/audit-silent"
night 2; state livefix-shop-1 checks
fresh; repo shop; note livefix-shop-1 shop 1 "12 Dec"; touch "$FAKE/audit-fatal"
night 0; check "a weakened test is never ready" "! grep -q '\"state\": \"ready\"' $NIGHT_REPAIR_DIR/tries.json"
morning; has "says why" "$D/morning" "may weaken a test"

# 10c. A slow audit leaves its PR unread and never ends the night (25 Dec 2026: one 600 s audit stopped every repair at 03:57).
fresh; repo shop; note livefix-shop-1 shop 1 "12 Dec"; touch "$FAKE/audit-slow"; config '{"audit_seconds":1}'
night 2; state livefix-shop-1 checks
check "the runner did not break" "! grep -q 'runner broke' $D/out"
check "the audit is asked for its one PR" "grep -qE '^shop#[0-9]+$' $FAKE/audit-asked"

# 11. REVIEW-AWARE LIMIT: enough green PRs waiting means no new job, and the morning says so.
fresh; repo shop; repo mill; config '{"waiting_limit":1,"concurrency":1}'
note livefix-shop-1 shop 1 "12 Dec"; note livefix-mill-1 mill 1 "11 Dec"
night 0; workers 1
morning; has "morning says held" "$D/morning" "Held for the hand read"; has "with the limit" "$D/morning" "limit 1"

# 12. QUOTA-AWARE pacing: no plan room left spreads the starts; part room shortens the gap; unknown adds none.
timed() { t=$(date +%s); AI_RUN_CLAUDE_USAGE_FILE="$D/usage.json" night 0; took=$(( $(date +%s) - t )); }
two; config '{"pacing_gap_seconds":6,"headroom_seconds":0}'; usage 75; timed
workers 2; check "no room: the second start waits the gap, took ${took}s" "[ $took -ge 6 ]"
two; config '{"pacing_gap_seconds":30,"headroom_seconds":0}'; usage 25; timed
workers 2; check "two thirds of the room left: a third of the gap, took ${took}s" "[ $took -ge 9 ] && [ $took -lt 25 ]"
two; config '{"pacing_gap_seconds":30}'; rm -f "$D/usage.json"; timed
check "usage unknown: no added wait, took ${took}s" "[ $took -lt 20 ]"

# 13. Cannot be repaired: said so, not retried unchanged; a changed note is new.
fresh; repo shop; note livefix-shop-1 shop 1 "12 Dec"; mode cannot
night 0; state livefix-shop-1 cannot; check "no PR for it" "! grep -q 'pr create' $FAKE/gh-log"
NOW=$NEXT night; workers 1
note livefix-shop-1 shop 1 "12 Dec" "Now it answers 404 instead."; mode fixed; NOW=$NEXT night; workers 2; state livefix-shop-1 ready

# 14. Nothing broken needs proof.
fresh; repo shop; note livefix-shop-1 shop 1 "12 Dec"; mode clear-noproof
night; check "no proof is not clear" "! grep -q '\"clear\"' $NIGHT_REPAIR_DIR/tries.json"
fresh; repo shop; note livefix-shop-1 shop 1 "12 Dec"; mode clear
night 0; state livefix-shop-1 clear; check "nothing pushed" "[ \"\$(remote shop)\" = main ]"

# 15. An address in the change is never pushed.
fresh; repo shop; note livefix-shop-1 shop 1 "12 Dec"; mode leak
night; check "nothing with an address is pushed" "[ \"\$(remote shop)\" = main ]"
check "and no PR" "! grep -q 'pr create' $FAKE/gh-log"

# 16. A worker that changes the repo's git settings: they are put back and nothing is sent.
fresh; repo shop; note livefix-shop-1 shop 1 "12 Dec"; mode settings
night; state livefix-shop-1 held; check "nothing is pushed after a settings change" "[ \"\$(remote shop)\" = main ]"
check "the settings are put back" "! git -C $D/repos/shop config core.hooksPath"
check "the hold names the setting" "grep -q 'git setting (core.hookspath)' $NIGHT_REPAIR_DIR/tries.json"
check "a held job's edits are kept" "grep -rqs '^+x' $NIGHT_REPAIR_DIR --include=held.patch"
# 16b. Another session making a branch meanwhile is not the worker's doing: the fix is sent and that branch keeps its lines.
fresh; repo shop; note livefix-shop-1 shop 1 "12 Dec"; mode neighbour
night; state livefix-shop-1 ready; check "the other session's branch is kept" "[ \"\$(git -C $D/repos/shop config branch.work/other.merge)\" = refs/heads/work/other ]"
# 16c. A branch that would send work somewhere else is held; the honest branch beside it is kept.
fresh; repo shop; note livefix-shop-1 shop 1 "12 Dec"; mode neighbour-evil
night; state livefix-shop-1 held; check "nothing is pushed when a branch points elsewhere" "[ \"\$(remote shop)\" = main ]"
check "the bad branch is taken out" "! git -C $D/repos/shop config branch.work/bad.remote"
check "the honest branch stays" "[ \"\$(git -C $D/repos/shop config branch.work/other.remote)\" = origin ]"
# 16e. A note held by the old whole-file comparison is taken again though it has not changed; one held since is not.
fresh; repo shop; note livefix-shop-1 shop 1 "12 Dec"; mode settings
night; state livefix-shop-1 held; mode fixed; NOW=$NEXT night; state livefix-shop-1 held; workers 1
python3 - "$NIGHT_REPAIR_DIR/tries.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
d["livefix-shop-1"]["why"] = "the worker changed the repo's git settings; they were put back and its work was not sent"
json.dump(d, open(sys.argv[1], "w"))
PY
NOW=$NEXT night; state livefix-shop-1 ready
# 16d. The job's own branch pointed at another one is held.
fresh; repo shop; note livefix-shop-1 shop 1 "12 Dec"; mode own-branch
night; state livefix-shop-1 held; check "nothing is pushed when its own branch is re-pointed" "[ \"\$(remote shop)\" = main ]"

# 17. An edit the worker did not claim stays out of the commit.
fresh; repo shop; note livefix-shop-1 shop 1 "12 Dec"; mode extra
night 0; b="$(remote shop | grep night-repair)"
check "only the claimed file is committed" "[ \"\$(git -C $D/remote-shop.git diff --name-only main $b)\" = app.txt ]"

# 18. Pending checks of one repo do not stop another repo's job; they are settled on a later run.
fresh; repo shop; repo mill; note livefix-shop-1 shop 1 "12 Dec"; note livefix-mill-1 mill 1 "11 Dec"; echo 2 > "$FAKE/ci-shop"
night 0; workers 2; state livefix-mill-1 ready; state livefix-shop-1 checks
echo 0 > "$FAKE/ci-shop"; NOW=$NEXT night; state livefix-shop-1 ready; workers 2

# 19. A finished PR is settled while another repo's worker is still running.
fresh; repo shop; repo mill; note livefix-shop-1 shop 1 "12 Dec"; note livefix-mill-1 mill 1 "11 Dec"; mode hang livefix-mill-1
config '{"concurrency":2,"worker_minutes":0.3}'
NIGHT_REPAIR_NOW=2026-12-13T23:30 python3 "$NR" run >"$D/out" 2>&1 & np=$!
i=0; ok=0; while [ $i -lt 120 ]; do grep -q '"ready"' "$NIGHT_REPAIR_DIR/tries.json" 2>/dev/null && { kill -0 $np 2>/dev/null && ok=1; break; }; sleep 0.1; i=$((i+1)); done
check "shop's PR is green while mill's worker still runs" "[ $ok -eq 1 ]"
wait $np
check "the hung worker's child is gone" "! kill -0 \$(head -1 $FAKE/child)"

# 20. Failed checks are reported, not called fixed.
fresh; repo shop; note livefix-shop-1 shop 1 "12 Dec"; echo 1 > "$FAKE/ci"; echo "unit tests: 2 failed" > "$FAKE/ci-detail"
night; morning; hasnt "a red PR is not counted fixed" "$D/morning" "(1 live) fixed with a green PR"

# 21. GitHub refuses the PR: kept, sent on the next run without a second worker.
fresh; repo shop; note livefix-shop-1 shop 1 "12 Dec"; touch "$FAKE/create-down"
night; state livefix-shop-1 unsent
rm "$FAKE/create-down"; NOW=$NEXT night 0; state livefix-shop-1 ready; workers 1

# 22. The plan runs out: the NAMED STOP is kept, no other lane is tried, the rest waits.
fresh; repo shop; repo mill; config '{"concurrency":1}'; note livefix-shop-1 shop 1 "12 Dec"; note livefix-mill-1 mill 1 "11 Dec"; mode down
night; workers 1; morning; has "morning says it stopped early" "$D/morning" "The repairs stopped early"
has "with the worker lane's own stop" "$D/morning" "CODEX_LIMIT"
check "morning exit 2, saw $rc" "[ $rc -eq 2 ]"

# 23. A merged PR is landed: never started again.
fresh; repo shop; note livefix-shop-1 shop 1 "12 Dec"
night 0; echo MERGED > "$FAKE/state-901"; NOW=$NEXT night 0; state livefix-shop-1 landed; workers 1
morning; has "morning asks to close the note" "$D/morning" "close its note"

# 24. An open PR already names the problem: nothing is started twice.
fresh; repo shop; note livefix-shop-1 shop 1 "12 Dec"
echo '[{"number":77,"title":"fix livefix-shop-1","body":"livefix-shop-1","headRefName":"feature/x","url":"https://github.com/seq23/shop/pull/77"}]' > "$FAKE/open-prs"
night; check "no worker when a PR already has it" "[ ! -s $FAKE/worker-log ]"

# 25. A live repair routed from the post-land list is repaired like any other.
fresh; repo shop; note livefix-shop-1 shop 1 "12 Dec" "Checkout answers 500."
printf -- '- livefix-shop-1: live verdict FAIL, https://github.com/seq23/shop/pull/1\n' > "$D/notes/post-land-checks.md"
night 0; workers 1; state livefix-shop-1 ready

# 26. PARTNER NOW: by day, every queued partner note, at once; merged ones kept and never rebuilt.
fresh; westpeek; repo shop; note livefix-shop-1 shop 1 "12 Dec"
one="$(partner src/mail/reply.ts 'The reply to a request never leaves the outbox.')"
two="$(partner src/cards/board.ts 'A finished card stays in the blocked column.')"
check "both notes are queued" "[ \$(ls $NIGHT_REPAIR_DIR/partner-queue/*.md | grep -c .) -eq 2 ]"
NIGHT_REPAIR_NOW=2026-12-14T11:00 python3 "$NR" partner-now >"$D/out" 2>&1; rc=$?
check "partner-now runs by day, saw $rc" "[ $rc -eq 0 ]"
workers 1; lead="$(head -1 "$FAKE/worker-log")"
has "both are in the one job: first" "$FAKE/prompt-$lead" "$one"
has "both are in the one job: second" "$FAKE/prompt-$lead" "$two"
hasnt "the live note is left for the night" "$FAKE/prompt-$lead" "livefix-shop-1"
has "partner repairs run on West Peek's plan" "$FAKE/env-log" "token=fake-west-peek-plan"
state "$one" ready; state "$two" ready
echo MERGED > "$FAKE/state-901"
NIGHT_REPAIR_NOW=2026-12-14T12:00 python3 "$NR" partner-now >"$D/out" 2>&1
check "merged partner notes are kept in the done folder" "[ \$(ls $NIGHT_REPAIR_DIR/partner-done/*.md | grep -c .) -eq 2 ]"
check "and left the queue" "[ \$(ls $NIGHT_REPAIR_DIR/partner-queue/*.md 2>/dev/null | grep -c .) -eq 0 ]"
workers 1

# 27. Partner notes go before live failures in the night run.
fresh; westpeek; repo shop; config '{"concurrency":1}'; note livefix-shop-1 shop 1 "12 Dec"
p="$(partner src/mail/reply.ts 'The reply never leaves the outbox.')"
night 0; check "partner first, then live" "[ \"\$(tr '\n' ' ' < $FAKE/worker-log)\" = '$p livefix-shop-1 ' ]"

# 28. partner-now does not wait for a running night, and a second night run is refused.
fresh; westpeek; repo shop; note livefix-shop-1 shop 1 "12 Dec"; mode hang livefix-shop-1
config '{"worker_minutes":0.4}'
NIGHT_REPAIR_NOW=2026-12-13T23:30 python3 "$NR" run >"$D/night-out" 2>&1 & np=$!
i=0; while [ ! -e "$FAKE/hanging" ] && [ $i -lt 100 ]; do sleep 0.1; i=$((i+1)); done
check "the night's worker is running" "[ -e $FAKE/hanging ]"
p="$(partner src/mail/reply.ts 'The reply never leaves the outbox.')"
NIGHT_REPAIR_NOW=2026-12-13T23:31 python3 "$NR" partner-now >"$D/out" 2>&1
check "the partner repair finished while the night's worker still hung" "kill -0 $np && grep -q '^$p\$' $FAKE/worker-log"
state "$p" ready
NIGHT_REPAIR_NOW=2026-12-13T23:32 python3 "$NR" run >"$D/out" 2>&1; has "a second night run is refused" "$D/out" "ALREADY_RUNNING"
wait $np

# 29. Never two jobs on one repo, even across a night run and partner-now.
fresh; westpeek; note livefix-west-peek-os-1 west-peek-os 1 "12 Dec"; mode hang livefix-west-peek-os-1
config '{"worker_minutes":0.2}'
NIGHT_REPAIR_NOW=2026-12-13T23:30 python3 "$NR" run >"$D/night-out" 2>&1 & np=$!
i=0; while [ ! -e "$FAKE/hanging" ] && [ $i -lt 100 ]; do sleep 0.1; i=$((i+1)); done
p="$(partner src/mail/reply.ts 'The reply never leaves the outbox.')"
NIGHT_REPAIR_NOW=2026-12-13T23:31 timeout 120 python3 "$NR" partner-now >"$D/out" 2>&1 & pp=$!
sleep 3
check "the partner repair waits while the night's worker holds that repo" "kill -0 $np && [ \$(grep -c . $FAKE/worker-log) -eq 1 ]"
wait $np; wait $pp
workers 2
state "$p" ready

# 30. EVERY REPAIR NAMES ITS LANE AND SEAT in the morning list, from ai-run's own line for that one run.
lane_line() { # lane_line <repo> <words the line must end with>: that repo's repair line names them
  check "the $1 line says: $2" "grep -F -- '**$1, ' $D/morning | grep -qF -- $(printf '%q' "; $2")"
}
fresh; config '{"waiting_limit":50}'
for r in shop mill barn dock cafe inn; do repo $r; note livefix-$r-1 $r 1 "12 Dec"; done
echo 'engine=claude-wp exit=0 seat=westpeek' > "$FAKE/lane-livefix-shop-1"
echo 'engine=codex exit=0' > "$FAKE/lane-livefix-mill-1"
echo 'engine=agy:gemini-4-carbon-medium exit=0' > "$FAKE/lane-livefix-barn-1"
echo 'engine=claude exit=0 seat=seq.taylor-token' > "$FAKE/lane-livefix-dock-1"
echo 'engine=claude exit=0 seat=caller-token' > "$FAKE/lane-livefix-cafe-1"
night 0; morning
lane_line shop "done by West Peek's Claude (lane=wp-claude seat=westpeek)"
lane_line mill "done by Codex (lane=codex)"
lane_line barn "done by Antigravity (lane=agy:gemini-4-carbon-medium)"
lane_line dock "done by your Claude (lane=claude seat=hers)"
lane_line cafe "lane=claude seat=not recorded"
lane_line inn "lane not recorded"
has "the worker's ai-run is told where the vaults are" "$FAKE/vault-log" "vaulthome=$W/home wprepo=$W/home/GitHub/west-peek-os"
has "the fenced worker cannot read West Peek's vault folder" "$FAKE/fence-read" "/.west-peek-os\")"
has "the fenced worker cannot read West Peek's other sign-in folder" "$FAKE/fence-read" "/.claude-westpeek\")"

# A worker's HOME is empty: her plan's use and the lane cooldowns are named to it, or ai-run cannot see them.
two; config '{"pacing_gap_seconds":0}'; usage 80
mkdir -p "$D/cool"; printf '%s\tweekly limit\n' "$(($(date +%s) + 600))" > "$D/cool/claude"
AI_RUN_CLAUDE_USAGE_FILE="$D/usage.json" AI_RUN_COOLDOWN_DIR="$D/cool" night 0
has "a repair worker is held to the 25% of her plan kept back" "$FAKE/reserve-log" "her plan 7-day use 80% (reserve 25%"
has "a repair worker skips a lane already rate limited" "$FAKE/cooled-log" "cooled: weekly limit"
two; config '{"pacing_gap_seconds":0}'; usage 80
AI_RUN_CLAUDE_RESERVE=10 AI_RUN_CLAUDE_USAGE_FILE="$D/usage.json" night 0
has "a reserve set for the night reaches the worker" "$FAKE/usage-log" "reserve=10"
check "and at 10% kept back, 80% used is not a stop" "[ ! -s \"$FAKE/reserve-log\" ]"
two; config '{"pacing_gap_seconds":0}'; mkdir -p "$HOME/.local/state"
usage 80; cp "$D/usage.json" "$HOME/.local/state/claude-rate-limits.json"
( unset AI_RUN_CLAUDE_USAGE_FILE; night 0 )
has "with nothing set, the worker is pointed at the usage file in her real home" "$FAKE/usage-log" "usage=$HOME/.local/state/claude-rate-limits.json cooldown=$HOME/.boss-os/lane-cooldown"
has "and reads it" "$FAKE/reserve-log" "her plan 7-day use 80%"
rm -f "$HOME/.local/state/claude-rate-limits.json"

# A repair still broken and one landed keep naming who did them.
fresh; repo shop; note livefix-shop-1 shop 1 "12 Dec"; echo 1 > "$FAKE/ci"; echo "unit tests: 2 failed" > "$FAKE/ci-detail"
echo 'engine=claude-wp exit=0 seat=westpeek' > "$FAKE/lane"
night; morning
check "the still-broken line says who did it" "grep -F -- 'shop, still broken' $D/morning | grep -qF -- 'seat=westpeek'"
fresh; repo shop; note livefix-shop-1 shop 1 "12 Dec"; echo 'engine=claude exit=0 seat=seq.taylor-token' > "$FAKE/lane"
night 0; echo MERGED > "$FAKE/state-901"; NOW=$NEXT night 0; morning
check "the landed line says who did it" "grep -F -- 'shop, landed' $D/morning | grep -qF -- 'seat=hers'"

# A partner repair runs on West Peek's plan by a token night-repair hands it.
fresh; westpeek; echo 'engine=claude exit=0 seat=caller-token' > "$FAKE/lane"
p="$(partner src/mail/reply.ts 'The reply never leaves the outbox.')"
night 0; state "$p" ready; morning
lane_line west-peek-os "done by West Peek's Claude (lane=claude seat=westpeek)"

# 31. A heavy slot: one for the whole line, held only while a worker runs.
STEP=com.seq.night-repair-step
one() { fresh; repo shop; note livefix-shop-1 shop 1 "12 Dec"; }
slots() { grep -c "^$1 " "$FAKE/mw-log"; }
one; night 0; workers 1
check "the worker runs holding the step slot" "grep -qx $STEP $FAKE/slot-livefix-shop-1"
check "and it is given back when the worker ends" "[ ! -e $FAKE/mw-state/heavy/$STEP ] && grep -q '^give $STEP ' $FAKE/mw-log"
check "it waits for a slot only while the worker would still end by 06:30" "grep -qE -- '^take $STEP [0-9]+ --wait (22800|22799|227[0-9][0-9])\$' $FAKE/mw-log"

one; mkdir -p "$FAKE/mw-state/heavy"; for j in a b; do echo "{\"pid\": $$, \"slots\": 1}" > "$FAKE/mw-state/heavy/com.seq.$j"; done; touch "$FAKE/slots-full"
night; check "no slot free: no worker ran" "[ ! -s $FAKE/worker-log ]"; has "no slot free: it says why" "$D/out" "HEAVY_STEP_NO_SLOT"
one; touch "$FAKE/step-waited"; night 0; has "a step that waited its turn is kept in the night log" "$D/out" "night-repair: HEAVY_STEP_STARTED"
one; touch "$FAKE/take-broken"; night; check "a slot not asked for: no worker ran" "[ ! -s $FAKE/worker-log ]"; has "a slot that could not be asked for: it says why" "$D/out" "HEAVY_STEP_UNREAD"

fresh; for r in a b c; do repo $r; note livefix-$r-1 $r 1 "12 Dec" "The $r site is down in a way of its own."; done
echo 3 > "$FAKE/barrier"; night 0; workers 3
check "three ran together" "[ ! -s $FAKE/alone ]"
check "under one slot: taken once, given once" '[ "$(slots take)" -eq 1 ] && [ "$(slots give)" -eq 1 ]'
check "and each worker saw it held" "[ \$(grep -lx $STEP $FAKE/slot-livefix-* | wc -l) -eq 3 ]"

fresh; westpeek; p="$(partner src/mail/reply.ts 'The reply never leaves the outbox.')"
NIGHT_REPAIR_NOW=2026-12-13T12:00 python3 "$NR" partner-now >"$D/out" 2>&1
check "partner-now holds a slot under its own name" "grep -qx $STEP-partner $FAKE/slot-$p && grep -q '^give $STEP-partner ' $FAKE/mw-log"

row() { python3 -c 'import json,sys;print(json.load(open(sys.argv[1])).get(sys.argv[2],{}).get(sys.argv[3],""))' "$NIGHT_REPAIR_DIR/tries.json" "$1" "$2"; }
on_branch() { git -C "$D/remote-$1.git" show "$2:$3" 2>/dev/null; }   # on_branch <repo> <branch> <file>, as it was pushed
third=2026-12-15T23:30

# 31. ONE WORKER TAKES AT MOST 3 NOTES: seven notes of one repo are three workers, one after another, three PRs.
fresh; westpeek
ps7=""; for i in 1 2 3 4 5 6 7; do ps7="$ps7 $(partner "src/part$i.ts" "Thing number $i never answers.")"; done
night 0; workers 3
for p in $ps7; do state "$p" ready; done
for f in "$FAKE"/prompt-*; do check "a worker holds at most 3 notes" "[ \$(grep -cE '^- partnerfix-[0-9a-f]+: /' $f) -le 3 ]"; done
check "never two workers on one repo at once" "[ \$(sort -n $FAKE/peaks | tail -1) -eq 1 ]"
check "three PRs" "[ \$(ls $FAKE/body-* | grep -c .) -eq 3 ]"
check "the log says how many notes a worker holds" "grep -qF '3 of at most 3 notes)' $D/out"

# 32. A CUT LOSES NOTHING: the edits are committed to the branch, and the next worker carries on.
fresh; repo shop; note livefix-shop-1 shop 1 "12 Dec"; mode cut; config '{"worker_minutes":0.05}'
night; state livefix-shop-1 cut; b="$(row livefix-shop-1 branch)"
check "the cut work is committed to the branch" "git -C $D/repos/shop show $b:half.txt | grep -qx half"
check "and nothing is left loose" "[ -z \"\$(git -C $D/repos/.wt-livefix-shop-1 status --porcelain)\" ]"
mode fixed; NOW=$NEXT night 0; state livefix-shop-1 ready
has "the next worker is told what is there" "$FAKE/prompt-livefix-shop-1" "AN EARLIER WORKER ON THIS BRANCH WAS CUT"
check "the PR holds the first worker's work" "on_branch shop $b half.txt | grep -qx half && on_branch shop $b app.txt | grep -q 'half done'"
has "and the PR says so" "$FAKE/body-901" "committed from a worker cut for time"

# 32b. The committed work outlives the worktree: the branch is not reset to main.
fresh; repo shop; note livefix-shop-1 shop 1 "12 Dec"; mode cut; config '{"worker_minutes":0.05}'
night; b="$(row livefix-shop-1 branch)"; git -C "$D/repos/shop" worktree remove --force "$D/repos/.wt-livefix-shop-1"
mode fixed; NOW=$NEXT night 0; state livefix-shop-1 ready
check "a removed worktree does not lose the committed work" "on_branch shop $b half.txt | grep -qx half"

# 33. A file the next worker removes is really removed from the PR.
fresh; repo shop; note livefix-shop-1 shop 1 "12 Dec"; mode cut; config '{"worker_minutes":0.05}'
night; b="$(row livefix-shop-1 branch)"
mode undo; echo '["app.txt","half.txt"]' > "$FAKE/paths"; NOW=$NEXT night 0; state livefix-shop-1 ready
check "the dropped file is not in the PR" "on_branch shop $b app.txt | grep -q finished && ! on_branch shop $b half.txt"

# 33b. A file the CUT worker removed stays removed, and the PR still goes out.
fresh; repo shop; note livefix-shop-1 shop 1 "12 Dec"; mode cutdel; config '{"worker_minutes":0.05}'
night; b="$(row livefix-shop-1 branch)"
mode asis; echo '["app.txt","half.txt"]' > "$FAKE/paths"; NOW=$NEXT night 0; state livefix-shop-1 ready
check "the cut worker's removal is in the PR" "on_branch shop $b half.txt | grep -qx half && ! on_branch shop $b app.txt"

# 34. Work that was already complete is published; loose edits found at the start are saved first.
fresh; repo shop; note livefix-shop-1 shop 1 "12 Dec"; mode cut; config '{"worker_minutes":0.05}'
night; b="$(row livefix-shop-1 branch)"; echo late > "$D/repos/.wt-livefix-shop-1/late.txt"
mode asis; echo '[]' > "$FAKE/paths"; NOW=$NEXT night 0; state livefix-shop-1 ready
check "the finished work is pushed" "on_branch shop $b half.txt | grep -qx half"
check "and so is what was lying loose" "on_branch shop $b late.txt | grep -qx late"

# 35. One note alone, cut twice, is the only "cannot: ran out of time", and it stays.
fresh; repo shop; note livefix-shop-1 shop 1 "12 Dec"; mode cut; config '{"worker_minutes":0.05}'
night; NOW=$NEXT night; state livefix-shop-1 cannot; NOW=$third night; workers 2

# 36. A cut shared by several notes counts against none of them; then each goes alone, on its own branch.
fresh; westpeek; config '{"worker_minutes":0.05}'; mode cut
a="$(partner src/a.ts 'The first thing never answers.')"; b2="$(partner src/b.ts 'The second thing never answers.')"; c="$(partner src/c.ts 'The third thing never answers.')"
night; for p in $a $b2 $c; do state "$p" cut; done
NOW=$NEXT night; for p in $a $b2 $c; do state "$p" cut; done
mode fixed; config '{}'; : > "$FAKE/worker-log"; NOW=$third night 0; workers 3
for p in $a $b2 $c; do state "$p" ready; done
check "three branches of their own" "[ \$(printf '%s\n' $(row $a branch) $(row $b2 branch) $(row $c branch) | sort -u | grep -c .) -eq 3 ]"

# 37. A "ran out of time" verdict written when a worker could hold any number of notes is tried once more.
fresh; repo shop; note livefix-shop-1 shop 1 "12 Dec"; mode cannot; night 0; state livefix-shop-1 cannot
python3 -c 'import json,sys
t=json.load(open(sys.argv[1])); t["livefix-shop-1"]["why"]="the worker ran out of time, 2 times"; json.dump(t,open(sys.argv[1],"w"))' "$NIGHT_REPAIR_DIR/tries.json"
mode fixed; NOW=$NEXT night 0; workers 2; state livefix-shop-1 ready

# 38. Loose work that holds what the runner would never send is not committed: held, kept, no PR.
fresh; repo shop; note livefix-shop-1 shop 1 "12 Dec"; mode cutleak; config '{"worker_minutes":0.05}'
night; state livefix-shop-1 held
check "nothing was committed" "! git -C $D/repos/shop log --all --format=%s | grep -q 'WIP (worker cut)'"
check "and no PR was opened" "! ls $FAKE/body-*"

# 39. A worker that only moved its branch up to main (1 Jan 2027: a finished repair sat unpublished) is published; one
# that also committed on its own is still held.
fresh; repo shop; note livefix-shop-1 shop 1 "12 Dec"; mode tomain; night 0; state livefix-shop-1 ready
b="$(row livefix-shop-1 branch)"
check "the repair is pushed, on top of the new main" "on_branch shop $b app.txt | grep -q repaired && on_branch shop $b landed.txt | grep -qx new"
fresh; repo shop; note livefix-shop-1 shop 1 "12 Dec"; mode tomain-own; night; state livefix-shop-1 held
check "and its own commit opened no PR" "! ls $FAKE/body-*"

# 40. ai-run refused to start: the run stops with ai-run's own words, and the note is not blamed as cut.
for m in refused refused-err; do
  fresh; repo shop; note livefix-shop-1 shop 1 "12 Dec"; mode $m; night
  check "$m: the reason is said" "grep -rqE 'NO_CWD|AI_RUN_SEAT must be' $D/out"
  check "$m: the note is not called cut or cannot" "! grep -qE '\"state\": \"(cut|cannot)\"' $NIGHT_REPAIR_DIR/tries.json"
done

D="$W/end"; mkdir -p "$D"
check "no fake worker ran outside its case's checkouts" "[ ! -s $W/escapes ]"
check "nothing was written where the test stood" "[ -z \"\$(ls -A $W/cwd)\" ]"
check "the start folder and the checkout under test did not change" "[ \"\$(outside)\" = \"\$BEFORE\" ]"

echo "OUTPUT test-night-repair: $P passed, $F failed"
[ "$F" -eq 0 ] && [ "$P" -ge 60 ]

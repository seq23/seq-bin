#!/bin/bash
export QUALITY_GATES_FROM=9999 # the asked-for and buyer-read checks have their own tests (quality-gates.mjs --self-test, test-quality-gates.sh)
# land-after, driven for real (a real detached worker, a fake gh, a fake lander, a stub Open Loops intake that
# must see ZERO posts: a land's result goes on its task sheet, never on her Open Loops list, 22 Nov 2026)
# against a fake HOME. Each case is a way it breaks (22 Nov 2026 brief, "how it breaks"):
#   abuse/mistake  no PASS line, a builder-signed PASS, the same PR twice, a slug with / or .. -> refused, nothing started
#   data loss      only its own sheet is touched; cleanup touches only done/ and logs/ past 14 days; a sheet
#                  deleted mid-land is recreated with the result; secrets never reach the log
#   outage         gh rate-limited, land "could not verify", the merge unreadable after land -> FAIL unknown, never
#                  PASS; any FAIL (red, rate limit, network, auth, dead worker) -> line 1 FAIL and zero posts;
#                  a killed worker -> --status says stale, never running
#   rule 0         land exits 0 having merged nothing -> FAIL LAND_MERGED_NOTHING
#   detached       the worker finishes after the starting shell AND its whole process group are gone
#   22 Nov review  F1 another job's sheet, or a sheet another land holds -> refused, untouched; F2 a GitHub hiccup or
#                  a spent allowance inside the wait is waited out, never "FAIL unknown"; N1 a worker that never
#                  starts -> refused, sheet restored; N3 more token shapes masked, --then never on a command line;
#                  N4 --sweep files a dead worker's land; N6 logs an open sheet names are kept; N7 a failed sheet
#                  write drops both locks; N8 a PASS comment counts only from the owner account
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
LA="${LAND_AFTER_UNDER_TEST:-$HERE/../land-after}"
[ -x "$LA" ] || { echo "FAIL: no land-after at $LA"; exit 1; }
W="$(mktemp -d)"; STUB=""
trap '[ -n "$STUB" ] && kill "$STUB" 2>/dev/null; rm -rf "$W"' EXIT
export HOME="$W/home"; mkdir -p "$HOME"
T="$HOME/Work/tasks"; FAKE="$W/fake"; BIN="$W/bin"; mkdir -p "$FAKE" "$BIN"
export FAKE_DIR="$FAKE" PATH="$BIN:$PATH" LAND_AFTER_LAND="$W/fake-land" LAND_AFTER_POLL_SECS=0 LAND_AFTER_RETRY_SECS=0 LAND_AFTER_READ_PATIENCE_SECS=3 LAND_RETRY_SECS=0
# The Open Loops sync (28 Nov 2026) is a stand-in: no run here reaches the live list.
export LAND_AFTER_LOOPS_SYNC="$W/fake-sync"
printf '#!/bin/bash\nprintf "%%s\\n" "$1" >> "%s/sync-calls"\n[ -z "${SYNC_DOWN:-}" ] || { echo "NAMED STOP [OPEN_LOOPS_UNREACHABLE] down"; exit 75; }\necho "OPEN_LOOPS SYNC 1 due, 1 made, 0 had a row"\n' "$W" > "$W/fake-sync"; chmod +x "$W/fake-sync"
export BOSS_OPEN_LOOPS_TOKEN=olt_testtoken123 GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
pass=0; failn=0
check() { local d="$1"; shift; if "$@"; then pass=$((pass + 1)); echo "  ok  $d"; else failn=$((failn + 1)); echo "  FAIL $d"; [ -z "${LA_TEST_SHOW:-}" ] || sed 's/^/    | /' "$W/out" 2>/dev/null | cut -c1-600; fi; }

# --- a stub Open Loops intake: the real poster (open-loops.mjs) would post here; nothing may ---
cat > "$W/stub.mjs" <<'JS'
import http from "node:http"; import fs from "node:fs";
const dir = process.argv[2];
http.createServer((req, res) => { let b = ""; req.on("data", (d) => (b += d)); req.on("end", () => {
  fs.appendFileSync(`${dir}/posts.jsonl`, JSON.stringify(JSON.parse(b)) + "\n");
  res.writeHead(200, { "content-type": "application/json" }); res.end(JSON.stringify({ ok: true, data: { action: "opened" } }));
}); }).listen(0, "127.0.0.1", function () { fs.writeFileSync(`${dir}/port`, String(this.address().port)); });
JS
mkdir -p "$W/api"; node "$W/stub.mjs" "$W/api" & STUB=$!
for _ in $(seq 1 50); do [ -s "$W/api/port" ] && break; sleep 0.1; done
OPEN_LOOPS_URL="http://127.0.0.1:$(cat "$W/api/port")/intake"; export OPEN_LOOPS_URL

# --- fakes ---
cat > "$BIN/gh" <<'SH'
#!/bin/bash
F="$FAKE_DIR"; echo "$*" >> "$F/gh-log"
[ -z "${LA_GH_DELAY:-}" ] || sleep "$LA_GH_DELAY"   # a machine under load: every GitHub read is slow (F2, 10 Dec 2026)
now() { cat "${LAND_AFTER_CLOCK_FILE:-/nonexistent}" 2>/dev/null || date +%s; }   # land-after's clock when a case gives it one
[ "$1 $2" = "pr checks" ] && echo "${GH_SHARE_UNTIL:-none}" > "$F/checks-until"   # the deadline ~/bin/gh is given
mode() { cat "$F/$1" 2>/dev/null; }
case "$1 $2" in
  "api repos/{owner}/{repo}/commits/"*) # when the PR's commit reached GitHub (its earliest check suite): $F/suite-at
    jq -rn --arg t "$(cat "$F/suite-at" 2>/dev/null || echo 2026-11-22T12:05:00Z)" '$t | fromdateiso8601'; exit 0 ;;   # jq: CI is Linux, BSD date -j is not there
  "api rate_limit") # the allowance GitHub reports: spent with a reset at $F/reset-at while rate limited
    if [ -f "$F/reset-at" ]; then jq -n --argjson r "$(cat "$F/reset-at")" '{resources: {core: {remaining: 0, reset: $r}, graphql: {remaining: 5000, reset: $r}}}' | jq -r "${4:-.}"
    else echo 0 | jq -r '.'; fi; exit 0 ;;
  "pr view")
    [ "$(mode view-mode)" = ratelimit-until ] && [ "$(now)" -lt "$(cat "$F/reset-at")" ] \
      && { echo "GraphQL: API rate limit exceeded for user ID 1." >&2; exit 1; }
    { [ "$(mode view-mode)" = down ] || { [ "$(mode view-mode)" = down-after-land ] && [ -f "$F/land-ran" ]; }; } \
      && { echo "error connecting to api.github.com: dial tcp: i/o timeout" >&2; exit 1; }
    st=OPEN; mc=null; [ -f "$F/merged" ] && { st=MERGED; mc='{"oid":"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"}'; }
    cm="$(cat "$F/comments" 2>/dev/null || echo '[]')"
    lb="$(cat "$F/labels" 2>/dev/null || echo null)"   # labels: absent = not in GitHub's answer (unread)
    # url: the repo the PR is in (default seq23/seq-bin, on the shipped live-repos.json); a Review class: none line
    # is in every body unless no-class.
    body="$(mode body)"; [ -f "$F/no-class" ] || body="$body"$'\n\n''Review class: none — a fixture change in no risk class'
    # ...and so are the other lines land asks of a code change (land-after runs the real `land --check` first), each
    # unless its no-<line> file is there: forms, outcome, mutation proof, not built.
    [ -f "$F/no-forms" ] || body="$body"$'\n''Forms: none — a fixture change touching no form'
    [ -f "$F/no-proof" ] || body="$body"$'\n\n## Mutation proof\n- undid the fixture change and the fixture test went red'
    [ -f "$F/no-notbuilt" ] || body="$body"$'\n\n## Not built\nNothing cut.'
    [ -f "$F/no-selfreview" ] || body="$body"$'\n\n## Self-review\n- the fixture answers: `bash tests/x.sh` → 1 passed'
    fl="$(cat "$F/files" 2>/dev/null || echo '[{"path": "worker/x.ts"}]')"   # the changed files: $F/files, default one code file
    # the Outcome a real PR of these files sends: none only for an all-tests or docs diff, else a real check
    [ -f "$F/no-outcome" ] || body="$body"$'\n'"$(jq -r 'if length > 0 and all(.[]; .path | test("(^|/)(tests?|__tests__|e2e|fixtures)/|\\.(test|spec)\\.")) then "Outcome: none — test-only: a fixture change to tests alone" elif length > 0 and all(.[]; .path | test("(^|/)(tests?|__tests__|e2e|fixtures)/|\\.(test|spec)\\.|(^|/)(README|CHANGELOG)[^/]*$|(^|/)docs/")) then "Outcome: none — docs-only: a fixture change to docs alone" else "Outcome: the fixture answers — check: grep -c ok ~/Work/tasks/x.log — expect: >= 1 — by: same day" end' <<<"$fl")"
    jq -n --arg head "$HEADSHA" --arg body "$body" --arg st "$st" --argjson mc "$mc" --arg n "$3" --argjson cm "$cm" --argjson lb "$lb" --argjson fl "$fl" \
      --arg url "$(cat "$F/url" 2>/dev/null || echo "https://github.com/seq23/seq-bin/pull/$3")" \
      '{state: $st, body: $body, comments: $cm, headRefOid: $head, headRefName: "feat", title: "A change",
        url: $url, author: {login: "builder-bot"}, commits: [], mergeCommit: $mc, files: $fl,
        baseRefName: "main", changedFiles: ($fl | length), additions: 1, deletions: 0}
       + (if $lb == null then {} else {labels: $lb} end)' ;;
  "api --paginate") # every label ever added (gh's --jq answer over the issue events): $F/label-events, default none; down = no answer
    [ "$(mode label-events)" = down ] && { echo "error connecting to api.github.com: dial tcp: i/o timeout" >&2; exit 1; }
    cat "$F/label-events" 2>/dev/null || echo '[]'; exit 0 ;;
  "pr checks")
    case "$(mode checks-mode)" in
      ratelimit) echo "HTTP 403: API rate limit exceeded for user" >&2; exit 1 ;;
      ratelimit-until) # spent until the epoch in reset-at, then answers
        [ "$(now)" -ge "$(cat "$F/reset-at")" ] || { echo "HTTP 403: API rate limit exceeded for user" >&2; exit 1; }
        echo '[{"name":"ci","bucket":"pass"}]' ;;
      flaky) # two short network failures, then answers
        n=$(grep -c '^pr checks' "$F/gh-log"); [ "$n" -gt 2 ] || { echo "error connecting to api.github.com: dial tcp: i/o timeout" >&2; exit 1; }
        echo '[{"name":"ci","bucket":"pass"}]' ;;
      red) echo '[{"name":"ci","bucket":"fail"}]'; exit 1 ;;
      gate) # the iPhone test's own rows (a red one and a queued one) beside green CI
        echo '[{"name":"ci","bucket":"pass","workflow":"CI"},{"name":"gate / merge","bucket":"fail","workflow":"Device gate (Simulator)"},{"name":"gate / run a","bucket":"pending","workflow":"Device gate (Simulator)"}]'; exit 1 ;;
      gate-red-ci) echo '[{"name":"ci","bucket":"fail","workflow":"CI"},{"name":"gate / merge","bucket":"pass","workflow":"Device gate (Simulator)"}]'; exit 1 ;;
      pending-once) if [ -f "$F/checked" ]; then echo '[{"name":"ci","bucket":"pass"}]'; else : > "$F/checked"; echo '[{"name":"ci","bucket":"pending"}]'; exit 8; fi ;;
      *) echo '[{"name":"ci","bucket":"pass"}]' ;;
    esac ;;
  *) echo "fake gh: unexpected $*" >&2; exit 1 ;;
esac
SH
cat > "$W/fake-land" <<'SH'
#!/bin/bash
F="$FAKE_DIR"; : > "$F/land-ran"; echo "land $* pwd=$PWD" >> "$F/land-log"
case "$(cat "$F/land-mode" 2>/dev/null || echo ok)" in
  ok) sleep "${FAKE_LAND_SECS:-0}"; echo "1/5  verifying PR #$1 myself"; : > "$F/merged"; echo "LANDED"; exit 0 ;;
  mac) w="$(head -1 "$F/mac")"; [ "$(grep -c . "$F/mac")" -le 1 ] || { sed 1d "$F/mac" > "$F/mac.next" && mv "$F/mac.next" "$F/mac"; }
       echo "${DEVICE_GATE_WAIT_SECS:-unset}" >> "$F/land-caps"; head -1 "$HOME/Work/tasks/${LAND_TASK:-none}.md" >> "$F/sheet-at-call"
       case "$w" in
         inline) printf '\033[33mNAMED STOP [DEVICE_GATE_IN_LINE] still in line for a Mac: the iPhone test is waiting for one\033[0m\n'; exit 69 ;;
         running) printf '\033[33mNAMED STOP [DEVICE_GATE_PENDING] the iPhone test is still running\033[0m\n'; exit 69 ;;
         quiet) printf '\033[31mSTOPPED: could not verify (network) — TLS handshake timeout. Nothing was merged by this step\033[0m\n'; exit 75 ;;
         quiet-merged) : > "$F/merged"; printf '\033[31mSTOPPED: could not verify (network) — the deploy run could not be read\033[0m\n'; exit 75 ;;
         red) printf '\033[31mSTOPPED: NAMED STOP [DEVICE_GATE_RED] the iPhone test failed\033[0m\n'; exit 1 ;;
         green) : > "$F/merged"; echo "LANDED"; exit 0 ;;
       esac ;;
  nomerge) echo "1/5  verifying"; exit 0 ;;
  outcome) echo "task=${LAND_TASK:-}" > "$F/land-task"; printf '\n--- NOT BUILT (PR #%s, word for word) ---\n- the job-target lever (G1)\n- G19, the sales reader\n--- END NOT BUILT ---\n' "$1"
           echo "     OUTCOME-CHECK DUE t/fixture#$1 bbb — task:${LAND_TASK:-} by:2026-11-25 expect:>=3 — outcome: x — check: y"; echo "     OUTCOME: check due 2026-11-25 — Noelle acts on her decisions"; : > "$F/merged"; exit 0 ;;
  nextcut) printf '\n--- NOT BUILT (PR #%s, word for word) ---\n- the second round — next: phased round2\n- the lever — owner: her ruling\n--- END NOT BUILT ---\n' "$1"; : > "$F/merged"; exit 0 ;;
  unreadcut) printf '\n--- NOT BUILT (PR #%s, word for word) ---\n- the second round\n--- END NOT BUILT ---\n' "$1"; : > "$F/merged"; exit 0 ;;
  remerged) echo "1/5  PR #$1 is already MERGED as abc1234 — verifying main and the deploy for it, nothing to merge"; : > "$F/merged"; exit 0 ;;
  nonecut) printf '\n--- NOT BUILT (PR #%s, word for word) ---\nNothing cut.\n--- END NOT BUILT ---\n' "$1"; : > "$F/merged"; exit 0 ;;
  red) echo "4/5  e2e"; printf '\033[31mSTOPPED: NAMED STOP [E2E_RED_AFTER_LARGE_CHANGE] e2e run 9 ended failure\033[0m\n'; exit 1 ;;
  unverified) printf '\033[31mSTOPPED: could not verify (network) — TLS handshake timeout. Nothing was merged by this step\033[0m\n'; exit 75 ;;
  ratelimited) printf '\033[31mSTOPPED: could not verify (rate limit) — HTTP 403: API rate limit exceeded. Nothing was merged by this step\033[0m\n'; exit 75 ;;
  deployfail) printf '\033[31mSTOPPED: the deploy from abc1234 failed: npm ci in the deploy worktree at abc1234 exited 1: %s. #%s IS MERGED and main is green (a 7403 is a missing CLOUDFLARE_ACCOUNT_ID, not permissions).\033[0m\n' "$(cat "$F/why")" "$1"; : > "$F/merged"; exit 1 ;;
  authfail) printf '\033[31mSTOPPED: could not verify (auth) — HTTP 401: Requires authentication. Nothing was merged by this step\033[0m\n'; exit 75 ;;
  secret) echo "token ghp_ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 Authorization: Bearer sk-abcdefghijklmnopqrstuvwxyz123456 CLOUDFLARE_API_TOKEN=cfsecretvalue123"
          echo "npm npm_AbCdEfGhIjKlMnOpQrStUvWxYz0123456789 google AIzaSyA1b2C3d4E5f6G7h8I9j0KlMnOpQrStUvW jwt eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.dozjgNryP4J3jVmNHl0w5N_XgL0n3I9PlFUP0THsR8U"
          echo "cf Zk3pQ9vX2mL7nR4tY8wB1cD6fG0hJ5kM3sA9qE2u commit 0123456789abcdef0123456789abcdef01234567"
          : > "$F/merged"; exit 0 ;;
esac
SH
chmod +x "$BIN/gh" "$W/fake-land"
# The checkout: its origin is a real local repo at a path that reads as github.com/t/fixture, so land-after's
# fresh_pass reads real commits: main, then the PR's one commit on top (HEADSHA, the head the fake gh reports).
git init -q --bare -b main "$W/github.com/t/fixture.git"
git init -q -b main "$W/repo" && git -C "$W/repo" remote add origin "$W/github.com/t/fixture.git" && echo fixture > "$W/repo/README.md" && git -C "$W/repo" add README.md && git -C "$W/repo" commit -q -m init
git -C "$W/repo" push -q origin main && git -C "$W/repo" fetch -q origin
GIT_COMMITTER_DATE="2026-11-22T12:00:00Z" git -C "$W/repo" commit -q --allow-empty -m "the PR's work"
HEADSHA="$(git -C "$W/repo" rev-parse HEAD)"; export HEADSHA; git -C "$W/repo" reset -q --hard origin/main
# land reads 7-40 hex characters with at least one a-f as a commit: an all-digit prefix is lengthened, never a flake.
eval "$(grep '^sha_name() ' "$(dirname "$LA")/land")"   # land's own helper, never a copy
GOOD="Ship-ready: PASS — reviewer session_rev123 looked at the self-test output and a detached land at $(sha_name "$HEADSHA"); Engineering: PASS"
reset() { rm -f "$FAKE"/*; : > "$W/api/posts.jsonl"; printf '%s' "${1-$GOOD}" > "$FAKE/body"; }
# Every land carries the expert, buyer and lawyer reads (her words 11 Dec 2026; checked by pov-gates.mjs).
export READS_OK='expert: the fixture lands as land would land it | buyer: nobody buys a fixture, she reads the sheet | lawyer: n/a — test fixture with no terms'
la() { (cd "$W/repo" && "$LA" "$@" --reads="$READS_OK") > "$W/out" 2>&1; RC=$?; }
lockgone() { local _; for _ in $(seq 1 600); do [ -z "$(find "$T/locks" -name '*.lock' 2>/dev/null)" ] && return 0; sleep 0.2; done; return 1; }
has() { grep -qF -- "$1" "$W/out"; }
line1() { head -1 "$1" 2>/dev/null; }
no_posts() { [ ! -s "$W/api/posts.jsonl" ]; }

echo "=== abuse and mistakes: refused, nothing started ==="
reset "Fixes it."
la 7 --task nopass
check "no PASS line: refused (rc 4: needs a reviewer)" [ "$RC" -eq 4 ]
check "…with the line to add" has "Ship-ready: PASS"
check "…land never ran, no sheet, no log, no lock" eval '[ ! -f "$FAKE/land-ran" ] && [ ! -e "$T/nopass.md" ] && [ -z "$(find "$T" -type f 2>/dev/null)" ]'
reset "Ship-ready: PASS — reviewer looked at it"
la 7 --task noeng
check "a PASS line without '; Engineering: PASS': refused, nothing started" eval '[ "$RC" -eq 4 ] && [ ! -f "$FAKE/land-ran" ] && [ ! -e "$T/noeng.md" ]'
reset "Ship-ready: PASS — builder-bot looked at it; Engineering: PASS"
la 7 --task selfsigned
check "a PASS signed by the PR's builder: refused, nothing started" eval '[ "$RC" -eq 4 ] && has "signed by the builder (builder-bot)" && [ ! -f "$FAKE/land-ran" ]'
reset
for bad in "../escape" "a/b" "x..y" ".hidden"; do
  la 7 --task "$bad"
  check "slug '$bad': refused, nothing written" eval '[ "$RC" -eq 1 ] && [ ! -f "$FAKE/land-ran" ] && [ -z "$(find "$W/home" -name "*.md" 2>/dev/null)" ]'
done
reset; echo down > "$FAKE/view-mode"
la 7 --task ghdown
check "the PR unreadable at the start: exit 75 'could not verify', nothing started" eval '[ "$RC" -eq 75 ] && has "could not verify" && [ ! -e "$T/ghdown.md" ] && [ ! -f "$FAKE/land-ran" ]'

echo "=== Fast PRs (her ruling 23 Nov 2026): the PASS is asked for only of a review-class PR ==="
reset "Fixes it."; echo '[{"name":"review-required"}]' > "$FAKE/labels"
la 7 --task fastreview
check "safety: review-required label and no PASS line: refused, nothing started" eval '[ "$RC" -eq 4 ] && has "Ship-ready: PASS" && [ ! -f "$FAKE/land-ran" ] && [ ! -e "$T/fastreview.md" ]'
echo "=== protected PRs (#175): a .github/ change starts only on a separate reviewer's comment for its head ==="
reset "$GOOD"$'\n''Owner override: "ship it all now" (25 Nov 2026 13:07 CT)'; echo '[]' > "$FAKE/labels"; echo '[{"path": ".github/CODEOWNERS"}]' > "$FAKE/files"
la 7 --task protbody
check "abuse: a .github/ change whose body carries a PASS and an Owner override: refused rc 4 REVIEW_REQUIRED, nothing started" eval '[ "$RC" -eq 4 ] && has "[REVIEW_REQUIRED]" && [ ! -f "$FAKE/land-ran" ] && [ ! -e "$T/protbody.md" ]'
reset 'Owner override: "ship it all now" (25 Nov 2026 13:07 CT)'; echo '[]' > "$FAKE/labels"; echo '[{"path": ".github/CODEOWNERS"}]' > "$FAKE/files"
jq -n --arg c "$GOOD" '[{authorAssociation: "OWNER", body: $c}]' > "$FAKE/comments"
la 7 --task protcomment
check "…with a separate reviewer's owner comment naming its head: started (rc 0)" eval '[ "$RC" -eq 0 ] && lockgone'
reset "Fixes it."; echo '[]' > "$FAKE/labels"
la 7 --task fastplain
check "happy path: no review class, no PASS line: started at once (rc 0)" [ "$RC" -eq 0 ]
check "…and lands: PASS on line 1, in done/" eval 'lockgone && line1 "$T/done/fastplain.md" | grep -q "^STATUS: PASS t/fixture#7 "'

# 23 Nov 2026: lands lost because the worker ran inside an agent's worktree that was removed right after.
reset "Fixes it."; echo '[]' > "$FAKE/labels"
git -C "$W/repo" worktree add -q "$W/wt-agent" -b agent-branch 2>/dev/null
(cd "$W/wt-agent" && "$LA" 7 --task fromwt --reads="$READS_OK") > "$W/out" 2>&1; RC=$?
git -C "$W/repo" worktree remove --force "$W/wt-agent"
check "started from a linked worktree that is removed at once: the worker runs in the main checkout and lands" \
  eval '[ "$RC" -eq 0 ] && lockgone && line1 "$T/done/fromwt.md" | grep -q "^STATUS: PASS t/fixture#7 " && grep -qE "in (/private)?$W/repo [(]sheet" "$T"/logs/fromwt-7.log'

reset "Fixes it."; echo '[]' > "$FAKE/labels"; : > "$FAKE/no-class"
la 7 --task noclass
check "her list (27 Nov 2026): no Review class line, a diff on no class path, a repo with no data store: read as none from the paths, started at once (rc 0)" eval '[ "$RC" -eq 0 ] && lockgone && [ -f "$FAKE/land-ran" ]'
reset "Fixes it."; echo '[]' > "$FAKE/labels"; : > "$FAKE/no-class"; echo '[{"path": "src/billing/charge.ts"}]' > "$FAKE/files"
la 7 --task noclasspay
check "safety: no Review class line on a payments path: never read as none; refused (rc 1) with the line to add, nothing started" eval '[ "$RC" -eq 1 ] && has "[REVIEW_CLASS_UNDECLARED]" && has "money (src/billing/charge.ts)" && has "add: Review class: none — <why this is in no review class, 3+ words>" && [ ! -f "$FAKE/land-ran" ] && [ ! -e "$T/noclasspay.md" ]'
for cls in money private-data delete store launch outreach children; do
  reset $'Fixes it.\nReview class: '"$cls"' — the fixture says so'; echo '[]' > "$FAKE/labels"; : > "$FAKE/no-class"
  la 7 --task "cls-$cls"
  check "safety: 'Review class: $cls' and no PASS: refused (rc 4: needs a reviewer), nothing started" eval '[ "$RC" -eq 4 ] && has "it says Review class: $cls" && has "add: Ship-ready: PASS — " && [ ! -f "$FAKE/land-ran" ] && [ ! -e "$T/cls-$cls.md" ]'
done
reset "Fixes it."; echo '[]' > "$FAKE/labels"; : > "$FAKE/no-outcome"; : > "$FAKE/no-notbuilt"; : > "$FAKE/no-proof"
la 7 --task threelines
check "a PR missing Outcome, Mutation proof and Not built: STARTED at once (rc 0), the three lines are only warnings, land ran (22 Dec 2026: paperwork never stops a land)" eval '[ "$RC" -eq 0 ] && ! has "NAMED STOP" && ! has "thing(s) to fix" && lockgone && [ -f "$FAKE/land-ran" ]'
check "…and land --check wrote nothing to GitHub: no merge, comment, label or edit call" eval '! grep -qE "^pr (merge|comment|edit|close|review)|^issue |^label |-X (POST|PUT|PATCH|DELETE)|--method" "$FAKE/gh-log"'
reset $'Fixes it.\nReview class: none — log wording only'; echo '[]' > "$FAKE/labels"; : > "$FAKE/no-class"
la 7 --task noneclass
check "happy path: 'Review class: none — log wording only', no PASS: started at once (rc 0)" eval '[ "$RC" -eq 0 ] && lockgone'
reset "Fixes it."; echo '[]' > "$FAKE/labels"; echo '["review-required"]' > "$FAKE/label-events"
la 7 --task wasLabeled
check "abuse: review-required added then taken off, no PASS: refused, nothing started" eval '[ "$RC" -eq 4 ] && [ ! -f "$FAKE/land-ran" ] && [ ! -e "$T/wasLabeled.md" ]'
reset "Fixes it."; echo '[]' > "$FAKE/labels"; echo down > "$FAKE/label-events"
la 7 --task evdown
check "outage: the label history unread: exit 75 'could not verify', nothing started" eval '[ "$RC" -eq 75 ] && has "label history" && [ ! -f "$FAKE/land-ran" ] && [ ! -e "$T/evdown.md" ]'
reset "Fixes it."; echo '[]' > "$FAKE/labels"; echo "https://github.com/t/fixture/pull/7" > "$FAKE/url"
la 7 --task unlisted
check "her list (27 Nov 2026): a repo not on live-repos.json is no class by that alone; 'Review class: none', no PASS: started at once (rc 0)" eval '[ "$RC" -eq 0 ] && lockgone && [ -f "$FAKE/land-ran" ]'
reset $'Fixes it.\nReview class: launch — the first public site'; echo '[]' > "$FAKE/labels"; : > "$FAKE/no-class"; echo "https://github.com/t/fixture/pull/7" > "$FAKE/url"
la 7 --task unlistedlaunch
check "…its ONE launch review still stands: 'Review class: launch' with no PASS is refused (rc 4), nothing started" eval '[ "$RC" -eq 4 ] && has "it says Review class: launch" && [ ! -f "$FAKE/land-ran" ] && [ ! -e "$T/unlistedlaunch.md" ]'
reset "Fixes it."; echo '[]' > "$FAKE/labels"; echo '[{"path": "live-repos.json"}]' > "$FAKE/files"
la 7 --task listchange
check "abuse: a PR that changes live-repos.json, saying 'Review class: none', no PASS: refused (rc 4), nothing started" eval '[ "$RC" -eq 4 ] && has "it changes live-repos.json" && [ ! -f "$FAKE/land-ran" ] && [ ! -e "$T/listchange.md" ]'

echo "=== green, detached: survives the starting shell and its whole process group; only its own sheet is touched ==="
reset; mkdir -p "$T"
printf 'STATUS: review #7 aaa 2026-11-22\nGoal: g\nDone:\n- built (abc123)\n' > "$T/job1.md"
printf 'STATUS: building\nGoal: someone else\n' > "$T/other.md"
# shellcheck disable=SC2034 # read inside an eval below
OTHER_SUM="$(cksum < "$T/other.md")"
echo pending-once > "$FAKE/checks-mode"
# The "agent": its own process group, which is killed outright the moment land-after has printed its line.
perl -MPOSIX=setsid -e 'setsid(); exec @ARGV' -- bash -c "cd '$W/repo' && FAKE_LAND_SECS=2 '$LA' 7 --reads=\"\$READS_OK\" --task job1 --then 'echo one >> $W/thens' --then 'echo two >> $W/thens' > '$W/out' 2>&1; echo \$? > '$W/rc'; sleep 30" &
AGENT=$!
for _ in $(seq 1 100); do [ -s "$W/rc" ] && break; sleep 0.1; done
kill -KILL -- "-$AGENT" 2>/dev/null; wait "$AGENT" 2>/dev/null
check "starter exited 0 at once with one line naming pid and log" eval '[ "$(cat "$W/rc")" = 0 ] && [ "$(grep -c . "$W/out")" -eq 1 ] && has "pid " && has "logs/job1-7.log"'
check "…the sheet said landing while land ran" eval 'line1 "$T/job1.md" | grep -q "^STATUS: landing t/fixture#7 ${HEADSHA:0:7}" || [ -f "$T/done/job1.md" ]'
check "…the worker finished after its starter's process group was killed" lockgone
check "…PASS with the merge sha on line 1, moved to done/" eval 'line1 "$T/done/job1.md" | grep -q "^STATUS: PASS t/fixture#7 bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb " && [ ! -e "$T/job1.md" ]'
check "…the rest of the sheet kept" grep -q 'built (abc123)' "$T/done/job1.md"
check "…its checks reads gave ~/bin/gh the read's own deadline, so the wrapper never sleeps past it" eval '[[ "$(cat "$FAKE/checks-until")" =~ ^[0-9]{10}$ ]]'
check "…both --then ran, in order" eval '[ "$(cat "$W/thens" 2>/dev/null | paste -sd, -)" = "one,two" ]'
check "…pending checks were waited for before land" eval '[ "$(grep -c "^pr checks" "$FAKE/gh-log")" -ge 2 ]'
check "…land ran in the repo's checkout" grep -q "pwd=$(cd "$W/repo" && pwd -P)" "$FAKE/land-log"
check "…the log ends with the OUTPUT line" grep -q '^OUTPUT land-after t/fixture#7 PASS bbbbbbb' "$T/logs/job1-7.log"
check "…and land was handed the reads (--reads, item 9)" grep -q -- '--reads=expert: the fixture lands as land would land it' "$FAKE/land-log"
check "…another agent's sheet is byte for byte the same" eval '[ "$(cksum < "$T/other.md")" = "$OTHER_SUM" ]'
check "…nothing posted to Open Loops on a green land" no_posts
rm -f "$T/other.md"

echo "=== the same PR twice: the second is refused by the lock ==="
reset
FAKE_LAND_SECS=3 la 8 --task first
check "first start: rc 0" [ "$RC" -eq 0 ]
la 8 --task second
check "second start on the same PR: refused" eval '[ "$RC" -eq 1 ] && has "already being landed"'
check "…and it wrote no sheet of its own" eval '[ ! -e "$T/second.md" ] && [ ! -e "$T/logs/second-8.log" ]'
lockgone; check "…the first still ends PASS" eval 'line1 "$T/done/first.md" | grep -q "^STATUS: PASS"'

echo "=== --holds and --dry-run (pr-watch, 23 Nov 2026): a held PR is seen, a dry run starts nothing ==="
reset
FAKE_LAND_SECS=3 la 11 --task holder
check "a land started on #11: rc 0" [ "$RC" -eq 0 ]
"$LA" --holds t/fixture 11 > "$W/holds" 2>&1; hrc=$?
check "--holds: rc 0 while a live land holds the PR, with its pid" eval '[ "$hrc" -eq 0 ] && grep -qE "^[0-9]+$" "$W/holds"'
la 11 --dry-run
check "--dry-run on a held PR: refused, already being landed" eval '[ "$RC" -eq 1 ] && has "already being landed"'
lockgone
"$LA" --holds t/fixture 11 >/dev/null 2>&1; hrc=$?
check "--holds: rc 1 once the land is over" [ "$hrc" -eq 1 ]
mkdir -p "$T/locks/t_fixture-12.lock"; echo 999999 > "$T/locks/t_fixture-12.lock/pid"; touch -t 202601010000 "$T/locks/t_fixture-12.lock"
"$LA" --holds t/fixture 12 >/dev/null 2>&1; hrc=$?
check "--holds: a dead holder's lock is not a hold (rc 1)" [ "$hrc" -eq 1 ]
rm -rf "$T/locks/t_fixture-12.lock"
"$LA" --holds "bad repo" 12 >/dev/null 2>&1; hrc=$?
check "--holds: a malformed repo is refused (rc 1), never read as held" [ "$hrc" -eq 1 ]
reset
la 13 --dry-run
check "--dry-run on a ready PR: rc 0, 'would land'" eval '[ "$RC" -eq 0 ] && has "would land t/fixture#13"'
check "…nothing started: no land, no sheet, no lock, no log" eval '[ ! -f "$FAKE/land-ran" ] && [ ! -e "$T/pr-fixture-13.md" ] && [ ! -e "$T/logs/pr-fixture-13-13.log" ] && [ -z "$(find "$T" -name "*.lock" 2>/dev/null)" ]'
reset "Fixes it."; : > "$FAKE/no-class"
la 14 --dry-run
check "--dry-run on a review-class PR with no PASS: rc 4 (needs a reviewer), nothing started" eval '[ "$RC" -eq 4 ] && [ ! -f "$FAKE/land-ran" ]'

echo "=== red: FAIL with the step and log on line 1, sheet stays open, NOTHING on Open Loops ==="
reset; echo red > "$FAKE/land-mode"
la 9 --task redjob; lockgone
check "STATUS: FAIL names the failing step and the log" eval 'line1 "$T/redjob.md" | grep -q "^STATUS: FAIL t/fixture#9 .*E2E_RED_AFTER_LARGE_CHANGE.*log $T/logs/redjob-9.log"'
check "…sheet stays open (not in done/)" eval '[ -f "$T/redjob.md" ] && [ ! -e "$T/done/redjob.md" ]'
check "…zero posts to the Open Loops intake" no_posts
check "…the log ends with the FAIL OUTPUT line naming the step" grep -q '^OUTPUT land-after t/fixture#9 FAIL — .*E2E_RED_AFTER_LARGE_CHANGE' "$T/logs/redjob-9.log"
# A later green try of the same sheet ends PASS, still posting nothing.
reset; la 9 --task redjob; lockgone
check "a later green try of the same PR: PASS, zero posts" eval 'line1 "$T/done/redjob.md" | grep -q "^STATUS: PASS" && no_posts'

echo "=== outage: unknown, never PASS ==="
reset; echo ratelimit > "$FAKE/checks-mode"; echo $(( $(date +%s) + 7200 )) > "$FAKE/reset-at"
la 10 --task ratelimited; lockgone
check "allowance spent with its reset after the wait ends: FAIL unknown naming the reset, land never ran" eval 'line1 "$T/ratelimited.md" | grep -q "^STATUS: FAIL .*unknown: .*rate limit: GitHub.s allowance resets in 12[01] min" && [ ! -f "$FAKE/land-ran" ]'
check "…zero posts to the Open Loops intake" no_posts
check "…and it did not burn the wait asking again (one checks read)" eval '[ "$(grep -c "^pr checks" "$FAKE/gh-log")" -eq 1 ]'
# F2 runs on land-after's own clock (LAND_AFTER_CLOCK_FILE: nap moves it, nothing sleeps), so its waits are counted,
# never raced against the wall clock. Until 10 Dec 2026 (Open Loops f1rvdn) both cases flaked under load: a reset
# "2 s away" had passed before a slow first read, and a slow read spent the 10 s patience. The second pass runs them
# with every GitHub read taking 3 s (LA_GH_DELAY), the load that made them fail.
f2() { # $1 label suffix  $2 PR number base
  reset; echo flaky > "$FAKE/checks-mode"; echo 1800000000 > "$W/clock"
  LAND_AFTER_CLOCK_FILE="$W/clock" LAND_AFTER_READ_PATIENCE_SECS=10 la "$2" --task "flaky$2"; lockgone
  check "F2$1: two network failures reading checks are asked again after 1 s then 2 s, then PASS" eval 'line1 "$T/done/flaky'"$2"'.md" | grep -q "^STATUS: PASS" && grep -q "asking again in 1s" "$T/logs/flaky'"$2-$2"'.log" && grep -q "asking again in 2s" "$T/logs/flaky'"$2-$2"'.log" && [ "$(cat "$W/clock")" -eq 1800000003 ]'
  reset; echo ratelimit-until > "$FAKE/checks-mode"; echo 1800000000 > "$W/clock"; echo 1800000002 > "$FAKE/reset-at"
  LAND_AFTER_CLOCK_FILE="$W/clock" LAND_AFTER_READ_PATIENCE_SECS=1 la "$(($2 + 1))" --task "waitreset$2"; lockgone
  check "F2$1: allowance spent, resetting inside the wait: one wait to the reset + 5 s (past the 1 s patience), then PASS" eval 'line1 "$T/done/waitreset'"$2"'.md" | grep -q "^STATUS: PASS" && grep -q "waiting 7s for its reset" "$T/logs/waitreset'"$2-$(($2 + 1))"'.log" && [ "$(cat "$W/clock")" -eq 1800000007 ]'
}
f2 "" 23
LA_GH_DELAY=3 f2 " under load (every GitHub read 3 s)" 90
reset; echo ratelimit-until > "$FAKE/view-mode"; echo $(( $(date +%s) + 2 )) > "$FAKE/reset-at"
la 25 --task ratelaunch; lockgone
check "allowance spent when land-after starts (22 Nov 2026, #134): waits for the reset, then lands; no FAIL, zero posts" eval 'line1 "$T/done/ratelaunch.md" | grep -q "^STATUS: PASS" && [ -f "$FAKE/land-ran" ] && no_posts'
reset; echo unverified > "$FAKE/land-mode"
la 11 --task netdown; lockgone
check "land exit 75 (network down mid-land): FAIL unknown, zero posts" eval 'line1 "$T/netdown.md" | grep -q "^STATUS: FAIL .*unknown: STOPPED: could not verify" && no_posts'
reset; echo ratelimited > "$FAKE/land-mode"
la 26 --task landrate; lockgone
check "land stopped by a spent allowance (exit 75): FAIL unknown with its STOPPED line on line 1, zero posts" eval 'line1 "$T/landrate.md" | grep -q "^STATUS: FAIL t/fixture#26 .*unknown: STOPPED: could not verify (rate limit)" && no_posts'
reset; echo authfail > "$FAKE/land-mode"
la 27 --task landauth; lockgone
check "land stopped by a failed sign-in (exit 75, auth): FAIL unknown with its STOPPED line, never PASS, zero posts" eval 'line1 "$T/landauth.md" | grep -q "^STATUS: FAIL t/fixture#27 .*unknown: STOPPED: could not verify (auth)" && [ ! -e "$T/done/landauth.md" ] && no_posts'
reset; echo down-after-land > "$FAKE/view-mode"
la 12 --task cantconfirm; lockgone
check "land green but the merge unreadable after: FAIL unknown, never PASS" eval 'line1 "$T/cantconfirm.md" | grep -q "^STATUS: FAIL .*unknown: land exited 0 but the merge could not be confirmed" && [ ! -e "$T/done/cantconfirm.md" ]'

echo "=== rule 0: land exits 0 having merged nothing ==="
# 22 Nov 2026 review F2: a deploy STOPPED line runs ~400 characters; the cause (npm's "Missing: ...") sat past
# a 220-character cut. The reason here is land's own deploy_tail of captured real npm output.
reset; echo deployfail > "$FAKE/land-mode"
( eval "$(sed -n '/^deploy_tail() {/,/^}/p' "$HERE/../land")"; deploy_tail "$HERE/fixtures/npm/ci-mismatch.out" ) > "$FAKE/why"
la 28 --task deployjob; lockgone
check "a failed deploy: line 1 keeps npm's cause, past the old 220-character cut" eval 'line1 "$T/deployjob.md" | grep -q "^STATUS: FAIL t/fixture#28 .*npm error code EUSAGE .*Missing: left-pad@1.3.0 from lock file"'
check "…and still says the PR is merged, with no colour codes" eval 'line1 "$T/deployjob.md" | grep -q "#28 IS MERGED and main is green" && ! line1 "$T/deployjob.md" | grep -qF "$(printf "\033")"'
reset; echo nomerge > "$FAKE/land-mode"
la 14 --task nomerge; lockgone
check "FAIL LAND_MERGED_NOTHING, not PASS" eval 'line1 "$T/nomerge.md" | grep -q "^STATUS: FAIL .*LAND_MERGED_NOTHING" && [ ! -e "$T/done/nomerge.md" ]'

echo "=== a --then that fails is the FAIL ==="
reset
la 15 --task thenfail --then 'exit 3' --then "touch $W/never"; lockgone
check "first failing --then: FAIL naming it; later ones never run" eval 'line1 "$T/thenfail.md" | grep -q "then failed (exit 3): exit 3" && [ ! -e "$W/never" ]'

echo "=== data loss: a sheet deleted mid-land is recreated; secrets never reach the log; no --task makes a sheet ==="
reset; printf 'STATUS: review\nGoal: g\n' > "$T/vanish.md"
FAKE_LAND_SECS=2 la 16 --task vanish; rm -f "$T/vanish.md"; lockgone
check "sheet missing at finish: recreated with the PASS, in done/" eval 'line1 "$T/done/vanish.md" | grep -q "^STATUS: PASS t/fixture#16"'
reset; echo secret > "$FAKE/land-mode"
la 17 --task secrets; lockgone
check "no token, bearer or KEY=value in the log" eval '! grep -qE "ghp_ABCDEF|sk-abcdefghij|cfsecretvalue123" "$T/logs/secrets-17.log" && grep -q "\[masked\]" "$T/logs/secrets-17.log"'
check "…nor an npm, Google, JWT or bare 40-character Cloudflare token" eval '! grep -qE "npm_AbCd|AIzaSyA1|eyJhbGci|Zk3pQ9vX" "$T/logs/secrets-17.log"'
check "…while a 40-character git sha stays readable" grep -q 'commit 0123456789abcdef0123456789abcdef01234567' "$T/logs/secrets-17.log"
reset
FAKE_LAND_SECS=2 la 19 --task thensecret --then "echo CLOUDFLARE_API_TOKEN=thenvalue987 > /dev/null"
sleep 0.5
# shellcheck disable=SC2034 # read inside an eval below
WP="$(cat "$T"/locks/slugs/thensecret.lock/pid 2>/dev/null)"
check "--then text is never on the worker's command line (ps)" eval '[ -n "$WP" ] && ! ps -p "$WP" -o command= | grep -q thenvalue987'
check "…its file is readable by this user only" eval 'find "$T"/locks/t_fixture-19.lock/then -perm 600 | grep -q .'
lockgone
check "…and its echo in the log is masked" eval 'grep -q "^=== then: echo CLOUDFLARE_API_TOKEN=\[masked\]" "$T/logs/thensecret-19.log" && ! grep -q thenvalue987 "$T/logs/thensecret-19.log"'
reset
la 18; lockgone
check "no --task: a minimal sheet from the PR, ending PASS in done/" eval 'line1 "$T/done/pr-fixture-18.md" | grep -q "^STATUS: PASS" && grep -q "Goal: land t/fixture#18 (A change)" "$T/done/pr-fixture-18.md"'

echo "=== cleanup: only done/ and logs/, only past 14 days; open sheets never ==="
old() { perl -e 'utime time - $ARGV[0] * 86400, time - $ARGV[0] * 86400, $ARGV[1]' "$1" "$2"; }
mkdir -p "$T/keepdir"; for f in done/old.md logs/old.log done/fresh.md logs/fresh.log openold.md keepdir/old.txt; do echo x > "$T/$f"; done
old 15 "$T/done/old.md"; old 15 "$T/logs/old.log"; old 13 "$T/done/fresh.md"; old 13 "$T/logs/fresh.log"; old 30 "$T/openold.md"; old 30 "$T/keepdir/old.txt"
printf 'STATUS: building x\n' > "$T/openold.md"; old 30 "$T/openold.md"
"$LA" --status > "$W/out" 2>&1
check "15-day-old files in done/ and logs/ deleted" eval '[ ! -e "$T/done/old.md" ] && [ ! -e "$T/logs/old.log" ]'
check "13-day-old files kept" eval '[ -e "$T/done/fresh.md" ] && [ -e "$T/logs/fresh.log" ]'
check "a 30-day-old OPEN sheet kept on disk, but not listed (counted)" eval '[ -e "$T/openold.md" ] && ! grep -q "^openold " "$W/out" && grep -q "not listed" "$W/out"'
check "a file outside done/ and logs/ kept" [ -e "$T/keepdir/old.txt" ]

echo "=== --status: a killed worker is stale, never running; done/ is never listed ==="
printf 'STATUS: landing t/fixture#20 aaa 2026-11-22T01:00\n' > "$T/killed.md"; old 0.1 "$T/killed.md"
mkdir -p "$T/locks/t_fixture-20.lock" "$T/locks/slugs/killed.lock"; echo killed > "$T/locks/t_fixture-20.lock/slug"; echo 999999 > "$T/locks/t_fixture-20.lock/pid"; echo 999999 > "$T/locks/slugs/killed.lock/pid"
printf 'STATUS: landing t/fixture#21 aaa 2026-11-22T01:00\n' > "$T/oldlanding.md"; old 0.1 "$T/oldlanding.md"
"$LA" --status > "$W/out" 2>&1
check "landing with a dead worker pid: stale" grep -q '^killed  STATUS: landing .*\[stale: landing, no land running\]' "$W/out"
check "landing 2.4 h old with no worker: stale" grep -q '^oldlanding  .*\[stale: landing' "$W/out"
check "nothing shown as running" eval '! grep -q "\\[running" "$W/out"'
check "done/ sheets are not listed" eval '! grep -q "done/" "$W/out"'

echo "=== N4: --sweep files a land whose worker is gone ==="
old 0.01 "$T/killed.md"; : > "$W/api/posts.jsonl"; rm -f "$FAKE/merged"   # GitHub says not merged: still FAIL unknown
"$LA" --sweep > "$W/out" 2>&1
check "a landing sheet with a dead worker: FAIL unknown naming the dead worker" eval 'line1 "$T/killed.md" | grep -q "^STATUS: FAIL t/fixture#20 .*unknown: the land-after worker is gone"'
check "…zero posts to the Open Loops intake" no_posts
check "…its dead slug lock is dropped, and the OUTPUT line counts it" eval '[ ! -e "$T/locks/slugs/killed.lock" ] && has "OUTPUT land-after sweep: 2 dead land(s) filed"'
rm -rf "$T/locks/t_fixture-20.lock"; rm -f "$T/killed.md" "$T/oldlanding.md"
echo "=== --sweep asks GitHub first: a merged PR whose worker is gone is LANDED-UNCHECKED, never FAIL unknown ==="
printf 'STATUS: landing t/fixture#22 aaa 2026-11-22T01:00\n' > "$T/mergedgone.md"; old 0.01 "$T/mergedgone.md"; touch "$FAKE/merged"
"$LA" --sweep > "$W/out" 2>&1
check "a merged PR with a dead worker: LANDED-UNCHECKED with the merge sha" eval 'line1 "$T/mergedgone.md" | grep -q "^STATUS: LANDED-UNCHECKED t/fixture#22 bbbbbbbb .*landed, not yet proven"'
rm -f "$FAKE/merged" "$T/mergedgone.md"
echo "=== efxt9e: --sweep archives finished sheets untouched 7+ days, never deletes ==="
printf 'STATUS: PASS a#1 s 2026-11-01\nbody\n' > "$T/arcpass.md"; old 8 "$T/arcpass.md"
printf 'VERDICT: pass\n' > "$T/arcverdict.md"; old 8 "$T/arcverdict.md"
printf 'STATUS: PASS a#2 s 2026-12-08\n' > "$T/arcfresh.md"; old 6 "$T/arcfresh.md"
printf 'STATUS: building x\n' > "$T/arcopen.md"; old 30 "$T/arcopen.md"
printf 'STATUS: LANDED-UNCHECKED a#3 s 2026-11-01\n' > "$T/arcunchk.md"; old 30 "$T/arcunchk.md"
mkdir -p "$T/_archive"; echo older > "$T/_archive/arcverdict.md"
"$LA" --sweep > "$W/out" 2>&1
check "a PASS sheet idle 8 days moves to _archive/, content intact" eval '[ ! -e "$T/arcpass.md" ] && sed -n 2p "$T/_archive/arcpass.md" | grep -qx body'
check "a name already in _archive/ is kept; the new one is dated beside it" eval '[ ! -e "$T/arcverdict.md" ] && grep -qx older "$T/_archive/arcverdict.md" && ls "$T/_archive/" | grep -qE "^arcverdict\.[0-9]{8}-[0-9]{6}\.md$"'
check "a PASS sheet idle 6 days stays; open and LANDED-UNCHECKED sheets stay at any age" eval '[ -e "$T/arcfresh.md" ] && [ -e "$T/arcopen.md" ] && [ -e "$T/arcunchk.md" ]'
check "the OUTPUT line counts the archived sheets" has "2 finished sheet(s) archived"
rm -rf "$T/_archive"; rm -f "$T/arcfresh.md" "$T/arcopen.md" "$T/arcunchk.md"
# A dead holder's lock does not block a new land of that PR.
mkdir -p "$T/locks/t_fixture-22.lock"; echo x > "$T/locks/t_fixture-22.lock/slug"; echo 999999 > "$T/locks/t_fixture-22.lock/pid"
reset; la 22 --task afterkill; lockgone
check "a dead worker's lock is taken over; the new land ends PASS" eval 'line1 "$T/done/afterkill.md" | grep -q "^STATUS: PASS"'


echo "=== F1: one sheet is one job's ==="
reset; printf 'STATUS: building seq23/other#99 abc 2026-11-22\nGoal: another job\n' > "$T/theirs.md"
# shellcheck disable=SC2034 # read inside an eval below
SUM="$(cksum < "$T/theirs.md")"
la 30 --task theirs
check "a sheet whose line 1 names another PR: refused, land never ran" eval '[ "$RC" -eq 1 ] && has "belongs to seq23/other#99" && [ ! -f "$FAKE/land-ran" ]'
check "…the sheet byte for byte the same, and no lock left" eval '[ "$(cksum < "$T/theirs.md")" = "$SUM" ] && [ -z "$(find "$T/locks" -name "*.lock")" ]'
reset; printf 'STATUS: building\nGoal: g\n' > "$T/shared.md"
FAKE_LAND_SECS=3 la 31 --task shared
check "first PR on a sheet: rc 0" [ "$RC" -eq 0 ]
sed -i.bak '1s/.*/STATUS: building/' "$T/shared.md"; rm -f "$T/shared.md.bak"
la 32 --task shared
check "a second PR on the same sheet while the first lands (line 1 names no PR): refused by the sheet lock" eval '[ "$RC" -eq 1 ] && has "is held by another land" && ! grep -q "^land 32" "$FAKE/land-log" 2>/dev/null'
lockgone; check "…the first still ends PASS" eval 'line1 "$T/done/shared.md" | grep -q "^STATUS: PASS t/fixture#31"'

echo "=== N8: a PASS comment counts only from the repo's owner account ==="
reset "Fixes it."; jq -nc --arg b "$GOOD" '[{author: {login: "seq23"}, authorAssociation: "OWNER", body: $b}]' > "$FAKE/comments"
la 33 --task ownercomment; lockgone
check "the reviewer's PASS in an owner-account comment: lands" eval 'line1 "$T/done/ownercomment.md" | grep -q "^STATUS: PASS"'
reset "Fixes it."; jq -nc --arg b "$GOOD" '[{author: {login: "passerby"}, authorAssociation: "NONE", body: $b}]' > "$FAKE/comments"
la 34 --task strangercomment
check "the same PASS in a comment by anyone else: refused, nothing started" eval '[ "$RC" -eq 4 ] && [ ! -f "$FAKE/land-ran" ] && [ ! -e "$T/strangercomment.md" ]'

echo "=== a PASS voided by a later VERDICT: fail says so, and how to post it again (22 Nov 2026: 4 PRs refused 'no PASS') ==="
FAILC='[{"authorAssociation": "OWNER", "createdAt": "2026-11-22T14:00:00Z", "body": "VERDICT: fail\n- F1 the cap is unbounded"}]'
reset "$GOOD"; printf '%s' "$FAILC" > "$FAKE/comments"
la 35 --task voided
check "a PASS in the body before an owner VERDICT: fail: refused, nothing started (the newest verdict still wins)" eval '[ "$RC" -eq 4 ] && [ ! -f "$FAKE/land-ran" ] && [ ! -e "$T/voided.md" ]'
check "…the refusal says the PASS is voided by the later fail, and when" eval 'has "PASS in the PR body does not count" && has "later VERDICT: fail comment (22 Nov 14:00 UTC) voids it"'
check "…and gives the fix: the PASS again as a new comment, at the head" eval 'has "gh pr comment 35 -R t/fixture" && has " at $(sha_name "$HEADSHA"); Engineering: PASS"'
reset "Fixes it."; jq -nc --arg b "$GOOD" '[{authorAssociation: "NONE", createdAt: "2026-11-22T13:00:00Z", body: $b}, {authorAssociation: "OWNER", createdAt: "2026-11-22T14:00:00Z", body: "VERDICT: fail"}]' > "$FAKE/comments"
la 36 --task voided-stranger
check "abuse: a stranger's PASS before an owner fail is never named as voided (it never counted): the plain refusal" eval '[ "$RC" -eq 4 ] && has "no fresh reviewer" && has "Ship-ready PASS line stands for it" && ! has "does not count" && ! has "session_rev123"'

echo "=== F2 (review of #137): the PASS is for this head, checked before anything starts ==="
SHALESS='Ship-ready: PASS — reviewer session_rev123 looked at the self-test output and a detached land; Engineering: PASS'
reset "$SHALESS"
la 40 --task shaless-body
check "a PASS naming no commit, in the body (time unknown): refused STALE_PASS, nothing started" eval '[ "$RC" -eq 4 ] && has "STALE_PASS" && has "nothing started" && [ ! -f "$FAKE/land-ran" ] && [ ! -e "$T/shaless-body.md" ]'
reset "Fixes it."; jq -nc --arg b "$SHALESS" '[{authorAssociation: "OWNER", createdAt: "2026-11-22T13:00:00Z", body: $b}]' > "$FAKE/comments"
la 41 --task shaless-after; lockgone
check "the same line in an owner comment posted after the PR's last commit (12:00 -> 13:00): lands" eval 'line1 "$T/done/shaless-after.md" | grep -q "^STATUS: PASS"'
reset "Fixes it."; jq -nc --arg b "$SHALESS" '[{authorAssociation: "OWNER", createdAt: "2026-11-22T11:00:00Z", body: $b}]' > "$FAKE/comments"
la 42 --task shaless-before
check "…posted before the PR's last commit (11:00 < 12:00): refused STALE_PASS, nothing started" eval '[ "$RC" -eq 4 ] && has "STALE_PASS" && [ ! -f "$FAKE/land-ran" ] && [ ! -e "$T/shaless-before.md" ]'
reset "Fixes it."; jq -nc --arg b "$SHALESS" '[{authorAssociation: "OWNER", createdAt: "2026-11-22T13:00:00Z", body: $b}]' > "$FAKE/comments"
echo 2026-11-22T13:30:00Z > "$FAKE/suite-at"
la 44 --task shaless-pushedlater
check "committed 12:00, PASS 13:00, reached GitHub 13:30 (review F5): refused STALE_PASS, nothing started" eval '[ "$RC" -eq 4 ] && has "STALE_PASS" && has "reached GitHub" && [ ! -f "$FAKE/land-ran" ] && [ ! -e "$T/shaless-pushedlater.md" ]'
rm -f "$FAKE/suite-at"
reset "Ship-ready: PASS — reviewer session_rev123 looked at it at 0123456789ab; Engineering: PASS"
la 43 --task notonpr
check "a PASS naming a commit that is not on the PR: refused STALE_PASS before the CI wait" eval '[ "$RC" -eq 4 ] && has "STALE_PASS" && [ ! -f "$FAKE/land-ran" ] && ! grep -q "^pr checks" "$FAKE/gh-log"'

echo "=== N1: a worker that never starts is reported, the sheet put back ==="
reset; printf 'STATUS: review\nGoal: kept\n' > "$T/nostart.md"
# shellcheck disable=SC2034 # read inside an eval below
SUM="$(cksum < "$T/nostart.md")"
mkdir -p "$W/badperl"; printf '#!/bin/bash\nfor a in "$@"; do [ "$a" = --worker ] && { echo "perl: cannot detach" >&2; exit 1; }; done\nexec /usr/bin/perl "$@"\n' > "$W/badperl/perl"; chmod +x "$W/badperl/perl"
PATH="$W/badperl:$PATH" LAND_AFTER_START_WAIT_SECS=2 la 35 --task nostart
check "detach fails: refused, saying the worker did not start" eval '[ "$RC" -eq 1 ] && has "did not start" && [ ! -f "$FAKE/land-ran" ]'
check "…the sheet is as it was and no lock is left" eval '[ "$(cksum < "$T/nostart.md")" = "$SUM" ] && [ -z "$(find "$T/locks" -name "*.lock")" ]'
rm -f "$T/nostart.md"

echo "=== N7: a sheet that cannot be written drops both locks ==="
reset; chmod 555 "$T"   # the sheet folder read-only: the status line cannot be written
la 36 --task unwritable; chmod 755 "$T"
check "set_status fails: refused, and neither lock is left behind" eval '[ "$RC" -eq 1 ] && has "could not write" && [ -z "$(find "$T/locks" -name "*.lock")" ] && [ ! -f "$FAKE/land-ran" ]'

echo "=== R3: a worker that ends inside the starter's poll leaves no lock behind ==="
reset; printf 'STATUS: review t/fixture#37 x 2026-11-22\nGoal: g\n' > "$T/fastjob.md"
LAND_AFTER_TEST_CLEANUP_DELAY=1.5 la 37 --task fastjob   # the worker (instant land) is done before the starter cleans up
check "a fast worker: started, and no lock is left once it ends" eval '[ "$RC" -eq 0 ] && lockgone'
check "…no backup is left beside the locks" eval '[ -z "$(find "$T/locks" -name "*.sheet.before*")" ]'
reset; la 37 --task fastjob
check "…the same sheet can be landed again at once (not held as 'starting')" eval '[ "$RC" -eq 0 ] && lockgone'
rm -f "$T/fastjob.md" "$T/done/fastjob.md"

echo "=== N13: a backup a killed starter left is never restored over the sheet ==="
reset; rm -f "$T/stalejob.md"; mkdir -p "$T/locks/slugs"; printf 'STATUS: review OLD\nGoal: stale\n' > "$T/locks/slugs/stalejob.lock.sheet.before.99999"
PATH="$W/badperl:$PATH" LAND_AFTER_START_WAIT_SECS=2 la 38 --task stalejob
check "the worker fails to start on a slug with no sheet: no stale sheet is put back" eval '[ "$RC" -eq 1 ] && [ ! -e "$T/stalejob.md" ]'
check "…and the stale backup is cleared" eval '[ -z "$(find "$T/locks" -name "stalejob*")" ]'

echo "=== N6: a log an open FAIL sheet names is kept past 14 days ==="
printf 'STATUS: FAIL t/fixture#9 x 2026-11-01 — red; log %s\n' "$T/logs/evidence-9.log" > "$T/evidence.md"
echo x > "$T/logs/evidence-9.log"; old 20 "$T/logs/evidence-9.log"; echo x > "$T/logs/orphan.log"; old 20 "$T/logs/orphan.log"
"$LA" --status > "$W/out" 2>&1
check "the named log kept, an unnamed one of the same age deleted" eval '[ -e "$T/logs/evidence-9.log" ] && [ ! -e "$T/logs/orphan.log" ]'
rm -f "$T/evidence.md"

echo "=== outcome gates (24 Nov 2026): landed is not done until the live check passes ==="
reset; printf 'STATUS: review t/fixture#40 x 2026-11-24\nGoal: g\nDone:\n- built (abc123)\n' > "$T/outjob.md"; echo outcome > "$FAKE/land-mode"
la 40 --task outjob; lockgone
check "an Outcome with a live check: line 1 LANDED-UNCHECKED with the due day, the sheet stays open (not in done/)" \
  eval 'line1 "$T/outjob.md" | grep -q "^STATUS: LANDED-UNCHECKED t/fixture#40 bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb .* outcome check due 2026-11-25" && [ ! -e "$T/done/outjob.md" ]'
check "…land ran with the sheet's slug in LAND_TASK (the DUE line carries it)" grep -qx 'task=outjob' "$FAKE/land-task"
check "…its Open Loops row is synced at once, from the post-land-check list" eval '[ "$(cat "$W/sync-calls")" = "$T/post-land-checks.md" ] && grep -q "OPEN_LOOPS SYNC 1 due" "$T/logs/outjob-40.log"' 
# shellcheck disable=SC2034 # read by the eval in the check below
NBLINE="Not built (PR t/fixture#40 bbbbbbbb, at land LANDED-UNCHECKED): 2 items, word for word in $T/logs/outjob-40.log"
check "…one short line under line 1 names the PR, sha, verdict, count and log, the rest of the sheet kept" \
  eval '[ "$(sed -n 2p "$T/outjob.md")" = "$NBLINE" ] && grep -q "^- built (abc123)$" "$T/outjob.md"'
check "…the PR's text is never copied onto the sheet; the log holds it word for word" \
  eval '! grep -qE "job-target lever|sales reader|Not built \(PR #|End Not built" "$T/outjob.md" && grep -qx -- "- the job-target lever (G1)" "$T/logs/outjob-40.log" && grep -qx -- "- G19, the sales reader" "$T/logs/outjob-40.log"'
sed -i.bak '1s/.*/STATUS: review t\/fixture#40 x 2026-11-24/' "$T/outjob.md"; rm -f "$T/outjob.md.bak"; : > "$W/api/posts.jsonl"
# what the writer before 30 Dec 2026 left behind: its block is taken out when the sheet is next landed
printf '## Not built (PR #40, from land)\n- an old copied item\n## End Not built\nNext: keep me\n' >> "$T/outjob.md"
la 40 --task outjob; lockgone
check "…a second land keeps ONE Not built line, and takes out an old copied block" \
  eval '[ "$(grep -c "Not built (PR " "$T/outjob.md")" -eq 1 ] && ! grep -qE "an old copied item|End Not built" "$T/outjob.md" && grep -q "^Next: keep me$" "$T/outjob.md"'
reset; echo outcome > "$FAKE/land-mode"
sed -i.bak '1s/.*/STATUS: review t\/fixture#40 x 2026-11-24/' "$T/outjob.md"; rm -f "$T/outjob.md.bak"; : > "$W/api/posts.jsonl"
SYNC_DOWN=1 la 40 --task outjob; lockgone
check "a failed Open Loops sync never fails the land: still LANDED-UNCHECKED, the log names the stop" \
  eval 'line1 "$T/outjob.md" | grep -q "^STATUS: LANDED-UNCHECKED t/fixture#40 " && grep -q "NAMED STOP \[OPEN_LOOPS_SYNC_FAILED\]" "$T/logs/outjob-40.log"'
: > "$W/sync-calls"; reset; printf 'STATUS: review t/fixture#41 x 2026-11-24\nGoal: g\n' > "$T/nojob.md"
la 41 --task nojob; lockgone
check "an Outcome of none (no DUE line) starts no sync" eval '[ ! -s "$W/sync-calls" ]' 
LAND_AFTER_TODAY=2026-11-26 "$LA" --status > "$W/out" 2>&1
check "--status, a day after the due day: 'landed, not yet proven', never running or FAIL" \
  eval 'grep "^outjob " "$W/out" | grep -q "\[landed, not yet proven: outcome check due 2026-11-25\]" && ! grep "^outjob " "$W/out" | grep -qiE "running|\[stale: landing|FAIL"'
LAND_AFTER_TODAY=2026-11-27 "$LA" --status > "$W/out" 2>&1
check "--status, 2 days past the due day: NOT CHECKED, never dropped" grep -q '^outjob .*\[NOT CHECKED: outcome check 2026-11-25 is 2+ days late' "$W/out"
sed -i.bak '1s/.*/STATUS: LANDED-UNCHECKED t\/fixture#40 b 2026-11-24 — landed, not yet proven: outcome check due/' "$T/outjob.md"; rm -f "$T/outjob.md.bak"
LAND_AFTER_TODAY=2026-11-26 "$LA" --status > "$W/out" 2>&1
check "--status, a LANDED-UNCHECKED line whose due day cannot be read: NOT CHECKED (fails closed, never 'fine')" grep -q '^outjob .*\[NOT CHECKED: outcome check date unreadable' "$W/out"
printf 'STATUS: DONE t/fixture#41 b 2026-11-25 — outcome PASS\n' > "$T/donejob.md"
"$LA" --status > "$W/out" 2>&1
check "--status: a DONE sheet is not listed, and kept on disk" eval '! grep -q "^donejob " "$W/out" && [ -e "$T/donejob.md" ]'
echo "=== efxt9e: --status lists only open jobs ==="
for x in "pass1:STATUS: PASS a#1" "landed1:STATUS: LANDED a#2" "verdict1:VERDICT: pass" "closed1:CLOSED 2026-12-05: x" "open1:STATUS: building y" "fail1:STATUS: FAIL a#3" "unchk1:STATUS: LANDED_NOT_YET_PROVEN a#4"; do printf '%s\n' "${x#*:}" > "$T/${x%%:*}.md"; done
"$LA" --status > "$W/out" 2>&1
check "terminal sheets (PASS, LANDED, VERDICT, CLOSED) not listed, still on disk" eval '! grep -qE "^(pass1|landed1|verdict1|closed1) " "$W/out" && [ -e "$T/pass1.md" ] && [ -e "$T/verdict1.md" ]'
check "open sheets (building, FAIL, LANDED_NOT_YET_PROVEN) listed" eval 'grep -q "^open1 " "$W/out" && grep -q "^fail1 " "$W/out" && grep -q "^unchk1 " "$W/out"'
rm -f "$T/outjob.md" "$T/donejob.md"
reset; printf 'STATUS: review\nGoal: g\n' > "$T/nonejob.md"; echo nonecut > "$FAKE/land-mode"
la 42 --task nonejob; lockgone
check "Outcome none: PASS, to done/, one short 'nothing cut' line under line 1, never the copied text" \
  eval 'line1 "$T/done/nonejob.md" | grep -q "^STATUS: PASS t/fixture#42 " && [ "$(sed -n 2p "$T/done/nonejob.md")" = "Not built (PR t/fixture#42 bbbbbbbb, at land PASS): nothing cut; full text in $T/logs/nonejob-42.log" ] && ! grep -qx "Nothing cut." "$T/done/nonejob.md"'

echo "=== v1vh3k: a re-run on an already-merged PR ==="
cp "$T/done/nonejob.md" "$W/done-before"; echo remerged > "$FAKE/land-mode"
la 42 --task nonejob; lockgone
check "re-run after done/: says ALREADY DONE, re-creates no live sheet, the done sheet untouched" \
  eval 'grep -q "ALREADY DONE" "$T/logs/nonejob-42.log" && [ ! -e "$T/nonejob.md" ] && cmp -s "$W/done-before" "$T/done/nonejob.md"'
reset; printf 'STATUS: review\nGoal: g\n' > "$T/rerunjob.md"; echo remerged > "$FAKE/land-mode"
printf -- '- OUTCOME-CHECK DUE t/fixture#43 bbb — task:rerunjob by:2026-11-25 expect:>=1 — outcome: x — check: y\n' >> "$T/post-land-checks.md"
la 43 --task rerunjob; lockgone
check "re-run while the first land's outcome is still DUE: LANDED-UNCHECKED with that due day, never PASS" \
  eval 'line1 "$T/rerunjob.md" | grep -q "^STATUS: LANDED-UNCHECKED t/fixture#43 .* outcome check due 2026-11-25" && [ ! -e "$T/done/rerunjob.md" ]'
rm -f "$T/rerunjob.md"

echo "=== Used line: what the building session used, from its transcript (Open Loops 3a2x4s) ==="
check "no transcripts: the log says Used: unknown with a reason, never a number" grep -qE '^Used: unknown \(.+\)$' "$T/logs/job1-7.log"
U="$W/transcripts"; mkdir -p "$U/proj"
# Two lines share message id m1 (one streamed reply): counted once. 100+200+300+400 + 1000 = 2000.
cat > "$U/proj/abcd1234-0000.jsonl" <<'JL'
{"type":"user","gitBranch":"feat","message":{"role":"user","content":"go"}}
{"type":"assistant","gitBranch":"feat","message":{"id":"m1","usage":{"input_tokens":100,"cache_creation_input_tokens":200,"cache_read_input_tokens":300,"output_tokens":400}}}
{"type":"assistant","gitBranch":"feat","message":{"id":"m1","usage":{"input_tokens":100,"cache_creation_input_tokens":200,"cache_read_input_tokens":300,"output_tokens":400}}}
{"type":"assistant","gitBranch":"feat","message":{"id":"m2","usage":{"input_tokens":1000,"output_tokens":0}}}
JL
printf '%s\n' '{"type":"assistant","gitBranch":"other","message":{"id":"x","usage":{"input_tokens":99999}}}' > "$U/proj/ffff0000-1111.jsonl"
reset; printf 'STATUS: review\nGoal: g\n' > "$T/usejob.md"
JOB_USAGE_DIR="$U" la 43 --task usejob; lockgone
check "matched transcript: the sheet carries 'Used: ~2K tokens (session abcd1234)', each message once, other sessions ignored" \
  grep -qx 'Used: ~2K tokens (session abcd1234)' "$T/done/usejob.md"
check "…and the log says it too" grep -qx 'Used: ~2K tokens (session abcd1234)' "$T/logs/usejob-43.log"
printf '%s\n' '{"message":{"id":"a","usage":{"output_tokens":5}},"text":"github.com/t/r/pull/9"}' > "$U/proj/eeee9999.jsonl"
check "job-usage: a PR URL in the transcript matches too" eval '[ "$(JOB_USAGE_DIR="$U" node "$HERE/../job-usage.mjs" main t/r 9)" = "Used: ~5 tokens (session eeee9999)" ]'
# A coordinator session (gitBranch HEAD) that did other work first: only its span naming the job counts (7+8=15),
# never the 50000 before it. Its builder subagent names the PR URL: the whole agent counts (100).
cat > "$U/proj/c0c0c0c0.jsonl" <<'JL'
{"type":"assistant","gitBranch":"HEAD","message":{"id":"o1","usage":{"input_tokens":50000}}}
{"type":"user","gitBranch":"HEAD","message":{"content":"build branch span-job please"}}
{"type":"assistant","gitBranch":"HEAD","message":{"id":"o2","usage":{"input_tokens":7}}}
{"type":"assistant","gitBranch":"HEAD","message":{"id":"o3","usage":{"output_tokens":8}},"text":"github.com/t/r/pull/12 landed"}
{"type":"assistant","gitBranch":"HEAD","message":{"id":"o4","usage":{"input_tokens":90000}}}
JL
mkdir -p "$U/proj/c0c0c0c0/subagents"
printf '%s\n' '{"type":"assistant","gitBranch":"HEAD","message":{"id":"s1","usage":{"input_tokens":60}}}' '{"type":"assistant","message":{"id":"s2","usage":{"output_tokens":40}},"text":"opened github.com/t/r/pull/12"}' > "$U/proj/c0c0c0c0/subagents/agent-a5b5b5b5b5.jsonl"
check "job-usage: a coordinator counts only its span naming the job; its subagent counts whole (15 + 100)" \
  eval '[ "$(JOB_USAGE_DIR="$U" node "$HERE/../job-usage.mjs" span-job t/r 12)" = "Used: ~115 tokens (sessions a5b5b5b5, c0c0c0c0)" ]'
touch -t 202001010000 "$U/proj/c0c0c0c0/subagents/agent-a5b5b5b5b5.jsonl"
check "job-usage: a transcript untouched 30+ days is not read" \
  eval '[ "$(JOB_USAGE_DIR="$U" node "$HERE/../job-usage.mjs" span-job t/r 12)" = "Used: ~15 tokens (session c0c0c0c0)" ]'
check "job-usage: whole names only: PR 1 is not PR 12, branch span is not span-job" \
  eval 'JOB_USAGE_DIR="$U" node "$HERE/../job-usage.mjs" span t/r 1 | grep -qE "^Used: unknown \(.+\)$"'
check "job-usage: nothing matches -> unknown, never a number" eval 'JOB_USAGE_DIR="$U" node "$HERE/../job-usage.mjs" nobranch t/r 1 | grep -qE "^Used: unknown \(.+\)$"'

echo "=== the iPhone test's rows are land's to judge (her yes 22 Dec 2026) ==="
reset; mkdir -p "$T"; echo gate > "$FAKE/checks-mode"; la 7 --task gaterows
lockgone
check "a red or queued device-gate row is neither waited for nor read as red: land is run, to start and judge the test" eval '[ -f "$FAKE/land-ran" ] && line1 "$T/done/gaterows.md" | grep -q "^STATUS: PASS" && [ "$(grep -c "^pr checks" "$FAKE/gh-log")" -eq 1 ]'
reset; echo gate-red-ci > "$FAKE/checks-mode"; la 7 --task gatered
lockgone
check "…every other red check still fails it: land is never run" eval '[ ! -f "$FAKE/land-ran" ] && line1 "$T/gatered.md" | grep -q "^STATUS: FAIL"'

echo "=== in line for a Mac: the landing keeps its place (22 Dec 2026) ==="
export LAND_AFTER_CLOCK_FILE="$W/clock" LAND_AFTER_MAC_RETRY_SECS=600
T0=1800000000
# mac slug word... : one lander answer per word
mac() { local slug="$1"; shift; reset; echo "$T0" > "$LAND_AFTER_CLOCK_FILE"; echo mac > "$FAKE/land-mode"; printf '%s\n' "$@" > "$FAKE/mac"; la 7 --task "$slug"; lockgone; }
lands() { grep -c '^land ' "$FAKE/land-log"; }
took() { echo $(( $(cat "$LAND_AFTER_CLOCK_FILE") - T0 )); }

mac macgreen inline running green
check "in line, then running, then green: it lands by itself, PASS, three tries" \
  eval 'line1 "$T/done/macgreen.md" | grep -q "^STATUS: PASS t/fixture#7 " && [ "$(lands)" -eq 3 ] && [ "$(took)" -eq 1200 ]'
check "…while it waits the sheet says still in line for a Mac and not failed, never FAIL" \
  eval 'sed -n 2p "$FAKE/sheet-at-call" | grep -qE "^STATUS: landing .*still in line for a Mac, not failed; trying again by itself" && sed -n 3p "$FAKE/sheet-at-call" | grep -qF "iPhone test: still running, not failed" && ! grep -q "STATUS: FAIL" "$FAKE/sheet-at-call"'
mac macbound inline
check "never a Mac: stops after 8 hours, saying it is NOT a failed test" \
  eval 'line1 "$T/macbound.md" | grep -q "^STATUS: FAIL .*NOT A FAILED TEST, NAMED STOP \[DEVICE_GATE_WAITED\] still in line for a Mac after 8 h" && [ "$(took)" -eq 28800 ] && [ "$(lands)" -eq 48 ]'
check "…no try waits past the bound: 1 h each, and the last one only what is left" \
  eval '[ "$(head -1 "$FAKE/land-caps")" -eq 3600 ] && [ "$(tail -1 "$FAKE/land-caps")" -eq 600 ]'
mac macred inline red green
check "a real red on a later try stops at once" \
  eval 'line1 "$T/macred.md" | grep -q "^STATUS: FAIL .*DEVICE_GATE_RED" && [ "$(lands)" -eq 2 ] && ! line1 "$T/macred.md" | grep -q "in line"'
mac macquiet inline quiet green
check "GitHub quiet on a try while in line: waited out, then lands" \
  eval 'line1 "$T/done/macquiet.md" | grep -q "^STATUS: PASS" && [ "$(lands)" -eq 3 ]'
mac macfirstquiet quiet green
check "could-not-verify before it was ever in line is not retried (unchanged)" \
  eval 'line1 "$T/macfirstquiet.md" | grep -q "^STATUS: FAIL .*unknown" && [ "$(lands)" -eq 1 ]'
mac macmerged inline quiet-merged green
check "quiet after the merge already happened: not landed a second time" \
  eval 'line1 "$T/macmerged.md" | grep -q "^STATUS: FAIL .*unknown" && [ "$(lands)" -eq 2 ]'

# real waiting from here (no fake clock): a second land-after, a status read, and a kill meet a worker that waits
unset LAND_AFTER_CLOCK_FILE
export LAND_AFTER_MAC_RETRY_SECS=2
waiting() { local _; for _ in $(seq 1 200); do grep -q "iPhone test:" "$T/$1.md" 2>/dev/null && return 0; sleep 0.1; done; return 1; }
reset; echo mac > "$FAKE/land-mode"; echo inline > "$FAKE/mac"
la 7 --task macwait; waiting macwait
la 7 --task macsecond
check "a second land-after for a PR waiting in line is refused" eval '[ "$RC" -eq 1 ] && [ ! -e "$T/macsecond.md" ]'
"$LA" --status > "$W/out" 2>&1
check "--status says it waits for its iPhone test, not stale" eval 'grep -F macwait "$W/out" | grep -qF "waiting for its iPhone test"'
echo green > "$FAKE/mac"; lockgone
check "…and the first one still lands, once" eval 'line1 "$T/done/macwait.md" | grep -q "^STATUS: PASS" && [ "$(grep -c LANDED "$T"/logs/macwait-7.log)" -eq 1 ]'
reset; echo mac > "$FAKE/land-mode"; echo inline > "$FAKE/mac"
la 7 --task mackill; waiting mackill
# heavy stops no detached land worker for low memory: its own reading of the process list must find this real one.
check "heavy knows this running worker for a land worker in a session of its own" \
  /usr/bin/env python3 -I -c 'import importlib.machinery as m, importlib.util as u, os, sys
sys.dont_write_bytecode = True
l = m.SourceFileLoader("heavy", sys.argv[1]); h = u.module_from_spec(u.spec_from_loader("heavy", l)); l.exec_module(h)
p = int(sys.argv[2]); sys.exit(0 if h.land_workers([p, os.getpid()]) == {p} else 1)' "$HERE/../heavy" "$(cat "$(find "$T/locks" -name pid | head -1)")"
kill -9 "$(cat "$(find "$T/locks" -name pid | head -1)")"
"$LA" --status > "$W/out" 2>&1
check "killed while waiting: --status says no land is running" eval 'grep -F mackill "$W/out" | grep -qF "stale: landing, no land running"'
echo green > "$FAKE/mac"
# shellcheck disable=SC2034  # read inside the eval below
before="$(lands)"
la 7 --task mackill; lockgone
check "…run again: takes the place back and lands once" \
  eval 'line1 "$T/done/mackill.md" | grep -q "^STATUS: PASS" && [ "$(( $(lands) - before ))" -eq 1 ]'
unset LAND_AFTER_MAC_RETRY_SECS

echo "=== never finished over an open step (her yes 24 Dec 2026) ==="
# The reader is down in these cases: nothing here reaches a model, and "couldn't check" is never a PASS.
printf '#!/bin/bash\nexit 1\n' > "$W/no-reader"; chmod +x "$W/no-reader"
export POST_LAND_FREE_READ="$W/no-reader" LAND_LEFTOVERS_CACHE="$W/leftovers-cache"
# The real Miles shape: phases 1-4 done, 5 waiting on a person, 6 on her.
reset; printf 'STATUS: review t/fixture#50 x 2026-12-24\nGoal: miles\n- [done] p4 | waits: none | phase 4\n- [todo] p5 | waits: outside:Scooter dress rehearsal | phase 5\n- [todo] p6 | waits: her | phase 6\n' > "$T/miles.md"
la 50 --task miles; lockgone
check "phases 5 and 6 open: line 1 reads OPEN naming both, not PASS, and the sheet is not moved to done/" \
  eval 'line1 "$T/miles.md" | grep -q "^STATUS: OPEN t/fixture#50 bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb .*2 open: p5 .*p6 .*would be PASS" && [ ! -e "$T/done/miles.md" ]'
check "…the log says the job is still open" grep -q 'LANDED bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb, job still OPEN' "$T/logs/miles-50.log"
reset; echo nextcut > "$FAKE/land-mode"; printf 'STATUS: review t/fixture#51 x 2026-12-24\nGoal: g\n- [done] round1 | waits: none | round 1\n' > "$T/phased.md"
la 51 --task phased; lockgone
check "a Not built item marked next becomes a todo step and keeps the job open; the owner-refused one does not" \
  eval 'grep -q "^- \[todo\] round2 | waits: none | .*the second round" "$T/phased.md" && line1 "$T/phased.md" | grep -q "^STATUS: OPEN t/fixture#51 .*1 open: round2" && ! grep -q "^- \[todo\].*the lever" "$T/phased.md" && [ ! -e "$T/done/phased.md" ]'
reset; echo unreadcut > "$FAKE/land-mode"; printf 'STATUS: review t/fixture#52 x 2026-12-24\nGoal: g\n' > "$T/unread.md"
la 52 --task unread; lockgone
check "the reader down: the land still lands, the job reads OPEN (couldn't check), never PASS" \
  eval '[ -f "$FAKE/merged" ] && line1 "$T/unread.md" | grep -q "^STATUS: OPEN t/fixture#52 " && grep -q "^- \[todo\] nb-fixture-52-check | waits: outside:reader " "$T/unread.md"'
reset; printf 'STATUS: review t/fixture#53 x 2026-12-24\nGoal: g\n- [done] p1 | waits: none | phase 1\n- [parked] p2 | waits: none | dropped\n- [doing] land | waits: none | merge when green\n' > "$T/closed.md"
la 53 --task closed; lockgone
check "every step done or dropped (and the unticked 'land' step, done by the landing) and Nothing cut: PASS, moved to done/" \
  eval 'line1 "$T/done/closed.md" | grep -q "^STATUS: PASS t/fixture#53 " && [ ! -e "$T/closed.md" ]'
# job-steps gives no answer (broken, missing): never read as "nothing open".
mkdir -p "$W/nojs"; find "$HERE/.." -maxdepth 1 -type f -exec cp -p {} "$W/nojs/" \;
printf '#!/bin/sh\nexit 1\n' > "$W/nojs/job-steps"; chmod +x "$W/nojs/job-steps"
reset; printf 'STATUS: review t/fixture#54 x 2026-12-24\nGoal: g\n' > "$T/nojs.md"
OLD_LA="$LA"; LA="$W/nojs/land-after"; la 54 --task nojs; lockgone; LA="$OLD_LA"
check "job-steps gives no answer: the land still lands, the job reads OPEN (couldn't check), never PASS" \
  eval '[ -f "$FAKE/merged" ] && line1 "$T/nojs.md" | grep -q "^STATUS: OPEN t/fixture#54 .*check the open steps" && [ ! -e "$T/done/nojs.md" ]'
unset POST_LAND_FREE_READ LAND_LEFTOVERS_CACHE

echo
echo "land-after: $pass passed, $failn failed"
[ "$pass" -gt 0 ] || { echo "FAIL: zero checks ran"; exit 1; }
[ "$failn" -eq 0 ]

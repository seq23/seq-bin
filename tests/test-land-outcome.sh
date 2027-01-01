#!/bin/bash
export QUALITY_GATES_FROM=9999 # the asked-for and buyer-read checks have their own tests (quality-gates.mjs --self-test, test-quality-gates.sh)
# land's Outcome and Not built gates (outcome_parse, gate_not_built, job_files: in the gates block, evaluated
# verbatim). Her order 24 Nov 2026, after Noelle (boss-os #557, #561) landed green and acted on 0 of 11 decisions:
# "i do not fucking undersrtand how we can do all that work we did yesterday and this shit still be fucked up and
# u said nothing yesterday". One case per path: the two accepted forms pass; no Outcome, no check, no floor, a
# floor of 0, a write in the check, a past or far by-day, two Outcome lines and placeholders are refused; "none" on
# a PR that touches a job (plist, scheduled workflow, wrangler cron, boss schedule manifest, outreach, scripts/ops,
# growth, a script a plist runs) is refused naming the file; the real #557 and #561 bodies and file lists are REFUSED.
set -uo pipefail
HERE="$(cd "$(dirname "$0")/.." && pwd)"; LAND="${LAND_UNDER_TEST:-$HERE/land}"
export LAND_DIR="${LAND_DIR_UNDER_TEST:-$HERE}"   # outcome_parse asks outcome-read, the one reader, beside land
BLOCK="$(sed -n '/^# --- gates begin/,/^# --- gates end/p' "$LAND")"
[ -n "$BLOCK" ] || { echo "FAIL: no gates block in $LAND"; exit 1; }
eval "$(sed -n "/^JOB_PATH_RE=/p; /^job_files()/,/^}/p; /^live_files()/,/^}/p; /^outcome_parse()/,/^}/p; /^not_built_section()/,/^}/p; /^gate_not_built()/,/^}/p; /^self_review_section()/,/^}/p; /^gate_self_review()/,/^}/p" <<<"$BLOCK")"
declare -F outcome_parse gate_not_built job_files not_built_section live_files self_review_section gate_self_review >/dev/null || { echo "FAIL: a gate function is not in land's gates block"; exit 1; }
fails=0; passes=0
ok() { local label="$1"; shift; if "$@"; then passes=$((passes+1)); else echo "  FAIL $label"; fails=$((fails+1)); fi; }
T=2026-11-24
R="$(mktemp -d)"; trap 'rm -rf "$R"' EXIT
git -C "$R" init -q -b main || exit 1
printf '%s\n' 'https://x.example/' 'https://x/' > "$R/README.md"
git -C "$R" add README.md && git -C "$R" -c user.email=t@t -c user.name=t commit -qm 'Declare fixture hosts' || exit 1
OUTCOME_HEAD="$(git -C "$R" rev-parse HEAD)" || exit 1
op() { OUT="$(cd "$R" && outcome_parse 7 "$1" "${2:-}" "$T" "${LIVE:-}" "${OUTCOME_REPO-a/b}" "$OUTCOME_HEAD")"; RC=$?; }
LIVE=""
# shellcheck disable=SC2034  # WANT is read inside the eval'd check
accept() { op "$1" "${3:-}"; WANT="$2"; ok "accepted: $1 -> $2 (got rc $RC: $OUT)" eval '[ "$RC" -eq 0 ] && [ "$OUT" = "$WANT" ]'; }
# shellcheck disable=SC2034  # WANT is read inside the eval'd check
refuse() { op "$1" "${3:-}"; WANT="$2"; ok "refused: $1 ($2) (got rc $RC: $OUT)" eval '[ "$RC" -eq 1 ] && grep -qiE "$WANT" <<<"$OUT" && [ "$(wc -l <<<"$OUT" | tr -d " ")" = 1 ]'; }

echo "=== outcome_parse ==="
accept "Outcome: none — docs only, nothing runs" $'none\tnone — docs only, nothing runs'
accept "- **Outcome:** none — test-only: a helper rename" $'none\tnone — test-only: a helper rename'
accept "Outcome: none — docs-only" $'none\tnone — docs-only'
# by: same day (4 Dec 2026): an on-request outcome is due the day it lands, so land starts its check right after the deploy.
accept "Outcome: the page answers 200 — check: curl -s -o /dev/null -w '%{http_code}' https://x.example/ | grep -c 200 — expect: >= 1 — by: same day" \
  $'2026-11-24\t1\tthe page answers 200\tcurl -s -o /dev/null -w \'%{http_code}\' https://x.example/ | grep -c 200'
accept "Outcome: the page answers 200 — check: grep -c ok ~/Work/tasks/logs/x.log — expect: >= 1 — by: today" \
  $'2026-11-24\t1\tthe page answers 200\tgrep -c ok ~/Work/tasks/logs/x.log'
accept "Outcome: Noelle acts on her decisions — check: grep -c acted ~/Library/Logs/noelle.log — expect: >= 3 — by: 2026-11-25" \
  $'2026-11-25\t3\tNoelle acts on her decisions\tgrep -c acted ~/Library/Logs/noelle.log'
# no by: is the next day, and a read of the live site or GitHub is then due that night (31 Dec 2026)
accept "Outcome: rows in the table — check: gh api repos/a/b/contents/data/rows.json --jq '.size' — expect: ≥ 10" \
  $'2026-11-24\t10\trows in the table\tgh api repos/a/b/contents/data/rows.json --jq \'.size\''
accept "Outcome: posts in the queue -- check: curl -s https://x/api/q | jq length -- expect: >= 2 -- by: 3 days" \
  $'2026-11-27\t2\tposts in the queue\tcurl -s https://x/api/q | jq length'
# by: next day (1 Jan 2027, "next days is good so we can know early if it failed"): a read of the live site or GitHub
# is due today so tonight's run decides it by morning; a job's output, or a PR that changes a job, waits for its run.
accept "Outcome: the page is up — check: curl -s https://x/ | grep -c ok — expect: >= 1 — by: next day" \
  $'2026-11-24\t1\tthe page is up\tcurl -s https://x/ | grep -c ok'
accept "Outcome: the job wrote — check: grep -c ok ~/Library/Logs/j.log — expect: >= 1 — by: next day" \
  $'2026-11-25\t1\tthe job wrote\tgrep -c ok ~/Library/Logs/j.log'
accept "Outcome: the job posted — check: curl -s https://x/ | grep -c ok — expect: >= 1 — by: tomorrow" \
  $'2026-11-25\t1\tthe job posted\tcurl -s https://x/ | grep -c ok' ".github/workflows/nightly.yml"
accept "Outcome: the page is up — check: curl -s https://x/ | grep -c ok — expect: >= 1 — by: tomorrow" \
  $'2026-11-25\t1\tthe page is up\tcurl -s https://x/ | grep -c ok'
accept "Outcome: the nightly ran — check: gh api repos/a/b/actions/runs --jq '.total_count' — expect: >= 1 — by: next day" \
  $'2026-11-25\t1\tthe nightly ran\tgh api repos/a/b/actions/runs --jq \'.total_count\''
refuse "Fixes the bug." "says nothing about its outcome"
refuse "Outcome: none" "gives no reason"
refuse "Outcome: none — docs" "gives no reason"

echo "=== Outcome: none carries a reason from the fixed list (docs-only, test-only), and the diff must agree (5 Dec 2026) ==="
# The 22 PRs of 2 and 4 Dec: free-text none reasons on PRs that changed live behaviour.
refuse "Outcome: none — a test helper rename only" "no reason from the fixed list"
refuse "Outcome: none — small refactor, nothing new runs" "no reason from the fixed list"
refuse "Outcome: none — internal cleanup of the land script" "docs-only.*test-only"
refuse "Outcome: no — a check only, nothing produced" "no reason from the fixed list"
LIVE=$'land\n.github/workflows/validate.yml'
refuse "Outcome: none — docs-only" "says 'Outcome: none — docs-only' but changes live behaviour \(land, .github/workflows/validate.yml\)"
refuse "Outcome: none — test-only, new cases" "test-only' but changes live behaviour"
LIVE=""
lf() { printf '%s\n' "$@" | live_files; }
for f in README.md docs/x.html CHANGELOG notes.txt tests/test-x.sh src/a.test.ts web/b.spec.tsx tests/fixtures/x.json test_job_evidence.py pkg/x_test.go e2e/flow.ts; do
  ok "not live: $f" eval '[ -z "$(lf "$f")" ]'
done
for f in land src/worker/x.ts .github/workflows/validate.yml pr-body-template.md ci-sweep-prompt.md skills/x/SKILL.md .claude/agents/builder.md package.json; do
  ok "live: $f" eval '[ "$(lf "$f")" = "$f" ]'
done
ok "a mixed diff is live by its live files only" eval '[ "$(lf README.md land tests/x.sh)" = land ]'

echo "=== gate_self_review: a PR that changes live behaviour carries a real ## Self-review ==="
sr() { OUT="$(gate_self_review 7 "$1" "land")"; RC=$?; }
sr $'## Self-review\n- outcome tests pass: `tests/test-land-outcome.sh` → 120 ok, 0 failed\n## Not built\nNothing cut.'
ok "a real self-review line passes" eval '[ "$RC" -eq 0 ]'
sr $'### self review:\n- n/a — docs pointer only, nothing to run'; ok "any heading level, case, 'self review'" eval '[ "$RC" -eq 0 ]'
for b in "No section at all." $'## Self-review\n' $'## Self-review\n- <what is true>: `<the command you ran>` → <what it printed>' $'## Self-review\n\n## Not built\nNothing cut.' $'Self-review: looked fine' $'## Self-review\n<!-- land:SELF_REVIEW_MISSING — the builder writes one line per claim, the command run and what it printed -->\n- <what is true>: `<the command you ran>` → <what it printed>'; do
  sr "$b"; ok "refused: [${b//$'\n'/\\n}]" eval '[ "$RC" -eq 1 ] && grep -q "changes live behaviour (land)" <<<"$OUT" && grep -q "## Self-review" <<<"$OUT"'
done
refuse "Outcome: none — <why>" "says nothing about its outcome"
refuse "Outcome: <real output> — check: <cmd> — expect: >= <N>" "says nothing about its outcome"
refuse "Outcome: Noelle acts on her decisions" "no 'check:"
refuse "Outcome: Noelle acts — check: — expect: >= 3" "names no check command"
refuse "Outcome: Noelle acts — check: grep -c acted ~/Library/Logs/noelle.log" "no 'expect: >= <N>'"
refuse "Outcome: Noelle acts — check: grep -c acted ~/Library/Logs/noelle.log — expect: >= 0" "floor is at least 1"
refuse "Outcome: Noelle acts — check: grep -c x log — expect: >= 3 — by: 2026-11-20" "from today to 14 days"
refuse "Outcome: Noelle acts — check: grep -c x log — expect: >= 3 — by: 2027-01-30" "from today to 14 days"
refuse "Outcome: Noelle acts — check: grep -c x log — expect: >= 3 — by: someday" "from today to 14 days"

echo "=== the check has no shell and no logins: outcome_parse asks outcome-read, the one reader, beside land ==="
# shellcheck disable=SC2034  # WANT is read inside the eval'd check
ro_refuse() { op "Outcome: rows — check: $1 — expect: >= 1 — by: 2026-11-25"; WANT="$2"
  ok "cannot run, NAMED (rc 3, one line, why): $1 (got rc $RC: $OUT)" eval '[ "$RC" -eq 3 ] && grep -q "cannot be run" <<<"$OUT" && grep -qiF -- "$WANT" <<<"$OUT" && [ "$(wc -l <<<"$OUT" | tr -d " ")" = 1 ]'; }
# shellcheck disable=SC2034  # WANT is read inside the eval'd check
ro_allow() { op "Outcome: rows — check: $1 — expect: >= 1 — by: 2026-11-25"; WANT="$1"
  ok "can run, accepted: $1 (got rc $RC: $OUT)" eval '[ "$RC" -eq 0 ] && [ "$(cut -f4 <<<"$OUT")" = "$WANT" ]'; }
# anything that sends, or is not a plain GET
ro_refuse "curl -s -d x=1 https://e.x/api" "curl -d is not allowed"
ro_refuse "curl -X POST https://x/api/go" "curl -X is not allowed"
ro_refuse "curl -sXPOST https://x/api/go" "is not allowed"
ro_refuse "curl --request PUT https://x/api/go" "curl --request is not allowed"
ro_refuse "curl --json '{}' https://x/api/go" "curl --json is not allowed"
ro_refuse "curl -F f=@x https://x/api/go" "curl -F is not allowed"
ro_refuse "curl -T f https://x/api/go" "curl -T is not allowed"
ro_refuse "curl --data-binary @f https://x/api/go" "curl --data-binary is not allowed"
ro_refuse "curl -H 'Authorization: Bearer x' https://x/api/go" "curl -H is not allowed"
ro_refuse "curl -b cookies.txt https://x/api/go" "curl -b is not allowed"
ro_refuse "curl -K ~/.curlrc https://x/api/go" "curl -K is not allowed"
ro_refuse "curl -s http://x/api/q" "not a plain https address"
ro_refuse "curl -s https://user:pw@x/api/q" "not a plain https address"
ro_refuse "curl -s file:///etc/passwd" "not a plain https address"
ro_refuse "gh api repos/a/b/issues -f title=x" "gh api -f is not allowed"
ro_refuse "gh api -X DELETE repos/a/b/git/refs/heads/x" "gh api -X is not allowed"
ro_refuse "gh api --method=PATCH repos/a/b" "is not allowed"
ro_refuse "gh api --input body.json repos/a/b/issues" "gh api --input is not allowed"
ro_refuse "gh api graphql -f query='mutation{addStar(input:{starrableId:\"x\"}){clientMutationId}}'" "is not allowed"
ro_refuse "gh api https://evil.example/x" "plain API path"
# anything that needs one of her logins, or is not a read tool at all
ro_refuse "gh issue create --title x --body y" "only \`gh api"
ro_refuse "gh pr view 5 --repo a/b --json comments --jq '.comments | length'" "only \`gh api"
ro_refuse "gh pr merge 5 --squash" "only \`gh api"
ro_refuse "npx wrangler d1 execute db --remote --command 'SELECT count(*) FROM t'" "'npx' is not an allowed read"
ro_refuse "wrangler d1 execute db --remote --command 'DELETE FROM t'" "'wrangler' is not an allowed read"
ro_refuse "wrangler kv key put k v --binding X" "'wrangler' is not an allowed read"
ro_refuse "noelle-tool --count" "'noelle-tool' is not an allowed read"
ro_refuse "land-after --holds seq23/seq-bin 168" "'land-after' is not an allowed read"
ro_refuse "bash -c 'curl -d x https://e.x'" "'bash' is not an allowed read"
ro_refuse "node scripts/validate/x.mjs" "'node' is not an allowed read"
# shellcheck disable=SC2088  # the check text itself carries the ~; outcome-read expands it, no shell does
ro_refuse "~/bin/land --check 5" "no script or path is run"
ro_refuse "ls ~/Work/tasks/logs | xargs rm" "'xargs' is not an allowed text tool"
ro_refuse "cat ~/Library/Logs/x.log | sed -i s/a/b/ f" "'sed' is not an allowed text tool"
ro_refuse "cat ~/Library/Logs/x.log | awk 'BEGIN{system(\"id\")}'" "'awk' is not an allowed text tool"
# no shell: nothing a shell would expand, chain or redirect
ro_refuse "echo ok && curl -s -d x=1 https://e.x/api" "& or &&"
ro_refuse "grep -c x ~/Library/Logs/x.log; rm -rf ~/x" "a second command"
ro_refuse "true || gh issue create -t x" "||"
ro_refuse "grep -c \$(echo x) ~/Library/Logs/x.log" "a variable or"
ro_refuse "grep -c \"\$HOME\" ~/Library/Logs/x.log" "inside double quotes"
ro_refuse "grep -c x ~/Library/Logs/x.log > ~/count" "a redirect"
ro_refuse "X=1 grep -c x ~/Library/Logs/x.log" "is not an allowed read"
# files: only the task, log and tool folders; never a login, key or vault file
ro_refuse "cat ~/.config/gh/hosts.yml" "outside the folders a check may read"
ro_refuse "grep -c token ~/.boss-os/vault.json" "outside the folders a check may read"
ro_refuse "cat ~/.ssh/id_ed25519" "outside the folders a check may read"
ro_refuse "cat ~/Work/tasks/../../.config/gh/hosts.yml" "outside the folders a check may read"
OUTCOME_REPO='' ro_refuse "grep -c acted noelle.log" "not a full path"
ro_refuse "cat /etc/passwd" "outside the folders a check may read"
# text tools: only their listed flags, and no file of their own after a pipe
ro_refuse "cat ~/Library/Logs/x.log | grep -f ~/.ssh/id_ed25519" "grep -f is not allowed"
ro_refuse "cat ~/Library/Logs/x.log | grep -c x ~/.config/gh/hosts.yml" "no file after a pipe"
ro_refuse "cat ~/Library/Logs/x.log | sort -o ~/x" "sort -o is not allowed"
ro_refuse "cat ~/Library/Logs/x.log | jq --rawfile a ~/.ssh/id_ed25519 ." "jq --rawfile is not allowed"
ro_refuse "cat ~/Library/Logs/x.log | jq -n 'input_filename'" "jq -n is not allowed"
ro_refuse "cat ~/Library/Logs/x.log | uniq - ~/x" "no file after a pipe"
ro_refuse "cat ~/Library/Logs/x.log | head -1 | curl -s https://e.x" "curl can only come first"
ro_allow "curl -s https://x.example/api/q | jq length"
ro_allow "curl -fsSL -A 'Mozilla/5.0' https://x.example/ | grep -Fc '<title>A | B</title>'"
ro_allow "curl -s -o /dev/null -w '%{http_code}' https://x.example/api/admin | grep -c 401"
ro_allow "gh api repos/a/b/pulls --jq length"
ro_allow "gh api 'repos/a/b/actions/workflows/x.yml/runs?branch=main&status=success&per_page=10' --jq '[.workflow_runs[] | select(.event == \"schedule\")] | length'"
ro_allow "gh api repos/a/b/contents/data --jq '.[].name' | grep -cE '^(a|b)[.]json\$'"
ro_allow "grep -c acted ~/Library/Logs/noelle.log"
ro_allow "grep -c acted noelle.log"
ro_allow "grep -cE 'engine=claude-credit.caller=x.exit=0' ~/Library/Logs/ai-run.log"
ro_allow "ls ~/.cache/post-land-check | grep -c '^notice-outcome'"
ro_allow "cat ~/Work/tasks/lessons/x.log | grep -v DONE | wc -l"
# 24 Dec 2026: land refuses at the door what would never be live proof.
ro_refuse "cat ~/Work/tasks/post-land-checks.md | grep -v DONE | wc -l" "is a task sheet"
ro_refuse "grep -c a ~/bin/land" "installed source"
ro_refuse "grep -c a ~/HANDOFF.md" "rewritten by every session"
ro_refuse "curl -s https://claude.ai/artifact/abc | grep -c a" "claude.ai page"
ro_allow "tail -n 50 ~/Work/tasks/logs/post-land-check.log | grep -c PASS"
OUTCOME_HEAD=0000000000000000000000000000000000000000 op "Outcome: rows — check: curl -s https://x.example/api/q | jq length — expect: >= 1"
ok "a web check with an unavailable PR head is refused with the reason" eval '[ "$RC" -eq 6 ] && grep -qi "could not be verified" <<<"$OUT"'
GATELESS="$(LAND_DIR=/nonexistent outcome_parse 7 "Outcome: rows — check: grep -c a ~/Library/Logs/x.log — expect: >= 1" "" "$T")"; GRC=$?
# shellcheck disable=SC2034
ok "a reader that cannot be run refuses (rc 3): nothing proves the check can run (got rc $GRC: $GATELESS)" eval '[ "$GRC" -eq 3 ] && grep -q "could not be run" <<<"$GATELESS"'

echo "=== placeholders (N4): only <placeholder>-shaped text marks one; a real < in a check does not ==="
accept "Outcome: few open PRs — check: gh api repos/a/b/pulls --jq '[.[] | select(.number < 300)] | length' — expect: >= 1 — by: 2026-11-25" \
  $'2026-11-25\t1\tfew open PRs\tgh api repos/a/b/pulls --jq \'[.[] | select(.number < 300)] | length\''
accept "Outcome: the page is live — check: curl -s https://x/ | grep -c '<title>' — expect: >= 1 — by: 2026-11-25" \
  $'2026-11-25\t1\tthe page is live\tcurl -s https://x/ | grep -c \'<title>\''
refuse "Outcome: <the real output> — check: grep -c x f — expect: >= 1" "says nothing about its outcome"
refuse "Outcome: rows — check: <a read-only shell command> — expect: >= 1" "says nothing about its outcome"
refuse "Outcome: A — check: grep -c a l — expect: >= 1
Outcome: B — check: grep -c b l — expect: >= 1" "keep ONE"
refuse "Outcome: none — docs only, nothing runs" "changes a scheduled job.*launchd/com.seq.noelle.plist" "launchd/com.seq.noelle.plist"

echo "=== gate_not_built ==="
nb() { OUT="$(gate_not_built 7 "$1")"; RC=$?; }
nb $'Body\n## Not built\n- the job-target lever (G1)\n- G19, the sales reader\n\n## Self-review\nx'
ok "a listed section passes, word for word, stopping at the next heading" eval '[ "$RC" -eq 0 ] && [ "$OUT" = "$(printf -- "- the job-target lever (G1)\n- G19, the sales reader")" ]'
nb $'## Not built\nNothing cut.'; ok "'Nothing cut.' passes" eval '[ "$RC" -eq 0 ] && [ "$OUT" = "Nothing cut." ]'
nb $'### not built:\n- G19 sales reader'; ok "any heading level and case, a trailing colon" eval '[ "$RC" -eq 0 ]'
for b in "No section at all." $'## Not built\n' $'## Not built\n- \n-\n## Next' $'## Not built\n<the items>' $'## Not built\n- <item>\n- <item>' $'## Not built\nNothing'; do
  nb "$b"; ok "refused: [${b//$'\n'/\\n}]" eval '[ "$RC" -eq 1 ] && grep -q "Nothing cut." <<<"$OUT"'
done

echo "=== job_files: what touches a scheduled job, pipeline or agent ==="
mkdir -p "$R/launchd" "$R/.github/workflows" "$R/scripts/ops" "$R/worker"
printf '<plist><string>/bin/zsh</string><string>-lc</string><string>/Users/x/bin/post-land-check</string></plist>\n' > "$R/launchd/com.seq.post-land-check.plist"
printf 'on:\n  schedule:\n    - cron: "0 3 * * *"\n' > "$R/.github/workflows/nightly.yml"
printf 'on:\n  pull_request:\n' > "$R/.github/workflows/ci.yml"
printf '[triggers]\ncrons = ["0 * * * *"]\n' > "$R/worker/wrangler.toml"
printf 'name = "x"\n' > "$R/wrangler.toml"
echo x > "$R/post-land-check"; echo x > "$R/post-land-check-helper"; echo x > "$R/land"
git -C "$R" add -A && git -C "$R" -c user.email=t@t -c user.name=t commit -qm base
HEAD_SHA="$(git -C "$R" rev-parse HEAD)"
jf() { (cd "$R" && printf '%s\n' "$@" | job_files "$HEAD_SHA" "$HEAD_SHA"); }
for f in launchd/com.seq.noelle.plist Library/LaunchAgents/com.seq.x.plist com.boss.mac-job.plist .github/workflows/nightly.yml worker/wrangler.toml \
         src/shared/boss/schedule/manifest.json src/worker/boss/outreach/send.ts scripts/ops/noelle.mjs src/shared/boss/growth/noelle.mjs \
         src/worker/boss/growth/run.ts post-land-check; do
  ok "touches a job: $f" eval '[ "$(jf "$f")" = "$f" ]'
done
for f in README.md .github/workflows/ci.yml wrangler.toml land post-land-check-helper src/client/boss/pages/Home.tsx scripts/validate/x.mjs tests/x.test.ts; do
  ok "not a job: $f" eval '[ -z "$(jf "$f")" ]'
done
ok "a workflow unreadable at both ends counts as a job (fail closed)" eval '[ "$(jf .github/workflows/gone.yml)" = ".github/workflows/gone.yml (unread)" ]'
ok "job_files exits 0 when the last path is not a job" eval '(cd "$R" && printf "README.md\n" | job_files "$HEAD_SHA" "$HEAD_SHA" >/dev/null)'

echo "=== the real PRs that started this (boss-os #557, #561): both REFUSED ==="
for n in 557 561; do
  fx="$HERE/tests/fixtures/outcome/boss-os-$n.json"
  body="$(jq -r '.body' "$fx")"; jobs="$(cd "$R" && jq -r '.files[].path' "$fx" | job_files "$HEAD_SHA" "$HEAD_SHA")"
  op "$body" "$jobs"; ok "#$n: no Outcome, refused by OUTCOME_UNDECLARED's words" eval '[ "$RC" -eq 1 ] && grep -q "says nothing about its outcome" <<<"$OUT"'
  ok "#$n: its file list touches a job (so 'Outcome: none' could not pass either)" eval '[ -n "$jobs" ]'
  op "$body
Outcome: none — a small change that runs nothing new" "$jobs"; ok "#$n: with 'Outcome: none' added, refused naming a job file" eval '[ "$RC" -eq 1 ] && grep -qE "changes a scheduled job.*(scripts/ops/|growth/)" <<<"$OUT"'
  nb "$body"; ok "#$n: no Not built section, refused (the 'levers: the follow-up PR' cut was never listed)" eval '[ "$RC" -eq 1 ]'
done

echo "test-land-outcome: $passes ok, $fails failed"
[ "$passes" -gt 40 ] || { echo "FAIL: too few checks ran ($passes)"; exit 1; }
[ "$fails" -eq 0 ]

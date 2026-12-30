#!/bin/bash
# post-land-check against a fake gh (a comments store per PR) and a fake ai-run (posts the scenario's comment).
# Proves: a missing or unreadable list (post-land-checks.md) is exit 2; nothing due is 0; a form PASS turns its line DONE with the link; a form FAIL
# turns it FAIL, raises a banner and files an issue; no verdict comment (or one from another account, or one older
# than the run) leaves the line DUE and exits 1; every ENG-CHECK runs in ONE ai-run and each PR gets its own verdict;
# --now runs only that PR's FORM-PROOF; a held lock skips the line; ai-run never eats the remaining lines on stdin.
# A final could-not-check is an answer (its own count, never "no verdict"); a run where every due check ended that way
# is red by name (ALL_COULD_NOT_CHECK).
set -uo pipefail
HERE="$(cd "$(dirname "$0")/.." && pwd)"; PLC="${PLC_UNDER_TEST:-$HERE/post-land-check}"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
[ "$(uname)" = Darwin ] || export OUTCOME_READ_NO_SANDBOX_OK=1   # Linux CI has no sandbox-exec; the Mac always uses it
mkdir -p "$W/bin" "$W/store"
cat > "$W/bin/gh" <<'GH'
#!/bin/bash
S="$PLC_STORE"
[ -z "${GH_DOWN:-}" ] || { echo "error connecting to api.github.com" >&2; exit 1; }   # GitHub unreachable
case "$1 $2" in
  "api user") echo "${FAKE_ME:-me}";;
  "api --paginate") f="$S/$(echo "$3" | tr '/' '_').json"; [ -f "$f" ] && cat "$f" || echo '[]';;
  "issue create") [ -z "${ISSUE_CREATE_DOWN:-}" ] || exit 1; echo "$*" >> "$S/issues"; echo "https://github.com/o/site/issues/101";;
  "issue list") [ -z "${ISSUE_LIST_DOWN:-}" ] || exit 1; echo "$*" >> "$S/listed"; cat "$S/open_issues.json" 2>/dev/null || echo '[]';;
  "issue close"|"issue edit"|"issue comment") echo "$*" >> "$S/$2d";;
  "pr view") [ "$3" != "${NO_BODY_PR:-}" ] || exit 1; printf 'A title\n\nPR body text\n'
    case " ${SMALL_PRS:-} " in *" $3 "*) printf 'Review class: none — wording only here\n';; esac
    case " ${MONEY_PRS:-} " in *" $3 "*) printf '**Review class:** money — checkout\n';; esac;;
  "pr diff") [ "$3" != "${NO_DIFF_PR:-}" ] || exit 1; if [ -n "${PR_DIFF:-}" ]; then cat "$PR_DIFF"; else printf 'THE DIFF LINE\n'; fi;;
  "pr comment") [ -z "${GH_COMMENT_FAIL:-}" ] || exit 1   # pr comment <n> --repo <r> --body-file <f>: appended to that PR's comments, as this account
    f="$S/$(echo "repos/$5/issues/$3/comments" | tr '/' '_').json"; [ -f "$f" ] || echo '[]' > "$f"
    jq --rawfile b "$7" --arg u "${FAKE_ME:-me}" --arg t "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" --arg url "https://github.com/$5/pull/$3#code" \
      '. + [{body: $b, user: {login: $u}, created_at: $t, html_url: $url}]' "$f" > "$f.t" && mv "$f.t" "$f"
    echo "https://github.com/$5/pull/$3#code";;
  *) echo "fake gh: $*" >&2; exit 1;;
esac
GH
cat > "$W/bin/ai-run" <<'AI'
#!/bin/bash
# A bare run (AI_RUN_BARE=1: no tools) answers in text into --out, as claude -p would; code posts the verdict.
# Any other run (form proofs, engineering checks) posts the scenario's verdict as a comment itself, as before.
S="$PLC_STORE"; echo x >> "$S/ai-calls"; n="$(wc -l < "$S/ai-calls" | tr -d ' ')"
echo "model=${AI_RUN_CLAUDE_MODEL:-} mcp=${AI_RUN_MCP:-} bare=${AI_RUN_BARE:-} secs=${AI_RUN_MAX_SECS:-} runs=${AI_RUN_MAX_RUNS:-} ignore=${AI_RUN_IGNORE_PAUSE:-}" >> "$S/ai-env"
echo "agy_gemini=${AI_RUN_AGY_GEMINI_MODEL:-}" >> "$S/ai-agy-env"
prompt="${@: -1}"; printf '%s\n' "$prompt" > "$S/ai-prompt"; printf '%s\n' "$prompt" > "$S/ai-prompt-$n"
out=""; net=0; cwd=""; a=("$@"); for ((i = 0; i < ${#a[@]}; i++)); do case "${a[i]}" in --out) out="${a[i+1]}";; --network) net=1;; --cwd) cwd="${a[i+1]}";; esac; done
while IFS= read -r packet; do
  [ -f "$packet" ] && cat "$packet" >> "$S/engineering-evidence"
done < <(sed -n 's/^.*Evidence file: //p' <<<"$prompt")
# Swallow stdin like claude -p would (bounded, so a mutation fails the test instead of hanging it).
timeout 5 cat >/dev/null 2>&1 || true
if [ -n "${AI_RUN_BARE:-}" ]; then
  echo "bare=${AI_RUN_BARE} network=$net cwd=$cwd" >> "$S/ai-how"
  pr="$(grep -oE '[a-z0-9-]+/[a-z0-9-]+#[0-9]+' <<<"$prompt" | head -1)"; pr="${pr##*#}"
  if grep -q "write ONE check" <<<"$prompt"; then vn="INFER_${pr}"; else vn="VERDICT_${pr}"; fi
  [ -z "${!vn:-}" ] || printf '%s\nevidence line\n' "${!vn}" >> "$out"
  exit 0
fi
for key in $(grep -oE '[a-z0-9-]+/[a-z0-9-]+#[0-9]+' <<<"$prompt" | sort -u); do
  repo="${key%#*}"; pr="${key##*#}"; f="$S/$(echo "repos/$repo/issues/$pr/comments" | tr '/' '_').json"
  vn="VERDICT_${pr}"; v="${!vn:-}"; [ -n "$v" ] || continue
  who="${COMMENT_USER:-me}"; when="${COMMENT_AT:-$(date -u '+%Y-%m-%dT%H:%M:%SZ')}"
  jq -n --arg b "$v" --arg u "$who" --arg t "$when" --arg url "https://github.com/$repo/pull/$pr#c" \
    '[{body: $b, user: {login: $u}, created_at: $t, html_url: $url}]' > "$f"
done
AI
# The shared free reader (boss-os scripts/ops/free-read.mjs), as the outcome checks reach it since 27 Nov 2026: the
# instruction in a file, the source on stdin, the answer on stdout. Same scenario variables as the bare run had.
cat > "$W/bin/free-read" <<'FR'
#!/bin/bash
S="$PLC_STORE"; echo x >> "$S/ai-calls"; n="$(wc -l < "$S/ai-calls" | tr -d ' ')"
worker=""; ifile=""; req=""; kind=""; a=("$@"); for ((i = 0; i < ${#a[@]}; i++)); do case "${a[i]}" in --worker) worker="${a[i+1]}";; --instruction-file) ifile="${a[i+1]}";; --require) req="${a[i+1]}";; --kind) kind="${a[i+1]}";; esac; done
src="$(timeout 5 cat)"; prompt="$(cat "$ifile")
$src"
printf '%s\n' "$prompt" > "$S/ai-prompt"; printf '%s\n' "$prompt" > "$S/ai-prompt-$n"
echo "worker=$worker require=$req kind=$kind" >> "$S/ai-how"
pr="$(grep -oE '[a-z0-9-]+/[a-z0-9-]+#[0-9]+' <<<"$prompt" | head -1)"; pr="${pr##*#}"
if grep -q "write ONE check" <<<"$prompt"; then vn="INFER_${pr}"; else vn="VERDICT_${pr}"; fi
[ -n "${!vn:-}" ] || { echo "NAMED STOP [FREE_READER_UNCERTAIN] no usable answer" >&2; exit 3; }
printf '%s\nevidence line\n' "${!vn}"
FR
cat > "$W/bin/free-read-down" <<'FR'
#!/bin/bash
echo x >> "$PLC_STORE/ai-calls"; cat >/dev/null; echo "NAMED STOP [FREE_ALLOWANCE_EXHAUSTED] both free days spent" >&2; exit 3
FR
chmod +x "$W/bin/gh" "$W/bin/ai-run" "$W/bin/free-read" "$W/bin/free-read-down"
export POST_LAND_REPAIR=/usr/bin/true
export POST_LAND_SKIP="$W/no-skip-file" PATH="$W/bin:$PATH" PLC_STORE="$W/store" POST_LAND_AI_RUN="$W/bin/ai-run" POST_LAND_FREE_READ="$W/bin/free-read" POST_LAND_LOG="$W/log" \
  POST_LAND_DUE_FILE="$W/post-land-checks.md" POST_LAND_LOCKS="$W/locks" POST_LAND_NOTIFY="$W/bin/notify" POST_LAND_TASKS="$W/tasks"
printf '#!/bin/bash\necho "$1" >> "%s/store/banners"\n' "$W" > "$W/bin/notify"; chmod +x "$W/bin/notify"
# Open Loops (27 Nov 2026): a stand-in for open-loops-proof.mjs, so no run here ever reaches the live list.
printf '#!/bin/bash\n[ -z "${LOOPS_DOWN:-}" ] || { echo "NAMED STOP [OPEN_LOOPS_UNREACHABLE] down"; exit 75; }\nprintf "%%s|%%s|%%s|%%s\\n" "$1" "$2" "$3" "$4" >> "%s/store/loops"\necho "OPEN_LOOPS CLOSED olp_test"\n' "$W" > "$W/bin/loops"; chmod +x "$W/bin/loops"
export POST_LAND_LOOPS="$W/bin/loops"
# The rows' birth (28 Nov 2026): a stand-in for open-loops-proof.mjs --sync, so no run here ever reaches the live list.
printf '#!/bin/bash\nprintf "%%s\\n" "$1" >> "%s/store/sync"\n[ -z "${SYNC_DOWN:-}" ] || { echo "NAMED STOP [OPEN_LOOPS_UNREACHABLE] could not reach Open Loops"; exit 75; }\necho "OPEN_LOOPS SYNC 1 due, 1 made, 0 had a row"\n' "$W" > "$W/bin/sync"; chmod +x "$W/bin/sync"
export POST_LAND_SYNC="$W/bin/sync"
fails=0; passes=0
check() { local label="$1"; shift; if "$@"; then passes=$((passes+1)); else echo "  FAIL $label"; fails=$((fails+1)); [ -z "${PLC_DEBUG:-}" ] || sed "s/^/    | /" "$W/out" 2>/dev/null | tail -8; fi; }
reset() { rm -rf "$W/store" "$W/locks" "$W/tasks" "$W/post-land-verdicts.log"; mkdir -p "$W/store"; unset VERDICT_1 VERDICT_2 VERDICT_3 VERDICT_4 VERDICT_5 INFER_5 COMMENT_USER COMMENT_AT; }
# The list land writes (27 Nov 2026: ~/Work/tasks/post-land-checks.md; the lines used to sit in HANDOFF's Today).
due_list() { printf '# Post-land checks\n\n%s\n' "$1" > "$W/post-land-checks.md"; }
F1='- FORM-PROOF DUE o/site#1 abc123 — forms: contact form; deployed 23 Nov 2026 10:00 CT; a marked TEST submission on production proves each one'
E2='- ENG-CHECK DUE o/app#2 def456 — landed on green CI with no reviewer'"'"'s PASS (Fast PRs) 23 Nov 2026 10:00 CT; a fresh reviewer checks'
E3='- ENG-CHECK DUE o/app#3 0a0b0c — landed under her bypass 23 Nov 2026 11:00 CT; a fresh reviewer checks'
eng_receipt() { printf '%s\ndetails\n<!-- engineering-check merge: %s -->\n' "$1" "$2"; }
run() { "$PLC" "$@" </dev/null >/dev/null 2>&1; echo $?; }
# The nightly lessons step is a stub here (never her real lessons-pass or a model); tests/test-lessons-pass.sh proves it.
export POST_LAND_LESSONS="$W/bin/lessons"; printf '#!/bin/bash\nexit 0\n' > "$W/bin/lessons"; chmod +x "$W/bin/lessons"

reset; rm -f "$W/post-land-checks.md"
check "a missing list is exit 2" [ "$(run)" = 2 ]
check "…named, never a silent 'nothing due'" eval '"$PLC" </dev/null >"$W/out" 2>&1; grep -q "NAMED STOP \[DUE_FILE_UNREADABLE\]" "$W/out"'
check "…and what was owed is unknown, never nothing" grep -qx "OWED unknown due checks judged" "$W/out"
mkdir "$W/post-land-checks.md"
check "a list that cannot be read (a folder in its place) is exit 2" [ "$(run)" = 2 ]
rmdir "$W/post-land-checks.md"
# The one place: a DUE line that is only in a HANDOFF.md (where they lived until 27 Nov 2026) is not read.
reset; due_list "- something else"; mkdir -p "$W/home"; printf '# H\n<!-- TODAY:START -->\n<!-- JOBS:END -->\n%s\n<!-- TODAY:END -->\n' '- FORM-PROOF DUE o/site#1 abc123 — forms: contact form' > "$W/home/HANDOFF.md"
check "a DUE line only in ~/HANDOFF.md is not read: exit 0, no model call" eval '[ "$(HOME="$W/home" run)" = 0 ] && [ ! -f "$W/store/ai-calls" ] && grep -q "^- FORM-PROOF DUE o/site#1 " "$W/home/HANDOFF.md"'
reset; due_list "- something else"
check "nothing due is exit 0" [ "$(run)" = 0 ]
check "nothing due calls no model" [ ! -f "$W/store/ai-calls" ]
check "nothing due says nothing was owed" eval '"$PLC" </dev/null >"$W/out" 2>&1; grep -qx "NOTHING OWED because no post-land check was due" "$W/out"'

reset; due_list "$F1"; export VERDICT_1="Form proof (production): PASS — contact form TEST 200, stored"
check "form PASS exits 0" [ "$(run)" = 0 ]
check "form PASS turns the line DONE with the link" grep -q '^- FORM-PROOF DONE o/site#1 abc123 .* → https://github.com/o/site/pull/1#c$' "$W/post-land-checks.md"

reset; due_list "$F1"; export VERDICT_1="**Form proof (production): FAIL — 500 from /api/contact**"
check "form FAIL is a result (exit 0)" [ "$(run)" = 0 ]
check "form FAIL turns the line FAIL" grep -q '^- FORM-PROOF FAIL o/site#1 ' "$W/post-land-checks.md"
check "form FAIL files an issue on that repo" grep -q 'issue create --repo o/site' "$W/store/issues"
check "form FAIL raises a banner" grep -q 'BROKEN' "$W/store/banners"
reset; due_list "$F1"; export VERDICT_1="Form proof (production): PASS — x"
check "a judged check is counted: one OWED line, one judged" eval '"$PLC" </dev/null >"$W/out" 2>&1; [ "$(grep -c "^OWED " "$W/out")" -eq 1 ] && grep -qx "OWED 1 due checks judged" "$W/out" && grep -qx "OUTPUT 1 due checks judged" "$W/out"'
reset; due_list "$F1"; unset VERDICT_1
check "a check with no verdict is owed and not done" eval '"$PLC" </dev/null >"$W/out" 2>&1; [ "$(grep -c "^OWED " "$W/out")" -eq 1 ] && grep -qx "OWED 1 due checks judged" "$W/out" && grep -qx "OUTPUT 0 due checks judged" "$W/out"'

reset; due_list "$F1"
check "no verdict comment is exit 1" [ "$(run)" = 1 ]
check "no verdict leaves the line DUE" grep -q '^- FORM-PROOF DUE o/site#1 ' "$W/post-land-checks.md"

# The site that takes the check mark: its form proof is told to mark the submission with this run's id; no other is.
SC="- FORM-PROOF DUE seq23/westpeek-live#7 0123456789abcdef — forms: request"
reset; due_list "$SC"; export VERDICT_7="Form proof (production): PASS — request TEST stored"; run >/dev/null
check "westpeek.live's form proof marks its own submission with a run id the site accepts" eval 'grep -qE "siteCheck=plc-7-0123456-[0-9]{14}$" "$W/store/ai-prompt" && grep -q "checks hidden" "$W/store/ai-prompt" && grep -q "Never put it in the URL" "$W/store/ai-prompt"'
check "…and the log keeps the run id it was asked to send" grep -qE "form proof for seq23/westpeek-live#7 asked to send site check mark plc-7-0123456-[0-9]{14}$" "$POST_LAND_LOG"
reset; due_list "$F1"; export VERDICT_1="Form proof (production): PASS — x"; run >/dev/null
check "…another site's form proof is asked for no mark" eval 'grep -q "clearly marked TEST" "$W/store/ai-prompt" && ! grep -q "siteCheck" "$W/store/ai-prompt"'
unset VERDICT_7
reset; due_list "$F1"; export VERDICT_1="Form proof (production): PASS — x" COMMENT_USER=someone-else
check "another account's comment never counts" [ "$(run)" = 1 ]
reset; due_list "$F1"; export VERDICT_1="Form proof (production): PASS — x" COMMENT_AT="2020-01-01T00:00:00Z"
check "a comment older than the run never counts" [ "$(run)" = 1 ]

F4='- FORM-PROOF DUE o/site#4 fff000 — forms: booking form; deployed 23 Nov 2026 10:05 CT; a marked TEST submission on production proves each one'
reset; due_list "$F1
$F4
$E2
$E3"; export VERDICT_4="Form proof (production): PASS — booking ok" VERDICT_1="Form proof (production): PASS — ok"
VERDICT_2="$(eng_receipt "Engineering check: PASS — read the diff" def456)" VERDICT_3="$(eng_receipt "Engineering check: FAIL — fail 4: old path kept" 0a0b0c)"
export VERDICT_2 VERDICT_3
check "batch exits 0" [ "$(run)" = 0 ]
check "one run per form + ONE engineering run" [ "$(wc -l < "$W/store/ai-calls" | tr -d ' ')" = 3 ]
check "eng PASS is DONE" grep -q '^- ENG-CHECK DONE o/app#2 ' "$W/post-land-checks.md"
check "an accepted receipt logs the verdict, link and exact merge" grep -Fq 'PASS o/app#2 https://github.com/o/app/pull/2#c (engineering merge def456)' "$POST_LAND_LOG"
check "eng FAIL is FAIL" grep -q '^- ENG-CHECK FAIL o/app#3 ' "$W/post-land-checks.md"
check "the second form line, after an ai-run that reads stdin, was still checked" grep -q '^- FORM-PROOF DONE o/site#4 ' "$W/post-land-checks.md"
check "an eng FAIL files no issue" [ ! -f "$W/store/issues" ]
check "an eng FAIL writes its fix sheet: STATUS TODO with the verdict link" grep -q '^STATUS: TODO .*app PR 3.*https://github.com/o/app/pull/3#c$' "$W/tasks/engfix-app-3.md"
check "line 1 names no owner/repo#n, so land-after takes the FIX PR on this sheet" bash -c '! head -1 "$1" | grep -qE "[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+#[0-9]+"' _ "$W/tasks/engfix-app-3.md"
check "the fix sheet names the land that closes it" grep -q 'land-after <fix pr> --task engfix-app-3 --repo o/app' "$W/tasks/engfix-app-3.md"
check "an eng PASS writes no fix sheet" [ ! -e "$W/tasks/engfix-app-2.md" ]
check "the FAIL banner points at the fix sheet" grep -q 'fix sheet' "$W/store/banners"
echo "STATUS: TODO hand-edited" > "$W/tasks/engfix-app-3.md"
due_list "- ENG-CHECK DUE o/app#3 0a0b0c — again"; run >/dev/null
check "an existing fix sheet is never overwritten" grep -qx 'STATUS: TODO hand-edited' "$W/tasks/engfix-app-3.md"
rm -f "$W/store/banners"; due_list ""; run >/dev/null
check "a night with nothing due still banners the open fix" grep -q 'still open.*engfix-app-3' "$W/store/banners"
mkdir -p "$W/tasks/done"; mv "$W/tasks/engfix-app-3.md" "$W/tasks/done/"; rm -f "$W/store/banners"
due_list "- ENG-CHECK DUE o/app#3 0a0b0c — again"; run >/dev/null
check "a landed fix (sheet in done/) ends the banner" bash -c '! grep -q "still open" "$1" 2>/dev/null' _ "$W/store/banners"
check "…and a repeat FAIL never reopens a done fix" [ ! -e "$W/tasks/engfix-app-3.md" ]

reset; due_list "$E2
$E3"
VERDICT_2="$(eng_receipt "Engineering check: PASS — read the diff" def456)" VERDICT_3="$(eng_receipt "Engineering check: PASS — read the diff" 0a0b0c)"
export VERDICT_2 VERDICT_3
check "one unread diff leaves only that PR due" eval '[ "$(NO_DIFF_PR=2 run)" = 1 ] && grep -q "^\- ENG-CHECK DUE o/app#2 " "$POST_LAND_DUE_FILE" && grep -q "^\- ENG-CHECK DONE o/app#3 " "$POST_LAND_DUE_FILE"'
check "the review batch starts with the available PR body and diff" eval 'grep -q "PR body text" "$W/store/engineering-evidence" && grep -q "THE DIFF LINE" "$W/store/engineering-evidence"'

reset; due_list "$E2
$E3"
VERDICT_3="$(eng_receipt "Engineering check: PASS — reviewed anew" 0a0b0c)"
export VERDICT_3
jq -n '[{user:{login:"me"},body:"Engineering check: PASS — previous run\n<!-- engineering-check merge: def456 -->",created_at:"2026-11-23T00:00:00Z",html_url:"https://github.com/o/app/pull/2#receipt"}]' \
  > "$PLC_STORE/repos_o_app_issues_2_comments.json"
jq -n '[{user:{login:"me"},body:"Engineering check: PASS — unrelated merge\n<!-- engineering-check merge: 111111 -->",created_at:"2026-11-23T00:00:00Z",html_url:"https://github.com/o/app/pull/3#wrong"}]' \
  > "$PLC_STORE/repos_o_app_issues_3_comments.json"
check "an earlier verdict for the identical merge is reused without another review" eval '[ "$(run)" = 0 ] && grep -q "^\- ENG-CHECK DONE o/app#2 .*#receipt" "$POST_LAND_DUE_FILE" && ! grep -qF "o/app#2" "$W/store/ai-prompt"'
check "a verdict for a different merge still requires review" eval 'grep -qF "o/app#3" "$W/store/ai-prompt" && grep -q "^\- ENG-CHECK DONE o/app#3 .*#c" "$POST_LAND_DUE_FILE"'
reset; due_list "$E2"
VERDICT_2="Engineering check: PASS — missing receipt"
check "fresh verdict without a merge marker stays DUE" eval '[ "$(VERDICT_2="$VERDICT_2" run)" = 1 ] && grep -q "^- ENG-CHECK DUE o/app#2 " "$POST_LAND_DUE_FILE"'

reset; due_list "$E2"
VERDICT_2="$(eng_receipt "Engineering check: PASS — unrelated merge" 111111)"
check "fresh verdict with the wrong merge marker stays DUE" eval '[ "$(VERDICT_2="$VERDICT_2" run)" = 1 ] && grep -q "^- ENG-CHECK DUE o/app#2 " "$POST_LAND_DUE_FILE"'

reset; due_list "$E2"
jq -n '[{user:{login:"me"},body:"Engineering check: PASS — misplaced receipt\n<!-- engineering-check merge: def456 -->\nmore details",created_at:"2026-11-23T00:00:00Z",html_url:"https://github.com/o/app/pull/2#misplaced"}]' \
  > "$PLC_STORE/repos_o_app_issues_2_comments.json"
check "an earlier merge marker followed by other text is not reused" eval '[ "$(run)" = 1 ] && [ -s "$W/store/ai-calls" ] && grep -q "^- ENG-CHECK DUE o/app#2 " "$POST_LAND_DUE_FILE"'

reset; due_list "$E2"; export VERDICT_2="Engineering check: PASS — unavailable evidence"
check "a batch with no readable evidence spends no model call and stays due" eval '[ "$(NO_DIFF_PR=2 run)" = 1 ] && [ ! -f "$W/store/ai-calls" ] && grep -q "^\- ENG-CHECK DUE o/app#2 " "$POST_LAND_DUE_FILE"'

reset; due_list "$F1
$E2"; export VERDICT_1="Form proof (production): PASS — ok" VERDICT_2="Engineering check: PASS — x"
check "--now exits 0" [ "$(run --now o/site#1)" = 0 ]
check "--now runs only that form" [ "$(wc -l < "$W/store/ai-calls" | tr -d ' ')" = 1 ]
check "--now leaves the engineering line DUE" grep -q '^- ENG-CHECK DUE o/app#2 ' "$W/post-land-checks.md"

reset; due_list "$F1"; export VERDICT_1="Form proof (production): PASS — ok"; mkdir -p "$W/locks/o_site_1.lock"
run >/dev/null
check "a held lock skips the line (no model run)" [ ! -f "$W/store/ai-calls" ]
check "a held lock leaves the line DUE" grep -q '^- FORM-PROOF DUE o/site#1 ' "$W/post-land-checks.md"

reset; due_list "$F1"; export VERDICT_1="Form proof (production): PASS — ok"
"$PLC" --dry-run </dev/null >/dev/null 2>&1
check "--dry-run runs no model" [ ! -f "$W/store/ai-calls" ]

echo "=== OUTCOME-CHECK (rebuilt 27 Nov 2026): no shell, no logins; code reads, a model with NO tools judges, code posts ==="
export POST_LAND_NOTICE="$W/bin/notice" POST_LAND_TODAY=2026-11-25
# The stand-in keeps outcome-notice.mjs's own rule: --text is ONE line of 1 to 300 characters, else it refuses.
# …and its key rule (KEY_RE in outcome-notice.mjs): an outcome key only, else it refuses (exit 2).
printf '#!/bin/bash\n[ -z "${NOTICE_FAIL:-}" ] || exit 1\nprintf "%%s" "$1" | grep -qE "^outcome:[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+#[0-9]+:(working|not-working|not-checked:[0-9]{4}-[0-9]{2}-[0-9]{2})\$" || { echo "outcome-notice: --key must read outcome:<owner/repo>#<pr>:..."; exit 2; }\ncase "$1" in *:working) w=": working — ";; *:not-working) w=": NOT WORKING — ";; *) w=": NOT CHECKED — ";; esac\ncase "$2" in *"$w"*) ;; *) echo "outcome-notice: --text must say $w"; exit 2;; esac\nn="$(printf "%%s" "$2" | python3 -c "import sys; t=sys.stdin.read(); print(len(t) if 0 < len(t) <= 300 and chr(10) not in t else 0)")"\n[ "$n" -gt 0 ] || { echo "outcome-notice: --text is one line of 1 to 300 characters"; exit 2; }\nprintf "%%s\\t%%s\\n" "$1" "$2" >> "%s/store/notices"\n' "$W" > "$W/bin/notice"; chmod +x "$W/bin/notice"
cat > "$W/bin/ai-run-down" <<'AI'
#!/bin/bash
echo x >> "$PLC_STORE/ai-calls"; echo "Claude usage limit reached" >&2; exit 1
AI
chmod +x "$W/bin/ai-run-down"
# The checks read files under a fake home, through the REAL outcome-read (outcome-read's own suite covers the web reads).
H="$W/home"; mkdir -p "$H/Work/tasks/logs" "$H/.config/gh"
printf 'acted 1\nacted 2\nacted 3\nacted 4\n' > "$H/Work/tasks/logs/acted.log"; printf 'one row\n' > "$H/Work/tasks/logs/one.log"; : > "$H/Work/tasks/logs/empty.log"
printf 'oauth_token: gho_FAKE\n' > "$H/.config/gh/hosts.yml"
oline() { printf -- '- OUTCOME-CHECK DUE o/app#5 aaa111 — task:job5 by:%s expect:%s — outcome: Noelle acts on her decisions — check: %s' "${3:-2026-11-25}" "${2:->=3}" "$1"; }
osheet() { export POST_LAND_TASKS; POST_LAND_TASKS="$(mktemp -d "$W/tasks.XXXXXX")"; printf '%s\n## Not built (PR #5, from land)\nNothing cut.\n## End Not built\nGoal: g\n' "${1:-STATUS: LANDED-UNCHECKED o/app#5 aaa111 2026-11-24 — landed, not yet proven: outcome check due 2026-11-25}" > "$POST_LAND_TASKS/job5.md"; }
FOUR='grep -c acted ~/Work/tasks/logs/acted.log'
CJ="$W/store/repos_o_app_issues_5_comments.json"
comments() { jq length "$CJ" 2>/dev/null || echo 0; }
first() { jq -r ".[-1].body" "$CJ" | head -1; }
notices() { if [ -f "$W/store/notices" ]; then wc -l < "$W/store/notices" | tr -d ' '; else echo 0; fi; }
# shellcheck disable=SC2120  # a case may pass flags
orun() { HOME="$H" "$PLC" "$@" </dev/null >"$W/out" 2>&1; echo $?; }
calls() { if [ -f "$W/store/ai-calls" ]; then wc -l < "$W/store/ai-calls" | tr -d ' '; else echo 0; fi; }

reset; osheet; due_list "$(oline "$FOUR")"; export VERDICT_5="Outcome check (live): PASS — saw 4 of 4 decisions acted on. all from today"
check "outcome PASS: exit 0" [ "$(orun)" = 0 ]
check "…ONE model run judged it" [ "$(calls)" = 1 ]
check "…that model was the shared free reader as Danielle, required to carry the verdict line (no tools, no ai-run)" eval 'grep -qx "worker=danielle require=Outcome check (live): kind=3" "$W/store/ai-how" && [ ! -s "$W/store/ai-env" ]'
check "…it was handed the check's real output, the count, and the PR's text" eval 'grep -qx "4" "$W/store/ai-prompt" && grep -q "It counted 4" "$W/store/ai-prompt" && grep -q "PR body text" "$W/store/ai-prompt"'
check "…CODE posted the model's verdict as the PR comment (first line exact)" eval '[ "$(comments)" = 1 ] && [ "$(first)" = "Outcome check (live): PASS — saw 4 of 4 decisions acted on; all from today" ]'
check "…the line in the list is DONE with the comment's link" grep -q '^- OUTCOME-CHECK DONE o/app#5 aaa111 — task:job5 .* → https://github.com/o/app/pull/5#code$' "$W/post-land-checks.md"
check "…the task sheet's line 1 is DONE and it moved to done/" eval 'head -1 "$POST_LAND_TASKS/done/job5.md" | grep -q "^STATUS: DONE o/app#5 aaa111 2026-11-25 — outcome checked live: saw 4 of 4" && [ ! -e "$POST_LAND_TASKS/job5.md" ]'
check "…the Notices line: '<repo> #<pr> <outcome>: working — <seen>', one sentence" \
  grep -qx $'outcome:o/app#5:working\tapp #5 Noelle acts on her decisions: working — saw 4 of 4 decisions acted on; all from today' "$W/store/notices"
check "…no banner on a PASS" [ ! -f "$W/store/banners" ]
check "…the check's raw output went to the local log only" grep -q '^4$' "$W/log"
check "replay: a second run tonight posts no second comment and no second Notices line" eval '[ "$(orun)" = 0 ] && [ "$(calls)" = 1 ] && [ "$(notices)" = 1 ] && [ "$(comments)" = 1 ]'
# 24 Dec 2026: a live PASS does not finish a job whose sheet still lists an open step (Miles phases 5 and 6).
reset; osheet; printf -- '- [todo] p5 | waits: none | build phase 5 | proof: walk it\n' >> "$POST_LAND_TASKS/job5.md"; due_list "$(oline "$FOUR")"
export VERDICT_5="Outcome check (live): PASS — saw 4 of 4 decisions acted on. all from today"; orun >/dev/null
check "a live PASS over an open step: the sheet reads OPEN naming it, and is not moved to done/" eval 'head -1 "$POST_LAND_TASKS/job5.md" | grep -q "^STATUS: OPEN o/app#5 .*1 open: p5" && [ ! -e "$POST_LAND_TASKS/done/job5.md" ]'
# job-steps gives no answer: a live PASS still never writes DONE.
mkdir -p "$W/nojs"; find "$HERE" -maxdepth 1 -type f -exec cp -p {} "$W/nojs/" \;
printf '#!/bin/sh\nexit 1\n' > "$W/nojs/job-steps"; chmod +x "$W/nojs/job-steps"
reset; osheet; due_list "$(oline "$FOUR")"; export VERDICT_5="Outcome check (live): PASS — saw 4 of 4 decisions acted on. all from today"
OLD_PLC="$PLC"; PLC="$W/nojs/post-land-check"; orun >/dev/null; PLC="$OLD_PLC"
check "job-steps gives no answer: the sheet reads OPEN (couldn't check), never DONE" \
  eval 'head -1 "$POST_LAND_TASKS/job5.md" | grep -q "^STATUS: OPEN o/app#5 .*check the open steps" && [ ! -e "$POST_LAND_TASKS/done/job5.md" ]'

reset; osheet; due_list "$(oline "$FOUR" 'count:>=3')"
check "declared live count passes without a model" eval '[ "$(orun)" = 0 ] && [ "$(calls)" = 0 ] && grep -q "^- OUTCOME-CHECK DONE" "$W/post-land-checks.md"'

reset; osheet; due_list "$(oline "$FOUR")"; export VERDICT_5="Outcome check (live): FAIL — saw 0 of 11 decisions acted on; the 4 lines are log headers"
check "outcome model FAIL (count met, meaning wrong): a result, exit 0" [ "$(orun)" = 0 ]
check "the live FAIL enters the repair queue" test -f "$POST_LAND_TASKS/livefix-app-5.md"
check "…the line is FAIL" grep -q '^- OUTCOME-CHECK FAIL o/app#5 ' "$W/post-land-checks.md"
check "…the sheet's line 1 is FAIL and it stays open" eval 'head -1 "$POST_LAND_TASKS/job5.md" | grep -q "^STATUS: FAIL o/app#5 aaa111 2026-11-25 — outcome NOT WORKING: saw 0 of 11"'
check "…the local log keeps the Notices line she reads" grep -q 'Notices: app #5 Noelle acts on her decisions: NOT WORKING — expected at least 3; saw ' "$W/log"
check "…the banner says NOT WORKING: expected, saw, look" grep -q '^NOT WORKING: app #5 Noelle acts on her decisions — expected at least 3; saw 0 of 11 decisions acted on; the 4 lines are log headers; look: https://github.com/o/app/pull/5#code$' "$W/store/banners"
check "…the Notices line says NOT WORKING" grep -qx $'outcome:o/app#5:not-working\tapp #5 Noelle acts on her decisions: NOT WORKING — expected at least 3; saw 0 of 11 decisions acted on; the 4 lines are log headers; look: https://github.com/o/app/pull/5#code' "$W/store/notices"

# A met minimum is never read backwards (peace-be-still #279, 25 Dec 2026): the check counted the link the PR had just
# added, 2 against at least 1, and the model called that link the old behaviour.
LINK="cat ~/Work/tasks/logs/page.log | grep -c 'app-store?ct=teens\"'"
printf '<a href="/go/app-store?ct=teens">en</a>\n<a href="/go/app-store?ct=teens">es</a>\n' > "$H/Work/tasks/logs/page.log"
pdiff() { # $1 the file changed, then its diff lines
  { printf 'diff --git a/%s b/%s\n--- a/%s\n+++ b/%s\n' "$1" "$1" "$1" "$1"; shift; printf '%s\n' "$@"; } > "$W/pr.diff"; export PR_DIFF="$W/pr.diff"; }
NEW='+<a href="/go/app-store?ct=teens">'; OLD='-<a href="/go/app-store?ct=teens&amp;ppid=1">'
backwards() { # $1 check $2 floor
  reset; osheet; due_list "$(oline "$1" "${2:->=1}")"; export VERDICT_5="Outcome check (live): FAIL — counted 2 of the old tracking string"; orun >/dev/null; }
pdiff site/teens.html "$OLD" "$NEW"; backwards "$LINK"
check "a met minimum counting text the PR added: the model's FAIL is not taken (COULDNT-CHECK, never PASS)" eval 'grep -q "^- OUTCOME-CHECK COULDNT o/app#5 " "$W/post-land-checks.md" && first | grep -q "^Outcome check (live): COULDNT-CHECK — the count met the minimum (2, needed 1) for text this change added"'
check "…no NOT WORKING, its note is unread (no worker takes it), and the comment keeps what the model said" eval '! grep -q "NOT WORKING" "$W/store/notices" && grep -qx "Kind: unread" "$POST_LAND_TASKS/livefix-app-5.md" && jq -r ".[-1].body" "$CJ" | grep -q "^The model answered FAIL: counted 2 of the old tracking string"'
check "…and the model was told the minimum is met, so the number is not its call" grep -q "it is MET. Do not judge the number again" "$W/store/ai-prompt"
backwards "$LINK" '>=3'
check "…the same text short of its minimum is still NOT WORKING by code" eval 'grep -q "^- OUTCOME-CHECK FAIL o/app#5 " "$W/post-land-checks.md" && [ "$(calls)" = 0 ]'
pdiff site/teens.html '-<a href="/go/app-store?ct=teens">' "$NEW"; backwards "$LINK"
check "text the PR also removed could be the old behaviour: the model's FAIL stands" grep -q "^- OUTCOME-CHECK FAIL o/app#5 " "$W/post-land-checks.md"
pdiff site/test/cta.test.mjs "$NEW"; backwards "$LINK"
check "text added only to a test file proves nothing: the model's FAIL stands" grep -q "^- OUTCOME-CHECK FAIL o/app#5 " "$W/post-land-checks.md"
pdiff site/teens.html "$NEW"; backwards "cat ~/Work/tasks/logs/acted.log | grep -vc 'app-store?ct=teens\"'"
check "an inverted count (grep -vc) is not that text's presence: the model's FAIL stands" grep -q "^- OUTCOME-CHECK FAIL o/app#5 " "$W/post-land-checks.md"
NO_DIFF_PR=5 backwards "$LINK"
check "a diff that cannot be read: the model's FAIL stands" grep -q "^- OUTCOME-CHECK FAIL o/app#5 " "$W/post-land-checks.md"
unset PR_DIFF

reset; osheet; due_list "$(oline "$FOUR")"; export VERDICT_5="Outcome check (live): FAIL — the promised result is absent"
check "a refused repair handoff leaves the check DUE and the fix sheet open" eval '[ "$(POST_LAND_REPAIR=/usr/bin/false orun)" = 1 ] && [ -f "$POST_LAND_TASKS/livefix-app-5.md" ] && grep -q "^- OUTCOME-CHECK DUE" "$W/post-land-checks.md"'
check "the next run retries handoff using the same reported evidence" eval '[ "$(orun)" = 0 ] && [ "$(comments)" = 1 ] && grep -q "^- OUTCOME-CHECK FAIL" "$W/post-land-checks.md"'

reset; osheet; due_list "$(oline 'grep -c one ~/Work/tasks/logs/one.log')"; export VERDICT_5="Outcome check (live): PASS — fine"
check "below the floor (1 < 3): FAIL by code, exit 0" [ "$(orun)" = 0 ]
check "…no model ran, so no model PASS could count" [ "$(calls)" = 0 ]
check "…code posted the FAIL comment itself, naming the count" eval '[ "$(first)" = "Outcome check (live): FAIL — saw 1, needed at least 3" ]'
check "…the line is FAIL and the Notices line says NOT WORKING" eval 'grep -q "^- OUTCOME-CHECK FAIL o/app#5 " "$W/post-land-checks.md" && grep -q "NOT WORKING — expected at least 3; saw 1, needed at least 3" "$W/store/notices"'
reset; osheet; due_list "$(oline 'grep -c nomatch ~/Work/tasks/logs/acted.log')"; export VERDICT_5="Outcome check (live): PASS — fine"
check "grep -c finding nothing (the Noelle case: 0 acted on) is NOT WORKING by code, never 'could not check'" eval '[ "$(orun)" = 0 ] && grep -q "^- OUTCOME-CHECK FAIL " "$W/post-land-checks.md" && grep -q "NOT WORKING — expected at least 3; saw 0, needed at least 3" "$W/store/notices" && [ "$(calls)" = 0 ]'

# Keep the real provenance path and parser. Supply a fixed scalar at the external read boundary.
cat > "$W/bin/provenance-reader" <<'PYREADER'
#!/usr/bin/env python3
import os, runpy, sys
if sys.argv[1] == "--floor":
    print(0)
else:
    sys.exit(runpy.run_path(os.environ["REAL_OUTCOME_READ"])["main"](sys.argv[1:]))
PYREADER
chmod +x "$W/bin/provenance-reader"
export REAL_OUTCOME_READ="$HERE/outcome-read"
mkdir -p "$H/GitHub/app"
git -C "$H/GitHub/app" init -q
printf 'Serves https://own.example/\n' > "$H/GitHub/app/README.md"
git -C "$H/GitHub/app" add README.md
git -C "$H/GitHub/app" -c user.name=Tester -c user.email=tester@example.test commit -qm "declare the owned site"

# shellcheck disable=SC2034 # The fixture SHA is read in the eval checks.
PROVENANCE_SHA="$(git -C "$H/GitHub/app" rev-parse HEAD)"
provenance_case() {
  reset; osheet; : > "$W/log"
  due_list "$(oline "curl -fsSL https://$1/ | grep -c badge" | sed "s/aaa111/$2/")"
  POST_LAND_OUTCOME_READ="$W/bin/provenance-reader" orun
}

check "foreign host short count is inconclusive and never starts a repair" eval '
  [ "$(provenance_case foreign.example "$PROVENANCE_SHA")" = 1 ] &&
  grep -q "^Outcome check (live): COULDNT-CHECK.*foreign.example" <<<"$(first)" &&
  ! grep -q "NOT WORKING" "$W/store/notices" &&
  grep -q "OUTPUT post-land-check provenance: 1 checks read, 1 foreign, 0 unknown" "$W/log"'
check "own host short count is still NOT WORKING" eval '
  [ "$(provenance_case own.example "$PROVENANCE_SHA")" = 0 ] &&
  grep -q "NOT WORKING" "$W/store/notices" &&
  grep -q "OUTPUT post-land-check provenance: 1 checks read, 0 foreign, 0 unknown" "$W/log"'
check "unknown merge provenance keeps NOT WORKING and logs why" eval '
  [ "$(provenance_case foreign.example 0000aaa)" = 0 ] &&
  grep -q "NOT WORKING" "$W/store/notices" &&
  grep -q "committed tree could not be read" "$W/log" &&
  grep -q "OUTPUT post-land-check provenance: 0 checks read, 0 foreign, 1 unknown" "$W/log"'

reset; osheet; printf 'Report header\n1\n' > "$H/Work/tasks/logs/mixed.log"
due_list "$(oline 'cat ~/Work/tasks/logs/mixed.log')"
check "a number on the last report line is not a measured shortfall: a final COULDN'T CHECK, never NOT WORKING" eval '[ "$(orun)" = 1 ] && grep -q "^- OUTCOME-CHECK COULDNT " "$W/post-land-checks.md" && grep -q "without an explicit count" "$W/store/notices" && ! grep -q "NOT WORKING" "$W/store/notices"'

reset; osheet
cat > "$W/inconclusive-reader" <<'READER'
#!/bin/bash
[ "$1" = --floor ] && [ "$2" = 3 ] || exit 64
echo 'the latest matching attempt is pending, skipped, or superseded'
exit 5
READER
chmod +x "$W/inconclusive-reader"
due_list "$(oline "$FOUR")"
check "a deferred GitHub observation on its by-day is a final COULDN'T CHECK on Notices, without a NOT WORKING" eval '[ "$(POST_LAND_OUTCOME_READ="$W/inconclusive-reader" orun)" = 1 ] && grep -q "^- OUTCOME-CHECK COULDNT " "$W/post-land-checks.md" && grep -q "attempt is pending, skipped, or superseded" "$W/store/notices" && ! grep -q "NOT WORKING" "$W/store/notices"'
check "…and the run's last line names that stop, so the morning list can say why" eval 'tail -1 "$W/out" | grep -q "NAMED STOP \[ALL_COULD_NOT_CHECK\] all 1 check" && ! grep -q "NO_VERDICT" "$W/out"'

echo "=== a final could-not-check is an answer, counted on its own; a run of nothing else is still red ==="
GONE='grep -c acted ~/Work/tasks/logs/gone.log'
reset; osheet; due_list "$F1
$(oline "$GONE")"; export VERDICT_1="Form proof (production): PASS — ok"
check "one could-not-check beside a judged check: exit 0, both counted as answered" eval '[ "$(orun)" = 0 ] && grep -qx "OWED 2 due checks judged" "$W/out" && grep -qx "OUTPUT 2 due checks judged" "$W/out" && ! grep -q "NO_VERDICT\|ALL_COULD_NOT_CHECK\|stay DUE" "$W/out" "$W/store/banners"'
check "…printed and bannered as its own count" eval 'grep -q "could not check: 1 of 2 check(s) due this run ended COULD NOT CHECK" "$W/out" && grep -q "1 of 2 check(s) ended COULD NOT CHECK" "$W/store/banners"'
check "…its Notices line and repair sheet are kept" eval 'grep -q "NOT CHECKED — COULDN.T CHECK" "$W/store/notices" && ls "$POST_LAND_TASKS"/livefix-*.md >/dev/null'
OTHER="$(oline "$GONE" | sed 's/o\/app#5/o\/app#4/; s/task:job5/task:job4/')"
reset; osheet; due_list "$(oline "$GONE")
$OTHER"
check "a checker outage (every due check could-not-check): exit 1, never silent" [ "$(orun)" = 1 ]
check "…named on the last line with the count" eval 'tail -1 "$W/out" | grep -q "NAMED STOP \[ALL_COULD_NOT_CHECK\] all 2 check(s)"'
check "…bannered, with each line's Notices line and repair sheet" eval 'grep -q "all 2 check(s) due ended COULD NOT CHECK" "$W/store/banners" && [ "$(notices)" = 2 ] && [ "$(ls "$POST_LAND_TASKS"/livefix-*.md | wc -l | tr -d " ")" = 2 ]'
reset; osheet; due_list "$(oline "$GONE")
$(oline "$GONE" none | sed 's/o\/app#5/o\/app#4/; s/task:job5/task:job4/')"
check "an Outcome: none line beside an outage does not hide it" eval '[ "$(orun)" = 1 ] && grep -q "ALL_COULD_NOT_CHECK\] all 1 check" "$W/out"'
reset; osheet; due_list "$F1
$(oline "$GONE")"; export VERDICT_1="Form proof (production): NOT PROVEN — timed out"
check "a NOT PROVEN form beside a could-not-check outcome does not hide the outage" eval '[ "$(orun)" = 1 ] && grep -q "ALL_COULD_NOT_CHECK\] all 2 check(s)" "$W/out"'

reset; osheet
cat > "$W/repo-reader" <<'READER'
#!/bin/bash
printf '%s\n' "${OUTCOME_READ_REPO:-unset}" > "$PLC_STORE/reader-repo"; echo 5
READER
chmod +x "$W/repo-reader"; due_list "$(oline "$FOUR")"; POST_LAND_OUTCOME_READ="$W/repo-reader" orun >/dev/null
check "the check is run with the PR's own repo named (a relative path in it is that repo's file)" eval '[ "$(cat "$W/store/reader-repo")" = o/app ]'

for o in "no reader:READER_GONE" "missing file:grep -c acted ~/Work/tasks/logs/gone.log" "empty output:cat ~/Work/tasks/logs/empty.log"; do
  c="${o#*:}"; reset; osheet; due_list "$(oline "$c")"; export VERDICT_5="Outcome check (live): PASS — fine"
  if [ "$c" = READER_GONE ]; then due_list "$(oline "$FOUR")"; export POST_LAND_OUTCOME_READ="$W/nonexistent"; fi
  check "outage (${o%%:*}): exit 1, never PASS" [ "$(orun)" = 1 ]
  # shellcheck disable=SC2034  # read inside the eval string below
  if [ "$c" = READER_GONE ]; then want=0; else want=1; fi   # a check that could not run asks the model once for another; a missing reader never does
  check "…(${o%%:*}) the line is COULDNT (closed), no judge ran, the sheet's line 1 says COULDNT-CHECK" eval 'grep -q "^- OUTCOME-CHECK COULDNT o/app#5 " "$W/post-land-checks.md" && [ "$(calls)" = "$want" ] && head -1 "$POST_LAND_TASKS/job5.md" | grep -q "^STATUS: COULDNT-CHECK o/app#5 aaa111 2026-11-25 — outcome not proven: "'
  check "…(${o%%:*}) the comment says COULDNT-CHECK and the Notices line COULDN'T CHECK, in plain words" eval 'first | grep -q "^Outcome check (live): COULDNT-CHECK — " && grep -qE "^outcome:o/app#5:not-checked:2026-11-25	app #5 Noelle acts on her decisions: NOT CHECKED — COULDN.T CHECK — the check (could not read the live system|printed nothing); look: https://github.com/o/app/pull/5#code$" "$W/store/notices"'
  unset POST_LAND_OUTCOME_READ
done
check "replay of a COULDNT night: the line is closed, so a second run checks nothing and posts no second comment or Notices line" eval '[ "$(orun)" = 0 ] && [ "$(comments)" = 1 ] && [ "$(notices)" = 1 ] && [ "$(calls)" = 1 ]'
export POST_LAND_TODAY=2026-11-27
check "…nor the next night: exactly ONE verdict for the PR, ever" eval '[ "$(orun)" = 0 ] && [ "$(comments)" = 1 ] && [ "$(notices)" = 1 ] && ! grep -q "not-checked:2026-11-27" "$W/store/notices"'
echo "=== overdue (4 Dec 2026): a line past its by-day with no verdict gets ONE final run and closes; silence is impossible ==="
reset; osheet; due_list "$(oline 'grep -c acted ~/Work/tasks/logs/gone.log' '>=3' 2026-11-25)"
check "2 days overdue, the check cannot read: exit 1, a final COULDN'T CHECK, the line closed" eval '[ "$(orun)" = 1 ] && grep -q "^- OUTCOME-CHECK COULDNT o/app#5 " "$W/post-land-checks.md" && grep -q "^outcome:o/app#5:not-checked:2026-11-27	app #5 Noelle acts on her decisions: NOT CHECKED — COULDN.T CHECK — the check could not read the live system; look: " "$W/store/notices"'
check "…and a banner says it was late" grep -q "^COULDN'T CHECK, 2 days late: app #5" "$W/store/banners"
check "…the verdict log has exactly one line for it" eval '[ "$(grep -c " o/app#5 COULDN.T CHECK — the check could not read the live system — " "$W/post-land-verdicts.log")" = 1 ]'
reset; osheet; due_list "$(oline "$FOUR" '>=3' 2026-11-24)"; export VERDICT_5="Outcome check (live): PASS — saw 4 of 4 decisions acted on"
check "3 days overdue and the output shows it working: PASS from the live output (model judged it), DONE" eval '[ "$(orun)" = 0 ] && grep -q "^- OUTCOME-CHECK DONE o/app#5 " "$W/post-land-checks.md" && [ "$(calls)" = 1 ]'
reset; osheet; due_list "$(oline "$FOUR")
- OUTCOME-CHECK DUE o/app#6 bbb — task:x by:soon expect:>=1 — outcome: y — check: z"
check "a DUE line that does not read as land writes it: NAMED STOP, exit 1, never skipped in silence" eval '[ "$(orun)" = 1 ] && grep -q "NAMED STOP \[DUE_LINE_UNREADABLE\] 1 OUTCOME-CHECK DUE line" "$W/out"'
export POST_LAND_TODAY=2026-11-25

reset; osheet; due_list "$(oline "$FOUR")"; unset VERDICT_5
check "Rule 0, the model answered with no verdict line: exit 1" [ "$(orun)" = 1 ]
check "…the line stays DUE and the Notices line says NOT CHECKED" eval 'grep -q "^- OUTCOME-CHECK COULDNT o/app#5 " "$W/post-land-checks.md" && grep -q "COULDN.T CHECK — the checker gave no verdict" "$W/store/notices"'
reset; osheet; due_list "$(oline "$FOUR")"; export VERDICT_5="I think it is probably fine. PASS"
check "…a PASS that is not on the verdict line never counts: exit 1, DUE" eval '[ "$(orun)" = 1 ] && grep -q "^- OUTCOME-CHECK COULDNT " "$W/post-land-checks.md"'
reset; osheet; due_list "$(oline "$FOUR")"
check "Rule 0, the free reader down or its allowance spent: exit 1, line DUE, NOT CHECKED" eval '[ "$(POST_LAND_FREE_READ="$W/bin/free-read-down" orun)" = 1 ] && grep -q "^- OUTCOME-CHECK COULDNT o/app#5 " "$W/post-land-checks.md" && grep -q "COULDN.T CHECK — the checker gave no verdict (it was down, out of its usage limit, or answered nothing)" "$W/store/notices" && ! grep -qi "exit" "$W/store/notices"'
reset; osheet; due_list "$(oline "$FOUR")"; export VERDICT_5="Outcome check (live): COULDNT-CHECK — the output does not say which day"
check "the model says COULDNT-CHECK: exit 1, line DUE, NOT CHECKED with its words" eval '[ "$(orun)" = 1 ] && grep -q "^- OUTCOME-CHECK COULDNT " "$W/post-land-checks.md" && grep -q "COULDN.T CHECK — the output does not say which day" "$W/store/notices"'
reset; osheet; due_list "$(oline "$FOUR")"; export VERDICT_5="Outcome check (live): PASS — saw 4" GH_COMMENT_FAIL=1
check "a PASS whose comment cannot be posted is never DONE: exit 1, DUE" eval '[ "$(orun)" = 1 ] && grep -q "^- OUTCOME-CHECK COULDNT " "$W/post-land-checks.md" && grep -q "COULDN.T CHECK — the verdict could not be posted" "$W/store/notices"'
unset GH_COMMENT_FAIL

echo "=== before the by-day (4 Dec 2026): a scheduled job's first real run proves it early; anything else waits, silently ==="
reset; osheet; due_list "$(oline "$FOUR")"; export VERDICT_5="Outcome check (live): PASS — saw 4" POST_LAND_TODAY=2026-11-24
check "before its by-day, the output already shows it working: PASS posted early, DONE, exit 0" eval '[ "$(orun)" = 0 ] && grep -q "^- OUTCOME-CHECK DONE o/app#5 " "$W/post-land-checks.md" && [ "$(notices)" = 1 ] && [ "$(comments)" = 1 ]'
reset; osheet; due_list "$(oline 'grep -c one ~/Work/tasks/logs/one.log')"; export VERDICT_5="Outcome check (live): PASS — fine"
check "before its by-day, below the floor (the job has not run yet): nothing posted, the line stays DUE, exit 0" eval '[ "$(orun)" = 0 ] && grep -q "^- OUTCOME-CHECK DUE o/app#5 " "$W/post-land-checks.md" && [ "$(notices)" = 0 ] && [ "$(comments)" = 0 ] && grep -q "waits for its by-day 2026-11-25, nothing posted" "$W/out"'
reset; osheet; due_list "$(oline "$FOUR")"
check "before its by-day, the GitHub run is still pending: nothing posted, DUE, exit 0" eval '[ "$(POST_LAND_OUTCOME_READ="$W/inconclusive-reader" orun)" = 0 ] && grep -q "^- OUTCOME-CHECK DUE " "$W/post-land-checks.md" && [ "$(notices)" = 0 ]'
check "…and on its by-day that same pending run is a final COULDN'T CHECK with its reason" eval '[ "$(POST_LAND_TODAY=2026-11-25 POST_LAND_OUTCOME_READ="$W/inconclusive-reader" orun)" = 1 ] && grep -q "^- OUTCOME-CHECK COULDNT " "$W/post-land-checks.md" && grep -q "COULDN.T CHECK — the latest matching attempt is pending" "$W/store/notices"'
export POST_LAND_TODAY=2026-11-25

echo "=== her bypass (expect:infer): the no-tools model WRITES a check; code runs it with the same reader ==="
reset; osheet; due_list "$(oline infer infer)"; export INFER_5="Outcome: decisions acted on
Check: grep -c acted ~/Work/tasks/logs/acted.log
Expect: >= 2" VERDICT_5="Outcome check (live): PASS — saw 4 decisions acted on"
check "infer: the model writes a check, code runs it, the judge passes it: DONE, exit 0" eval '[ "$(orun)" = 0 ] && grep -q "^- OUTCOME-CHECK DONE " "$W/post-land-checks.md" && [ "$(calls)" = 2 ]'
check "…the writer saw the PR's diff and the allowed tools" eval 'grep -q "THE DIFF LINE" "$W/store/ai-prompt-1" && grep -q "No shell runs it" "$W/store/ai-prompt-1"'
check "…writing the prompt runs no stray shell command" eval '! grep -q "command not found" "$W/out"'
check "…the comment names the check code ran" eval 'jq -r ".[-1].body" "$CJ" | grep -qF "Ran: \`grep -c acted ~/Work/tasks/logs/acted.log\`"'
reset; osheet; due_list "$(oline infer infer)"; export INFER_5="Outcome: decisions acted on
Check: grep -c acted ~/Work/tasks/logs/acted.log
Expect: >= 9" VERDICT_5="Outcome check (live): PASS — fine"
check "infer: the model's own floor holds (4 < 9): FAIL by code, the judge never runs" eval '[ "$(orun)" = 0 ] && grep -q "^- OUTCOME-CHECK FAIL " "$W/post-land-checks.md" && [ "$(calls)" = 1 ]'
reset; osheet; due_list "$(oline infer infer)"; export INFER_5="Check: none — the rows are in a D1 table behind a sign-in" VERDICT_5="Outcome check (live): PASS — fine"
check "infer: 'Check: none' is NOT CHECKED with its reason, never PASS" eval '[ "$(orun)" = 1 ] && grep -q "^- OUTCOME-CHECK COULDNT " "$W/post-land-checks.md" && grep -q "COULDN.T CHECK — no check can see its output without a sign-in: the rows are in a D1 table behind a sign-in" "$W/store/notices"'
reset; osheet; due_list "$(oline infer infer)"; export INFER_5="Check: cat ~/.config/gh/hosts.yml
Expect: >= 1" VERDICT_5="Outcome check (live): PASS — fine"
check "infer: a model-written check that reaches for her login is refused, never run: NOT CHECKED, the token never leaves" eval '[ "$(orun)" = 1 ] && grep -q "COULDN.T CHECK — the check was not run, because it needs something outside the allowed read tools" "$W/store/notices" && ! grep -rq gho_FAKE "$W/store" "$W/log" "$W/out"'
reset; osheet; due_list "$(oline infer infer)"; export INFER_5="Expect: >= 1"
check "infer: no Check line: NOT CHECKED" eval '[ "$(orun)" = 1 ] && grep -q "COULDN.T CHECK — the checker gave no check" "$W/store/notices"'

echo "=== a check that cannot run gets ONE replacement, run by the same reader (backlog, 24 Dec 2026) ==="
BAD='grep -c acted ~/Work/tasks/logs/acted.log; true'
reset; osheet; due_list "$(oline "$BAD")"; export INFER_5="Check: $FOUR" VERDICT_5="Outcome check (live): PASS — saw 4"
check "a refused declared check: the model writes one that can run, it is run and judged: DONE, exit 0" eval '[ "$(orun)" = 0 ] && grep -q "^- OUTCOME-CHECK DONE " "$W/post-land-checks.md" && [ "$(calls)" = 2 ]'
check "…the comment says what ran and why the declared one could not" eval 'jq -r ".[-1].body" "$CJ" | grep -qF "Ran: \`$FOUR\` (the check \`$BAD\` could not run: not run: "'
check "…the judge is told how to read a bare count" eval 'grep -q "A bare number is a reading of what the check selected" "$W/store/ai-prompt-2"'
reset; osheet; due_list "$(oline "$BAD" '>=9')"; export INFER_5="Check: $FOUR" VERDICT_5="Outcome check (live): PASS — fine"
check "…the declared floor still holds for the replacement (4 < 9): FAIL by code, no judge" eval '[ "$(orun)" = 0 ] && grep -q "^- OUTCOME-CHECK FAIL " "$W/post-land-checks.md" && [ "$(calls)" = 1 ]'
cat > "$W/live-reader" <<'LR'
#!/bin/bash
[ "$1" != --provenance ] || exit 0
case "$4" in
  *limited*) echo "outcome-read: HTTP 403 (GitHub's limit for reads without a sign-in is used up for this hour)"; exit 4;;
  */down*) echo "outcome-read: HTTP 500"; exit 4;;
  *) echo 4;;
esac
LR
chmod +x "$W/live-reader"
cat > "$W/code-reader" <<'CR'
#!/bin/bash
[ "$1" != --provenance ] || exit 0
case "$4" in *gone.log*) echo "outcome-read: no such file"; exit 4;; *) echo 4;; esac
CR
chmod +x "$W/code-reader"
SITE='curl -fsS https://site.example/down | grep -c a'
reset; osheet; due_list "$(oline "$SITE")"; export INFER_5="Check: gh api repos/o/app/contents/x --jq length" VERDICT_5="Outcome check (live): PASS — fine"
check "a site that is down is never replaced by reading something else: NOT CHECKED, never PASS" eval '[ "$(POST_LAND_OUTCOME_READ="$W/live-reader" orun)" = 1 ] && grep -q "^- OUTCOME-CHECK COULDNT " "$W/post-land-checks.md" && [ "$(calls)" = 1 ] && ! jq -r ".[-1].body" "$CJ" | grep -q "^Ran: "'
reset; osheet; due_list "$(oline "$SITE")"; export INFER_5="Check: curl -fsS https://site.example/page | grep -c a" VERDICT_5="Outcome check (live): PASS — saw 4"
check "…a replacement that reads the same site is used" eval '[ "$(POST_LAND_OUTCOME_READ="$W/live-reader" orun)" = 0 ] && grep -q "^- OUTCOME-CHECK DONE " "$W/post-land-checks.md"'
reset; osheet; due_list "$(oline "$SITE")"; export INFER_5="Check: gh api repos/o/app/contents/x --jq .content | grep -c https://site.example" VERDICT_5="Outcome check (live): PASS — fine"
check "…naming the site in a repo read is not reading the site" eval '[ "$(POST_LAND_OUTCOME_READ="$W/live-reader" orun)" = 1 ] && ! jq -r ".[-1].body" "$CJ" | grep -q "^Ran: "'
reset; osheet; due_list "$(oline 'grep -c acted ~/Work/tasks/logs/gone.log')"; export INFER_5="Check: grep -c acted src/send.js" VERDICT_5="Outcome check (live): PASS — fine"
check "a job's missing log is never replaced by the code that would write it" eval '[ "$(POST_LAND_OUTCOME_READ="$W/code-reader" orun)" = 1 ] && grep -q "^- OUTCOME-CHECK COULDNT " "$W/post-land-checks.md" && ! jq -r ".[-1].body" "$CJ" | grep -q "^Ran: "'
RUNS='gh run list --repo o/app --limit 5 | grep -c success'
reset; osheet; due_list "$(oline "$RUNS")"; export INFER_5="Check: none — no allowed tool can see it" VERDICT_5="Outcome check (live): PASS — fine"
check "a model that says no check can be written leaves the first reason standing: nothing run as a replacement" eval '[ "$(orun)" = 1 ] && grep -q "^- OUTCOME-CHECK COULDNT " "$W/post-land-checks.md" && [ "$(calls)" = 1 ] && ! jq -r ".[-1].body" "$CJ" | grep -q "^Ran: "'
reset; osheet; due_list "$(oline "$RUNS")"; export INFER_5="Check: $RUNS" VERDICT_5="Outcome check (live): PASS — fine"
check "…and the same check handed back is not a replacement" eval '[ "$(orun)" = 1 ] && ! jq -r ".[-1].body" "$CJ" | grep -q "^Ran: "'
reset; osheet; due_list "$(oline "$BAD")"; export INFER_5="Check: $FOUR" VERDICT_5="Outcome check (live): FAIL — the promised result is absent"
check "a same-day second try starts from the DECLARED check again (replacement asked twice), nothing posted on a FAIL" eval '[ "$(POST_LAND_RETRY_SECS=0 orun --same-day o/app#5)" != 2 ] && [ "$(calls)" = 4 ] && [ "$(comments)" = 0 ] && grep -q "^- OUTCOME-CHECK DUE " "$W/post-land-checks.md"'
LIMITED='curl -fsS https://site.example/limited | grep -c a'
reset; osheet; due_list "$(oline "$LIMITED")"
check "GitHub's hourly read limit is a wait, not a verdict: nothing posted, no model, the line stays DUE" eval '[ "$(POST_LAND_OUTCOME_READ="$W/live-reader" orun)" = 0 ] && grep -q "^- OUTCOME-CHECK DUE " "$W/post-land-checks.md" && [ "$(comments)" = 0 ] && [ "$(notices)" = 0 ] && [ "$(calls)" = 0 ] && grep -q "stays DUE" "$W/out"'
reset; osheet; due_list "$(oline "$LIMITED" '>=3' 2026-11-22)"
check "…and three days late it is said: COULDN'T CHECK with the limit, never silent" eval '[ "$(POST_LAND_OUTCOME_READ="$W/live-reader" orun)" = 1 ] && grep -q "^- OUTCOME-CHECK COULDNT " "$W/post-land-checks.md" && grep -q "COULDN.T CHECK — GitHub.s hourly limit" "$W/store/notices"'

echo "=== no shell and no logins: a check is never handed to a shell, and her login files cannot be read ==="
probe="$W/probe-$$"
for o in "curl -d:curl -s -d x=1 https://e.x/api" "&& touch:grep -c acted ~/Work/tasks/logs/acted.log && touch $probe" \
         "\$(touch):grep -c \$(touch $probe) ~/Work/tasks/logs/acted.log" "; touch:grep -c acted ~/Work/tasks/logs/acted.log; touch $probe" \
         "gh pr comment:gh pr comment 5 --body hi" "D1 query:npx wrangler d1 execute db --remote --command 'SELECT 1'" \
         "her gh login:cat ~/.config/gh/hosts.yml" "a script:node -e 1"; do
  reset; osheet; due_list "$(oline "${o#*:}")"; export VERDICT_5="Outcome check (live): PASS — saw 4"
  check "refused (${o%%:*}): exit 1, never run, one replacement asked, no PASS" eval '[ "$(orun)" = 1 ] && [ ! -e "$probe" ] && [ "$(calls)" = 1 ] && grep -q "^- OUTCOME-CHECK COULDNT o/app#5 " "$W/post-land-checks.md"'
  check "…(${o%%:*}) NOT CHECKED in plain words; the comment names why; no token anywhere" eval 'grep -q "COULDN.T CHECK — the check was not run, because it needs something outside the allowed read tools" "$W/store/notices" && jq -r ".[-1].body" "$CJ" | grep -q "^Refused by outcome-read: not run: " && ! grep -rq gho_FAKE "$W/store" "$W/log"'
done
reset; osheet; due_list "$(oline 'curl -s -d x=1 https://e.x/api | wc -l')"
check "--dry-run: a refused check is reported, never run" eval '[ "$(orun --dry-run)" = 0 ] && grep -q "would not be run" "$W/out"'

reset; osheet "STATUS: building o/app#9 x 2026-11-24"; due_list "$(oline "$FOUR")"; export VERDICT_5="Outcome check (live): PASS — saw 4"
check "a sheet whose line 1 names another PR is never changed" eval '[ "$(orun)" = 0 ] && head -1 "$POST_LAND_TASKS/job5.md" | grep -qx "STATUS: building o/app#9 x 2026-11-24"'
reset; osheet; due_list "$(oline "$FOUR")
$F1"; export VERDICT_5="Outcome check (live): PASS — saw 4" VERDICT_1="Form proof (production): PASS — ok"
check "--now <form key> never runs an outcome check" eval '[ "$(orun --now o/site#1)" = 0 ] && grep -q "^- OUTCOME-CHECK DUE " "$W/post-land-checks.md" && [ "$(calls)" = 1 ]'
reset; osheet; due_list "$(oline "$FOUR")"; export VERDICT_5="Outcome check (live): PASS — saw 4 replies, one from someone@example.com"
check "Boss OS down (Notices write fails): NAMED STOP, exit 1, says COULDN'T CHECK posted, never DONE; the line stays DUE" eval '[ "$(NOTICE_FAIL=1 orun)" = 1 ] && grep -q "NOTICE_UNWRITTEN" "$W/out" && grep -q "COULDN.T CHECK posted for o/app#5" "$W/out" && grep -q "^- OUTCOME-CHECK DUE " "$W/post-land-checks.md" && [ ! -e "$W/post-land-verdicts.log" ]'
check "…the next run posts that SAME verdict: no second check, no second comment, then DONE" eval '[ "$(orun)" = 0 ] && [ "$(calls)" = 1 ] && [ "$(comments)" = 1 ] && [ "$(notices)" = 1 ] && grep -q "^- OUTCOME-CHECK DONE " "$W/post-land-checks.md" && grep -q "decided on an earlier run (PASS)" "$W/out"'
reset; osheet; due_list "$(oline "$FOUR")"; export VERDICT_5="Outcome check (live): PASS — saw 4 replies, one from someone@example.com"
check "private data: an address the model wrote is masked in the comment, the Notices line and the sheet" eval '[ "$(orun)" = 0 ] && grep -q "one from \[email\]" "$W/store/notices" && ! grep -q "@example.com" "$W/store/notices" "$POST_LAND_TASKS/done/job5.md" "$CJ"'

# HER PAUSE (25 Nov 2026; narrowed 4 Dec 2026): a skip-until date holds the checks that run on her Claude usage (ai-run form
# proofs and engineering checks); outcome checks still run on the reading order and post, so a pause never leaves a land unjudged.
reset; osheet; due_list "$(oline "$FOUR")
$F1
$E2"; export VERDICT_5="Outcome check (live): PASS — saw 4" VERDICT_1="Form proof (production): PASS — ok" VERDICT_2="Engineering check: PASS — fine"
echo 2999-01-01 > "$W/skip"
check "paused: no ai-run (Claude) check runs and the form and engineering lines stay DUE" eval '[ "$(POST_LAND_SKIP="$W/skip" orun)" = 0 ] && [ ! -e "$W/store/ai-env" ] && grep -q "PAUSED by the owner" "$W/out" && grep -q "^- FORM-PROOF DUE o/site#1 " "$W/post-land-checks.md" && grep -q "^- ENG-CHECK DUE o/app#2 " "$W/post-land-checks.md"'
check "…but the outcome check still ran and posted its verdict (DONE)" grep -q "^- OUTCOME-CHECK DONE o/app#5 " "$W/post-land-checks.md"
reset; due_list "$F1"; export VERDICT_1="Form proof (production): PASS — ok"
check "paused: land's --now form proof is paused too (no ai-run, DUE kept)" eval '[ "$(POST_LAND_SKIP="$W/skip" orun --now o/site#1)" = 0 ] && [ "$(calls)" = 0 ] && grep -q "PAUSED by the owner" "$W/out" && grep -q "^- FORM-PROOF DUE o/site#1 " "$W/post-land-checks.md"'
check "…and POST_LAND_FORCE=1 runs one anyway" eval '! POST_LAND_FORCE=1 POST_LAND_SKIP="$W/skip" HOME="$H" "$PLC" </dev/null 2>&1 | grep -q PAUSED'
echo 2000-01-01 > "$W/skip"
reset; osheet; due_list "$(oline "$FOUR")"; export VERDICT_5="Outcome check (live): PASS — saw 4"
check "…an expired skip date runs the checks as usual" eval '[ "$(POST_LAND_SKIP="$W/skip" orun)" = 0 ] && ! grep -q "PAUSED" "$W/out" && grep -q "^- OUTCOME-CHECK DONE " "$W/post-land-checks.md"'
# USAGE SAVER (27 Nov 2026): every ai-run checker is the cheap kind: Sonnet, 15 minutes, 200 a day, no connectors; outcome verdicts use the free reader.
reset; due_list "$F1
$E2"; export VERDICT_1="Form proof (production): PASS — contact form received" VERDICT_2="Engineering check: PASS — fine"; run >/dev/null
check "every ai-run checker (engineering checks, form proofs) asks for Sonnet, its caps, and no connectors" eval '[ -s "$PLC_STORE/ai-env" ] && ! grep -vE "^model=sonnet mcp=none bare= secs=900 runs=200 ignore=1$" "$PLC_STORE/ai-env" | grep -q .'
reset; rm -f "$PLC_STORE/ai-env"; due_list "$(for i in 11 12 13 14 15; do echo "- ENG-CHECK DUE o/app#$i 0a0b$i — landed under her bypass 23 Nov 2026 11:00 CT; a fresh reviewer checks"; done)"; run >/dev/null
check "a batch of 5 engineering checks gets 5 minutes a PR (1500 s), not one 900 s cap (seq-bin#184)" grep -q " secs=1500 " "$PLC_STORE/ai-env"
echo "=== Open Loops 'Landed, waiting on proof' (27 Nov 2026): PASS closes, FAIL returns, unknown or an outage touches nothing ==="
reset; osheet; due_list "$(oline "$FOUR")"; export VERDICT_5="Outcome check (live): PASS — saw 4 of 4 decisions acted on"
check "PASS: the rows waiting on o/app#5 are handed PASS, what it saw and the day" eval '[ "$(orun)" = 0 ] && grep -qx "o/app#5|PASS|saw 4 of 4 decisions acted on|2026-11-25" "$W/store/loops"'
check "…and the log names the row it closed" grep -q "open-loops: OPEN_LOOPS CLOSED olp_test" "$W/log"
reset; osheet; due_list "$(oline 'grep -c one ~/Work/tasks/logs/one.log')"
check "FAIL (code, below the floor): the rows are handed FAIL with what it saw" eval '[ "$(orun)" = 0 ] && grep -qx "o/app#5|FAIL|saw 1, needed at least 3|2026-11-25" "$W/store/loops"'
reset; osheet; due_list "$(oline "$FOUR")"; export VERDICT_5="Outcome check (live): COULDNT-CHECK — the output does not say which day"
check "COULDNT-CHECK (final): the rows go back to the main list as COULDNT, with its words" eval '[ "$(orun)" = 1 ] && grep -qx "o/app#5|COULDNT|the output does not say which day|2026-11-25" "$W/store/loops"'
reset; osheet; due_list "$(oline "$FOUR")"; export VERDICT_5="Outcome check (live): PASS — saw 4 of 4 decisions acted on"
check "Open Loops down on a PASS: the verdict stands (DONE, exit 0), NAMED STOP in the log" eval '[ "$(LOOPS_DOWN=1 orun)" = 0 ] && grep -q "^- OUTCOME-CHECK DONE o/app#5 " "$W/post-land-checks.md" && grep -q "NAMED STOP \[OPEN_LOOPS_UNREACHABLE\] the Open Loops rows waiting on o/app#5 were not updated" "$W/out"'
check "…and her Notices line says the row was left as it was" grep -q "working — saw 4 of 4 decisions acted on (Open Loops could not be reached: a row waiting on this PR was left as it was)" "$W/store/notices"
echo "=== Notices (28 Nov 2026): a long, two-line reason is sent as ONE line of at most 300 characters, its link kept ==="
reset; osheet; due_list "$(oline "$FOUR")"
LONG="$(python3 -c 'print("the output lists files but not their contents " * 7)')"
export VERDICT_5="Outcome check (live): COULDNT-CHECK — $LONG
second line of the reason"
check "a 600-character reason: the Notices line is written (no NOTICE_UNWRITTEN), one line, at most 300 characters" \
  eval '[ "$(orun)" = 1 ] && ! grep -q "NOTICE_UNWRITTEN" "$W/out" && [ "$(notices)" = 1 ] && [ "$(cut -f2 "$W/store/notices" | python3 -c "import sys; print(len(sys.stdin.read().rstrip(chr(10))))")" -le 300 ]'
check "…it keeps where to look and marks the cut with …" eval 'cut -f2 "$W/store/notices" | grep -qE "COULDN.T CHECK — the output lists files.*…; look: https://github.com/o/app/pull/5#code$"'
check "…the full text stays in the local log" grep -q "Notices (full text, sent cut to one line of" "$W/log"
reset; osheet; due_list "$(oline "$FOUR")"; export VERDICT_5="Outcome check (live): PASS — saw 4 of 4 decisions acted on"
check "…a short line is sent exactly as written" eval '[ "$(orun)" = 0 ] && grep -qx $'"'"'outcome:o/app#5:working\tapp #5 Noelle acts on her decisions: working — saw 4 of 4 decisions acted on'"'"' "$W/store/notices"'

echo "=== Open Loops rows' birth RETIRED (18 Dec 2026): no nightly run, --now or --dry-run makes an Open Loops row ==="
check "nightly: the sync is never run" eval '[ "$(orun)" = 0 ] && [ ! -e "$W/store/sync" ]'
check "--now never syncs" eval '[ "$(orun --now o/site#1)" = 0 ] && [ ! -e "$W/store/sync" ]'
check "--dry-run never syncs" eval '[ "$(orun --dry-run)" = 0 ] && [ ! -e "$W/store/sync" ]'
echo "=== same-day fast check: retry once, post a PASS early, and let the nightly check decide any remaining DUE line ==="
cat > "$W/flaky-reader" <<'READER'
#!/bin/bash
[ "$1" != --provenance ] || exec "$REAL_OUTCOME_READ" "$@"
echo x >> "$PLC_STORE/reads"; n="$(wc -l < "$PLC_STORE/reads" | tr -d ' ')"
if [ "$n" -le "${FLAKY_FAILS:-1}" ]; then echo "could not read: the page answered 404 (the deploy is still going out)"; exit 4; fi
echo 5
READER
chmod +x "$W/flaky-reader"
reads() { if [ -f "$W/store/reads" ]; then wc -l < "$W/store/reads" | tr -d ' '; else echo 0; fi; }
export POST_LAND_RETRY_SECS=0
reset; osheet; due_list "$(oline "$FOUR" '>=3' 2026-11-25)
$F1
$E2"; export VERDICT_5="Outcome check (live): PASS — saw 5 on the live page" VERDICT_1="Form proof (production): PASS — ok" VERDICT_2="Engineering check: PASS — fine"
check "same-day, the first read fails (deploy still going out), the retry reads it: PASS, exit 0" eval '[ "$(POST_LAND_OUTCOME_READ="$W/flaky-reader" orun --same-day o/app#5)" = 0 ] && [ "$(reads)" = 2 ] && grep -q "^- OUTCOME-CHECK DONE o/app#5 " "$W/post-land-checks.md"'
check "…ONE comment and ONE Notices line (the failed first try posted nothing)" eval '[ "$(comments)" = 1 ] && [ "$(notices)" = 1 ] && grep -q "same-day first try: COULDNT" "$W/out"'
check "…only that line: the form proof and engineering check stay DUE, no ai-run, no sync" eval 'grep -q "^- FORM-PROOF DUE o/site#1 " "$W/post-land-checks.md" && grep -q "^- ENG-CHECK DUE o/app#2 " "$W/post-land-checks.md" && [ ! -e "$W/store/ai-env" ] && [ ! -e "$W/store/sync" ]'
check "…the verdict log greps it: one PASS line" eval '[ "$(grep -c " o/app#5 PASS — saw 5 on the live page — https://github.com/o/app/pull/5#code" "$W/post-land-verdicts.log")" = 1 ]'
check "…a second same-day start (a replay) posts nothing more" eval '[ "$(POST_LAND_OUTCOME_READ="$W/flaky-reader" orun --same-day o/app#5)" = 0 ] && [ "$(comments)" = 1 ] && [ "$(notices)" = 1 ]'
reset; osheet; due_list "$(oline "$FOUR" '>=3' 2026-11-25)"; export VERDICT_5="Outcome check (live): PASS — saw 5"
check "same-day, both reads are inconclusive: exactly two reads, exit 0" eval '[ "$(FLAKY_FAILS=9 POST_LAND_OUTCOME_READ="$W/flaky-reader" orun --same-day o/app#5)" = 0 ] && [ "$(reads)" = 2 ]'
check "…the line stays DUE with no comment or notice" eval 'grep -q "^- OUTCOME-CHECK DUE o/app#5 " "$W/post-land-checks.md" && [ "$(comments)" = 0 ] && [ "$(notices)" = 0 ]'
check "…the live proof marker records the deferral" grep -Fq "waits for tonight's run, nothing posted" "$W/log"
reset; osheet; due_list "$(oline "$FOUR" '>=3' 2026-11-25)"; export VERDICT_5="Outcome check (live): PASS — saw 5"
check "same-day, the first read already works: PASS with no retry (one read)" eval '[ "$(FLAKY_FAILS=0 POST_LAND_OUTCOME_READ="$W/flaky-reader" orun --same-day o/app#5)" = 0 ] && [ "$(reads)" = 1 ]'
printf '#!/bin/bash\nprintf "%%s\\n" "$1" >> "$PLC_STORE/repairs"\n' > "$W/bin/repair"; chmod +x "$W/bin/repair"
printf '#!/bin/bash\necho 0\n' > "$W/zero-reader"; chmod +x "$W/zero-reader"
reset; osheet; due_list "$(oline "grep -c nomatch ~/Work/tasks/logs/acted.log" '>=3' 2026-11-25)"
check "same-day, a count of zero stays DUE, exit 0" eval '[ "$(POST_LAND_REPAIR="$W/bin/repair" POST_LAND_OUTCOME_READ="$W/zero-reader" orun --same-day o/app#5)" = 0 ] && grep -q "^- OUTCOME-CHECK DUE o/app#5 " "$W/post-land-checks.md"'
check "…there is no comment, notice, or recorded verdict" eval '[ "$(comments)" = 0 ] && [ "$(notices)" = 0 ] && [ ! -s "$W/post-land-verdicts.log" ]'
check "…there is no fix sheet or repair handoff" eval '[ ! -e "$POST_LAND_TASKS/livefix-app-5.md" ] && [ ! -e "$W/store/repairs" ]'
check "nightly on the by-day, a count still at zero becomes a final FAIL" eval '[ "$(POST_LAND_REPAIR="$W/bin/repair" POST_LAND_OUTCOME_READ="$W/zero-reader" orun)" = 0 ] && grep -q "^- OUTCOME-CHECK FAIL o/app#5 " "$W/post-land-checks.md"'
check "…the nightly run posts one verdict and starts one repair" eval '[ "$(comments)" = 1 ] && [ "$(notices)" = 1 ] && grep -q "^outcome:o/app#5:not-working" "$W/store/notices" && [ -f "$POST_LAND_TASKS/livefix-app-5.md" ] && [ "$(cat "$W/store/repairs")" = "o/app#5" ]'
check "…a nightly replay posts no second verdict or repair" eval '[ "$(POST_LAND_REPAIR="$W/bin/repair" orun)" = 0 ] && [ "$(comments)" = 1 ] && [ "$(notices)" = 1 ] && [ "$(cat "$W/store/repairs")" = "o/app#5" ]'
unset POST_LAND_RETRY_SECS

echo "=== Outcome: none (4 Dec 2026): a land that declared no outcome still ends in ONE posted verdict ==="
reset; osheet "STATUS: PASS o/app#5 aaa111 2026-11-25"
due_list "- OUTCOME-CHECK DUE o/app#5 aaa111 — task:job5 by:2026-11-25 expect:none — outcome: none — two operator scripts run by hand on the preview — check: none"
check "expect:none: a final COULDN'T CHECK posted on the PR, no check run, no model; quiet: exit 0, nothing on her Notices line (5 Dec 2026)" eval '[ "$(orun --same-day o/app#5)" = 0 ] && [ "$(calls)" = 0 ] && grep -q "^- OUTCOME-CHECK COULDNT o/app#5 " "$W/post-land-checks.md" && ! grep -q "outcome:o/app#5" "$W/store/notices" 2>/dev/null'
check "…the PR comment says nothing was checked live" eval 'first | grep -q "^Outcome check (live): COULDNT-CHECK — no live outcome was declared" && jq -r ".[-1].body" "$CJ" | grep -q "Nothing was checked live"'

echo "=== outage: GitHub unreachable ends COULDN'T CHECK and exit 1, never PASS ==="
cat > "$W/gh-down-reader" <<'READER'
#!/bin/bash
echo "could not read: api.github.com did not answer"; exit 4
READER
chmod +x "$W/gh-down-reader"
reset; osheet; due_list "$(oline "gh api repos/o/app/actions/runs --jq .total_count")"; export VERDICT_5="Outcome check (live): PASS — fine"
check "GitHub down: exit 1, no model, the Notices line says COULDN'T CHECK, nothing says PASS or working" eval '[ "$(GH_DOWN=1 POST_LAND_OUTCOME_READ="$W/gh-down-reader" orun)" = 1 ] && [ "$(calls)" = 0 ] && grep -q "COULDN.T CHECK — the check could not read the live system; look: (comment not posted)" "$W/store/notices" && ! grep -qE "working|PASS" "$W/store/notices" && ! grep -q "^- OUTCOME-CHECK DONE" "$W/post-land-checks.md"'
reset; osheet; due_list "$(oline "$FOUR")"; export VERDICT_5="Outcome check (live): PASS — saw 4"
check "GitHub down while the read itself worked: the PASS cannot be posted, so it is COULDN'T CHECK, never PASS" eval '[ "$(GH_DOWN=1 orun)" = 1 ] && grep -q "COULDN.T CHECK — the verdict could not be posted to the PR" "$W/store/notices" && ! grep -q "^- OUTCOME-CHECK DONE" "$W/post-land-checks.md"'

echo "=== the 5-minute limit: a check that runs past it is NOT CHECKED, never a count ==="
printf '#!/bin/bash\nsleep 5; echo 4\n' > "$W/slow-reader"; chmod +x "$W/slow-reader"
reset; osheet; due_list "$(oline "$FOUR")"; export VERDICT_5="Outcome check (live): PASS — saw 4"
check "a check past its time limit (1s injected, stands in for 300s): exit 1, one replacement asked, NOT CHECKED in plain words" eval '[ "$(POST_LAND_CHECK_SECS=1 POST_LAND_OUTCOME_READ="$W/slow-reader" orun)" = 1 ] && [ "$(calls)" = 1 ] && grep -q "^- OUTCOME-CHECK COULDNT o/app#5 " "$W/post-land-checks.md" && grep -q "NOT CHECKED — COULDN.T CHECK — the check took longer than 5 minutes and was stopped" "$W/store/notices"'
rm -f "$W/skip"
echo "=== a lessons-pass that does not finish is named on her morning Notices, with a key outcome-notice accepts ==="
reset; due_list ""; printf '#!/bin/bash\nexit 3\n' > "$W/bin/lessons"
"$PLC" </dev/null >"$W/out" 2>&1
check "the stop is named in the log (exit 3)" grep -q 'NAMED STOP \[LESSONS_NOT_WRITTEN\] lessons-pass did not finish (exit 3)' "$W/out"
check "…the Notices line was written (never NOTICE_UNWRITTEN)" eval '! grep -q NOTICE_UNWRITTEN "$W/out" && grep -q "nightly lessons pass for 2026-11-25: NOT CHECKED" "$W/store/notices"'
check "…under an outcome key for that day" grep -qE '^outcome:seq23/seq-bin#[0-9]+:not-checked:2026-11-25'$'\t' "$W/store/notices"
printf '#!/bin/bash\nexit 0\n' > "$W/bin/lessons"
reset; due_list ""; "$PLC" </dev/null >"$W/out" 2>&1
check "a lessons-pass that finishes writes no lessons line" eval '! grep -q "lessons pass" "$W/store/notices" 2>/dev/null && ! grep -q LESSONS_NOT_WRITTEN "$W/out"'

unset POST_LAND_TASKS POST_LAND_NOTICE POST_LAND_TODAY

echo "=== the date is taken once, at the start: a run that passes midnight keeps its day (26 Dec 2026) ==="
# A stand-in clock: only the two date-only reads answer from $W/clock; every other call goes to the real date.
mkdir -p "$W/clockbin"
printf '#!/bin/bash\ncase "$*" in +%%F|+%%Y-%%m-%%d) cat "%s/clock" ;; *) exec %s "$@" ;; esac\n' "$W" "$(command -v date)" > "$W/clockbin/date"
# The long step (the form proof, then the lessons pass) is where midnight goes by.
printf '#!/bin/bash\necho 2026-11-25 > "%s/clock"\nexec "%s/bin/ai-run" "$@"\n' "$W" "$W" > "$W/clockbin/ai-run"
printf '#!/bin/bash\necho 2026-11-25 > "%s/clock"\nexit 3\n' "$W" > "$W/clockbin/lessons"
printf '#!/bin/bash\necho 0\n' > "$W/clockbin/zero-reader"
chmod +x "$W/clockbin/"*
late_run() { PATH="$W/clockbin:$PATH" POST_LAND_AI_RUN="$W/clockbin/ai-run" POST_LAND_OUTCOME_READ="$W/clockbin/zero-reader" orun; }
export POST_LAND_NOTICE="$W/bin/notice"
reset; osheet; due_list "$F1
$(oline "$FOUR" '>=3' 2026-11-25)"; export VERDICT_1="Form proof (production): PASS — ok"; echo 2026-11-24 > "$W/clock"
check "started the evening before the by-day, past midnight by the outcome step: exit 0" [ "$(late_run)" = 0 ]
check "…the clock really moved during the run" grep -qx 2026-11-25 "$W/clock"
check "…the check due the next day stays DUE: no comment, no Notices line, no fix sheet" eval 'grep -q "^- OUTCOME-CHECK DUE o/app#5 " "$W/post-land-checks.md" && [ "$(comments)" = 0 ] && [ "$(notices)" = 0 ] && [ ! -e "$POST_LAND_TASKS/livefix-app-5.md" ]'
reset; due_list ""; echo 2026-11-24 > "$W/clock"
POST_LAND_LESSONS="$W/clockbin/lessons" late_run >/dev/null
check "…a lessons pass that stops after midnight is named for the day the run started" grep -qE '^outcome:seq23/seq-bin#[0-9]+:not-checked:2026-11-24'$'\t' "$W/store/notices"
unset POST_LAND_NOTICE POST_LAND_TASKS

echo "=== no desktop pop-up (her ruling 5 Dec 2026) ==="
check "post-land-check never calls osascript; alerts go to a file" eval '! grep -q osascript "$(dirname "$0")/../post-land-check" && grep -q "post-land-alerts.md" "$(dirname "$0")/../post-land-check"'

KINDS="$(grep -rhE '^Kind: ' "$W" --include='*fix-*.md' | sort -u | paste -sd' ' -)"
check "each fix sheet says which kind it is, for the repair's order (saw: $KINDS)" eval '[[ "$KINDS" == *"Kind: live"* && "$KINDS" == *"Kind: unread"* ]]'

echo "=== the repair follows the check, however it ends (13 Dec 2026) ==="
printf '#!/bin/bash\necho "$*" >> "%s/repair-calls"\n' "$W" > "$W/fake-night-repair"; chmod +x "$W/fake-night-repair"; export POST_LAND_NIGHT_REPAIR="$W/fake-night-repair"
check "an unreadable list: the repair still starts, and is told the check failed" eval 'POST_LAND_DUE_FILE="$W/nowhere.md" "$PLC" </dev/null >/dev/null 2>&1; [ "$(cat "$W/repair-calls")" = "run --check-rc 2" ]'
: > "$W/repair-calls"; echo "# list" > "$W/empty-list.md"
check "a night with nothing due starts it once, told 0" eval 'POST_LAND_DUE_FILE="$W/empty-list.md" "$PLC" </dev/null >/dev/null 2>&1; [ "$(cat "$W/repair-calls")" = "run --check-rc 0" ]'
: > "$W/repair-calls"
check "land's own single check and a dry run never start it" eval 'POST_LAND_DUE_FILE="$W/empty-list.md" "$PLC" --now seq23/x#1 </dev/null >/dev/null 2>&1; POST_LAND_DUE_FILE="$W/empty-list.md" "$PLC" --dry-run </dev/null >/dev/null 2>&1; [ ! -s "$W/repair-calls" ]'
check "post-land-check asks for no slot itself: night-repair takes one per worker" eval '! grep -vE "^ *#" "$(dirname "$0")/../post-land-check" | grep -q "mac-window"'
unset POST_LAND_NIGHT_REPAIR

# Engineering check chunking + 0-verdict circuit breaker + AGY Gemini step-down (14 Dec 2026)
reset; rm -f "$PLC_STORE/ai-env" "$PLC_STORE/ai-agy-env" "$PLC_STORE/ai-calls"
due_list "$(for i in 21 22 23 24 25 26 27; do echo "- ENG-CHECK DUE o/app#$i 0a0b$i — landed under her bypass 14 Dec 2026 01:00 CT; a fresh reviewer checks"; done)"
VERDICT_21="$(eng_receipt "Engineering check: PASS — clean" 0a0b21)" VERDICT_22="$(eng_receipt "Engineering check: PASS — clean" 0a0b22)" \
VERDICT_23="$(eng_receipt "Engineering check: PASS — clean" 0a0b23)" VERDICT_24="$(eng_receipt "Engineering check: PASS — clean" 0a0b24)" \
VERDICT_25="$(eng_receipt "Engineering check: PASS — clean" 0a0b25)" VERDICT_26="$(eng_receipt "Engineering check: PASS — clean" 0a0b26)" \
VERDICT_27="$(eng_receipt "Engineering check: PASS — clean" 0a0b27)" run >/dev/null
check "7 engineering checks split into 2 chunks (5 + 2)" eval '[ "$(wc -l < "$PLC_STORE/ai-calls" | tr -d " ")" = "2" ]'
check "chunk 1 (5 PRs) gets 1500s and chunk 2 (2 PRs) gets 900s" eval 'grep -q " secs=1500 " "$PLC_STORE/ai-env" && grep -q " secs=900 " "$PLC_STORE/ai-env"'
check "all 7 PRs across both chunks are marked DONE" eval '[ "$(grep -c "^- ENG-CHECK DONE o/app#2[1-7] " "$W/post-land-checks.md")" = "7" ]'
check "routine post-land checks step down AGY Gemini to gemini-4-neon-high" grep -q "^agy_gemini=gemini-4-neon-high$" "$PLC_STORE/ai-agy-env"

reset; rm -f "$PLC_STORE/ai-env" "$PLC_STORE/ai-calls"
due_list "$(for i in 31 32 33 34 35 36 37; do echo "- ENG-CHECK DUE o/app#$i 0a0b$i — landed under her bypass 14 Dec 2026 01:00 CT; a fresh reviewer checks"; done)"
check "0-verdict chunk stops immediately without running chunk 2" eval '[ "$(run)" -ne 0 ] && [ "$(wc -l < "$PLC_STORE/ai-calls" | tr -d " ")" = "1" ]'
check "remaining PRs after a 0-verdict stop stay DUE" eval '[ "$(grep -c "^- ENG-CHECK DUE o/app#3[1-7] " "$W/post-land-checks.md")" = "7" ]'

# Small changes use the cheaper Gemini model (her yes 30 Dec 2026); anything risky, unclassed or unread keeps the top one.
reset; rm -f "$PLC_STORE/ai-agy-env" "$PLC_STORE/ai-calls" "$PLC_STORE"/ai-prompt-*
due_list "$(for i in 41 42 43 44; do echo "- ENG-CHECK DUE o/app#$i 0a0b$i — landed under her bypass; a fresh reviewer checks"; done)"
SMALL_PRS="41" MONEY_PRS="42" \
VERDICT_41="$(eng_receipt "Engineering check: PASS — clean" 0a0b41)" VERDICT_42="$(eng_receipt "Engineering check: PASS — clean" 0a0b42)" \
VERDICT_43="$(eng_receipt "Engineering check: PASS — clean" 0a0b43)" VERDICT_44="$(eng_receipt "Engineering check: PASS — clean" 0a0b44)" run >/dev/null
check "risky and unclassed PRs go first on the top model, the small one on the cheaper model" eval '[ "$(tr "\n" " " < "$PLC_STORE/ai-agy-env")" = "agy_gemini=gemini-4-neon-high agy_gemini=gemini-4-carbon-medium " ]'
check "the cheaper run holds only the small PR" eval 'grep -q "o/app#41" "$PLC_STORE/ai-prompt-2" && ! grep -qE "o/app#4[234]" "$PLC_STORE/ai-prompt-2" && ! grep -q "o/app#41" "$PLC_STORE/ai-prompt-1"'
check "every one of them still gets its verdict" eval '[ "$(grep -c "^- ENG-CHECK DONE o/app#4[1-4] " "$W/post-land-checks.md")" = "4" ]'

reset; rm -f "$PLC_STORE/ai-calls"
due_list "$(for i in 45 46; do echo "- ENG-CHECK DUE o/app#$i 0a0b$i — landed under her bypass; a fresh reviewer checks"; done)"
check "no verdict on the first batch stops the small one too, and both stay DUE" eval '[ "$(SMALL_PRS=45 run)" -ne 0 ] && [ "$(wc -l < "$PLC_STORE/ai-calls" | tr -d " ")" = "1" ] && [ "$(grep -c "^- ENG-CHECK DUE o/app#4[56] " "$W/post-land-checks.md")" = "2" ]'

# Live form alerts (25 Dec 2026: a really broken form sat unread among "failed" issues that only meant "not proven").
open_alerts() { printf '%s' "$1" > "$W/store/open_issues.json"; }
alert() { printf '{"number":%s,"title":"%s","body":"text\\n<!-- live-form: %s -->"}' "$1" "$2" "$3"; }
did() { cat "$W/store/$1" 2>/dev/null; }
line() { grep -q "^- FORM-PROOF $1 o/site#1 " "$W/post-land-checks.md"; }
V="Form proof (production):"
export POST_LAND_NOTICE="$W/bin/notice"   # unset above: the same stand-in for outcome-notice.mjs
export POST_LAND_TASKS="$W/tasks"         # unset above too: without it a fix sheet lands in the real ~/Work/tasks

reset; due_list "$F1"; export VERDICT_1="$V BROKEN — contact returns 500
Form /api/contact: BROKEN — 500 on the TEST POST
Form /api/join: PASS — row 12"
check "a broken form is a result (exit 0)" [ "$(run)" = 0 ]
check "…its line is FAIL" line FAIL
check "…one issue titled for that form, never for the passing one" eval '[ "$(did issues | grep -c "issue create")" = 1 ] && did issues | grep -q -- "--title Live form broken: /api/contact --body"'
check "…the issue carries the form marker and what broke" eval 'did issues | grep -q "<!-- live-form: /api/contact -->" && did issues | grep -q "What broke: 500 on the TEST POST"'
check "…she is told the same day, keyed on the alert issue (never the PR)" eval 'grep -q "^outcome:o/site#101:not-working"$'"'"'\t'"'"'".*live form broken: NOT WORKING — /api/contact.*issues/101" "$W/store/notices" && [ "$(grep -c . "$W/store/notices")" = 1 ]'
check "…only her own issues are read as alerts" grep -q -- '--author @me' "$W/store/listed"
check "…and a live fix sheet night-repair picks up" eval 'grep -q "^STATUS: TODO" "$W/tasks/livefix-site-1.md" && grep -q "^Kind: live" "$W/tasks/livefix-site-1.md"'

reset; due_list "$F1"; export VERDICT_1="$V NOT PROVEN — no safe test route
Form /api/contact: NOT PROVEN — no safe test route"
check "a form that could not be proven is a result (exit 0)" [ "$(run)" = 0 ]
check "…its line is COULDNT, not FAIL" line COULDNT
check "…its issue says not proven, never broken or failed" eval 'did issues | grep -q -- "--title Live form not proven: /api/contact --body" && ! did issues | grep -qiE "failed|form broken"'
check "…the banner says it is not a known break" grep -q 'not a known break' "$W/store/banners"
check "…and no repair is started for it" [ ! -f "$W/tasks/livefix-site-1.md" ]
check "…and no broken-form Notices line" [ ! -f "$W/store/notices" ]

reset; due_list "$F1"; export VERDICT_1="$V BROKEN — sent to a.person@example.com and failed
Form /api/contact: BROKEN — sent to a.person@example.com and failed"
check "an address in the checker's note reaches no public issue, fix sheet or Notices line" eval '[ "$(run)" = 0 ] && did issues | grep -q "(address)" && ! grep -rq "a.person@example.com" "$W/store/issues" "$W/store/notices" "$W/tasks"'

reset; due_list "$F1"; export VERDICT_1="$V **NOT-PROVEN** — daily cap"
check "a verdict with no form lines still raises one alert, naming the PR" eval '[ "$(run)" = 0 ] && line COULDNT && did issues | grep -q "Live form not proven: unnamed form, PR #1"'

reset; due_list "$F1"; export VERDICT_1="$V PASS — ok
- **Form POST /api/contact/:** PASS — TEST row 5"
open_alerts "[$(alert 7 'Live form broken: /api/contact' /api/contact),$(alert 8 'Live form not proven: /api/contact' /api/contact),$(alert 9 'Live form broken: /api/join' /api/join),{\"number\":10,\"title\":\"Live form check failed after #3\",\"body\":\"no marker\"},$(alert 11 'Some other issue' /api/contact)]"
check "a later pass of the same form closes its alerts" eval '[ "$(run)" = 0 ] && did closed | grep -q "issue close 7 " && did closed | grep -q "issue close 8 "'
check "…with the proof in the comment, and no other issue" eval 'did closed | grep -q "pull/1#c" && [ "$(did closed | grep -c "issue close")" = 2 ]'
check "…and the line is DONE" line DONE

reset; due_list "$F1"; export VERDICT_1="$V PASS — ok
Form /api/contact: PASS — TEST row 5"
open_alerts "[$(alert 7 'Live form broken: /api/contact' /api/contact)]"
check "open alerts that cannot be read close nothing" eval '[ "$(ISSUE_LIST_DOWN=1 run)" = 0 ] && [ ! -f "$W/store/closed" ] && line DONE'

reset; due_list "$F1"; export VERDICT_1="$V NOT PROVEN — timed out
Form /api/contact: NOT PROVEN — timed out"
open_alerts "[$(alert 7 'Live form broken: /api/contact' /api/contact)]"
check "not proven never closes, renames or repeats a broken alert" eval '[ "$(run)" = 0 ] && [ ! -f "$W/store/issues" ] && [ ! -f "$W/store/closed" ] && [ ! -f "$W/store/editd" ] && [ ! -f "$W/store/commentd" ]'

reset; due_list "$F1"; export VERDICT_1="$V BROKEN — 500
Form /api/contact: BROKEN — 500"
open_alerts "[$(alert 8 'Live form not proven: /api/contact' /api/contact)]"
check "a break renames the not-proven alert instead of opening a second" eval '[ "$(run)" = 0 ] && did editd | grep -q "issue edit 8 .*--title Live form broken: /api/contact" && did commentd | grep -q "issue comment 8 " && [ ! -f "$W/store/issues" ]'
reset; due_list "$F1"; export VERDICT_1="$V BROKEN — 500
Form /api/contact: BROKEN — 500"
open_alerts "[$(alert 7 'Live form broken: /api/contact' /api/contact)]"
check "a second break on the same form adds to the one alert" eval '[ "$(run)" = 0 ] && did commentd | grep -q "issue comment 7 " && [ ! -f "$W/store/issues" ] && [ ! -f "$W/store/editd" ] && grep -q "^outcome:o/site#7:not-working" "$W/store/notices"'
reset; due_list "$F1"; export VERDICT_1="$V BROKEN — 500
Form /api/contact: BROKEN — 500"
check "a Notices line that cannot be written is named, and the alert stands" eval 'NOTICE_FAIL=1 "$PLC" </dev/null >"$W/out" 2>&1 && line FAIL && did issues | grep -q "Live form broken: /api/contact" && grep -q "NOTICE_UNWRITTEN" "$W/out"'

reset; due_list "$F1"; export VERDICT_1="$V BROKEN — 500
Form /api/contact: BROKEN — 500"
check "open alerts that cannot be read never swallow a break" eval '[ "$(ISSUE_LIST_DOWN=1 run)" = 0 ] && did issues | grep -q "Live form broken: /api/contact"'

reset; due_list "$F1"; export VERDICT_1="$V BROKEN — 500
Form /api/contact: BROKEN — 500"
check "an issue GitHub did not take is exit 1" [ "$(ISSUE_CREATE_DOWN=1 run)" = 1 ]
check "…the line stays DUE for the next run" line DUE
check "…the fix sheet is still written" [ -f "$W/tasks/livefix-site-1.md" ]
check "…and the run says why" eval '"$PLC" </dev/null >"$W/out" 2>&1 <<<""; reset; due_list "$F1"; export VERDICT_1="Form proof (production): BROKEN — 500"; ISSUE_CREATE_DOWN=1 "$PLC" </dev/null >"$W/out" 2>&1; grep -q "NAMED STOP \[ALERT_NOT_FILED\]" "$W/out"'

reset; due_list "$F1"; export VERDICT_1="$V BROKEN — the join page is dead
Form /api/contact: PASS — row 1"
check "a first line worse than every form line is never dropped" eval '[ "$(run)" = 0 ] && line FAIL && did issues | grep -q "Live form broken: unnamed form, PR #1"'
reset; due_list "$F1"; export VERDICT_1="$V PASS — mostly
Form /api/contact: PASS — row 1
Form /api/join: BROKEN — 500"
check "a form line worse than the first line wins" eval '[ "$(run)" = 0 ] && line FAIL && did issues | grep -q "Live form broken: /api/join"'

reset; due_list "$F1"; export VERDICT_1="$V PASS — ok"
open_alerts "[$(alert 7 'Live form broken: /api/contact' /api/contact)]"; run >/dev/null
check "the checker is told the three codes and the names already alerting" eval 'grep -q "PASS|BROKEN|NOT PROVEN" "$W/store/ai-prompt" && grep -q "open alert on this repo: /api/contact$" "$W/store/ai-prompt"'

unset POST_LAND_NOTICE

echo "post-land-check: $passes ok, $fails failed"
[ "$fails" -eq 0 ]

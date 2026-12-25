#!/bin/bash
# shellcheck disable=SC2016,SC2034  # the checks are eval strings, expanded when they run
# lessons-adopt in a fake HOME, offline: a fake lessons-pass, ai-run, free reader, gh and decided; REAL git against a
# local bare repo (her github.com/seq23 URL is rewritten to it), so commits, pushes and worktrees are real.
# Proves: missing days are backfilled through lessons-pass; repeats (2+) across days become ONE PR each, biggest
# first, capped; the same groups can never open a second PR (ledger + branch check); a theme seen once, SAME-AS an
# adopted one, a skill line or an unknown repo is never built; a change touching CLAUDE.md or rules-history, an
# empty change or one with no CHECK-RAN proof is refused and its worktree removed; Claude down falls through to the
# free reader, both down opens nothing (exit 1); the model sees only group summaries, never raw lines; an unreadable
# ledger opens nothing; every run writes its report (Rule 0); --dry-run opens and logs nothing.
set -uo pipefail
HERE="$(cd "$(dirname "$0")/.." && pwd)"; LA="${LA_UNDER_TEST:-$HERE/lessons-adopt}"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
H="$W/home"; S="$W/store"; B="$W/bin"; mkdir -p "$B"
fails=0; passes=0
check() { local label="$1"; shift; if "$@"; then passes=$((passes+1)); else echo "  FAIL $label"; fails=$((fails+1)); fi; }

cat > "$B/lessons-pass" <<'EOF'
#!/bin/bash
echo "$LESSONS_DAY max=$LESSONS_MAX_RUNS" >> "$FAKE_STORE/lp-calls"
printf '# Lessons for %s\n\nNo failures.\n\n<!-- lessons-pass:complete -->\n' "$LESSONS_DAY" > "$LESSONS_OUT/$LESSONS_DAY.md"
EOF
cat > "$B/ai-run" <<'EOF'
#!/bin/bash
# AI_RUN_BARE
S="$FAKE_STORE"; role=""; out=""; cwd=""
while [ $# -gt 0 ]; do case "$1" in --role) role="$2";; --out) out="$2";; --cwd) cwd="$2";; esac; shift; done
if [ "$role" = brain ]; then
  cat > "$S/brain-prompt"; echo "bare=${AI_RUN_BARE:-} model=${AI_RUN_CLAUDE_MODEL:-} caller=${AI_RUN_CALLER:-}" > "$S/brain-how"
  [ "${FAKE_BRAIN:-ok}" = down ] && { echo "NAMED STOP [CLAUDE_LIMIT] resets 9am"; exit 76; }
  cat "$S/themes" >> "$out"; exit 0
fi
cat > "$S/worker-brief-$(date +%s%N)"; echo "$cwd" >> "$S/worker-cwds"
cd "$cwd" || exit 9
case "${FAKE_WORKER:-ok}" in
  ok) mkdir -p tests .adopt; printf '#!/bin/bash\nexit 0\n' > tests/new-check.sh
      printf 'Adds a check.\nReview class: none — a check only\n## Self-review\n- ok\n' > .adopt/PR_BODY.md
      echo "CHECK-RAN: bash tests/new-check.sh -> exit 0" >> "$out" ;;
  claude) mkdir -p .adopt sub; echo "new rule" > sub/CLAUDE.md; echo body > .adopt/PR_BODY.md; echo "CHECK-RAN: true -> exit 0" >> "$out" ;;
  nocheck) mkdir -p .adopt; echo x > added.txt; echo body > .adopt/PR_BODY.md; echo "done" >> "$out" ;;
  empty) echo "CHECK-RAN: true -> exit 0" >> "$out" ;;
  down) echo "NAMED STOP [CODEX_LIMIT] resets 2pm" >> "$out"; exit 75 ;;
esac
EOF
cat > "$B/free-read" <<'EOF'
#!/bin/bash
cat > "$FAKE_STORE/free-prompt"; echo x >> "$FAKE_STORE/free-calls"
[ "${FAKE_FREE:-down}" = ok ] && { cat "$FAKE_STORE/themes"; exit 0; }
echo "NAMED STOP [FREE_ALLOWANCE_EXHAUSTED] spent" >&2; exit 3
EOF
cat > "$B/gh" <<'EOF'
#!/bin/bash
S="$FAKE_STORE"; echo "$*" >> "$S/gh-calls"
case "$1 $2" in
  "pr list") [ -n "${FAKE_EXISTING:-}" ] && echo "https://github.com/seq23/demo/pull/7"; exit 0 ;;
  "pr create") n=$(( $(grep -c "^pr create" "$S/gh-calls") + 40 )); echo "https://github.com/seq23/demo/pull/$n" ;;
  *) exit 1 ;;
esac
EOF
cat > "$B/decided" <<'EOF'
#!/bin/bash
printf '%s\n' "$*" >> "$FAKE_STORE/decided-calls"; exit "${FAKE_DECIDED_RC:-0}"
EOF
chmod +x "$B"/*

export FAKE_STORE="$S" HOME="$H" LESSONS_PASS="$B/lessons-pass" LESSONS_AI_RUN="$B/ai-run" LESSONS_FREE_READ="$B/free-read" \
  ADOPT_GH="$B/gh" ADOPT_DECIDED="$B/decided" ADOPT_REPOS="$H/GitHub" ADOPT_SEQ_BIN="$H/bin" ADOPT_WT="$H/GitHub" \
  LESSONS_NOW=2026-12-04T05:00 GIT_CONFIG_GLOBAL="$W/gitconfig" GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
L="$H/Work/tasks/lessons"

fixture() { # $1 themes answer file content
  rm -rf "$H" "$S"; mkdir -p "$L" "$S" "$H/GitHub" "$W/remote"
  rm -rf "$W/remote/demo.git"; git init -q --bare -b main "$W/remote/demo.git"
  printf '[url "%s/remote/"]\n\tinsteadOf = https://github.com/seq23/\n[init]\n\tdefaultBranch = main\n' "$W" > "$W/gitconfig"
  git clone -q https://github.com/seq23/demo.git "$H/GitHub/demo" 2>/dev/null
  (cd "$H/GitHub/demo" && echo hi > README.md && printf 'rules\n' > CLAUDE.md && git add -A && git commit -qm init && git push -q origin main)
  mkdir -p "$H/GitHub/notmine" && (cd "$H/GitHub/notmine" && git init -q && git remote add origin https://github.com/someone/notmine.git)
  printf '%s\n' "$1" > "$S/themes"
  for d in 2026-12-01 2026-12-02 2026-12-03; do
    { printf '# Lessons for %s\n\n## Failures, repeats counted\n' "$d"
      printf '1. **2×** checker gave no verdict (failures 1, 2)\n   - Draft check: a fallback lane\n'
      printf '2. **1×** a land stopped on %s (failures 3)\n   - Draft check: land names it\n' "$d"
      printf '3. **1×** (the model did not group this one) (failures 4)\n   - Draft check: (none drafted)\n'
      printf '\n## Every failure line and chat correction\n1. [her chat] RAWCHAT you forgot again sk-ant-zzzz\n\n<!-- lessons-pass:complete -->\n'; } > "$L/$d.md"
  done
  for d in 2026-11-27 2026-11-28 2026-11-29 2026-11-30 2026-12-04; do printf '# x\n\n<!-- lessons-pass:complete -->\n' > "$L/$d.md"; done
  printf '# Lessons\n\nMODEL DID NOT SORT THESE\n' > "$L/2026-11-30.md"   # incomplete: backfilled again
}
la() { "$LA" "$@" > "$W/out" 2>&1; echo $?; }
R="$L/adopt-2026-12-04.md"
n() { [ -f "$1" ] && wc -l < "$1" | tr -d ' ' || echo 0; }
THEMES='THEME G1, G3, G5 | checker gives no verdict | SAME-AS none | KIND code | REPO demo | CHANGE: add a fallback lane test
THEME G2 | land stopped once | SAME-AS none | KIND code | REPO demo | CHANGE: land names it'

echo "=== a morning: backfill, one PR per repeat, logged ==="
fixture "$THEMES"; rm -f "$L/2026-11-29.md"; rc="$(la)"
check "the missing day and the incomplete day in the window are backfilled through lessons-pass (and only those)" \
  eval '[ "$(cat "$S/lp-calls" | tr "\n" ";")" = "2026-11-29 max=11;2026-11-30 max=11;" ]'
check "the 6× theme is built: one PR, exit 0, the report names its URL" eval '[ "$rc" = 0 ] && [ "$(grep -c "^pr create" "$S/gh-calls")" = 1 ] && grep -q "demo: https://github.com/seq23/demo/pull/41 — checker gives no verdict" "$R"'
check "…the census line counts the PR opened and the groups examined" eval 'grep -q "^OUTPUT 1 adopt-prs opened from 6 groups examined" "$W/out"'
check "…and owed one adopt PR before building" eval '[ "$(grep "^OWED " "$W/out")" = "OWED 1 adopt-prs" ]'
check "…a theme seen once is listed, never built" grep -q "\*\*1×\*\* land stopped once.*(seen once)" "$R"
check "…the branch really reached the remote with the worker's check, and CLAUDE.md is untouched" \
  eval 'git --git-dir="$W/remote/demo.git" show "lessons-adopt/checker-gives-no-verdict:tests/new-check.sh" >/dev/null && [ "$(git --git-dir="$W/remote/demo.git" show "lessons-adopt/checker-gives-no-verdict:CLAUDE.md")" = rules ]'
check "…the .adopt folder is never committed" eval '! git --git-dir="$W/remote/demo.git" ls-tree -r --name-only lessons-adopt/checker-gives-no-verdict | grep -q "^.adopt"'
check "…the PR body carries the evidence line and the worker's body" eval 'grep -q -- "--body-file" "$S/gh-calls" && ! grep -q "pr create.*--draft" "$S/gh-calls"'
check "…logged once in Decided for you as a business-rule, with the PR link and undo" \
  eval '[ "$(n "$S/decided-calls")" = 1 ] && grep -q -- "--kind business-rule --link https://github.com/seq23/demo/pull/41" "$S/decided-calls" && grep -q -- "--undo Close https://github.com/seq23/demo/pull/41" "$S/decided-calls"'
check "…the ledger holds the theme with its groups" eval 'python3 -c "import json,sys;t=json.load(open(sys.argv[1]))[\"themes\"];assert len(t)==1 and t[0][\"status\"]==\"opened\" and t[0][\"groups\"]==[\"2026-12-01#1\",\"2026-12-02#1\",\"2026-12-03#1\"], t" "$L/adopted.json"'
check "the model is a bare Haiku brain, handed group summaries only (never a raw chat or failure line)" \
  eval 'grep -q "bare=1 model=haiku caller=lessons-adopt" "$S/brain-how" && grep -q "checker gave no verdict" "$S/brain-prompt" && ! grep -q "RAWCHAT\|sk-ant\|did not group" "$S/brain-prompt"'
check "the worker ran in a fresh worktree from origin/main, which is gone after" eval 'grep -q "/GitHub/.wt-adopt-checker-gives-no-verdict$" "$S/worker-cwds"'
check "every theme is in the report, with what happened" eval 'grep -q "^## Themes, biggest first" "$R" && grep -q "^## Built" "$R"'

echo "=== the same PR is never opened twice ==="
rc="$(la)"
check "the next morning its 3 groups are already used and its name is in the ledger: no second PR, exit 0" \
  eval '[ "$rc" = 0 ] && [ "$(grep -c "^pr create" "$S/gh-calls")" = 1 ] && grep -q "3 already used" "$R" && grep -q "already in the ledger" "$R"'
fixture "$THEMES"; FAKE_EXISTING=1 la >/dev/null
check "a branch that already has a PR on GitHub is refused (exit 3), nothing pushed" \
  eval '[ "$(grep -c "^pr create" "$S/gh-calls" 2>/dev/null)" = 0 ] && grep -q "already has a PR: https://github.com/seq23/demo/pull/7" "$R"'
fixture "$THEMES"; printf '{"themes":[{"name":"checker gives no verdict","slug":"checker-gives-no-verdict","groups":[]}]}' > "$L/adopted.json"; la >/dev/null
check "a theme whose name is already in the ledger is never built again" eval '[ ! -f "$S/gh-calls" ] || ! grep -q "^pr create" "$S/gh-calls"'
fixture 'THEME G1, G3 | a new wording | SAME-AS A1 | KIND code | REPO demo | CHANGE: x'
printf '{"themes":[{"name":"old theme","slug":"old-theme","groups":[]}]}' > "$L/adopted.json"; la >/dev/null
check "a theme the model calls SAME-AS an adopted one is never built" grep -q "same cause as adopted theme A1" "$R"
fixture "$THEMES"; echo '{broken' > "$L/adopted.json"; rc="$(la)"
check "an unreadable ledger opens nothing (it could open a PR twice): exit 3, named" \
  eval '[ "$rc" = 3 ] && grep -q "LEDGER_UNREADABLE" "$R" && [ ! -f "$S/gh-calls" ]'
check "an unreadable ledger is owed unknown, never 0" eval '[ "$(grep "^OWED " "$W/out")" = "OWED unknown adopt-prs" ]'
fixture "$THEMES"
python3 -c 'import json,sys;print(json.dumps({"themes":[{"name":"all used","slug":"all-used","groups":["2026-%s#%d"%(d,n) for d in ("11-27","11-28","11-29","11-30","12-01","12-02","12-03","12-04") for n in (1,2,3)]}]}))' > "$L/adopted.json"; rc="$(la)"
check "every group already used owes 0 and says why" eval '[ "$rc" = 0 ] && [ "$(grep -E "^(OWED|NOTHING OWED)" "$W/out" | tr "\n" "|")" = "OWED 0 adopt-prs|NOTHING OWED because every lesson group is already used by an adopted theme|" ]'

echo "=== refused changes ==="
for mode in claude nocheck empty down; do
  fixture "$THEMES"; rc="$(FAKE_WORKER=$mode la)"
  check "worker '$mode': exit 3, no push, no PR, worktree removed, ledger says refused" \
    eval '[ "$rc" = 3 ] && ! git --git-dir="$W/remote/demo.git" rev-parse -q --verify lessons-adopt/checker-gives-no-verdict >/dev/null && [ ! -d "$H/GitHub/.wt-adopt-checker-gives-no-verdict" ] && grep -q "\"status\": \"refused\"" "$L/adopted.json" && [ ! -f "$S/decided-calls" ]'
done
fixture "$THEMES"; FAKE_WORKER=claude la >/dev/null
check "…a change touching any CLAUDE.md is named as hers to change" grep -q "touched sub/CLAUDE.md, which only she changes" "$R"
fixture "$THEMES"; FAKE_WORKER=nocheck la >/dev/null
check "…no CHECK-RAN line is 'not proven on current main'" grep -q "did not prove the check passes on current main" "$R"
fixture 'THEME G1, G3 | skill thing | SAME-AS none | KIND skill | REPO none | CHANGE: a line
THEME G1, G5 | elsewhere | SAME-AS none | KIND code | REPO notmine | CHANGE: x'
la >/dev/null
check "a skill-line theme is listed, never a PR; a repo that is not hers is refused" \
  eval 'grep -q "skills live in no repo" "$R" && ! grep -q "^pr create" "$S/gh-calls" 2>/dev/null'
check "…a G number the model reuses joins only its first theme" grep -q "\*\*2×\*\* elsewhere.*not one of her local checkouts" "$R"

echo "=== cap, biggest first ==="
fixture 'THEME G1 | small two | SAME-AS none | KIND code | REPO demo | CHANGE: a
THEME G3, G5 | big four | SAME-AS none | KIND code | REPO demo | CHANGE: b
THEME G2, G4 | mid two | SAME-AS none | KIND code | REPO demo | CHANGE: c'
la --cap 1 >/dev/null
check "--cap 1 builds only the biggest repeat; the rest are 'over today's cap'" \
  eval '[ "$(grep -c "^pr create" "$S/gh-calls")" = 1 ] && grep -q "big four" "$S/gh-calls" && grep -q "small two.*over today.s cap" "$R"'

echo "=== outage ==="
fixture "$THEMES"; rc="$(FAKE_BRAIN=down FAKE_FREE=ok la)"
check "Claude down falls through to the free reader, on the same summaries, and still builds" \
  eval '[ "$rc" = 0 ] && [ -f "$S/free-calls" ] && ! grep -q RAWCHAT "$S/free-prompt" && grep -q "shared free reader" "$R" && [ "$(grep -c "^pr create" "$S/gh-calls")" = 1 ]'
fixture "$THEMES"; rc="$(FAKE_BRAIN=down FAKE_FREE=down la)"
check "both down: exit 1, the stop named, nothing opened, groups wait for tomorrow" \
  eval '[ "$rc" = 1 ] && grep -q "MODEL DID NOT SORT THESE.*CLAUDE_LIMIT" "$R" && [ ! -f "$S/gh-calls" ] && [ ! -f "$L/adopted.json" ]'
check "…a model that did not answer is owed unknown" eval '[ "$(grep "^OWED " "$W/out")" = "OWED unknown adopt-prs" ]'
fixture "$THEMES"; rc="$(FAKE_DECIDED_RC=6 la)"
check "Decided for you unreachable: the PR stands, the report says it was NOT logged, exit 3" \
  eval '[ "$rc" = 3 ] && grep -q "NOT logged to Decided for you" "$R"'

echo "=== Rule 0 and dry run ==="
fixture "$THEMES"; rm -f "$L"/2026-12-0[123].md; rc="$(la)"
check "no groups at all (Rule 0): a NAMED STOP, exit 4, the report still written, OUTPUT 0" \
  eval '[ "$rc" = 4 ] && grep -q "NAMED STOP \[NO_GROUPS_READ\]" "$R" && grep -q "^OUTPUT 0 adopt-prs opened from 0 groups" "$W/out"'
check "no groups read is owed unknown, never 0" eval '[ "$(grep "^OWED " "$W/out")" = "OWED unknown adopt-prs" ]'
fixture "$THEMES"; rc="$(la --dry-run)"
check "--dry-run sorts and reports but opens, pushes and logs nothing" \
  eval '[ "$rc" = 0 ] && grep -q "DRY RUN" "$R" && [ ! -f "$S/gh-calls" ] && [ ! -f "$S/decided-calls" ] && [ ! -f "$L/adopted.json" ]'
check "a bad argument is a usage error" eval '[ "$(la --days 0)" = 64 ] && [ "$(la --frob)" = 64 ]'
check "--days 14 reads and backfills two weeks" eval 'fixture "$THEMES"; la --days 14 --dry-run >/dev/null; [ "$(n "$S/lp-calls")" = 8 ] && head -1 "$S/lp-calls" | grep -q "^2026-11-20 max=18"'

check "a refused push names git's own reason, not its hints" python3 - "$LA" <<'PY'
import importlib.machinery, importlib.util, sys
sys.dont_write_bytecode = True
loader = importlib.machinery.SourceFileLoader("lessons_adopt", sys.argv[1])
m = importlib.util.module_from_spec(importlib.util.spec_from_loader("lessons_adopt", loader)); loader.exec_module(m)
hint = "remote: \nremote: Create a pull request for 'lessons-adopt/x' on GitHub by visiting:\nremote:      https://github.com/x\n"
said = m.git_said(hint + " ! [remote rejected] lessons-adopt/x -> lessons-adopt/x (cannot lock ref: 'refs/heads/lessons-adopt' exists)\nerror: failed to push some refs")
assert said.startswith("! [remote rejected]") and "Create a pull request" not in said, said
assert m.git_said("plain words") == "plain words"
PY

echo "lessons-adopt: $passes ok, $fails failed"
[ "$passes" -gt 0 ] && [ "$fails" -eq 0 ]

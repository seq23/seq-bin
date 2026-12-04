#!/usr/bin/env bash
# brief-gate: every refusal and every pass, each proven (weekend post-mortem 22 Nov 2026).
# shellcheck disable=SC1111  # the curly quotes are her real quote marks, which the gate must accept
set -u; cd "$(dirname "$0")/.." || exit 1; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; fail=0
mkdir -p "$T/tasks" "$T/s/subagents"
printf 'STATUS: FAIL seq23/boss-os#539 abc 2026-11-22\n' > "$T/tasks/job.md"
printf 'STATUS: PASS seq23/boss-os#540 abc 2026-11-22\n' > "$T/tasks/ok.md"
# PR bodies the claims check reads (BRIEF_GATE_PR_BODIES); a proven Self-review for the PRs the older cases name.
mkdir -p "$T/b"; good='## Self-review
| Check | Proof |
|---|---|
| runner pinned to main | `grep -n runner_ref .github/workflows/ci.yml` → no match |
- 3am journey shows the right screen: `node tap.mjs --journey night` → shot shows "Go back to sleep"
- money: n/a — this PR touches no prices
## Mutation proof'
for n in 539 540 5390; do printf '%s\n' "$good" > "$T/b/seq23_boss-os_$n.md"; done
body(){ printf '%s\n' "$2" > "$T/b/seq23_boss-os_$1.md"; }
rev(){ printf '{"tool_name":"Agent","tool_input":{"subagent_type":"reviewer","prompt":"review seq23/boss-os#%s"}}' "$1"; }
run(){ echo "$2" | TASK_SHEETS_DIR="$T/tasks" BRIEF_GATE_PR_BODIES="$T/b" BRIEF_GATE_REVIEW_LOG="$T/rounds.tsv" node brief-gate.mjs >/dev/null 2>&1; got=$?; [ "$got" = "$1" ] || { echo "FAIL want $1 got $got: $3"; fail=1; }; }
full='THE REVIEW YOU WILL FACE HOW IT BREAKS SELF-PROOF HER WORDS ASKED FOR: “build noelle as she said” NOT ASKED FOR: none EXPERT POV: senior app-store marketer vs top 5 HER YES: “yes go” CLAUDE BECAUSE: needs the browser REVIEW CLASS: none — log wording only'
run 2 '{"tool_name":"Agent","tool_input":{"subagent_type":"some-uncapped-type","prompt":"x"}}' "an agent type with no 200K cap refused"
run 0 '{"tool_name":"Agent","tool_input":{"subagent_type":"helper","prompt":"x"}}' "helper (200K cap) passes"
run 0 '{"tool_name":"Agent","tool_input":{"subagent_type":"general-purpose","prompt":"x"}}' "general-purpose (200K cap since 25 Nov) passes"
run 0 '{"tool_name":"Agent","tool_input":{"prompt":"x"}}' "no type = general-purpose (200K cap), passes"
run 0 '{"tool_name":"Agent","tool_input":{"subagent_type":"Explore","prompt":"x"}}' "read-only helper passes"
run 0 '{"tool_name":"Bash","tool_input":{}}' "not an Agent call"
b(){ printf '{"tool_name":"Agent","tool_input":{"subagent_type":"builder","prompt":"%s"}}' "$1"; }
run 2 "$(b x)" "builder brief missing everything refused"
# LIGHTER (her yes to the redo plan, 4 Dec 2026): her words + scope + review class is a whole brief.
min='ASKED FOR: “yes to all plan changes” SCOPE: 1. the business map REVIEW CLASS: none — internal tooling'
run 0 "$(b "$min")" "a brief with only ASKED FOR + SCOPE + REVIEW CLASS passes"
run 0 "$(b "${min/SCOPE:/Build:}")" "a Build: list counts as the scope"
run 2 "$(b "${min/SCOPE: 1. the business map /}")" "no scope refused"
run 2 "$(b "${min/ASKED FOR: “yes to all plan changes” /}")" "no ASKED FOR in her words refused"
run 2 "$(b "${min/ASKED FOR: “yes to all plan changes”/ASKED FOR: my summary of it}")" "an ASKED FOR that is not quoted (my summary) refused"
nocls="${min/REVIEW CLASS: none — internal tooling/}"
run 2 "$(b "$nocls")" "builder brief with no REVIEW CLASS line refused"
run 2 "$(b "$nocls REVIEW CLASS: maybe")" "a REVIEW CLASS that is no class refused"
run 0 "$(b "$nocls Review class: money -- moves payouts")" "a named class passes"
for cls in private-data delete store launch outreach; do
  run 0 "$(b "$nocls REVIEW CLASS: $cls — the brief says why")" "land's class '$cls' passes (her list of 27 Nov 2026; the words are read from land's REVIEW_CLASSES)"
done
run 2 "$(b "$nocls REVIEW CLASS: children — the old class word")" "a class word land no longer lists (children: now private-data) is refused, naming the list"
run 0 "$(b "$full SCOPE: the build")" "the old full brief (every advised section) still passes"
# ASK-FIRST (item 8): a new seat, agent, persona name or business, or a build after a discussion, needs her quoted yes.
run 2 "$(b "$min 2. Create a new seat named Ruth for KDP books.")" "a brief creating a new seat with no quoted yes refused"
run 2 "$(b "$min 2. Create a new seat named Ruth. HER YES: “yes go”")" "a yes that does not name the seat refused"
run 0 "$(b "$min 2. Create a new seat named Ruth. HER YES: “yes make Ruth the KDP seat”")" "her yes naming the seat passes"
run 2 "$(b "$min 2. Business kit, owner agents for WKYS and T2R.")" "owner agents per business (the 4 Dec shape) refused"
run 2 "$(b "$min 2. set up a new business for Horse.")" "a new business refused"
run 0 "$(b "$min Do not add agents, seats or tables. 8. the launcher refuses to create a new agent, seat or business.")" "negations are not creations"
run 0 "$(b "$min THE REVIEW YOU WILL FACE: a brief creating a new seat without her quoted yes is refused.")" "a check that describes a brief creating a seat creates nothing"
run 0 "$(b "$min 2. add a new business line to the morning email.")" "a new business LINE is not a new business"
talk='ASKED FOR: “lets discuss noelle and really spend time on this” SCOPE: make Noelle a full agent REVIEW CLASS: none — x'
run 2 "$(b "$talk")" "a build on her discuss words with no separate yes refused"
run 0 "$(b "$talk HER YES: “ok build it now”")" "a separate yes to build passes"
run 2 "$(b "$min 3. build everything from the diagnosis.")" "a build from the diagnosis with no separate yes refused"
printf 'SCOPE: create a new agent named Ruth\n' > "$T/brief.md"; printf 'SCOPE: fix the tests\n' > "$T/ok.md"
node brief-gate.mjs --ask-first "$T/brief.md" </dev/null >/dev/null 2>&1; [ $? = 2 ] || { echo "FAIL the launcher (build-phases) check passes a new agent"; fail=1; }
node brief-gate.mjs --ask-first "$T/ok.md" </dev/null >/dev/null 2>&1 || { echo "FAIL the launcher check refuses a plain brief"; fail=1; }
node brief-gate.mjs --ask-first "$T/missing.md" </dev/null >/dev/null 2>&1; [ $? = 2 ] || { echo "FAIL an unreadable brief file passes the launcher check"; fail=1; }
run 2 '{"tool_name":"Agent","tool_input":{"subagent_type":"reviewer","prompt":"review seq23/boss-os#539"}}' "full review of a FAILed PR refused"
run 0 '{"tool_name":"Agent","tool_input":{"subagent_type":"reviewer","prompt":"RECHECK OF: F1 F2 on seq23/boss-os#539"}}' "re-check of a FAILed PR passes"
run 0 '{"tool_name":"Agent","tool_input":{"subagent_type":"reviewer","prompt":"review seq23/boss-os#540"}}' "review of a PASSed PR passes"
run 0 '{"tool_name":"Agent","tool_input":{"subagent_type":"reviewer","prompt":"review seq23/boss-os#5390"}}' "a different PR number is not matched"
for n in a b c d e f; do touch "$T/s/subagents/$n.jsonl"; done
run 0 "{\"tool_name\":\"Agent\",\"tool_input\":{\"subagent_type\":\"reviewer\",\"prompt\":\"x\"},\"transcript_path\":\"$T/s.jsonl\"}" "no limit on how many agents run"
# CLAIMS PROVEN (her order 24 Nov 2026): the exact shape of both 24 Nov fails is refused before a review starts.
body 601 '## Self-review
- runner is on @main now, PR body updated'
run 2 "$(rev 601)" "a bare claim with no command (the @main fail) refused"
body 602 '## Self-review
- writes are refused: checked in the code'
run 2 "$(rev 602)" "a claim with prose but no command and output (the refused fail) refused"
body 603 '## Self-review
- journey green: `node tap.mjs`'
run 2 "$(rev 603)" "a command with no output shown refused"
body 604 '## Self-review
- runner pinned: `grep -n runner_ref ci.yml` → no match
- also fine everywhere'
run 2 "$(rev 604)" "one unproven line among proven ones refused"
body 605 '## Summary
all good'
run 2 "$(rev 605)" "no Self-review section refused"
body 606 '## Self-review
## Mutation proof
- x'
run 2 "$(rev 606)" "an empty Self-review refused"
body 607 '## Self-review
- money: n/a — none'
run 2 "$(rev 607)" "an n/a with no real reason refused"
body 608 "$good"
run 0 "$(rev 608)" "a fully proven Self-review passes (table header skipped, arrows -> and → both count)"
body 609 '## Self-review
- a: `bash tests/x.sh` -> 12 pass'
run 0 "$(rev 609)" "-> counts like →"
run 2 "$(rev 610)" "a PR body that cannot be read refuses (never a review on nothing read)"
run 0 '{"tool_name":"Agent","tool_input":{"subagent_type":"reviewer","prompt":"hostile-review this brief file"}}' "a review naming no PR is not checked"
run 2 '{"tool_name":"Agent","tool_input":{"subagent_type":"reviewer","prompt":"RECHECK OF: F1 on seq23/boss-os#601"}}' "a re-check is checked too"
# ONE FULL ROUND + ONE RECHECK, then the coordinator (item 9).
body 700 "$good"
run 0 "$(rev 700)" "first full review passes"
run 2 "$(rev 700)" "a second FULL review of the same PR refused (the second round is a recheck)"
run 0 '{"tool_name":"Agent","tool_input":{"subagent_type":"reviewer","prompt":"RECHECK OF: F1 on seq23/boss-os#700"}}' "the one recheck passes"
run 2 '{"tool_name":"Agent","tool_input":{"subagent_type":"reviewer","prompt":"RECHECK OF: F1 on seq23/boss-os#700"}}' "a third round refused: the coordinator decides"
body 701 "$good"; run 0 "$(rev 701)" "another PR is not affected"
[ $fail = 0 ] && echo "brief-gate: all ok"; exit $fail

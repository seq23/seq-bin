#!/usr/bin/env bash
# brief-gate: every refusal and every pass, each proven (weekend post-mortem 22 Nov 2026).
# shellcheck disable=SC1111  # the curly quotes are her real quote marks, which the gate must accept
set -u; cd "$(dirname "$0")/.." || exit 1; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; fail=0
mkdir -p "$T/tasks" "$T/s/subagents"
# A fixed business map (quality-gates.mjs reads offers from it), so the BUYER BAR cases do not depend on the live map.
printf '%s' '{"businesses":[{"key":"spry","units":[{"key":"wkys","label":"We Keep You Spry","aliases":["WKYS"],"offers":[{"name":"SPRY AI Blueprint","price":"$1,500","repos":["seq23/WKYS"]}]}]}]}' > "$T/map.json"; export QG_MAP="$T/map.json"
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
# Every case below carries a real EXPERT POV, CUSTOMER POV and LAWYER POV (her asks 4-5 Dec 2026), so it fails or passes for the reason it names; the
# POV cases at the end run raw (pov).
POV='ENTAILS: the map entry; its test; the morning email line. EXPERT POV: Senior payments engineer who reviews refund flows. CUSTOMER POV: none — gate fixtures that no buyer sees. LAWYER POV: payments lawyer for consumer refund terms. '
addpov(){ printf '%s' "$1" | sed "s/\"prompt\":\"/\"prompt\":\"$POV/"; }
run(){ addpov "$2" | TASK_SHEETS_DIR="$T/tasks" BRIEF_GATE_PR_BODIES="$T/b" BRIEF_GATE_REVIEW_LOG="$T/rounds.tsv" node brief-gate.mjs >/dev/null 2>&1; got=$?; [ "$got" = "$1" ] || { echo "FAIL want $1 got $got: $3"; fail=1; }; }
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
# Review of #245, fail 1: "Build" is a creating verb, a negation holds only in its own clause, singular per-business,
# a yes must affirm the thing, and every agent type with all tools is screened.
run 2 "$(b "$min Build: a new seat for West Peek leads.")" "a Build: header item creating a new seat refused"
run 2 "$(b "$min 2. Build a new agent for lead replies.")" "build a new agent refused"
run 2 "$(b "$min 2. wire up a new agent for replies.")" "wire up a new agent refused"
run 2 "$(b "$min 2. Without touching the brain, create a new seat for leads.")" "a negation in an earlier clause does not cancel the creation"
run 2 "$(b "$min Give each business an owner agent.")" "each business an owner agent (singular) refused"
run 2 "$(b "$min 2. Create a new seat. HER YES: “no new seats please”")" "a yes that refuses the seat is no yes"
run 2 "$(b "$min 2. Create a new seat. HER YES: “yes, but no new seats”")" "a yes whose seat clause is negated is no yes"
run 2 "$(b "$min\\n- new agent for lead replies")" "a scope list item with no verb (new agent) refused"
run 0 "$(b "$min 2. Build the new agents page.")" "a new agents PAGE is not a new agent"
for ty in helper claude general-purpose; do
  run 2 "{\"tool_name\":\"Agent\",\"tool_input\":{\"subagent_type\":\"$ty\",\"prompt\":\"Create a new seat for leads.\"}}" "$ty launch creating a new seat refused"
  run 0 "{\"tool_name\":\"Agent\",\"tool_input\":{\"subagent_type\":\"$ty\",\"prompt\":\"read the duties list after the discussion\"}}" "$ty lookup passes (no discussion screen outside builds)"
done
run 2 '{"tool_name":"Agent","tool_input":{"prompt":"Create a new seat for leads."}}' "no type (general-purpose) creating a new seat refused"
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
# Review of #245, note: only the PR under review spends a round, and only a launch that started.
body 702 "$good"; body 703 "$good"
run 0 '{"tool_name":"Agent","tool_input":{"subagent_type":"reviewer","prompt":"review seq23/boss-os#702; the gate is the same as seq23/boss-os#703"}}' "a review naming an aside PR passes"
run 0 "$(rev 703)" "the aside PR's own first full review is not spent by the aside"
body 704 "$good"; tr=$T/transcript.jsonl
printf '{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"toolu_ok","content":"x"},{"type":"tool_result","tool_use_id":"toolu_refused","is_error":true,"content":"refused"}]}}\n' > "$tr"
rj(){ printf '{"tool_name":"Agent","tool_use_id":"%s","transcript_path":"%s","tool_input":{"subagent_type":"reviewer","prompt":"%s seq23/boss-os#704"}}' "$1" "$tr" "$2"; }
run 0 "$(rj toolu_refused 'review')" "a first review launch (later refused) passes the gate"
run 0 "$(rj toolu_ok 'review')" "a refused launch is no round: the next full review is still the first"
run 0 "$(rj toolu_x 'RECHECK OF: F1 on')" "the recheck passes"
run 2 "$(rj toolu_y 'RECHECK OF: F1 on')" "two started rounds spent: a third refused"
printf 'x\tseq23/boss-os#705\tfull\ttoolu_z\t%s\n' "$T/missing.jsonl" > "$T/rounds2.tsv"; printf 'x\tseq23/boss-os#705\trecheck\n' >> "$T/rounds2.tsv"; body 705 "$good"
addpov '{"tool_name":"Agent","tool_input":{"subagent_type":"reviewer","prompt":"RECHECK OF: F2 on seq23/boss-os#705"}}' | TASK_SHEETS_DIR="$T/tasks" BRIEF_GATE_PR_BODIES="$T/b" BRIEF_GATE_REVIEW_LOG="$T/rounds2.tsv" node brief-gate.mjs >/dev/null 2>&1; [ $? = 2 ] || { echo "FAIL a round whose transcript cannot be read was not counted"; fail=1; }
# The #245 reviewer's note (4 Dec 2026): "owner/repo PR #N" and the PR's URL spend the same rounds as owner/repo#N.
body 706 "$good"
run 0 '{"tool_name":"Agent","tool_input":{"subagent_type":"reviewer","prompt":"review seq23/boss-os PR #706"}}' "a full review written as owner/repo PR #N passes"
run 2 '{"tool_name":"Agent","tool_input":{"subagent_type":"reviewer","prompt":"review https://github.com/seq23/boss-os/pull/706"}}' "a second full review by URL is refused: the same PR"
run 0 '{"tool_name":"Agent","tool_input":{"subagent_type":"reviewer","prompt":"RECHECK OF: F1 on https://github.com/Seq23/Boss-OS/pull/706/files"}}' "the one recheck by URL (any case, /files) passes"
run 2 '{"tool_name":"Agent","tool_input":{"subagent_type":"reviewer","prompt":"RECHECK OF: F1 on seq23/boss-os#706"}}' "a third round as owner/repo#N is refused: all three forms are one PR"
run 2 '{"tool_name":"Agent","tool_input":{"subagent_type":"reviewer","prompt":"recheck https://github.com/seq23/boss-os/pull/707"}}' "a URL-only brief has its PR body read (707 has none): never a review on nothing read"
# EXPERT POV, builder AND reviewer (her ask 4 Dec 2026): run raw, so the POV in each case is the only one.
pov(){ echo "$2" | TASK_SHEETS_DIR="$T/tasks" BRIEF_GATE_PR_BODIES="$T/b" BRIEF_GATE_REVIEW_LOG="$T/pov-rounds.tsv" node brief-gate.mjs >/dev/null 2>&1; got=$?; [ "$got" = "$1" ] || { echo "FAIL want $1 got $got: $3"; fail=1; }; }
CP='ENTAILS: the map entry; its test; the morning email line. CUSTOMER POV: none — gate fixtures that no buyer sees\nLAWYER POV: tech and IP lawyer for agent tooling'
pb(){ b "$min $1 $CP"; }
pr(){ printf '{"tool_name":"Agent","tool_input":{"subagent_type":"reviewer","prompt":"%s\\n%s\\nhostile-review this brief file"}}' "$1" "$CP"; }
pov 2 "$(b "$min")" "a builder brief with no EXPERT POV refused"
pov 2 "$(pr '')" "a reviewer brief with no EXPERT POV refused"
pov 2 "$(pb 'EXPERT POV: expert')" "a one-word POV refused"
pov 2 "$(pb 'EXPERT POV: iOS payments engineer')" "a POV under 4 words refused (role and field named)"
pov 2 "$(pb 'EXPERT POV: someone who knows picture books and their young buyers')" "a POV naming no role refused"
pov 2 "$(pb 'EXPERT POV: A senior expert with many years of experience')" "a generic POV (no field) refused"
pov 2 "$(pr 'EXPERT POV: a veteran professional with deep industry expertise')" "a generic reviewer POV refused"
pov 0 "$(pb 'EXPERT POV: Senior AI agent-operations lead who writes system prompts')" "a real builder POV passes"
pov 0 "$(pb 'expert pov: veteran family-law attorney in Tennessee courts')" "a real POV in lower case passes"
pov 0 "$(pr 'EXPERT POV: Senior lifecycle-email copywriter for Etsy sellers')" "a real reviewer POV passes"
pov 0 "$(pb 'EXPERT POV: senior app-store marketer vs top 5 HER YES: “yes go”')" "the POV ends at the next label (HER YES:)"
pov 2 "$(pb 'EXPERT POV: senior marketer HER YES: “yes go to the store with five apps”')" "a short POV is not padded by the label after it"
pov 0 "$(printf '{"tool_name":"Agent","tool_input":{"subagent_type":"builder","prompt":"%s\\nEXPERT POV: Senior iOS engineer who has shipped 50 App Store releases\\n%s\\nHOW IT BREAKS: x"}}' "$min" "$CP")" "a multi-line brief with the POV on its own line passes"
# ENTAILS (her ask 5 Dec 2026: "smart enough to know what that entials"): builder briefs list 2+ parts of the whole ask.
NE='EXPERT POV: Senior UX researcher for consumer apps CUSTOMER POV: none — gate fixtures that no buyer sees'
pov 2 "$(b "$min $NE")" "a builder brief with no ENTAILS refused"
pov 2 "$(b "$min $NE ENTAILS: a browser")" "an ENTAILS of one part refused"
pov 0 "$(b "$min $NE ENTAILS: a real browser; signed-in posting on her accounts")" "an ENTAILS of two parts passes"
pov 0 "$(pr 'EXPERT POV: Senior lifecycle-email copywriter for Etsy sellers')" "a reviewer brief needs no ENTAILS"
# CUSTOMER POV, builder AND reviewer (her yes 4 Dec 2026: "YES: add the customer POV"): each case carries a good EXPERT POV,
# so the customer line is the only reason it passes or fails.
EP='ENTAILS: the map entry; its test; the morning email line. EXPERT POV: Senior UX researcher for consumer apps'
cb(){ b "$min $EP $1"; }
cr(){ printf '{"tool_name":"Agent","tool_input":{"subagent_type":"reviewer","prompt":"%s\\n%s\\nLAWYER POV: tech and IP lawyer for agent tooling\\nhostile-review this brief file"}}' "$EP" "$1"; }
pov 2 "$(cb '')" "a builder brief with no CUSTOMER POV refused"
pov 2 "$(cr '')" "a reviewer brief with no CUSTOMER POV refused"
pov 2 "$(cb 'CUSTOMER POV: the user')" "a generic customer (the user) refused"
pov 2 "$(cb 'CUSTOMER POV: customers')" "a generic customer (customers) refused"
pov 2 "$(cr 'CUSTOMER POV: our target audience')" "a generic reviewer customer (our target audience) refused"
pov 2 "$(cb 'CUSTOMER POV: the typical end user of our app')" "a generic customer of 4+ words refused"
pov 2 "$(cr 'CUSTOMER POV: potential customers who want a good experience')" "a generic reviewer customer of 4+ words refused"
pov 2 "$(cb 'CUSTOMER POV: none')" "none with no reason refused"
pov 2 "$(cr 'CUSTOMER POV: none — internal only')" "none with a reason under 4 words refused"
pov 2 "$(cb 'CUSTOMER POV: the user HER YES: “yes go to the store with five apps”')" "a generic customer is not padded by the label after it"
pov 0 "$(cb 'CUSTOMER POV: a bride 6 months out, on her phone at 11pm, comparing free checklists')" "a real buyer in a real moment passes"
pov 0 "$(cb 'CUSTOMER POV: a luthier pricing a guitar repair online')" "any noun is a customer (luthier) passes"
pov 0 "$(cr 'customer pov: a dad buying a bedtime-story app at 9pm')" "a real reviewer customer in lower case passes"
pov 0 "$(cb 'CUSTOMER POV: none — code only, no customer sees it')" "none with a 4+ word reason passes"
pov 0 "$(cr 'CUSTOMER POV: n/a - nightly backup job nobody sees')" "n/a with a reason passes on a reviewer brief"
pov 0 "$(cb 'fill the CUSTOMER POV: in. CUSTOMER POV: none — local tooling and skills only')" "the label named in prose does not shadow the real line"
pov 2 "$(cb 'every brief carries a `CUSTOMER POV:` line, in one of two forms')" "the label in backticks is a mention, never the line"
pov 2 "$(cb 'CUSTOMER POV: a nervous bride')" "a customer under 4 words refused (person named, no moment)"
# LAWYER POV, reviewer only (her rule 5 Dec 2026: "maybe a lawyer is a rquire role for each reviewer"): a good EXPERT and
# CUSTOMER POV in each case, so the lawyer line is the only reason it passes or fails. Builder briefs need none.
EC='EXPERT POV: Senior privacy engineer for school apps\nCUSTOMER POV: a school principal reading the privacy page before a pilot'
lr(){ printf '{"tool_name":"Agent","tool_input":{"subagent_type":"reviewer","prompt":"%s\\n%s\\nreview the school page privacy sentence"}}' "$EC" "$1"; }
pov 2 "$(lr '')" "a reviewer brief with no LAWYER POV refused"
pov 2 "$(lr 'LAWYER POV: none')" "a LAWYER POV of none refused"
pov 2 "$(lr 'LAWYER POV: none — nothing legal in this work at all')" "none with a reason is still refused (the lawyer line in the report says n/a instead)"
pov 2 "$(lr 'LAWYER POV: none — no lawyer needed for internal agent tooling')" "none is refused even when its reason names a lawyer"
pov 2 "$(lr 'LAWYER POV: senior privacy engineer for schools')" "a LAWYER POV naming no lawyer or counsel role refused"
pov 2 "$(lr 'LAWYER POV: lawyer')" "a one-word LAWYER POV refused"
pov 2 "$(lr 'LAWYER POV: a lawyer with many years of experience')" "a generic LAWYER POV (no field) refused"
pov 2 "$(lr 'note the `LAWYER POV:` line')" "the label in backticks is a mention, never the line"
# shellcheck disable=SC1112  # the curly apostrophe is the case under test (a typed children’s)
pov 0 "$(lr 'LAWYER POV: children’s-privacy lawyer (COPPA, FERPA)')" "a children's-privacy lawyer passes"
pov 0 "$(lr 'lawyer pov: advertising counsel for FTC endorsements')" "counsel in lower case passes"
pov 0 "$(b "$min EXPERT POV: Senior iOS engineer who ships App Store releases CUSTOMER POV: none — gate fixtures that no buyer sees ENTAILS: the map entry; its test")" "a builder brief with no LAWYER POV still passes (builder briefs unchanged)"
# BUYER BAR (her yes 6 Dec 2026): a builder brief naming a sold product carries the buyer's bar, or n/a with a reason.
E='EXPERT POV: Senior iOS engineer who ships App Store releases CUSTOMER POV: an ops director who paid, reading the PDF ENTAILS: the page; its test'
pov 2 "$(b "$min fix the WKYS footer $E")" "a brief naming a sold product (WKYS) with no BUYER BAR is refused"
pov 2 "$(b "$min fix the WKYS footer $E BUYER BAR: good enough")" "a vague BUYER BAR is refused"
pov 0 "$(b "$min fix the WKYS footer $E BUYER BAR: \$1,500 — an ops director who just paid — a consultant audit and a Gartner brief — make first")" "a full BUYER BAR passes"
pov 0 "$(b "$min fix the WKYS CI cache $E BUYER BAR: n/a — only the CI workflow changes")" "BUYER BAR n/a with a reason passes"
pov 0 "$(b "$min fix the boss-os map $E")" "a brief naming no sold product is not asked"
# The ask and reply checkpoints of the rules registry run with the brief gate (same CI step).
"$(dirname "$0")/test-rules-checkpoints.sh" || fail=$((fail+1))
[ $fail = 0 ] && echo "brief-gate: all ok"; exit $fail


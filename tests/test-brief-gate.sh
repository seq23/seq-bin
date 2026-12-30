#!/usr/bin/env bash
# brief-gate: every refusal and every pass, each proven (weekend post-mortem 22 Nov 2026).
# shellcheck disable=SC1111  # the curly quotes are her real quote marks, which the gate must accept
set -u; cd "$(dirname "$0")/.." || exit 1; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; fail=0
mkdir -p "$T/tasks" "$T/s/subagents"
# A fixed business map (quality-gates.mjs reads offers from it), so the BUYER BAR cases do not depend on the live map.
printf '%s' '{"businesses":[{"key":"spry","units":[{"key":"wkys","label":"We Keep You Spry","aliases":["WKYS"],"offers":[{"name":"SPRY AI Blueprint","price":"$1,500","repos":["seq23/WKYS"]}]},{"key":"how-we-know","label":"How We Know","aliases":["How We Know"],"status":"paused","trigger":"until she says"}]}]}' > "$T/map.json"; export QG_MAP="$T/map.json"
printf 'STATUS: FAIL seq23/boss-os#539 abc 2026-11-22\n' > "$T/tasks/job.md"
printf 'STATUS: PASS seq23/boss-os#540 abc 2026-11-22\n' > "$T/tasks/ok.md"
# The expert-pov cards (CARD:, item 7) and the chat (item 6) are fixtures too: every case's brief is first shown in a
# chat transcript (withchat), with a CARD, so each case fails or passes for the reason it names; the CARD and chat
# cases near the end run without that help. QG_NO_MODEL: the WILL PAY warning's model read is not run here.
mkdir -p "$T/cards"; : > "$T/cards/sre-jobs.md"; : > "$T/cards/backend.md"; export QG_CARDS_DIR="$T/cards" QG_NO_MODEL=1
# VIEWS (her plan, 15 Dec 2026): withchat adds one too, and the saved views live in the fixture folder, never ~/.claude.
export QG_VIEWS_FILE="$T/views.json"
# The night cap counts real builders, so every case above it runs as daytime on a fixture home.
export BRIEF_GATE_NIGHT=0 BRIEF_GATE_HOME="$T/home" NIGHT_SHIFT_HOME="$T/night"; mkdir -p "$T/home" "$T/night"
export PLAN_LINT_TASKS="$T/tasks" PLAN_LINT_REPOS="$T" # plan-lint reads the test's sheets and repos, never this Mac's
withchat(){ T="$T" node -e '
const fs=require("fs");let j;try{j=JSON.parse(fs.readFileSync(0,"utf8"))}catch{process.stdout.write("not json");process.exit(0)}
const i=j.tool_input||{};if(typeof i.prompt==="string"&&!process.env.NOCARD&&!/CARD:/.test(i.prompt))i.prompt+=" CARD: sre-jobs";
if(typeof i.prompt==="string"&&!process.env.NOVIEWS&&!/VIEWS:/.test(i.prompt))i.prompt+=" VIEWS: gate fixtures — sre-jobs";
if(typeof i.prompt==="string"&&!process.env.NODOCS&&!/DOCS:/.test(i.prompt))i.prompt+=" DOCS: none — gate fixtures call no library.";
if(!process.env.NOCHAT&&!j.transcript_path){const f=process.env.T+"/chat-"+process.pid+".jsonl";
fs.writeFileSync(f,[{type:"user",message:{content:"build it"}},{type:"assistant",message:{content:[{type:"text",text:process.env.CHAT??(i.prompt||"")}]}}].map(JSON.stringify).join("\n")+"\n");j.transcript_path=f}
process.stdout.write(JSON.stringify(j))'; }
rev(){ printf '{"tool_name":"Agent","tool_input":{"subagent_type":"reviewer","prompt":"review seq23/boss-os#%s"}}' "$1"; }
# Every case below carries a real EXPERT POV and CUSTOMER POV (her asks 4-5 Dec 2026), so it fails or passes for the reason it names; the
# POV cases at the end run raw (pov).
POV='ENTAILS: the map entry; its test; the morning email line. EXPERT POV: Senior payments engineer who reviews refund flows. CUSTOMER POV: none — gate fixtures that no buyer sees. LAWYER POV: payments lawyer for consumer refund terms. '
addpov(){ printf '%s' "$1" | sed "s/\"prompt\":\"/\"prompt\":\"$POV/"; }
# said: the whole gate answer for brief JSON $1, as text (the warning is systemMessage on stdout); exit is the gate's own.
said(){ local o st; o="$(echo "$1" | withchat | TASK_SHEETS_DIR="$T/tasks" node brief-gate.mjs 2>/dev/null)"; st=$?
  [ -z "$o" ] || node -e 'process.stdout.write(JSON.parse(process.argv[1]).systemMessage||"")' "$o"; return $st; }
# run <exit> <json> <label>: a launch that passes (0) must also carry no paperwork warning.
run(){ local out got; out="$(said "$(addpov "$2")")"; got=$?; if [ "$got" != "$1" ] || { [ "$1" = 0 ] && grep -q BRIEF_THIN <<<"$out"; }; then echo "FAIL want $1 got $got: $3 $out"; fail=1; fi; }
# thin <json> <named> <label>: a paperwork gap (her go 26 Dec 2026): the launch goes on and the one warning line names it.
thinraw(){ local out got; out="$(said "$1")"; got=$?; if [ "$got" != 0 ] || ! grep -q "BRIEF_THIN.*$2" <<<"$out"; then echo "FAIL want a warning naming '$2', got exit $got: $3 ($out)"; fail=1; fi; }
thin(){ thinraw "$(addpov "$1")" "$2" "$3"; }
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
thin "$(b "${min/SCOPE: 1. the business map /}")" "no SCOPE" "no scope warned"
run 2 "$(b "${min/ASKED FOR: “yes to all plan changes” /}")" "no ASKED FOR in her words refused"
# The warning reaches the model that wrote the brief (additionalContext), not only her chat, and says what line to add.
out="$(addpov "$(b "${min/SCOPE: 1. the business map /}")" | withchat | TASK_SHEETS_DIR="$T/tasks" node brief-gate.mjs 2>/dev/null)"
printf '%s' "$out" | node -e 'const j=JSON.parse(require("fs").readFileSync(0,"utf8")),c=j.hookSpecificOutput||{};process.exit(c.hookEventName==="PreToolUse"&&c.additionalContext===j.systemMessage&&/BRIEF_THIN.*no SCOPE/.test(c.additionalContext)&&!("permissionDecision" in c)?0:1)' || { echo "FAIL the warning does not reach the model, or decides the permission: $out"; fail=1; }
thinraw "$(b "$min")" "Add one line, ENTAILS:" "the ENTAILS warning says what line to add"
run 2 "$(b "${min/ASKED FOR: “yes to all plan changes”/ASKED FOR: my summary of it}")" "an ASKED FOR that is not quoted (my summary) refused"
nocls="${min/REVIEW CLASS: none — internal tooling/}"
run 2 "$(b "$nocls")" "builder brief with no REVIEW CLASS line refused"
run 2 "$(b "$nocls REVIEW CLASS: maybe")" "a REVIEW CLASS that is no class refused"
run 0 "$(b "$nocls Review class: money -- moves payouts")" "a named class passes"
for cls in private-data delete store outreach; do  # launch: with its panel, in PANEL below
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
# TALK OR BUILD, model first (her pick 17 Dec 2026: "Build check only"): the model's read of her words decides; the word
# list above is the fallback, used only when the model gives no read.
printf '%s\n' 'echo "{\"verdict\":\"build\",\"why\":\"she asks for the agent to be built\"}"' > "$T/build.sh"
printf '%s\n' 'echo "{\"verdict\":\"talk\",\"why\":\"she asks only to look into it\"}"' > "$T/talk.sh"
runm(){ addpov "$3" | withchat | QG_NO_MODEL='' QG_MODEL_CMD="$1" QG_MODEL_PRIVATE_OK=1 TASK_SHEETS_DIR="$T/tasks" node brief-gate.mjs >/dev/null 2>&1; got=$?; [ "$got" = "$2" ] || { echo "FAIL want $2 got $got: $4"; fail=1; }; }
runm "sh $T/build.sh" 0 "$(b "$talk")" "the model reads her words as a build: a discuss word alone does not stop it"
research='ASKED FOR: “research the best directories and add the site to them” SCOPE: add the site to directories REVIEW CLASS: none — x'
runm "sh $T/build.sh" 0 "$(b "$research")" "research-and-add read as a build passes"
runm "sh $T/talk.sh" 2 "$(b "$research")" "the model reads her words as talk: refused with no separate yes"
runm "sh $T/talk.sh" 0 "$(b "$research HER YES: “ok build it now”")" "talk read with a separate yes to build passes"
runm 'exit 3' 2 "$(b "$talk")" "the model gives no read: the word list stops a build on her discuss words"
runm 'exit 3' 0 "$(b "$min fix the footer")" "the model gives no read and the word list finds no talk: passes"
# The hook is cut off at 10 s and a cut-off hook lets the brief through, so a slow talk read (no QG_TALK_SECS set) must
# give up inside the gate's own 9 s budget and fall back to the word list, which stops the discuss-words build.
printf '%s\n' 'cat >/dev/null; sleep 30; echo "{\\"verdict\\":\\"build\\"}"' > "$T/talk-slow.sh"
TK_T=$SECONDS; runm "sh $T/talk-slow.sh" 2 "$(b "$talk")" "a slow talk read falls back to the word list inside the hook's limit"; [ $((SECONDS-TK_T)) -lt 10 ] || { echo "FAIL a slow talk read held the hook past its 10 s limit"; fail=1; }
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
# REVIEWERS RUN (28 Dec 2026, "YES make this split perma"): a PR review, a recheck and a file review all launch; each still
# gets the creation screen (a reviewer never creates a seat or business).
run 0 "$(rev 540)" "a PR reviewer runs"
run 0 '{"tool_name":"Agent","tool_input":{"subagent_type":"reviewer","prompt":"RECHECK OF: F1 F2 on seq23/boss-os#539"}}' "a reviewer recheck runs"
run 0 '{"tool_name":"Agent","tool_input":{"subagent_type":"reviewer","prompt":"hostile-review this brief file"}}' "a reviewer naming no PR runs"
run 2 '{"tool_name":"Agent","tool_input":{"subagent_type":"reviewer","prompt":"review seq23/boss-os#540, then create a new seat named Ruth for it"}}' "a reviewer brief that creates a seat is refused"
run 0 "{\"tool_name\":\"Agent\",\"tool_input\":{\"subagent_type\":\"helper\",\"prompt\":\"x\"},\"transcript_path\":\"$T/s.jsonl\"}" "no limit on how many agents run"
# EXPERT POV, builder briefs (her ask 4 Dec 2026): run raw, so the POV in each case is the only one.
pov(){ local out got; out="$(said "$2")"; got=$?; if [ "$got" != "$1" ] || { [ "$1" = 0 ] && grep -q BRIEF_THIN <<<"$out"; }; then echo "FAIL want $1 got $got: $3 $out"; fail=1; fi; }
CP='ENTAILS: the map entry; its test; the morning email line. CUSTOMER POV: none — gate fixtures that no buyer sees\nLAWYER POV: tech and IP lawyer for agent tooling'
pb(){ b "$min $1 $CP"; }
thinraw "$(b "$min")" "EXPERT POV" "a builder brief with no EXPERT POV warned"
thinraw "$(pb 'EXPERT POV: expert')" "EXPERT POV" "a one-word POV warned"
thinraw "$(pb 'EXPERT POV: iOS payments engineer')" "EXPERT POV" "a POV under 4 words warned (role and field named)"
thinraw "$(pb 'EXPERT POV: someone who knows picture books and their young buyers')" "EXPERT POV" "a POV naming no role warned"
thinraw "$(pb 'EXPERT POV: A senior expert with many years of experience')" "EXPERT POV" "a generic POV (no field) warned"
pov 0 "$(pb 'EXPERT POV: Senior AI agent-operations lead who writes system prompts')" "a real builder POV passes"
pov 0 "$(pb 'expert pov: veteran family-law attorney in Tennessee courts')" "a real POV in lower case passes"
pov 0 "$(pb 'EXPERT POV: senior app-store marketer vs top 5 HER YES: “yes go”')" "the POV ends at the next label (HER YES:)"
thinraw "$(pb 'EXPERT POV: senior marketer HER YES: “yes go to the store with five apps”')" "EXPERT POV" "a short POV is not padded by the label after it"
pov 0 "$(printf '{"tool_name":"Agent","tool_input":{"subagent_type":"builder","prompt":"%s\\nEXPERT POV: Senior iOS engineer who has shipped 50 App Store releases\\n%s\\nHOW IT BREAKS: x"}}' "$min" "$CP")" "a multi-line brief with the POV on its own line passes"
# ENTAILS (her ask 5 Dec 2026: "smart enough to know what that entials"): builder briefs list 2+ parts of the whole ask.
NE='EXPERT POV: Senior UX researcher for consumer apps CUSTOMER POV: none — gate fixtures that no buyer sees'
thinraw "$(b "$min $NE")" "ENTAILS" "a builder brief with no ENTAILS warned"
thinraw "$(b "$min $NE ENTAILS: a browser")" "ENTAILS" "an ENTAILS of one part warned"
pov 0 "$(b "$min $NE ENTAILS: a real browser; signed-in posting on her accounts")" "an ENTAILS of two parts passes"
# CUSTOMER POV, builder briefs (her yes 4 Dec 2026: "YES: add the customer POV"): each case carries a good EXPERT POV,
# so the customer line is the only reason it passes or fails.
EP='ENTAILS: the map entry; its test; the morning email line. EXPERT POV: Senior UX researcher for consumer apps'
cb(){ b "$min $EP $1"; }
thinraw "$(cb '')" "CUSTOMER POV" "a builder brief with no CUSTOMER POV warned"
thinraw "$(cb 'CUSTOMER POV: the user')" "CUSTOMER POV" "a generic customer (the user) warned"
thinraw "$(cb 'CUSTOMER POV: customers')" "CUSTOMER POV" "a generic customer (customers) warned"
thinraw "$(cb 'CUSTOMER POV: the typical end user of our app')" "CUSTOMER POV" "a generic customer of 4+ words warned"
thinraw "$(cb 'CUSTOMER POV: none')" "CUSTOMER POV" "none with no reason warned"
thinraw "$(cb 'CUSTOMER POV: the user HER YES: “yes go to the store with five apps”')" "CUSTOMER POV" "a generic customer is not padded by the label after it"
pov 0 "$(cb 'CUSTOMER POV: a bride 6 months out, on her phone at 11pm, comparing free checklists')" "a real buyer in a real moment passes"
pov 0 "$(cb 'CUSTOMER POV: a luthier pricing a guitar repair online')" "any noun is a customer (luthier) passes"
pov 0 "$(cb 'CUSTOMER POV: none — code only, no customer sees it')" "none with a 4+ word reason passes"
pov 0 "$(cb 'fill the CUSTOMER POV: in. CUSTOMER POV: none — local tooling and skills only')" "the label named in prose does not shadow the real line"
thinraw "$(cb 'every brief carries a `CUSTOMER POV:` line, in one of two forms')" "CUSTOMER POV" "the label in backticks is a mention, never the line"
thinraw "$(cb 'CUSTOMER POV: a nervous bride')" "CUSTOMER POV" "a customer under 4 words warned (person named, no moment)"
pov 0 "$(b "$min EXPERT POV: Senior iOS engineer who ships App Store releases CUSTOMER POV: none — gate fixtures that no buyer sees ENTAILS: the map entry; its test")" "a builder brief with no LAWYER POV still passes (builder briefs unchanged)"
# BUYER BAR (her yes 6 Dec 2026): a builder brief naming a sold product carries the buyer's bar, or n/a with a reason.
E='EXPERT POV: Senior iOS engineer who ships App Store releases CUSTOMER POV: an ops director who paid, reading the PDF ENTAILS: the page; its test'
thinraw "$(b "$min fix the WKYS footer $E")" "BUYER BAR" "a brief naming a sold product (WKYS) with no BUYER BAR is warned"
thinraw "$(b "$min fix the WKYS footer $E BUYER BAR: good enough")" "BUYER BAR" "a vague BUYER BAR is warned"
pov 0 "$(b "$min fix the WKYS footer $E BUYER BAR: \$1,500 — an ops director who just paid — a consultant audit and a Gartner brief — make first WILL PAY: the ops director gets procedures written for her own team, which ChatGPT cannot know SAMPLE: make first")" "a full BUYER BAR with WILL PAY and SAMPLE passes"
# WILL PAY + SAMPLE (item 8, her words 11 Dec 2026: "buyeer customer will pay for it"): a sold product at a $ price.
thinraw "$(b "$min fix the WKYS footer $E BUYER BAR: \$1,500 — an ops director who just paid — a consultant audit and a Gartner brief — make first")" "WILL PAY" "a sold product with no WILL PAY or SAMPLE is warned"
thinraw "$(b "$min fix the WKYS footer $E BUYER BAR: \$1,500 — an ops director who just paid — a consultant audit and a Gartner brief — make first SAMPLE: make first")" "WILL PAY" "a sold product with no WILL PAY is warned"
thinraw "$(b "$min fix the WKYS footer $E BUYER BAR: \$1,500 — an ops director who just paid — a consultant audit and a Gartner brief — make first WILL PAY: worth it SAMPLE: make first")" "WILL PAY" "a WILL PAY of 2 words is warned"
thinraw "$(b "$min fix the WKYS footer $E BUYER BAR: \$1,500 — an ops director who just paid — a consultant audit and a Gartner brief — make first WILL PAY: the ops director gets procedures for her own team")" "SAMPLE" "a sold product with no SAMPLE is warned"
thinraw "$(b "$min fix the WKYS footer $E BUYER BAR: \$1,500 — an ops director who just paid — a consultant audit and a Gartner brief — make first WILL PAY: the ops director gets procedures for her own team SAMPLE: $T/no-such-sample.pdf")" "SAMPLE" "a SAMPLE path that does not exist is warned"
: > "$T/sample.pdf"
pov 0 "$(b "$min fix the WKYS footer $E BUYER BAR: \$1,500 — an ops director who just paid — a consultant audit and a Gartner brief — make first WILL PAY: the ops director gets procedures for her own team SAMPLE: $T/sample.pdf")" "a SAMPLE path that exists passes"
# The vague WILL PAY read is a warning only: a model answering "vague" still lets the launch through, and says so.
wpv="$(b "$min fix the WKYS footer $E BUYER BAR: \$1,500 — an ops director who just paid — a consultant audit and a Gartner brief — make first WILL PAY: it is better and nicer than the rest SAMPLE: make first")"
printf '%s\n' 'echo "{\"verdict\":\"vague\",\"why\":\"names nothing ChatGPT lacks\"}"' > "$T/vague.sh"
out="$(echo "$wpv" | withchat | QG_NO_MODEL='' QG_MODEL_CMD="sh $T/vague.sh" QG_MODEL_PRIVATE_OK=1 node brief-gate.mjs 2>/dev/null)"; rc=$?
[ $rc = 0 ] && grep -q 'WILL_PAY_WEAK' <<<"$out" || { echo "FAIL a vague WILL PAY is not a warning-only pass (rc $rc, out $out)"; fail=1; }
out="$(echo "$wpv" | withchat | QG_NO_MODEL='' QG_MODEL_CMD='exit 3' QG_MODEL_PRIVATE_OK=1 node brief-gate.mjs 2>/dev/null)"; rc=$?
[ $rc = 0 ] && grep -q 'not judged' <<<"$out" || { echo "FAIL a model that does not answer is not named as not judged (rc $rc)"; fail=1; }
pov 0 "$(b "$min fix the WKYS CI cache $E BUYER BAR: n/a — only the CI workflow changes")" "BUYER BAR n/a with a reason passes"
pov 0 "$(b "$min fix the boss-os map $E")" "a brief naming no sold product is not asked"
# CARD (item 7): the brief names an expert-pov card that exists; the refusal lists the valid names.
good="$min ENTAILS: the map entry; its test. EXPERT POV: Senior SRE who runs batch jobs CUSTOMER POV: none — gate fixtures that no buyer sees"
# shellcheck disable=SC2069  # stderr only: the refusal text, stdout dropped
cg(){ NOCARD=1 said "$(b "$good $1")"; }
msg="$(cg 'CARD: sre-jobs')" && ! grep -q 'CARD' <<<"$msg" || { echo "FAIL a CARD that exists is warned or refused ($msg)"; fail=1; }
msg="$(cg 'CARD: sre-jobs, backend')" && ! grep -q 'CARD' <<<"$msg" || { echo "FAIL two CARDs that exist are warned or refused ($msg)"; fail=1; }
msg="$(cg 'CARD: engineering')"; [ $? = 0 ] && grep -q 'BRIEF_THIN.*valid cards: backend, sre-jobs' <<<"$msg" || { echo "FAIL a CARD that does not exist is not warned with the valid names ($msg)"; fail=1; }
msg="$(cg '')"; [ $? = 0 ] && grep -q 'BRIEF_THIN.*CARD' <<<"$msg" || { echo "FAIL a brief with no CARD is not warned ($msg)"; fail=1; }
msg="$(QG_CARDS_DIR="$T/no-cards" cg 'CARD: sre-jobs')"; [ $? = 0 ] && grep -q 'BRIEF_THIN.*CARD unknown' <<<"$msg" || { echo "FAIL an unreadable cards folder is silent ($msg)"; fail=1; }
# SHOWN IN CHAT FIRST (item 6), a WARNING since 16 Dec 2026 (her words: "launching a builder should not take this many triees"):
# the lines are still checked by meaning and the warning names what is missing, but the launch goes on (exit 0).
five="$good CARD: sre-jobs"
# shellcheck disable=SC2069  # stderr only: the refusal text, stdout dropped
ch(){ b "$five" | CHAT="$1" withchat | node brief-gate.mjs 2>/dev/null; }
ch "$five" >/dev/null || { echo "FAIL the five lines shown word for word are refused"; fail=1; }
ch 'Here is the plan. Her words: yes to all the plan changes. Expert: a senior SRE running batch jobs. Customer: none, these are gate fixtures no buyer ever sees. It entails the map entry and its test. Scope: the business map; review class none.' >/dev/null || { echo "FAIL the five lines in other words (same meaning) are refused"; fail=1; }
msg="$(ch 'Launching the builder now.')"; [ $? = 0 ] && grep -q 'FIVE_LINES_NOT_SHOWN (warning, the launch goes on).*show her the five lines in chat first' <<<"$msg" || { echo "FAIL a launch with no lines in chat is not a warning naming the fix ($msg)"; fail=1; }
msg="$(ch 'Her words: yes to all plan changes. Expert: senior SRE who runs batch jobs. Customer: none — gate fixtures that no buyer sees.')"; [ $? = 0 ] && grep -q 'ENTAILS' <<<"$msg" || { echo "FAIL a chat missing only ENTAILS does not warn naming it ($msg)"; fail=1; }
b "$five" | NOCHAT=1 withchat | node brief-gate.mjs 2>/dev/null | grep -q FIVE_LINES_NOT_SHOWN || { echo "FAIL a launch with no transcript does not warn (unknown is never a silent pass)"; fail=1; }
tp(){ b "$five" | NOCHAT=1 withchat | sed "s#}\$#,\"transcript_path\":\"$1\"}#" | node brief-gate.mjs 2>/dev/null | grep -q FIVE_LINES_NOT_SHOWN && return 2; return 0; }
tp "$T/gone.jsonl"; [ $? = 2 ] || { echo "FAIL an unreadable transcript passes"; fail=1; }
# The chat window is this turn and the one before: lines shown, her "go", then the launch passes; two turns back does not.
fivetxt="$(b "$five" | node -e 'console.log(JSON.parse(require("fs").readFileSync(0,"utf8")).tool_input.prompt)')"
asst(){ node -e 'console.log(JSON.stringify({type:"assistant",message:{content:[{type:"text",text:process.argv[1]}]}}))' "$1"; }
usr(){ node -e 'console.log(JSON.stringify({type:"user",message:{content:process.argv[1]}}))' "$1"; }
{ usr 'plan it'; asst "$fivetxt"; usr 'go'; asst 'launching'; } > "$T/turns.jsonl"
tp "$T/turns.jsonl" || { echo "FAIL lines shown the turn before her go are refused"; fail=1; }
{ cat "$T/turns.jsonl"; usr 'and another thing'; asst 'launching'; } > "$T/old.jsonl"
tp "$T/old.jsonl"; [ $? = 2 ] || { echo "FAIL lines shown two turns back pass"; fail=1; }
# Back to back (PR 357): her "ok ho" then "*go" with no reply between are one turn, so the lines shown before them count;
# a split message two turns on still closes the window.
{ usr 'plan it'; asst "$fivetxt"; usr 'ok ho'; usr '*go'; asst 'launching'; } > "$T/b2b.jsonl"
tp "$T/b2b.jsonl" || { echo "FAIL two of her messages back to back hid the lines shown just before them"; fail=1; }
{ cat "$T/turns.jsonl"; usr 'and'; usr 'another'; asst 'launching'; } > "$T/b2bold.jsonl"
tp "$T/b2bold.jsonl"; [ $? = 2 ] || { echo "FAIL lines shown two turns back pass when her last message was split"; fail=1; }
# A tool result is not her message: the window does not close on it.
{ usr 'plan it'; asst "$fivetxt"; usr 'go'; node -e 'console.log(JSON.stringify({type:"user",message:{content:[{type:"tool_result",content:"ok"}]}}))'; asst 'launching'; } > "$T/tool.jsonl"
tp "$T/tool.jsonl" || { echo "FAIL a tool result closed the chat window"; fail=1; }
# ONE TRY (her words 16 Dec 2026): a brief with several problems names them all in one refusal.
msg="$(b 'NEW: yes — a brand new intake screen. Build: a new seat called Juniper.' | withchat | node brief-gate.mjs 2>&1 >/dev/null)"; [ $? = 2 ] && grep -q 'all listed at once' <<<"$msg" && grep -q 'BRIEF_INCOMPLETE' <<<"$msg" && grep -q 'ASK_FIRST' <<<"$msg" && grep -q 'PANEL_MISSING' <<<"${msg%%Also, not a stop*}" && grep -q 'Also, not a stop: BRIEF_THIN.*EXPERT POV' <<<"$msg" || { echo "FAIL the stops and the paperwork gaps are not named in one refusal ($msg)"; fail=1; }
# PARKED STAYS PARKED (her words 11 Dec 2026): a brief that builds for a paused business is refused; her quoted go passes;
# a paused name only in the context lines (not ASKED FOR, SCOPE or ENTAILS) passes.
run 2 "$(b "${min/SCOPE: 1. the business map/SCOPE: 1. how-we-know repo Shorts}")" "a brief whose SCOPE names a paused business is refused"
run 0 "$(b "${min/SCOPE: 1. the business map/SCOPE: 1. how-we-know repo Shorts} HER GO: “turn How We Know back on”")" "her quoted go for the paused business passes"
run 0 "$(b "$min NOTE: How We Know stays paused")" "a paused name outside ASKED FOR, SCOPE and ENTAILS passes"
node -e 'import("./brief-gate.mjs").then(m=>process.exit(/could not be read/.test(m.parkedProblem("SCOPE: x","/nope.json")||"")?0:1))' </dev/null || { echo "FAIL an unreadable map is not reported"; fail=1; }
# PARKED, MODEL FIRST (her words 21 Dec 2026: "what is not smart enough to distinguish"): the name match is only a screen; a model
# reads the brief and only "for_paused_business": true blocks. Stubbed model (QG_MODEL_CMD); no answer = the old word-match block, labelled.
# The fixture map plus one paused unit (bad: a malformed alias list, which throws inside the check).
pkmap(){ node -e 'const m=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8"));m.businesses[0].units.push(JSON.parse(process.argv[2]));require("fs").writeFileSync(process.argv[3],JSON.stringify(m))' "$T/map.json" "$1" "$2"; }
pkmap '{"key":"youtube-channels","label":"YouTube channels","aliases":["YouTube"],"status":"paused","trigger":"she turns a channel back on","ruling":{"words":"my YT channels are parked"}}' "$T/pk-map.json"
pkmap '{"key":"youtube-channels","label":"YouTube channels","aliases":{"bad":1},"status":"paused"}' "$T/pk-bad-map.json"
printf '%s\n' 'cat >> "$PK_SEEN"; echo "{\"for_paused_business\":false,\"why\":\"YouTube is only where creator studios upload\"}"' > "$T/pk-false.sh"
printf '%s\n' 'cat >/dev/null; echo "{\"for_paused_business\":true,\"why\":\"the videos are for her paused channel\"}"' > "$T/pk-true.sh"
printf '%s\n' 'cat >/dev/null; echo "Sure. {\"for_paused_business\":false}"' > "$T/pk-prose.sh"
printf '%s\n' 'cat >/dev/null; echo "{\"for_paused_business\":\"false\"}"' > "$T/pk-notbool.sh"
printf '%s\n' 'cat >/dev/null; exit 1' > "$T/pk-down.sh"
printf '%s\n' 'cat >/dev/null; sleep 6; echo "{\"for_paused_business\":false}"' > "$T/pk-slow.sh"
# shellcheck disable=SC2069  # stderr is the message under test, stdout is dropped
pk(){ addpov "$(b "$3")" | withchat | QG_NO_MODEL='' QG_MAP="${PKMAP:-$T/pk-map.json}" QG_MODEL_CMD="$1" QG_MODEL_PRIVATE_OK=1 PK_SEEN="$T/pk-seen" QG_TALK_SECS=2 TASK_SHEETS_DIR="$T/tasks" node brief-gate.mjs 2>&1 >/dev/null; echo "rc=$?"; }
pkok(){ out="$(pk "$1" "$2" "$3")"; grep -q "^rc=$2\$" <<<"$out" && { [ -z "${5:-}" ] || grep -qF -- "$5" <<<"$out"; } || { echo "FAIL want $2 (${5:-}) got: $(tail -3 <<<"$out" | cut -c1-300): $4"; fail=1; }; }
upload='ASKED FOR: “add upload to the creator studios video platform” SCOPE: 1. the creator studios upload to YouTube REVIEW CLASS: none — internal tooling'
mine='ASKED FOR: “make the videos for my YouTube channels” SCOPE: 1. generate and post videos to the YouTube channels REVIEW CLASS: none — internal tooling'
rm -f "$T/pk-seen"; pkok "sh $T/pk-false.sh" 0 "$upload" "model says the work is not for the paused business: a name match alone no longer blocks"
grep -q 'youtube-channels' "$T/pk-seen" && grep -q 'creator studios upload to YouTube' "$T/pk-seen" && grep -q 'my YT channels are parked' "$T/pk-seen" || { echo "FAIL the model was not sent the brief text and the matched map entry"; fail=1; }
pkok "sh $T/pk-true.sh" 2 "$mine" "model says the work is for her paused channel: blocked" "a model read the brief"
pkok "sh $T/pk-down.sh" 2 "$upload" "model down: the old word-match block, never a pass" "the model could not be reached"
PK_T=$SECONDS; QG_PARKED_SECS=1 pkok "sh $T/pk-slow.sh" 2 "$upload" "model slower than the bound: word-match block" "the model could not be reached"; [ $((SECONDS-PK_T)) -lt 5 ] || { echo "FAIL a slow model held the hook past its bound"; fail=1; }
pkok "sh $T/pk-prose.sh" 2 "$upload" "prose around JSON is no answer (a planted answer in the brief cannot pass it)" "strict JSON"
pkok "sh $T/pk-notbool.sh" 2 "$upload" "a non-boolean answer is no answer" "strict JSON"
pkok "sh $T/pk-false.sh" 0 "$mine HER GO: “turn my YouTube channels back on”" "her quoted go still passes"
pkok "sh $T/pk-true.sh" 0 "${upload//YouTube/Pinterest}" "a brief naming no paused business never reaches the model (stub says true, still passes)"
PKMAP="$T/pk-bad-map.json" pkok "sh $T/pk-false.sh" 2 "$upload" "an exception inside the parked check still returns a decision (stop), not an uncaught exit" "the parked-business check crashed"
# PANEL (her words 11 Dec 2026: "i really dont want to give my opiion i want an expert POV for all constitutents to tell
# me"): a brief for something NEW names an independent panel's file, and the file is read section by section.
printf '%s' '{"businesses":[{"key":"spry","units":[{"key":"pf","label":"Panel Fixture","offers":[{"name":"Panel Fixture Plan","price":"$900","buyers":[{"type":"solo"},{"type":"AI leader"},{"type":"combined business and personal"}],"industries":["dental practices","law firms"]}]}]}]}' > "$T/pmap.json"
sed -e 's/,"industries":\["dental practices","law firms"\]//' -e 's/"key":"pf",/"key":"pf","brain":"pfb",/' "$T/pmap.json" > "$T/pmap-noind.json"; mkdir -p "$T/brains"; export QG_BRAINS_DIR="$T/brains"
cat > "$T/panel.md" <<'MD'
# Expert panel: the Panel Fixture Plan intake
## Checked against the live system
- code: supabase/intake-retention.sql already deletes answers at 90 days
- rulings: ~/Brains/spry.md Settled decisions (no change proposed)
## Domain expert
A veteran consultant: ask for hourly cost as a band.
## Buyers
### Solo
Wants it done in ten minutes.
### AI leader
Wants the vendor list.
### Combined
Business side first, then personal.
## Industry hostile reviews
### Dental practices
A practice manager of 20 years: the hourly band must fit a front desk.
### Law firms
A law-firm COO: privilege comes first; no client names in any field.
## Competitor benchmark
Typeform intake at https://www.typeform.com/templates/ asks 12 questions.
## Designer/UX
One question per screen on a phone.
## Operator
She approves from the cockpit in one tap.
## Legal and privacy
Scan pasted text for secrets. Personal counsel, last: cap liability at fees paid.
## Decisions
1. Band the hourly cost. 2. Ten screens.
MD
pnew="$min ENTAILS: the intake; its test. BUYER BAR: n/a — fixture that no buyer ever sees. NEW: yes — the Panel Fixture Plan intake screen"
# shellcheck disable=SC2069  # stderr only: the refusal text, stdout dropped
pg(){ addpov "$(b "$1")" | withchat | QG_MAP="${PMAP:-$T/pmap.json}" node brief-gate.mjs 2>&1 >/dev/null; }
msg="$(pg "$pnew")"; [ $? = 2 ] && grep -q 'PANEL_MISSING: this brief builds something new' <<<"$msg" && grep -q 'PANEL REVIEW:' <<<"$msg" && grep -q 'NEW: no' <<<"$msg" || { echo "FAIL a NEW brief with no panel file is not refused with PANEL_MISSING and the fix ($msg)"; fail=1; }
msg="$(pg "$pnew PANEL: $T/gone.md")"; [ $? = 2 ] && grep -q 'PANEL_MISSING: the panel file .*gone.md does not exist' <<<"$msg" || { echo "FAIL a PANEL file that does not exist is not refused ($msg)"; fail=1; }
msg="$(pg "$pnew PANEL: panel.md")"; [ $? = 2 ] && grep -q 'not an absolute path' <<<"$msg" || { echo "FAIL a relative PANEL path is not refused ($msg)"; fail=1; }
pg "$pnew PANEL: $T/panel.md" >/dev/null || { echo "FAIL a complete panel file is refused ($(pg "$pnew PANEL: $T/panel.md"))"; fail=1; }
pg "${pnew/NEW: yes — the Panel Fixture Plan intake screen/NEW: no — repair the broken link on the intake}" >/dev/null || { echo "FAIL a repair (NEW: no) with no panel is refused"; fail=1; }
msg="$(pg "${pnew/NEW: yes — the Panel Fixture Plan intake screen/REVIEW CLASS: launch — first public page}")"; [ $? = 2 ] && grep -q 'PANEL_MISSING.*REVIEW CLASS: launch' <<<"$msg" || { echo "FAIL a launch-class brief with no panel passes ($msg)"; fail=1; }
# Incomplete: no competitor link, no personal counsel, no operator section, an empty designer section, the H1 title the
# only "expert", "technology leader" standing in for "AI leader".
sed -e 's#https://www.typeform.com/templates/#their site#' -e 's/Personal counsel, last: cap/Cap/' -e 's/^## Operator$/## Notes/' -e 's/^One question per screen on a phone.$//' -e 's/^## Domain expert$/## Background/' -e 's/^### AI leader$/### Technology leader/' "$T/panel.md" > "$T/thin.md"
msg="$(pg "$pnew PANEL: $T/thin.md")"; [ $? = 2 ] || { echo "FAIL an incomplete panel file passes"; fail=1; }
why="${msg%%. Launch a panel agent first*}"  # the reason only: the fix text names every heading
for want in 'PANEL_INCOMPLETE' '"domain expert" section' '"designer/UX" section' '"operator" section' 'real link' 'personal counsel' 'buyer type(s) AI leader in the buyers section'; do
  grep -qF "$want" <<<"$why" || { echo "FAIL the incomplete-panel refusal does not name: $want ($msg)"; fail=1; }
done
gone="${msg#*buyer type(s) }"; gone="${gone%% in the buyers section*}"; [ "$gone" = "AI leader" ] || { echo "FAIL a buyer type the file names (solo, Combined + business) is called missing ($msg)"; fail=1; }
# Hostile reviews per buyer type and per target industry (the owner, 11 Dec 2026: "hostile reviews from each of these 11 +
# how ever many industries we are going after"): each is an entry of its own; industries from the map, else the brain.
sed '/^### Law firms$/,/^A law-firm COO/d' "$T/panel.md" > "$T/noind.md"
msg="$(pg "$pnew PANEL: $T/noind.md")"; [ $? = 2 ] && grep -qF 'missing: law firms' <<<"${msg%%. Launch a panel agent first*}" || { echo "FAIL a panel missing a target industry's review is not refused naming it ($msg)"; fail=1; }
grep -qF 'dental practices,' <<<"${msg##*missing: law firms}" && ! grep -qF 'missing: dental' <<<"$msg" || { echo "FAIL an industry the panel reviews (dental) is called missing ($msg)"; fail=1; }
msg="$(PMAP="$T/pmap-noind.json" pg "$pnew PANEL: $T/panel.md")"; [ $? = 2 ] && grep -qF 'none listed. Add them to the business map' <<<"${msg%%. Launch a panel agent first*}" || { echo "FAIL a sold product with no industry list anywhere is not refused, saying to add it ($msg)"; fail=1; }
printf '# pf brain\n- **Target industries:** dental practices, law firms\n' > "$T/brains/pfb.md"
PMAP="$T/pmap-noind.json" pg "$pnew PANEL: $T/panel.md" >/dev/null || { echo "FAIL the brain's Target industries line is not read when the map has none ($(PMAP="$T/pmap-noind.json" pg "$pnew PANEL: $T/panel.md"))"; fail=1; }
printf '# pf brain\n- **Target industries:** dental practices, law firms, clinics\n' > "$T/brains/pfb.md"
msg="$(PMAP="$T/pmap-noind.json" pg "$pnew PANEL: $T/panel.md")"; [ $? = 2 ] && grep -qF 'missing: clinics' <<<"$msg" || { echo "FAIL an industry from the brain list is not required ($msg)"; fail=1; }
rm "$T/brains/pfb.md"
# A buyer type named only in passing (not an entry of its own) is no review of it.
sed -e 's/^### Solo$/### Owners/' -e 's/^Wants it done in ten minutes.$/Unlike a solo buyer, wants a team view./' "$T/panel.md" > "$T/passing.md"
msg="$(pg "$pnew PANEL: $T/passing.md")"; [ $? = 2 ] && grep -qF 'buyer type(s) solo in the buyers' <<<"$msg" || { echo "FAIL a buyer type named only in passing counts as its review ($msg)"; fail=1; }
# The live-system section (11 Dec 2026): missing, or with no path read, or no rulings read, is refused, named.
sed '/^## Checked against the live system$/,/^## Domain expert$/{/^## Domain expert$/!d;}' "$T/panel.md" > "$T/nolive.md"
msg="$(pg "$pnew PANEL: $T/nolive.md")"; [ $? = 2 ] && grep -qF '"checked against the live system" section' <<<"${msg%%. Launch a panel agent first*}" || { echo "FAIL a panel with no live-system section is not refused naming it ($msg)"; fail=1; }
sed -e 's#^- code: supabase/intake-retention.sql already#- code: the intake table already#' -e 's#~/Brains/spry.md#the spry brain#' "$T/panel.md" > "$T/nopath.md"
msg="$(pg "$pnew PANEL: $T/nopath.md")"; [ $? = 2 ] && grep -qF 'a path or link the panel read' <<<"${msg%%. Launch a panel agent first*}" || { echo "FAIL a live-system section naming no path is not refused ($msg)"; fail=1; }
sed -e 's#^- rulings: ~/Brains/spry.md Settled decisions (no change proposed)#- also read: ~/Work/notes.md#' "$T/panel.md" > "$T/norule.md"
msg="$(pg "$pnew PANEL: $T/norule.md")"; [ $? = 2 ] && grep -qF 'the rulings read' <<<"${msg%%. Launch a panel agent first*}" || { echo "FAIL a live-system section naming no rulings is not refused ($msg)"; fail=1; }
# GROWTH seat (her words 19 Dec 2026: "we have to be crafty and play in bounds"): a SOLD product's panel also needs a
# "Growth marketer" section with content; work nobody buys does not. The legal seat alone had set a "promo code" page's layout.
psold="${pnew/BUYER BAR: n\/a — fixture that no buyer ever sees./BUYER BAR: \$900 — an ops director who just paid — a consultant audit — make first WILL PAY: the ops director gets procedures written for her own team, which ChatGPT cannot know SAMPLE: make first MUST FIND: solo: ten minutes, done. AI leader: the vendor list. combined business and personal: business first, then personal.}"
{ cat "$T/panel.md"; printf '## Growth marketer\nOne reason to switch: setup in 10 minutes instead of 3 days. It goes in the H1. The reference ad leads with that number.\n'; } > "$T/growth.md"
msg="$(pg "$psold PANEL: $T/panel.md")"; [ $? = 2 ] && grep -qF 'PANEL_INCOMPLETE' <<<"$msg" && grep -qF '"growth marketer" section with content' <<<"${msg%%. Launch a panel agent first*}" || { echo "FAIL a sold product's panel with no growth marketer section is not refused naming it ($msg)"; fail=1; }
{ cat "$T/panel.md"; printf '## Growth marketer\n\n'; } > "$T/growth-empty.md"
msg="$(pg "$psold PANEL: $T/growth-empty.md")"; [ $? = 2 ] && grep -qF '"growth marketer" section' <<<"$msg" || { echo "FAIL an EMPTY growth marketer heading counts ($msg)"; fail=1; }
sed 's/^## Domain expert$/## Domain expert (a growth marketer)/' "$T/panel.md" > "$T/growth-pass.md"
msg="$(pg "$psold PANEL: $T/growth-pass.md")"; [ $? = 2 ] && grep -qF '"growth marketer" section' <<<"$msg" || { echo "FAIL a growth marketer named only inside another heading counts ($msg)"; fail=1; }
pg "$psold PANEL: $T/growth.md" >/dev/null || { echo "FAIL a sold product's panel WITH a growth section is refused ($(pg "$psold PANEL: $T/growth.md"))"; fail=1; }
pg "$pnew PANEL: $T/panel.md" >/dev/null || { echo "FAIL a non-sold brief (BUYER BAR n/a) is asked for a growth marketer section ($(pg "$pnew PANEL: $T/panel.md"))"; fail=1; }
# PANEL: alone (no NEW:) is still read.
msg="$(pg "$min ENTAILS: the intake; its test. BUYER BAR: n/a — fixture that no buyer ever sees. PANEL: $T/thin.md")"; [ $? = 2 ] && grep -q PANEL_INCOMPLETE <<<"$msg" || { echo "FAIL a PANEL: file with no NEW: line is not read ($msg)"; fail=1; }
pg "${pnew/NEW: yes — the Panel Fixture Plan intake screen/REVIEW CLASS: launch — first public page} PANEL: $T/panel.md" >/dev/null || { echo "FAIL a launch-class brief with a complete panel is refused"; fail=1; }
# The map unread: the hook stops earlier (BUYER BAR unknown); the panel check alone also refuses (never a pass on nothing read).
QG_MAP="$T/no-map.json" node -e 'import("./pov-gates.mjs").then(m=>{const r=m.panelProblem(process.argv[1]);process.exit(r&&/buyer types \(unknown/.test(r.why)?0:1)})' "NEW: yes PANEL: $T/panel.md" </dev/null || { echo "FAIL an unreadable map passes the panel's buyer check"; fail=1; }
# Scheduled and ai-run'd runs (seq-bin #310: every ai-run lane loads this gate) never meet PANEL on routine work: a job's
# repair or diagnosis brief declares nothing new and passes; an agy subagent (the bridge sends it as a helper) passes.
rep="$min ENTAILS: the failing step; its test. BUYER BAR: n/a — fixture that no buyer ever sees. Repair the Panel Fixture Plan intake's broken save button."
AI_RUN_CALLER=ci-sweep AI_RUN_ROLE=worker pg "$rep" >/dev/null || { echo "FAIL an ai-run job's repair brief (no NEW:) is refused ($(AI_RUN_CALLER=ci-sweep pg "$rep"))"; fail=1; }
AI_RUN_CALLER=ci-sweep pg "${rep/Repair the Panel Fixture Plan intake\'s broken save button./Diagnose why the intake page is slow; build nothing.}" >/dev/null || { echo "FAIL an ai-run diagnosis brief is refused"; fail=1; }
BR="$(printf '%s' '{"hookEventName":"PreToolUse","toolCall":{"name":"invoke_subagent","args":{"TypeName":"DeepCoder","Prompt":"NEW: yes — check the nightly job and rerun it"}},"cwd":"/tmp"}' | node ai-run-gates.mjs agy-hook)"
[ "$BR" = "{}" ] || { echo "FAIL an agy subagent through the ai-run bridge is refused by PANEL ($BR)"; fail=1; }
# A panel runs on any of these agent types, and so does a PR reviewer.
ag(){ printf '{"tool_name":"Agent","tool_input":{"subagent_type":"%s","prompt":"%s"}}' "$1" "$2" | node brief-gate.mjs >/dev/null 2>&1; }
ag reviewer 'PANEL REVIEW: judge the Panel Fixture Plan intake design from every constituent' || { echo "FAIL a pre-build panel reviewer is refused"; fail=1; }
ag claude 'PANEL REVIEW: judge the Panel Fixture Plan intake design from every constituent' || { echo "FAIL a pre-build panel as claude is refused"; fail=1; }
ag general-purpose 'PANEL REVIEW: judge the Panel Fixture Plan intake design from every constituent' || { echo "FAIL a pre-build panel as general-purpose is refused"; fail=1; }
ag reviewer 'review seq23/boss-os#540' || { echo "FAIL a PR reviewer is refused"; fail=1; }
# DOCS (task 30, her go 12 Dec 2026): every builder brief names the current docs it read (a URL or a file path), or says
# n/a with a 4+ word reason. These cases run without the fixture's DOCS line (NODOCS).
NODOCS=1 thin "$(b "$min")" "DOCS" "a builder brief with no DOCS line is warned"
NODOCS=1 run 0 "$(b "$min DOCS: https://docs.github.com/en/rest/search/search (repo search)")" "DOCS with a docs URL passes"
NODOCS=1 run 0 "$(b "$min DOCS: ~/GitHub/boss-os/node_modules/hono/README.md")" "DOCS with a file path passes"
NODOCS=1 run 0 "$(b "$min DOCS: claude --help (the --tools flag)")" "DOCS naming a CLI's own help passes"
NODOCS=1 run 0 "$(b "$min DOCS: n/a — shell wording only, no library calls")" "DOCS n/a with a 4+ word reason passes"
NODOCS=1 thin "$(b "$min DOCS: n/a")" "DOCS" "DOCS n/a with no reason is warned"
NODOCS=1 thin "$(b "$min DOCS: the Stripe docs from memory")" "DOCS" "DOCS naming no doc a reader can open is warned"
NODOCS=1 run 0 "$(b "DOCS: https://hono.dev/docs/api/routing $min")" "DOCS ends at the next label, then the brief passes"
dm="$(NODOCS=1 said "$(addpov "$(b "$min")")")"; case "$dm" in *"no DOCS: line"*"agent-brief skill has each line's form"*) ;; *) echo "FAIL the DOCS warning does not name the line and where its form is ($dm)"; fail=1;; esac
NODOCS=1 run 0 '{"tool_name":"Agent","tool_input":{"subagent_type":"helper","prompt":"look up a thing"}}' "a helper brief needs no DOCS line"
# VIEWS (her plan, 15 Dec 2026): the views a task needs, saved per kind of job; the required POV checks still run.
vf="$T/views-case.json"; rm -f "$vf"
vr(){ QG_VIEWS_FILE="$vf" NOVIEWS=1 run "$@"; }
vthin(){ QG_VIEWS_FILE="$vf" NOVIEWS=1 thin "$@"; }
# shellcheck disable=SC2069  # stderr only: the refusal text, stdout dropped
vmsg(){ NOVIEWS=1 NOCARD=1 QG_VIEWS_FILE="$vf" said "$(b "$good CARD: sre-jobs $1")"; }
vthin "$(b "$min")" "VIEWS" "a builder brief with no VIEWS line is warned"
vm="$(vmsg '')"; case "$vm" in *"VIEWS: <kind of job>"*"valid views: backend, sre-jobs"*) ;; *) echo "FAIL the VIEWS warning does not say the fix and the valid views ($vm)"; fail=1;; esac
vthin "$(b "$min VIEWS: sre-jobs")" "VIEWS" "VIEWS with no kind of job is warned"
vthin "$(b "$min VIEWS: batch jobs — engineering")" "VIEWS" "a VIEWS naming a view with no card is warned"
[ ! -e "$vf" ] || { echo "FAIL a warned VIEWS line saved views"; fail=1; }
vr 0 "$(b "$min VIEWS: batch jobs — sre-jobs, backend")" "VIEWS naming a kind and two cards that exist passes"
[ "$(node -e 'console.log(JSON.stringify(JSON.parse(require("fs").readFileSync(process.argv[1],"utf8"))["batch-jobs"]))' "$vf")" = '["backend","sre-jobs"]' ] || { echo "FAIL the passing brief's views were not saved under its kind ($(cat "$vf" 2>&1))"; fail=1; }
vthin "$(b "$min VIEWS: batch jobs — sre-jobs")" "VIEWS" "a later brief of the same kind that drops a saved view is warned"
vm="$(vmsg 'VIEWS: Batch Jobs — sre-jobs')"; case "$vm" in *"drops saved view(s) backend"*) ;; *) echo "FAIL dropping a saved view is not named (same kind, other case) ($vm)"; fail=1;; esac
vr 0 "$(b "$min VIEWS: batch jobs — backend, sre-jobs")" "the same kind with the same views passes"
vr 0 "$(b "$min VIEWS: other work — sre-jobs")" "another kind keeps its own views"
printf 'not json' > "$T/views-bad.json"
QG_VIEWS_FILE="$T/views-bad.json" NOVIEWS=1 thin "$(b "$min VIEWS: batch jobs — sre-jobs")" "VIEWS" "unreadable saved views warn (never a pass on unknown)"
# The required POV checks still run whatever VIEWS says.
vm="$(vmsg 'VIEWS: batch jobs — sre-jobs, backend' )" && ! grep -q BRIEF_THIN <<<"$vm" || { echo "FAIL the full brief with VIEWS is warned or refused ($vm)"; fail=1; }
nox="${good/EXPERT POV: Senior SRE who runs batch jobs /}"; [ "$nox" != "$good" ] || { echo "FAIL fixture: no EXPERT POV to take out"; fail=1; }
# shellcheck disable=SC2069  # stderr only: the refusal text, stdout dropped
vm="$(NOVIEWS=1 NOCARD=1 QG_VIEWS_FILE="$vf" said "$(b "$nox CARD: sre-jobs VIEWS: batch jobs — sre-jobs, backend")")"; [ $? = 0 ] && grep -q 'BRIEF_THIN.*EXPERT POV' <<<"$vm" || { echo "FAIL a VIEWS line replaced EXPERT POV ($vm)"; fail=1; }
QG_VIEWS_FILE="$vf" NOVIEWS=1 NOCARD=1 thin "$(b "$min VIEWS: batch jobs — sre-jobs, backend")" "CARD" "a VIEWS line never replaces CARD"
NOVIEWS=1 run 0 '{"tool_name":"Agent","tool_input":{"subagent_type":"helper","prompt":"look up a thing"}}' "a helper brief needs no VIEWS line"
# Overlapping launches each keep their kind (Codex review of #363): 12 saves at once, 12 kinds kept, no lock left behind.
pf="$T/views-par.json"
for k in $(seq 1 12); do node --input-type=module -e "import { saveViews } from './pov-gates.mjs'; const r = saveViews('VIEWS: kind $k — sre-jobs', process.argv[1]); if (r) { console.error(r); process.exit(1); }" "$pf" & done; wait
[ "$(node -e 'console.log(Object.keys(JSON.parse(require("fs").readFileSync(process.argv[1],"utf8"))).length)' "$pf" 2>&1)" = 12 ] || { echo "FAIL overlapping saves lost a kind ($(cat "$pf" 2>&1))"; fail=1; }
[ ! -e "$pf.lock" ] || { echo "FAIL a save left its lock behind"; fail=1; }
# WHAT STILL STOPS (her go 26 Dec 2026): a brief with only her quoted words and a REVIEW CLASS launches, warned once.
bare="$(b 'ASKED FOR: “yes go ahead” REVIEW CLASS: none — internal tooling')"
out="$(echo "$bare" | NOCARD=1 NOVIEWS=1 NODOCS=1 withchat | TASK_SHEETS_DIR="$T/tasks" node brief-gate.mjs 2>/dev/null)"; [ $? = 0 ] && node -e 'const m=JSON.parse(process.argv[1]).systemMessage;process.exit((m.match(/BRIEF_THIN/g)||[]).length===1&&["no SCOPE","EXPERT POV","CUSTOMER POV","ENTAILS","DOCS","CARD","VIEWS"].every(w=>m.includes(w))&&!m.includes("\n")?0:1)' "$out" || { echo "FAIL a bare brief does not launch with one warning line naming every gap ($out)"; fail=1; }
node pov-gates.mjs --self-test >/dev/null || { echo "FAIL pov-gates self-test"; fail=1; }
# A paperwork check that CRASHES is named in the warning, the later checks still run, and a safety stop still refuses.
cr="$T/crash"; mkdir -p "$cr"; cp brief-gate.mjs quality-gates.mjs review-hold.mjs plan-lint.mjs land "$cr"/
sed 's/^export const povProblem = (txt) => {$/export const povProblem = (txt) => { throw new Error("boom");/' pov-gates.mjs > "$cr/pov-gates.mjs"
grep -q 'throw new Error("boom")' "$cr/pov-gates.mjs" || { echo "FAIL fixture: povProblem was not made to crash"; fail=1; }
out="$(echo "$bare" | NOCARD=1 NOVIEWS=1 NODOCS=1 withchat | TASK_SHEETS_DIR="$T/tasks" node "$cr/brief-gate.mjs" 2>/dev/null)"; [ $? = 0 ] && grep -q 'EXPERT POV could not be checked (boom).*CUSTOMER POV' <<<"$out" || { echo "FAIL a crashed paperwork check is not named, or stops the launch ($out)"; fail=1; }
echo "$(b x)" | withchat | TASK_SHEETS_DIR="$T/tasks" node "$cr/brief-gate.mjs" >/dev/null 2>&1; [ $? = 2 ] || { echo "FAIL a crashed paperwork check lets an unsafe brief launch"; fail=1; }
# NIGHT CAP (her words 28 Dec 2026): the sixth builder is refused in night builder mode, counted across seats.
sub(){ mkdir -p "$T/home/$1/projects/p/s$3/subagents"; : > "$T/home/$1/projects/p/s$3/subagents/agent-$3.jsonl"
  printf '{"agentType":"%s","toolUseId":"tu%s","finished":%s}' "$2" "$3" "$4" > "$T/home/$1/projects/p/s$3/subagents/agent-$3.meta.json"; }
good="$(node -e 'const i={subagent_type:"builder",prompt:process.argv[1]};console.log(JSON.stringify({tool_name:"Agent",tool_use_id:process.argv[2],tool_input:i}))' "$POV"'ASKED FOR: "cap the night builders" SCOPE: 1. the cap. REVIEW CLASS: none — a gate fixture only. NEW: no — a repair.' new1)"
# shellcheck disable=SC2069 # on purpose: only the refusal text (stderr) is read, stdout is dropped
cap(){ echo "$good" | sed "s/new1/$1/" | withchat | BRIEF_GATE_NIGHT="${2:-1}" node brief-gate.mjs 2>&1 >/dev/null; }
for n in 1 2 3; do sub .claude builder $n false; done; sub .claude-westpeek builder 4 false
sub .claude builder 5 true; sub .claude helper 6 false; sub .claude builder 7 false; touch -t 202601010000 "$T/home/.claude/projects/p/s7/subagents/agent-7.jsonl"
out="$(cap a)" || { echo "FAIL the fifth builder is refused (finished, silent and helper agents must not count): $out"; fail=1; }
out="$(cap b)"; [ $? = 2 ] && grep -q "NIGHT_CAP: 5 builders" <<<"$out" || { echo "FAIL the sixth builder launched, a claim just made must count: $out"; fail=1; }
[ ! -e "$T/night/launches/b" ] || { echo "FAIL a refused builder kept its place"; fail=1; }
cap c 0 >/dev/null || { echo "FAIL the cap refused by day"; fail=1; }
rm -rf "$T/night/launches"; sub .claude builder 8 false; sub .claude builder 5 true
out="$(cap tu8)" || { echo "FAIL a builder already on disk is counted twice against its own launch: $out"; fail=1; }
mv "$T/home" "$T/gone"; out="$(echo "$good" | withchat | BRIEF_GATE_NIGHT=1 node brief-gate.mjs)"; [ $? = 0 ] && grep -q "NIGHT_CAP not checked" <<<"$out" || { echo "FAIL a count that fails is silent or stops the night: $out"; fail=1; }; mv "$T/gone" "$T/home"
env -u BRIEF_GATE_NIGHT node --input-type=module -e '
import {writeFileSync} from "node:fs"; import {pathToFileURL} from "node:url";
const {nightBuilderMode:m}=await import(pathToFileURL(process.cwd()+"/brief-gate.mjs").href); const f=process.argv[1]; const d=(day,h,mi=0)=>new Date(2026,11,day,h,mi);
const bad=[]; const ok=(c,l)=>c||bad.push(l);
ok(m(d(28,22),f)&&m(d(28,3),f)&&!m(d(28,6,30),f)&&!m(d(28,21),f),"hours 22:00-06:30");
writeFileSync(f,d(28,20).toISOString()); ok(m(d(28,20,5),f)&&!m(d(28,19),f)&&!m(d(29,7),f)&&!m(d(29,21),f),"typed at 20:00: from then to 06:30 only");
if(bad.length){console.log("FAIL night mode: "+bad.join("; "));process.exit(1)}process.exit(0)' "$T/flag" </dev/null || fail=1
# REVIEWS BEFORE THE BUILD (rule reviews-before-build, her words 30 Dec 2026): no build on a plan or design while a
# review of it is still running or its plan file says a must-fix is open. A repair of something broken live goes now.
rv="$T/rv"; mkdir -p "$rv/s1/subagents"; : > "$rv/s1.jsonl"; plan="$rv/ARCHITECTURE.md"
agent(){ # <id> <type> <finished> <its brief>: one record as the harness writes it
  printf '{"agentType":"%s","toolUseId":"%s","description":"%s","finished":%s}' "$2" "$1" "$1" "$3" > "$rv/s1/subagents/agent-$1.meta.json"
  node -e 'process.stdout.write(JSON.stringify({message:{content:process.argv[1]}})+"\n")' "$4" > "$rv/s1/subagents/agent-$1.jsonl"; }
noagents(){ rm -f "$rv"/s1/subagents/*; }
# hold <exit> <brief> <text the answer must carry, or !text it must not> <label> [model command]
hold(){ local out got model="${5:-}"
  out="$(addpov "$(b "$2")" | sed "s#^{#{\"transcript_path\":\"$rv/s1.jsonl\",\"tool_use_id\":\"self\",#" | withchat | QG_NO_MODEL="$([ -n "$model" ] || echo 1)" QG_MODEL_CMD="$model" QG_MODEL_PRIVATE_OK=1 TASK_SHEETS_DIR="$T/tasks" node "${GATE:-brief-gate.mjs}" 2>&1)"; got=$?
  [ "$got" = "$1" ] || { echo "FAIL want $1 got $got: $4 ($out)"; fail=1; return; }
  case "$3" in
    '!'*) ! grep -qF -- "${3#!}" <<<"$out" || { echo "FAIL $4: the answer carries ${3#!} ($out)"; fail=1; };;
    *) grep -qF -- "$3" <<<"$out" || { echo "FAIL $4: no '$3' in the answer ($out)"; fail=1; };;
  esac; }
build="$min PLAN: $plan"
st='- [todo] a-step | waits: none | build the thing | owner: builder A | reviewer: fresh helper | after: none | proof: a test goes red'
printf 'The plan.\n%s\nMust-fix open: none\n' "$st" > "$plan"
pn="$rv/panel"; cp="$pn/comprehensive-pass.md"; mkdir -p "$pn"
pass_says(){ printf '## Verdict\n**Must-fix open:** %s\n**Should-fix open:** %s\n' "$1" "$2" > "$cp"; }
pass_says none none
noagents; hold 0 "$build" '!REVIEW_' "a plan with no must-fix open and no review running is built"
noagents; hold 0 "$build" '!PLAN_NOT_CLEARED' "a cleared pass says nothing"
agent r1 reviewer false "You are on a hostile panel reviewing $plan"
hold 2 "$build" 'REVIEW_STILL_OUT: 1 review(s)' "a review of the named plan still running holds the build"
hl="$T/home/Library/Logs/review-hold.log"; mkdir -p "$T/home/Library/Logs"; : > "$hl"; rm -f "$rv"/s1/subagents/agent-r1.*; hold 0 "$build" "!REVIEW_" "a clean launch"; agent r1 reviewer false "You are on a hostile panel reviewing $plan"; hold 2 "$build" "REVIEW_STILL_OUT" "held again"
tail -n 1 "$hl" | grep -qE '^20[0-9-]+T[0-9:.]+Z STOP:REVIEW_STILL_OUT$' && grep -qE ' ok$' "$hl" && ! grep -q ARCHITECTURE "$hl" || { echo "FAIL the hold's log holds one time-and-codes line per judged launch, no brief text ($(cat "$hl" 2>&1))"; fail=1; }
hold 0 "$min REPAIR: the live checkout answers 500 PLAN: $plan" 'REVIEW_HOLD_SKIPPED' "a named live repair goes while a review runs"
hold 2 "$min REPAIR: none PLAN: $plan" 'REVIEW_STILL_OUT' "REPAIR: none is not a repair"
agent r1 reviewer true "You are on a hostile panel reviewing $plan"
hold 0 "$build" '!REVIEW_' "a finished review holds nothing"
agent self general-purpose false "Carry out $plan"
hold 0 "$build" '!REVIEW_' "the record of the launch being judged is not a review of it"
noagents
agent r1 builder false "Build $plan"
hold 0 "$build" '!REVIEW_' "a running builder is not a review"
agent r1 reviewer false "You are on a hostile panel reviewing $plan"; touch -t 202601010000 "$rv/s1/subagents/agent-r1.jsonl"
hold 0 "$build" '!REVIEW_' "a record silent for 30 minutes is a dead agent, not a running review"
noagents; printf 'The plan.\n%s\n**Must-fix open:** the door has no lock\n' "$st" > "$plan"
hold 2 "$build" 'PLAN_MUST_FIX_OPEN' "a plan file with a must-fix open holds the build"
hold 0 "$min REPAIR: the sign-up page is down PLAN: $plan" '!PLAN_MUST_FIX_OPEN' "a named live repair goes with a must-fix open"
printf 'The plan.\n%s\n' "$st" > "$plan"
hold 0 "$build" 'has no \"Must-fix open:\" line' "a plan with no must-fix line is unknown, said, never passed in silence"
hold 0 "$min PLAN: $rv/gone.md" 'must-fix unknown' "a plan file that cannot be read is unknown, said"
hold 2 "$min NEW: yes" 'Must-fix open:' "the panel stop tells the writer of the panel file to end it with the must-fix line"
hold 2 "$min NEW: yes" 'comprehensive-pass.md' "the panel stop tells the writer about the comprehensive pass"
# Her second sentence: only a comprehensive pass with 0 must-fixes and 0 should-fixes clears the plan. Warn only.
noagents; printf 'The plan.\n%s\nMust-fix open: none\n' "$st" > "$plan"
hold 0 "$build" '!PLAN_NOT_CLEARED' "a comprehensive pass with 0 and 0 clears the plan"
rm -f "$cp"; printf 'Verdict: PASS. All must-fixes are closed.\n' > "$pn/round4.md"
hold 0 "$build" 'has no comprehensive pass' "a narrow re-check alone does not clear the plan, and the launch still goes"
hold 0 "$min REPAIR: the sign-up page is down PLAN: $plan" '!PLAN_NOT_CLEARED' "a named live repair says nothing about the pass"
pass_says none 'one page has no empty state'
hold 0 "$build" 'is not cleared by its newest comprehensive pass' "an open should-fix does not clear"
pass_says 'the door has no lock' none
hold 0 "$build" 'PLAN_NOT_CLEARED' "an open must-fix in the pass does not clear"
pass_says none none; printf 'Must-fix open: 2\nShould-fix open: none\n' > "$pn/comprehensive-pass-2.md"
touch -t 202601010000 "$cp"
hold 0 "$build" 'comprehensive pass comprehensive-pass-2.md' "the newest comprehensive pass is the one read"
rm -f "$cp" "$pn/comprehensive-pass-2.md"; mkdir "$cp"
hold 0 "$build" 'comprehensive pass unknown' "a pass file that cannot be read is unknown, said"
rmdir "$cp"; mkdir -p "$rv/flat"; printf '%s\nMust-fix open: none\n' "$st" > "$rv/flat/PLAN.md"
hold 0 "$min PLAN: $rv/flat/PLAN.md" '!comprehensive' "a plan with no panel folder is not asked for a pass"
pass_says none none
# A review whose brief names no file the build brief names: the model reads whether it reviews this plan.
printf '%s\n' 'echo "{\"holds\":[1]}"' > "$T/holds.sh"; printf '%s\n' 'echo "{\"holds\":[]}"' > "$T/free.sh"
printf '%s\n' 'echo "I think so"' > "$T/words.sh"; printf 'exit 1\n' > "$T/dead.sh"; printf 'sleep 30\n' > "$T/slow.sh"
agent r1 reviewer false "You are on a hostile panel reviewing the agent architecture"
hold 2 "$min" 'REVIEW_STILL_OUT' "the model says the running agent reviews this plan: held" "sh $T/holds.sh"
hold 0 "$min" '!REVIEW_' "the model says it reviews something else: not held, nothing said" "sh $T/free.sh"
hold 0 "$min" 'REVIEW_HOLD not judged' "an answer that is not the asked-for JSON is unsure, said" "sh $T/words.sh"
hold 0 "$min" 'REVIEW_HOLD not judged' "a model that fails is unsure, said" "sh $T/dead.sh"
hold 0 "$min" 'no model may be asked in this run' "no model at all is unsure, said"
QG_HOLD_SECS=0 hold 0 "$min" 'no time left in the hook' "with no time left the model is not asked, and that is said" "sh $T/holds.sh"
began=$SECONDS; QG_HOLD_SECS=2 hold 0 "$min" 'REVIEW_HOLD not judged' "a model too slow is unsure, said" "sh $T/slow.sh"
[ $((SECONDS-began)) -le 10 ] || { echo "FAIL the slow model ran the gate past its 10 s hook: $((SECONDS-began))s"; fail=1; }
agent r1 reviewer false "review"; printf 'not json' > "$rv/s1/subagents/agent-r1.jsonl"
hold 0 "$min" 'REVIEW_HOLD not judged' "an agent record that cannot be read is still counted as running"
# The plan passes plan-lint before a build or a review round: a missing field or a dead reference is a script's to find.
role(){ # <exit> <agent type> <brief> <text the answer must carry, or !text> <label>
  local out got
  out="$(printf '{"tool_name":"Agent","tool_input":{"subagent_type":"%s","prompt":"%s"}}' "$2" "$3" | node "${GATE:-brief-gate.mjs}" 2>&1)"; got=$?
  [ "$got" = "$1" ] || { echo "FAIL want $1 got $got: $5 ($out)"; fail=1; return; }
  case "$4" in
    '!'*) ! grep -qF -- "${4#!}" <<<"$out" || { echo "FAIL $5: the answer carries ${4#!} ($out)"; fail=1; };;
    *) grep -qF -- "$4" <<<"$out" || { echo "FAIL $5: no '$4' in the answer ($out)"; fail=1; };;
  esac; }
noagents; pass_says none none
round="You are on a hostile panel. PLAN: $plan"
printf 'The plan.\n%s\nMust-fix open: none\n' "$st" > "$plan"
: > "$hl"; hold 0 "$build" '!PLAN_LINT' "a plan that passes plan-lint is built"
role 0 reviewer "$round" '!PLAN_LINT' "a plan that passes plan-lint is reviewed"
[ "$(grep -cE 'Z plan-lint ok$' "$hl")" = 2 ] || { echo "FAIL each linted launch leaves its own plan-lint line in the hold's log ($(cat "$hl" 2>&1))"; fail=1; }
printf 'The plan.\n%s\nMust-fix open: none\n' "${st/ | after: none/}" > "$plan"
hold 2 "$build" 'STEP_FIELD_MISSING' "a step missing a field holds the build"
hold 2 "$build" 'PLAN_LINT:' "the refusal is named"
role 2 reviewer "$round" 'PLAN_LINT:' "the same defect holds the review round"
role 2 reviewer "You are on a hostile panel. PLAN: $pn/comprehensive-pass.md" 'PLAN_LINT:' "a PLAN: line naming a panel file lints the plan it sits beside"
role 0 helper "Fix the plan. PLAN: $plan" '!PLAN_LINT' "a helper sent to fix the plan is not held"
role 0 claude "Fix the plan. PLAN: $plan" '!PLAN_LINT' "a claude agent sent to fix the plan is not held"
role 0 reviewer "Review the pull request. Nothing here names a plan." '!PLAN_LINT' "a review that names no plan is not linted"
role 0 reviewer "PANEL: $plan" '!PLAN_LINT' "a PANEL: line names review files, not the plan"
hold 0 "$min REPAIR: the sign-up page is down PLAN: $plan" '!PLAN_LINT' "a named live repair goes with a lint defect"
role 0 reviewer "REPAIR: the sign-up page is down PLAN: $plan" '!PLAN_LINT' "a repair's review goes too"
printf 'The plan, in prose only.\nMust-fix open: none\n' > "$plan"
hold 2 "$build" 'NOTHING_PARSED' "a plan with no step line is not passed in silence"
role 0 reviewer "PLAN: $rv/gone.md" 'PLAN_LINT_UNKNOWN' "a plan that cannot be read is unknown, said, to a reviewer launch"
hold 0 "$min PLAN: $rv/gone.md" 'PLAN_LINT_UNKNOWN' "and to a build"
printf 'The plan.\n%s\nMust-fix open: none\n' "$st" > "$plan"
mkdir -p "$T/tasks"; printf -- '- [todo] a-step | waits: none | build the thing\n' > "$T/tasks/other-job.md"
hold 0 "$build" '!PLAN_LINT' "a plan-lint warning (a step open on another sheet) stops nothing"
role 0 reviewer "$round" '!PLAN_LINT' "nor the review round"
rm -f "$T/tasks/other-job.md"
# A plan-lint that CRASHES is said as unknown, to a build and to a review round, and neither is stopped.
printf "export function lintPlan(){ throw new Error('lint boom'); }\nexport const sayFinding = () => '';\n" > "$cr/plan-lint.mjs"
GATE="$cr/brief-gate.mjs"
hold 0 "$build" 'PLAN_LINT_UNKNOWN: the check crashed (lint boom)' "a crashed lint is unknown, said, and the build goes on"
role 0 reviewer "$round" 'PLAN_LINT_UNKNOWN: the check crashed (lint boom)' "and the review round"
GATE=
"$(dirname "$0")/test-rules-checkpoints.sh" || fail=$((fail+1))
[ $fail = 0 ] && echo "brief-gate: all ok"; exit $fail


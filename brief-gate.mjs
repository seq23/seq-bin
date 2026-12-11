// Agent launch gate (her rulings 21-22 Nov 2026; weekend post-mortem 22 Nov: 59% of Fri-Sun spend was general-purpose
// agents, which skipped this gate and the builder/reviewer 200K compaction cap and ran to 417K context).
//  1. Work agents must be `builder`, `helper`, `claude` or `general-purpose` (all carry autoCompactWindow 200K in ~/.claude/agents since 25 Nov 2026; helper added that day for any one-off job). Read-only helpers pass.
//     No `reviewer` agent is launched (her ruling 10 Dec 2026: "no separate reviewers needed going forward, just hand
//     review them yourself and land fast"): the coordinator reads each PR's diff by hand and lands it with land --owner.
//     The reviewer-brief checks (POVs, RECHECK OF, review rounds, proven Self-review claims) went with it; land itself
//     still refuses a live change whose `## Self-review` is missing (gate_self_review).
//  2. A builder brief needs only four things (her yes to the redo plan, 4 Dec 2026, plus EXPERT POV and CUSTOMER POV, her asks that day): ASKED FOR: "<her words>", a
//     SCOPE: (or Build:) list, and its REVIEW CLASS line (`REVIEW CLASS: none — <why>` or one of land's classes — <why>;
//     the words are land's ONE list, REVIEW_CLASSES, read from the land beside this file), which the builder copies into
//     the PR body as `Review class: ...` (the class says what the coordinator's hand review checks). Plus ASK-FIRST
//     (askFirst below): a new agent, seat, persona name or business, or a build after a "discuss" or a diagnosis, needs
//     HER YES: "<her words>" naming it. build-phases runs the same.
// No limit on how many agents run (her words 22 Nov 2026: "i dont want to cap the agents. i just want to make them work efficiently").
import { readFileSync } from 'node:fs';
import { buyerBarProblem, BUYER_BAR_FIX, MUST_FIND_FIX } from './quality-gates.mjs';
// ASK-FIRST IN CODE (her yes to the redo plan, 4 Dec 2026, item 8; review 3 failures 5 and 6: five seats with names,
// portraits and mail landed from "i like all of this" on a diagnosis, and "discuss" became a builder). A builder brief
// that CREATES a new agent, seat, persona name or business, or builds on a discussion or diagnosis, must quote her yes
// for that exact thing: a HER YES: "<quote>" whose words name the kind (seat, agent...) or the new name.
// Deliberately a plain-text screen, not a model: it runs on every launch and must answer in milliseconds, and a false
// hit costs one reworded line; a negation in the same clause ("do not add agents", "refuse to create a new seat") is
// not a creation. Returns [] when nothing needs asking, else one reason per hit.
const KIND='agents?|seats?|personas?|persona names?|businesses|business|companies|company|brands?|general managers?|chiefs? of staff|directors?|owners?';
const NOT_A_THING='map|maps|line|lines|rule|rules|record|records|facts?|brain|brains|data|file|files|list|lists|check|checks|script|scripts|logic|type|types|email|mail|run|runs|launcher|gate|gates|tests?|class|hours|days?|kit|kits|keys?|model|models|plan|plans|loop|loops|report|reports|reply|replies|card|cards|status|sheet|sheets|job|jobs|brief|briefs|launch|launches|pass|page|pages|screen|screens|tab|tabs|view|views|section|sections|column|columns|table|tables|rows?|fields?|buttons?|forms?';
// "Build" is the verb a builder brief uses, and "Build:"/"SCOPE:" the header the gate itself asks for (review of #245).
const VERB='build(?:s|ing)?|built|writ(?:e|es|ing)|wir(?:e|es|ed|ing) up|create[sd]?|creating|add(?:s|ed|ing)?|make|making|spin(?:s|ning)? up|set(?:s|ting)? up|stand(?:s|ing)? up|hire[sd]?|hiring|introduc(?:e|es|ing)|launch(?:es|ing)?|give (?:it|her|them|each \\w+) (?:a|an)|scope';
const CREATE=new RegExp(`\\b(?:${VERB})\\b\\s*:?[^.;:\\n]{0,40}?\\bnew\\b[^.;:\\n]{0,20}?\\b(${KIND})\\b(?!\\s+(?:${NOT_A_THING})\\b)(?:[^.;:\\n]{0,30}?\\b(?:named|called)\\s+["“']?([A-Z][a-z]+))?`,'i');
// A scope list item with no verb at all ("SCOPE: 1. a new seat for leads", "- new agent for replies") builds it too.
const LISTED=new RegExp(`^\\s*(?:[-*+]\\s+|\\d+[.)]\\s+)?(?:an?\\s+)?new\\s+(${KIND})\\b(?!\\s+(?:${NOT_A_THING})\\b)(?:[^.;:\\n]{0,30}?\\b(?:named|called)\\s+["“']?([A-Z][a-z]+))?`,'i');
const NEW_NAMED=new RegExp(`\\bnew\\s+(${KIND})\\s+(?:named|called)\\s+["“']?([A-Z][a-z]+)`,'i');
// No "new" said, but a seat per business all the same (the 4 Dec builder was titled "Business kit, owner agents").
// Singular too: "Give each business an owner agent" (review of #245).
const PER_EACH=/\b((?:owner|manager|business) (?:agents|seats)|(?:agents?|seats?|general managers?) (?:for|per) (?:each |every )?(?:business|brand|app|site)|(?:each|every) (?:business|brand|app|site)(?:\s+(?:gets|has))?\s+(?:an?|its own|one)\s+(?:(?:owner|manager|business)\s+)?(?:agent|seat|general manager))\b/i;
const NEGATED=/\b(not|never|no|don'?t|doesn'?t|won'?t|without|unless|refuses?|refusing|refused|stop|block|prevent|forbid|cannot|can'?t)\b[^.;:\n]{0,40}$/i;
// A negation cancels only within its own clause: "Without touching the brain, create a new seat" creates one.
const negated=(before)=>NEGATED.test(String(before).split(/,|\s[—–]\s|\b(?:and|but|then|so|while)\b/i).pop());
// Her yes covers a thing only when it affirms it: "no new seats please" names seats and refuses them.
const affirms=(q,w)=>{for(let i=q.indexOf(w);i>=0;i=q.indexOf(w,i+1))if(!negated(q.slice(0,i)))return true;return false};
// "a brief creating a new seat ... is refused" describes a brief or a check; it creates nothing.
const DESCRIBES=/\b(briefs?|PRs?|tests?|gates?|checks?|launchers?)\s+(that\s+|which\s+)?$/i;
const AFTER_TALK=/\b(discuss(?:ion|ed|ing)?|diagnos(?:is|e|ed|ing)|discovery|research|let'?s talk|what do you think|thoughts on)\b/i;
const quotes=(txt,label)=>[...txt.matchAll(new RegExp(`${label}:\\s*["“]([^"”]+)["”]`,'gi'))].map(m=>m[1]);
export const askFirst=(txt,{talk=true}={})=>{
  const T=String(txt);const yes=quotes(T,'HER YES').map(q=>q.toLowerCase());const asked=quotes(T,'ASKED FOR').concat(quotes(T,'HER WORDS'));
  // Her own quoted words are hers, not the brief's plan: screen the brief with them blanked out.
  const plan=T.replace(/(ASKED FOR|HER WORDS|HER YES):\s*["“][^"”]*["”]/gi,'$1: ""');
  const out=[];
  for(const sentence of plan.split(/(?<=[.;!?])\s+|\n+/)){
    const c=sentence.match(CREATE)||sentence.match(LISTED),n=c?null:sentence.match(NEW_NAMED),e=c||n?null:sentence.match(PER_EACH);const m=c||n||e;if(!m)continue;
    if(negated(sentence.slice(0,m.index))||DESCRIBES.test(sentence.slice(0,m.index)))continue;
    const kind=(c||n?m[1]:(m[1].match(/agent|seat|general manager/i)||['seat'])[0]).toLowerCase();const name=((c||n?m[2]:'')||'').toLowerCase();
    const stem=kind.split(' ').pop().slice(0,5);
    const covered=yes.some(q=>affirms(q,stem)||(name&&affirms(q,name)));
    if(!covered)out.push(`the brief creates a new ${kind}${name?` ("${name}")`:''} ("${m[0].trim().slice(0,80)}") with no HER YES: "<her words>" naming it`);}
  if(talk&&(asked.some(a=>AFTER_TALK.test(a))||/\b(from|after|per|on) (the|this|her|my|our|today'?s) (discussion|diagnosis|discovery)\b/i.test(plan))){
    const fresh=yes.filter(q=>!asked.some(a=>a.toLowerCase()===q));
    if(!fresh.length)out.push('her words ask to discuss, research or diagnose, and a build needs her separate yes to build it ("i like this" on a diagnosis is a yes to the diagnosis): no HER YES: "<her words>" beyond the ASKED FOR quote');}
  return out};
// The Codex launcher (build-phases) runs the same screen on its brief file: `node brief-gate.mjs --ask-first <file>`
// prints each hit and exits 2, or exits 0; an unreadable file exits 2 (never a pass on nothing read).
// EXPERT POV (her ask 4 Dec 2026: "we need to make sure we have a system for instilling POVs when u do work to make sure it
// is good the first time"; 29 Nov: "u r supposed to enact the correct POV everytime u do a job"). #245 dropped it as a stop
// after 35 refusals; it is back for builder briefs, lenient on form: one line of 4+ words (the brief asked 6; 6 refused real ones like "Senior GitHub Actions security engineer") that names a role
// and at least one word saying the field (a word that is not a role or filler). Refused: missing, one word, or generic ("a senior expert with years of experience").
const POV_ROLE=/\b(senior|lead|principal|head|chief|staff|veteran|expert|specialist|engineer|developer|architect|designer|lawyer|attorney|counsel|paralegal|marketer|copywriter|writer|editor|producer|director|manager|strategist|analyst|reviewer|auditor|researcher|scientist|consultant|operator|accountant|cpa|planner|officer|founder|investor|broker|banker|recruiter|teacher|educator|coach|photographer|illustrator|animator|tester|sre|cfo|cto|cmo|ceo|coo|partner|owner|stylist|chef|nurse|doctor|clinician|therapist|pastor|librarian|journalist|publisher|agent)s?\b/i;
const POV_ROLE_WORD=new RegExp('^'+POV_ROLE.source.replace(/^\\b|\\b$/g,'')+'$','i');
const POV_GENERIC=new Set('a an the and or of in on at for to with who which that this it its is are be by as from any some many much very really most best good great top world-class seasoned experienced experience expertise years year 20-year 10-year 15-year long-time longtime field relevant appropriate domain industry kind work job task thing things area subject matter professional person someone people knows know knowing skilled highly deep broad general all every one their his her our your my they them whole proper right correct'.split(' '));
export const povProblem=(txt)=>{const m=String(txt).match(/EXPERT POV\s*:[ \t]*([^\n]*)/i);
  if(!m)return 'no EXPERT POV: line';
  return povLine(m[1]);};
const povLine=(raw)=>{
  const line=raw.split(/\s(?=[A-Z][A-Z ]{2,}[A-Z]\s*:)/)[0].trim();
  const words=line.split(/[\s/]+/).filter(w=>/[\p{L}\p{N}]/u.test(w));
  if(words.length<4)return `EXPERT POV has ${words.length} word(s), needs 4+ ("${line}")`;
  if(!POV_ROLE.test(line))return `EXPERT POV names no role (Senior …, … lead, engineer, designer, lawyer, marketer, copywriter …): "${line}"`;
  const specific=words.map(w=>w.toLowerCase().replace(/[^\p{L}\p{N}'-]/gu,'').replace(/'s$/,'')).filter(w=>w&&!POV_GENERIC.has(w)&&!POV_ROLE_WORD.test(w));
  if(specific.length<1)return `EXPERT POV is generic: it names no field ("${line}"); say which veteran, e.g. "Senior lifecycle-email copywriter for Etsy sellers"`;
  return null;};
// CUSTOMER POV (her ask 4 Dec 2026: "what if the POV i want is that of a consumer or someone who consumes the things i
// sell?"; her yes: "YES: add the customer POV"): beside EXPERT POV, builder briefs name the buyer who meets the
// work. Two forms: a real buyer in a real moment (4+ words, 2+ of them saying who and when once generic persona words and
// filler are set aside), or `none — <why, 4+ words>` for work no customer sees. No list of allowed customers (any noun is a
// customer: a luthier, a bride); only a stoplist of words that name nobody ("the user", "customers", "our target audience").
const CPOV_GENERIC=new Set([...POV_GENERIC,...'user users end-user end-users enduser customer customers consumer consumers client clients buyer buyers shopper shoppers visitor visitors audience audiences target targeted persona personas segment segments demographic demographics market prospect prospects lead leads human humans individual individuals anyone anybody everyone everybody somebody typical average normal regular everyday ordinary generic potential ideal end our we us me i you product products app apps site sites website websites service services platform tool tools feature features content experience use uses using used want wants wanting need needs needing like likes would could should will can may might buy buys buying purchase purchases interested interest who whom whose what when where how'.split(' ')]);
// Every CUSTOMER POV: in the brief is tried (a brief may name the label in prose, e.g. "add the CUSTOMER POV: line"):
// one good line passes; none good returns the first one's problem. A label in quotes or backticks is a mention, never the line.
export const customerPovProblem=(txt)=>{const ms=[...String(txt).matchAll(/(?<![`"“'])CUSTOMER POV\s*:[ \t]*(?=([^\n]*))/gi)];
  if(!ms.length)return 'no CUSTOMER POV: line';
  const probs=ms.map(m=>cpovLine(m[1]));return probs.includes(null)?null:probs[0];};
const cpovLine=(raw)=>{
  const line=raw.split(/\s(?=[A-Z][A-Z ]{2,}[A-Z]\s*:)/)[0].trim();
  const words=s=>s.split(/[\s/]+/).filter(w=>/[\p{L}\p{N}]/u.test(w));
  const none=line.match(/^(?:none|n\/a)\b\s*(?:—|–|--|-|:|,)?\s*(.*)$/i);
  if(none){const why=words(none[1]);return why.length<4?`CUSTOMER POV says none with ${why.length?'a reason of '+why.length+' word(s)':'no reason'}; give why no customer sees this work, 4+ words ("${line}")`:null;}
  const w=words(line);
  if(w.length<4)return `CUSTOMER POV has ${w.length} word(s), needs 4+ ("${line}")`;
  const specific=w.map(x=>x.toLowerCase().replace(/[^\p{L}\p{N}'-]/gu,'').replace(/'s$/,'')).filter(x=>x&&!CPOV_GENERIC.has(x));
  if(specific.length<2)return `CUSTOMER POV is generic: it names no real buyer or moment ("${line}"); say who and when, e.g. "a bride 6 months out, on her phone at 11pm, comparing free checklists"`;
  return null;};
const CPOV_FIX='Add one line, CUSTOMER POV: <a real buyer in a real moment, 4+ words>, e.g. "CUSTOMER POV: a bride 6 months out, on her phone at 11pm, comparing free checklists", or "CUSTOMER POV: none — <why no customer sees this, 4+ words>" (expert-pov skill, Customer POV; her yes 4 Dec 2026).';
// ENTAILS (her ask 5 Dec 2026: "why cant u just make sure when i ask for things u r smart enough to know what that entials"):
// every builder brief lists, as the expert, the parts her ask really includes (2+ parts), so no build starts on a narrow
// reading of it (Noelle was a "full agent" on paper for 10 days with no browser).
export const entailsProblem=(txt)=>{const m=String(txt).match(/(?<![`"“'])ENTAILS\s*:[ \t]*([^\n]*)/i);
  if(!m)return 'no ENTAILS: line';
  const line=m[1].replace(/\s+(?:[A-Z][A-Z ]{2,}):.*$/,'').trim();
  const parts=line.split(/\s*(?:;|,|·|\band\b|\s\d+\.\s|\s\(\d+\)\s)\s*/).map(x=>x.trim()).filter(x=>x.split(/\s+/).length>=2);
  return parts.length<2?`ENTAILS lists ${parts.length} part(s), needs 2+ ("${line}")`:null;};
const ENTAILS_FIX='Add one line, ENTAILS: <every part her ask really includes, as the expert sees it, 2+ parts split by ; >, e.g. "ENTAILS: a real browser that renders JS; signed-in posting on her accounts; email from her own sender" (CLAUDE.md expert first, the whole ask; her ask 5 Dec 2026).';
const POV_FIX='Add one line, EXPERT POV: <the veteran this work is judged by, 4+ words, a role and its field>, e.g. "EXPERT POV: Senior iOS engineer who has shipped 50 App Store releases" (CLAUDE.md expert-first rule, her ask 4 Dec 2026).';
if(process.argv[2]==='--ask-first'){let txt;try{txt=readFileSync(process.argv[3],'utf8')}catch{console.error(`ASK_FIRST: the brief ${process.argv[3]||'(none given)'} could not be read`);process.exit(2)}
  const a=askFirst(txt);if(a.length){console.error('ASK_FIRST: '+a.join('; '));process.exit(2)}process.exit(0)}
let s='';process.stdin.on('data',d=>s+=d).on('end',()=>{
  let j;try{j=JSON.parse(s)}catch{process.exit(0)}
  if(j.tool_name!=='Agent')process.exit(0);
  const i=j.tool_input||{};const t=i.subagent_type||'general-purpose';
  // helper, claude and general-purpose carry every tool, so a brief there could build a seat too: the creation screen
  // runs on them (review of #245); the rest of the builder checks do not (they are not code builds).
  if(['helper','claude','general-purpose'].includes(t)){const ask=askFirst(i.prompt||'',{talk:false});
    if(ask.length){console.error(`ASK_FIRST: ${ask.join('; ')}. A new agent, seat, persona name or business is HER call, whichever agent type builds it (her yes to the redo plan 4 Dec 2026). Ask her in chat, then put her reply in the brief as HER YES: "<her words>" naming that thing. If the line quoted is not a creation, reword it.`);process.exit(2);}
    process.exit(0);}
  const READ_ONLY=['Explore','Plan','web-fetch','claude-code-guide','statusline-setup','fork'];
  if(READ_ONLY.includes(t))process.exit(0);
  if(t==='reviewer'){
    console.error('AGENT_TYPE_REFUSED: no reviewer agents are launched (her ruling 10 Dec 2026: "no separate reviewers needed going forward, just hand review them yourself and land fast"). Read the PR\'s diff by hand (the review class says what to check, with the expert, customer and lawyer reads) and land it with land <pr> --owner="<her words>".');
    process.exit(2);
  }
  if(t!=='builder'){
    console.error(`AGENT_TYPE_REFUSED: "${t}" has no 200K compaction cap and skips the brief gate. Use "helper" (any other job, same tools, 200K cap) or "builder" (code build/fix/land).`);
    process.exit(2);
  }
  const p=(i.prompt||'').toUpperCase();
  if(t==='builder'){
    const need=[];
    // LIGHTER (her yes to the redo plan, 4 Dec 2026, item 9: "a brief needs only your words and the scope"): her words,
    // the scope, the review class and (her later ask the same day) EXPERT POV. The reviewer-POV sections, NOT ASKED FOR
    // and HER YES are the agent-brief skill's advice, no longer launch stops (35 launches were refused for them on 4 Dec).
    if(!/ASKED FOR:\s*["“][^"”]{8,}["”]/.test(p))need.push('ASKED FOR: "<her own words, verbatim, in quotes>" (what she asked for, never my summary)');
    if(!/(^|\n|\s)(SCOPE|BUILD)\s*:\s*\S/.test(p))need.push('SCOPE: <what this builds, item by item> (a "Build:" list counts)');
    // The class words are land's ONE list (REVIEW_CLASSES in the land beside this file). Unreadable: any one word passes,
    // since the line itself is what the builder needs, and land still reads an unknown word as a class.
    let classes=null;
    try{const m=readFileSync(new URL('./land',import.meta.url),'utf8').match(/^REVIEW_CLASSES="([a-z|-]+)"$/m);if(m)classes=m[1].toUpperCase().split('|');}catch{}
    const cls=(p.match(/REVIEW CLASS:\s*([A-Z-]+)\s*(?:—|–|--|-|:)\s*\S/)||[])[1];
    if(!cls||(cls!=='NONE'&&classes&&!classes.includes(cls)))need.push(`REVIEW CLASS: none|${(classes||['<class>']).join('|').toLowerCase()} — <why> (the builder copies it into the PR body as Review class: ...; pr-body-template.md carries the form)`);
    const pov=povProblem(i.prompt||'');if(pov)need.push(pov+'. '+POV_FIX);
    const cpov=customerPovProblem(i.prompt||'');if(cpov)need.push(cpov+'. '+CPOV_FIX);
    const ent=entailsProblem(i.prompt||'');if(ent)need.push(ent+'. '+ENTAILS_FIX);
    // BUYER BAR (her yes 6 Dec 2026: a buyer's read from the beginning, after 5 of 5 readers said WKYS was not worth $1,500).
    const bb=buyerBarProblem(i.prompt||'');if(bb)need.push(bb+'. '+(/^MUST FIND/.test(bb)?MUST_FIND_FIX:BUYER_BAR_FIX));
    if(need.length){console.error('BRIEF_INCOMPLETE: builder brief is missing: '+need.join(', ')+'. That is all a brief must carry (her words, scope, review class, expert POV, customer POV, entails); the agent-brief skill has the rest as advice.');process.exit(2);}
    const ask=askFirst(i.prompt||'');
    if(ask.length){console.error(`ASK_FIRST: ${ask.join('; ')}. A new agent, seat, persona name or business, and any build that follows a "discuss" or a diagnosis, is HER call (CLAUDE.md ask-first list, her yes to the redo plan 4 Dec 2026, after the 5 seats nobody asked for). Ask her in chat, then put her reply in the brief as HER YES: "<her words>" naming that thing. If the line quoted is not a creation (a negation the gate misread), reword it.`);process.exit(2);}
  }
  process.exit(0);
});

---
name: private-data-routing
description: Keeping confidential text away from model routes that may train on it — LP names, deal terms, investor names, children's names and writing, private brain sections. Use when building or changing anything that sends text to an LLM (router, provider row, new model, fallback chain, prompt builder, dispatch) or any document with private parts, in boss-os, dailystory or any repo.
---

> **ONLY REAL LP DATA IN THE FUND'S OS IS LIMITED (model plan draft 3, her yes 4 Dec 2026; Boss OS rulings 24 + 25 Nov 2026: "THERE IS NOTHING IN BOSS OS THAT NEEDS MASKING FROM GEMINI").** The order for every system is one file, `seq23/boss-os` `src/shared/models/chains.json`; its `wpos_lp` row (LP names, commitments, fund terms) is the only limited one: Claude → Codex → Gemini 4 Neon → free models on masked text only (`maskedOnly`) → capped Claude API. Everything else in the fund's OS and all of Boss OS uses kinds 1–5 unmasked. Everything below applies to the fund's OS LP row and to dailystory children's data only.

# Private-data routing

Rules: follow `~/.claude/CLAUDE.md` (Credentials and confidential data: LP names and deal terms; every repo is public) and the reading app's brain's Settled decisions (children's names and writing); this skill is only the how-to.

## 1. Decide the lane from the database, and fail closed
- **The lane comes from the server's own lookup, never from the client.** dailystory `supabase/functions/_shared/privacyLane.ts` `resolvePrivacyLane`.
- **Doubt resolves to the strict lane**: a guest is family; a child profile without a verifiable account is school; ANY lookup failure is school.
- **Carry the lane through the call tree in async context** — `withPrivacyLane(lane, fn)` / `currentPrivacyLane()` — so a deep call cannot forget it. It must survive awaits and timers.
- **Every function that handles the private text resolves the lane**; a source-reading test checks each one does.

## 2. Remove routes, not words
- **Choose routes by the provider's recorded `data_use`.** Training-permitting or unknown = training.
- **Real LP data in the fund's OS: the `wpos_lp` row of `chains.json`** — Claude first, Codex on her ChatGPT plan (plan sign-in, never an API key), Gemini 4 Neon on her Antigravity plan, then free models ONLY on masked text, the capped Claude API last (her ruling 23 Nov 2026, narrowed by plan draft 3 on 4 Dec 2026 to real LP data only). The cap ledger is built (seq23/boss-os #670, merged 4 Dec 2026: a monthly cap with a warning before it (the figures live in chains.json), every claude_api use recorded in D1 `claude_api_ledger`); the cap switch stays OFF until the coordinator turns it on (setting `claude_api_cap_enforced`), so until then the API is recorded and warned on, not stopped at the cap (a ledger that cannot be read still refuses). Masking (section 4) swaps every known name from the LP list, contacts, children and clients, and masks deal amounts and fund totals; if it cannot run or is unsure, the turn skips Gemini (fail closed). Children's data in dailystory keeps its own lane below, unchanged.
- **The private-only check is the FIRST stage of route choice and cannot be overridden** (`approvable: false`; no approval card lifts it — training is permanent). boss-os `src/worker/boss/router/policy.ts` `evaluateModel`.
- **Masking is list-driven, not guessed**: names come from the stored lists (LP table, contacts, children, clients), never a model or regex deciding what is a name; a turn naming someone not on a list fails closed (no Gemini).
- **A cheaper route is never chosen silently**; cost never outranks the lane.

## 3. A door before the request exists
- **`assertSchoolSafeRequest(route, url, body)` throws for any route not on the allow-list** before a request object is built.
- **Allowed** (dailystory): Workers AI direct; OpenRouter with `provider: { data_collection: "deny", zdr: true }`; the OpenAI API. **Refused**: free OpenRouter models, any body missing the ZDR block.
- **When no safe route answers, serve backup content** — never fall back to an unsafe route.
- **Turn off features that cannot meet the lane** (images off for school accounts).
- **The recorded policy file names the same routes as the code** (`config/product_inference.json`), pinned by a test.

## 4. Mask names even on safe routes
- **`maskBody()` → `deidentify(texts, names)` swaps names for gender-matched placeholders** (so pronouns stay right) and returns `restore()` to put them back in the answer.
- Example: dailystory `supabase/functions/_shared/storyTextProvider.ts:155-180`, `_shared/deidentify.ts`.
```ts
const { texts: masked, restore } = deidentify(texts, childNames); // each name -> "Girl A", "Boy B"
assertSchoolSafeRequest(route, url, buildBody(masked));
const answer = await call(route, url, buildBody(masked));
return restore(answer);
```

## 5. Confidential spans in documents
- **Mark private parts `<!-- confidential -->…<!-- /confidential -->`** (brains, briefs, notes).
- **`stripConfidential()` fails closed**: an unclosed open cuts everything after it; a stray close is removed; the cut leaves "(private part removed)". boss-os `src/shared/boss/brains/brain.mjs:238-265`.
- **Apply the cut at EVERY exit** — router, dispatch (`src/worker/boss/backends/dispatch.ts:154`), claim, export, email. One forgotten exit is the whole leak.
- **The validator's self-test removes the cut from each exit in turn and must catch every one** (`scripts/validate/brains.mjs`; shape in `rule-zero-shapes`).
- **Only the seat allowed to hold it reads the unstripped text.**

## 6. Aggregates only
- **When names are needed only to exclude (test accounts), read them locally and send only counts.** boss-os `scripts/brains/t2r-numbers.mjs`: the exclusion list lives on the Mac outside every repo, never the public repo; "no exclusion list = no numbers".
- **Placeholders in repos, fixtures and mocks**: "an LP", "a secondaries firm", "Child A".

## Guard tests to copy
From dailystory `src/test/guards/school-privacy-lane.test.ts`:
- [ ] Every provider failing tries only safe routes, then backup content
- [ ] The lane survives awaits and timers
- [ ] Names are restored in the answer
- [ ] The door refuses before the request exists (no fetch is called)
- [ ] The relaxed lane's routing is unchanged
- [ ] Any database failure resolves to the strict lane
- [ ] Every function touching private text resolves the lane (reads the source)
- [ ] The lane lookup is service-role only
- [ ] The policy file and the code name the same routes
From boss-os: the confidential cut at every exit, each mutation caught by `--self-test`.

## Adding a new model or provider
1. Record its `data_use` from the provider's own terms; unknown stays "training".
2. Add it to the router table; the first stage drops it from private lanes automatically.
3. If it should serve a private lane, it needs a no-training, zero-retention setting in the request body and an entry in the allow-list and policy file — and the guard tests above pass.

## Confidential LP and deal text
- **Names of committed LPs (in the fund) and deal terms are confidential**: never to a free or training-permitting route or any repo, whatever the cost; Claude first, and Codex on her ChatGPT plan (never an API key) is the one allowed backup (her call 13 Nov 2026); enforced at the router, unknown terms = training, fail closed. LP prospects (outreach, intro emails, prep, research on them) may use free models (her call 4 Nov 2026); their names still never go in a repo.

## Working rules
The working rules (her rulings) live in ONE place: boss-os `src/shared/boss/rules.json`, shown on the Working rules page. This skill holds only its own craft. The text that used to be copied here is archived in `~/.claude/skills-archive/2026-12-06/`.

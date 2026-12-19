---
name: launch-anything
description: The one playbook for starting anything new, in the order the work happens. Use before the first file, page, prompt or job of a new site or app (including one for a client or a rush), a new agent or employee, a new program or idea inside an existing repo, or a new repo. One shared core, then a short branch for the kind of launch.
---
# Launch anything

Rules: follow the repo's `AGENTS.md` and the OS's own rules file; this skill is only the order of work. Enforcement lives
in code: the five lines are checked on every PR by seq-bin's `five-lines.yml` (`pov-gates.mjs pr-lines`), and each
OS's scorecard test refuses a job that is in no scorecard row and not exempt with a reason. WHY: the steps for a new
thing lived in four skills, so each launch picked its own and some skipped the brief, the owner or the scorecard row.

## The core: every launch, every kind, in this order

1. **The five lines, shown to her before any build.** ASKED FOR (her exact words), EXPERT POV (the veteran this is
   judged by: pick the cards with `expert-pov`, and save the VIEWS for this kind of job so the next one gets the same),
   CUSTOMER POV (a real person in a real moment, or none with why), ENTAILS (every part the ask really includes, as
   that expert sees it), Review class (scope). The same five lines go in the brief and in the PR description.
2. **Up-front questions, answered from what exists first.** Read the brain, the repo and the live thing before asking
   her. Ask only what changes the build: who it is for, what result counts, what it must never do, and the one human
   step she keeps. A question her own notes could answer is work handed back.
3. **One owner.** A named agent (or her) who answers for the result. No owner means it is not launched.
4. **A scorecard row before go-live**, in the OS's scorecard, in the same PR as the work: the result that counts
   (never activity), a source code can read, a first floor by day 30, a real floor by day 60 (slow channels say
   longer), version B written now, and the owner. Every job it adds is in that row or exempt with a reason; the
   OS's scorecard test fails the build otherwise.
5. **Every job it adds is on the Schedule**, born by the `new-job` checklist (floor, census line, named stop, failure
   path, first-run check, one real output read).
6. **The rule after launch is the scorecard's own**, never a new one: a miss asks the owner for version B (her, when
   B changes a price, a free limit, a paid service or who is contacted), and B's clock starts only once B is live.
   If version B misses too, a pause is proposed with an expert review, and nothing is switched off until she taps
   "Pause it" ("Keep running" keeps it). A pause goes through the job's own switch, never a deletion, with a one-tap
   restart. A number that cannot be read, or has not moved in 3 weeks, is broken, never fine. Paused is retired:
   code, data and access stay, and it comes back in one step.
7. **Ship as a PR with the five lines**, previews before anything public, and the launch review for a first public
   surface (`ship-ready`).

## Branches: add the one that fits

**A new site or app**
- Brand first: `ship-ready/launch.md` (brain, real sources, search and blue-ocean decision, the one brand, design
  system, brand note), then 3 to 5 shipped examples for any screen that earns money or keeps people.
- The repo branch below if it needs its own repo; the search-shape audit after any redesign lands.

**A site or app for someone else, or a rush** (a client, a friend, a deadline; add it to "A new site or app" above)
WHY: a card-design library went live with designs that were not links, so nobody could start a card from one, and nothing
walked the page the way a customer does. The fix is a written must-have list that a browser walks on every change.
- INTAKE INTERVIEW, day one, one sitting, from `templates/new-site/intake.md`. Answer from what already exists first (the
  repo, the accounts, the owner's own words) and ask only what is blank, all in one message. It fixes: who owns every
  account (domain, payments, email, hosting; the owner's name, never ours, and the owner pays, never an agent); how money
  flows; the deadline and whether it is a rush; the must-have customer actions, each written into `journeys.json` as
  `must: true`; what must never happen; who runs it day to day; the languages.
- RUSH MODE (the owner says rush, or the deadline is days): no expert panel and no reviewer agents; the coordinator
  hand-reviews each change and ships daily. A floor never relaxes, rush or not: every must journey passes in a real
  browser; every form has a marked TEST submission; every money path is walked to its last step before the pay button
  (never pressing it); the owner's runbook is written for the person who runs the site.
- A not-built item is fine anywhere EXCEPT a step of a must journey: that blocks the launch. Everything else goes on
  `phase2.md`, and the coordinator shows that list to the owner once, at launch, in plain words.
- Before a review or a status marks something "already being fixed", check what that job actually builds: its
  diff and its output, not its title.
- The starter kit is copied from `templates/new-site/` in seq-bin: `journeys.json` (with the card-design journey as the
  worked example), the caller workflow for the shared journeys check, the `Journeys:` line for the PR template, a
  `RUNBOOK.md` skeleton, `intake.md` and `phase2.md`. The check also crawls for dead ends: a grid of cards that are not
  links, a page that leads nowhere, a filter with nothing to choose.
- AUTOPSY at the end, same week: what slowed us, what was missing from the kit; the answers go into the kit and this
  branch, never only into a note.

**A new agent or employee**
- Role in one line, its goals with floors, and where it sits on the org chart (who it reports to, who it hands to).
- Tools and access: the least it needs, listed; every login and send path named, none borrowed from another agent.
- Model per the OS's model plan (never a default chosen in the code), with its fallback ladder.
- A scored test set before go-live (real tasks with the expected answer); it goes live at 100 percent, not before.
- Its own scorecard row (its goals as floors), its jobs on the Schedule under its own name, and its first week's
  outputs read by whoever it reports to. Paused means its access is paused, never removed.

**A new program or idea inside an existing repo** (not its own site or app)
- Where it lives: which repo, which folder, which brain section; never a second home for the same thing.
- Its rules in the OS's rules file (one line each, her words), not in the code comments.
- The owner, and the human steps only: list exactly which steps are hers (an ask for money, a booking), and make
  every other step run without her.
- Its jobs on the Schedule and its scorecard row, like any launch. Paused stops its jobs and keeps its pages and data.

**A new repo**
- From `repo-conventions`: DESIGN.md from the brand, AGENTS.md with Docs first, a lean CI that validates only.
- CI calls the five-lines check from day one, and the repo is added to the OS's repo list and Schedule.
- No secret in a public repo's CI; a deploy needs its own reviewed path.

## Done means
The core's seven steps each point to something real (a brief, an owner, a Schedule row, a scorecard row, a PR), and
the branch's lines are answered. Anything skipped is listed under Not built in the PR, never left silent.

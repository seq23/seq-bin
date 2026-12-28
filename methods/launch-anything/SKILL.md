---
name: launch-anything
description: The one playbook for starting anything new, in the order the work happens, with every step of a new site's launch and its proof. Use before the first file, page, prompt or job of a new site or app (including one for a client or a rush), a new agent or employee, a new program or idea inside an existing repo, or a new repo. One shared core, then a short branch for the kind of launch.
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

**A new site or app**: follow "A new site: every step in order" below. An app follows the same order, with the Phone
app list in `ship-ready` section 3 in place of the website-only steps.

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

## A new site: every step in order

This is the one launch list for a site, a client's or a rush one too. Other files hold the detail of a step and point
here for the order; do not write a second list. Do the steps top to bottom. A step is done only when its Proof is real.

WHY: a card-design library went live with designs that were not links, so nobody could start a card from one, and nothing
walked the page the way a customer does. The fix is a written must-have list that a browser walks on every change.

RUSH MODE (the owner says rush, or the deadline is days): no expert panel, and the coordinator ships daily. Who
reviews does not change (a fresh helper for risky work and anything the coordinator wrote), nor which steps run, and a floor never relaxes:
steps 7, 9, 10, 11, 15 and 16. Anything left out that
sits on a must journey blocks the launch; the rest goes on `phase2.md`, which holds the test for what may wait.

### Before any code

1. **Five lines, answers, owner** (core steps 1 to 3).
   Proof: the five lines are in the brief and were shown to her; one owner is named on the task sheet.
2. **Intake interview**, day one, one sitting, from seq-bin `templates/new-site/intake.md`. Answer from what already
   exists first (the repo, the accounts, the owner's own words) and ask only what is blank, all in one message. It fixes:
   who owns every account (domain, payments, email, hosting; the owner's name, never ours, and the owner pays, never an
   agent); how money flows; the deadline and whether it is a rush; the must-have customer actions; what must never
   happen; who runs it day to day; the languages.
   Proof: no blank left in the filled intake.
3. **Brand first**: `ship-ready/launch.md`. No page is started without an approved Brand note.
   Proof: the Brand note is in the business's brain with its page link, and `DESIGN.md` points to it.
4. **Shipped examples**: 3 to 5 real ones for any screen that earns money or keeps people, before it is drawn.
   Proof: the examples are listed in the PR.

### Set up

5. **The repo**: the existing one, or "A new repo" above.
   Proof: `AGENTS.md` is there and the five-lines check runs on the first PR.
6. **Copy the starter kit** from seq-bin `templates/new-site/`: `journeys.json` (each must-have action from the intake
   written in as `must: true`), the caller workflow for the shared journeys check, the `Journeys:` line for the PR
   template, `RUNBOOK.md` and `phase2.md`.
   Proof: the journeys check ran on the PR and read this site's own `journeys.json`, not the worked example.

### Build and prove

7. **Every must journey walked** in a real browser (phone, tablet and desktop, Chromium and WebKit), with the dead-end
   crawl: a grid of cards that are not links, a page that leads nowhere, a filter with nothing to choose.
   Proof: a green journeys run on the PR, and its screenshots looked at.
8. **The launch-ready bar**: the Website list in `ship-ready` section 3 (error pages, share image, legal basics,
   contact route, analytics, redirects, one main action, image sizes, errors reaching us).
   Proof: each line of that list answered on the preview.
9. **Forms**: a marked TEST submission through every form, on the preview, and again after each change to its path.
   Proof: the row or message id that received each TEST.
10. **Money** (a site that sells): payments stay in test mode until the owner turns live on; a checkout health route that
    the post-deploy live check reads; every money path walked to its last step before the pay button (never pressing it).
    Proof: the health route shows every product on sale opening a checkout.
11. **The owner's runbook**, written for the person who runs the site.
    Proof: every workflow and scheduled job has a row in `RUNBOOK.md`.
12. **Scorecard row and Schedule** (core steps 4 and 5).
    Proof: the OS's scorecard test passes with the new row.
13. **On the weekly audit's list**: add the site to the grid list (`sites.json`, see `ship-ready/search.md`).
    A site left off is never audited and nothing says so.
    Proof: the sites audit's output names the site.

### Go live

14. **Launch review** before the first public page (core step 7, `ship-ready`).
    Proof: the launch record passes; her yes where it is the first of its kind.
15. **Tell the search engines, the day the pages ship** (checklist: `ship-ready/search.md`):
    - `sitemap.xml` lists every public page by its full canonical address, and `robots.txt` has a `Sitemap:` line;
    - no page meant to be found carries `noindex`;
    - Google Search Console: the site verified, the sitemap submitted, indexing requested for each new address;
    - IndexNow (Bing and others): the key file served at the site root, then the new addresses posted. 200 means
      received; 202 means received with the key check still pending, so look again.
    Proof: the sitemap fetched live, Search Console's sitemap status and the IndexNow response code.
16. **Prove it live**: after the deploy, walk the must journeys on the live site (never paying), send a marked TEST through
    each live form, and read the checkout health route.
    Proof: that real output, the same day. Until then say "landed, not yet proven".
17. **Close out**: show `phase2.md` to the owner once, in plain words; the same week write the autopsy (what slowed us,
    what was missing from the kit) into the kit and this guide, never only into a note.
    Proof: the date on `phase2.md`, and the kit change or "nothing missing".

Before a review or a status marks something "already being fixed", check what that job actually builds: its diff and its
output, not its title.

## Done means
The core's seven steps each point to something real (a brief, an owner, a Schedule row, a scorecard row, a PR), and
the branch's lines are answered (for a site, every step's Proof). Anything skipped is listed under Not built in the PR, never left silent.

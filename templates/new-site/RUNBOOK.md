# RUNBOOK: <site name>

Written for the person who runs this site day to day (intake.md, section 6), in plain words. If a step needs a word you do not
know, that is a bug in this file: tell us and we fix the file. Keep it true: when something changes, change this page in the same PR.

## What this is
- The site: <address>. What it does in one sentence:
- Where the code lives: <GitHub repo>. Where it runs: <host>.
- Who owns what (from intake.md section 1): domain <owner>, hosting <owner>, payments <owner>, email <owner>.

## The things that run by themselves (every workflow)
One row per workflow in .github/workflows and every scheduled job. A workflow with no row here is not allowed.
| Name | When it runs | What it does, in plain words | What it looks like when it breaks | What you do |
|---|---|---|---|---|
| journeys | on every pull request | opens the site in a real browser and does what a customer does (choose a design, start a card), and stops before paying or sending | a red cross on the pull request; the report names the step that failed and shows a picture | open the report on the pull request; tell us the step name |
| (validate / tests) |  |  |  |  |
| (deploy) |  |  |  |  |

## How do I...
Add one line here for every task the owner or day-to-day person will actually do. Each answer is steps a person can follow, with the exact page or button name.
- ...change the words on a page?
- ...change a price?  (Prices are the owner's; Stripe is in TEST mode until the owner switches it live.)
- ...see who bought something and what they ordered?
- ...answer a customer who says it does not work?
- ...tell if the site is up?
- ...undo the last change if it made things worse?
- ...add a new card design / product / page?

## When something is wrong
1. Is the site up? Open <address> on your phone. If it does not open: <what to check, who to message>.
2. Did we change something today? The last change is the first suspect: <how to undo it, steps>.
3. Is it a customer path (they cannot choose, start, or pay)? That is a must journey (journeys.json). Run the journeys check on the latest change and read the failing step.
4. Still stuck: <how to reach us, what to include: the page, the time, what you expected, what you saw>.

## Standing rules
- Never paste a password or key into a chat, an issue or this file. Names of secrets only; values live in the vault.
- Money and accounts belong to the owner. We prepare; the owner pays.
- Every form has a marked TEST submission before it goes live and after each change to its path.

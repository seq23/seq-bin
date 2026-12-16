---
name: fix-and-report
description: Anything found broken — failing job, red check, dead link, bounce, stale validator, wrong data. Use whenever a defect is found, in any repo or Boss OS agent output.
---
# Fix and report
Rules: follow `~/.claude/CLAUDE.md` (Working with her → Deciding: Repairs need no yes · Working in the repos → Deciding · Proving · Merging and deploying); this skill is only the how-to.
0. Before the fix: `git log -L`/`git log -S` the code. Fixed before for the same kind of problem → rebuild that design, not another patch (`ship-ready` engineering.md: "built from scratch today, would it look like this?").
1. Root-cause, fix at source, add the guard (validator/test), break it once to watch it fail, restore.
2. Check green yourself: `gh pr checks <pr>` / `gh run list -b main --limit 5`.
3. Report in plain English, three lines: **What broke** · **What we did** · **Status** (verified how).
4. A named stop (secret/account only she holds): one paste-ready line on what she must do and why only she can.

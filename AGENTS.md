# Agent notes

## Docs first

Before using a library, framework, API or cloud service, read its current official docs for the version in this repo's lockfile or pins: the vendor's docs site, its `llms.txt` or `--help`; for Anthropic and Claude docs, the Claude Docs MCP when it is connected. Never write against memory of an API. Cite the doc URL in the PR body.

## Heavy commands on this Mac (8 GB)

Run tests, typechecks, installs and full builds as `~/bin/heavy <command...>`: one at a time across all sessions, two while there is memory room (the second held to 2 GB), interactive sessions ahead of background work; stopped over 3 GB or after 45 minutes (exit 77; 76 means stopped to free memory: run it again; neither is a test failure). One command may ask for more, only when it really needs it: `HEAVY_LIMIT_MB=5120` or `HEAVY_MAX_SECS=7200` in front of `~/bin/heavy`. It may wait first, so give the call a timeout of 600000 ms or run it in the background. Light commands (git, gh, grep, a one-line script) run as usual. `~/bin/mac-memory` shows what is using the memory and who has the turn.

## Rules this repo's own checks enforce

Each rule below is held by the check named with it; when a rule and the check differ, the check is right and this file is the one to fix.

- **Five lines in every PR description.** `Asked for → done` (a quoted row of her words, or `n/a — <why>`), `EXPERT POV:`, `CUSTOMER POV:`, `ENTAILS:` and `Review class:`. At merge, `.github/workflows/five-lines.yml` runs `node pov-gates.mjs pr-lines` on the description (`tests/test-pr-lines.sh`). The form of these lines, and of every other line `land` can ask for, lives in `pr-body-template.md` only: copy it from there, never from here (`tests/test-land-check.sh` fails when land can ask for a line the template lacks).
- **Landing needs the reads.** `land <pr> --reads="expert: … | buyer: … | lawyer: …"` (lawyer may be `n/a — <why>`), and `land-after` passes it through; without it land stops with `READS_MISSING`.
- **CI here only validates.** No deploy step and no `secrets.` in a workflow (`tests/validation-only.sh`). Every shell script passes `shellcheck` and `bash -n` (`tests/lint-shell.sh`), and the lint fails when it checks nothing (`tests/test-rule-zero.sh`).
- **`methods/` is public method text only.** No real names, no email addresses, phone numbers, money amounts or key-shaped strings, links only to hosts in `methods/allowed-hosts.txt`, home paths only under `methods/allowed-paths.txt` (`./methods-check`; CI runs `--no-names`, and the names rule runs on the Mac).
- **One model order.** `ai-run` reads every order and model id from boss-os `src/shared/models/chains.json`; none is typed in `ai-run` (`tests/test-ai-run.sh`, section 21).
- **Her switches stay hers.** No tracked job sets her worker-on-Claude override, `AI_RUN_WORKER` (`tests/test-ai-run.sh`; the partner tail is the one exception it allows), or `AI_RUN_CREDIT_NOW` outside `talk` (`tests/test-talk.sh`), and a job that hands `ai-run` a connector or Chrome prompt sets `AI_RUN_SEAT=login` (`tests/test-ai-run.sh`).

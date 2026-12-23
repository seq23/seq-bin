#!/bin/bash
# Probe the ACTUAL state of main across every repo — the convergence criterion.
#
# WHY THIS EXISTS
# On 2026-09-08 the 10:07 sweep dispatched agents, they landed PRs #88/#89/#90 in
# local-guides-citation-velocity at 14:47/15:10/15:21, and `Velocity Content
# Release` failed AGAIN at 15:21. The sweep's own log would have read as a
# successful sweep. Nothing in the chain ever asked GitHub whether main was green;
# the only evidence was the agent's own claim, carried by a sentinel the agent
# writes itself.
#
# AN AGENT REPORTING "FIXED" IS A CLAIM. A GREEN RUN ON MAIN IS EVIDENCE. This
# script is the evidence. It is deliberately bash-and-gh rather than something the
# model produces, because the thing being checked is the model's own report.
#
# RULE 0 APPLIES HERE TOO: probing zero repos is not a green day. It exits with a
# named stop rather than printing nothing and letting the caller read silence as
# success — the exact defect class this portfolio names most often.
#
# OUTPUT (stdout, tab-separated, one line per lane):
#   STATE \t repo \t workflow \t signature \t detail
# STATE is one of:
#   GREEN   the newest run of an active workflow on the default branch succeeded
#           (or was legitimately skipped/neutral)
#   RED     it failed, was cancelled, timed out, or needs action
#   PENDING it has not reached a terminal state yet
#   SILENT  a finding: commits happened and CI did not run, or a push-triggered
#           workflow has never run on the default branch
#   QUIET   a workflow_dispatch/schedule-only lane that has not run, or a newest run that tested
#           nothing (GitHub had no machine for it, or it was stopped before it finished) — informational
#   NOCI    a repo with no workflows AND no commits — a standing condition
# ONLY RED AND SILENT BLOCK CONVERGENCE. QUIET and NOCI are printed on every run so
# they cannot become invisible, but a loop that treats them as failures can never
# reach green and would spend her whole budget every night on repos nobody touched.
# `signature` is stable across identical failures so the caller can tell a lane
# that changed from a lane that is stuck repeating itself.
#
# EXIT CODES
#   0  every lane GREEN                      — main is green, converged
#   1  at least one RED or SILENT lane       — not converged
#   2  no RED/SILENT, but lanes still PENDING — terminal state not yet reached
#   3  named stop (no gh, no repos, not authenticated)

set -uo pipefail

GITHUB_DIR="${CI_SWEEP_GITHUB_DIR:-$HOME/GitHub}"
OWNER="${CI_SWEEP_OWNER:-seq23}"
# The silence window. A repo with commits in this window and zero CI runs in it is
# a finding — see the west-peek-os incident in ci-sweep-prompt.md: nothing was red
# because nothing ran, for three weeks, on the fund's own operating system.
# 98h: the sweep runs Tuesday and Saturday at 22:15 (owner 22 Nov 2026; the 22:20
# retry is the SAME night's window, not a second one), so the window must
# cover the longest gap between primary runs — Tue 22:15 -> Sat 22:15 is 96h —
# plus slack for a run that fired late at wake. The old 26h window (sized for
# the daily cadence) would leave Tuesday through Thursday unexamined.
SILENCE_HOURS="${CI_SWEEP_SILENCE_HOURS:-98}"
# Restrict the probe to these repos (space separated bare names). Used by the
# convergence loop to re-probe only the lanes that were red, and by the tests.
ONLY_REPOS="${CI_SWEEP_ONLY_REPOS:-}"
# Fixture mode: read lane lines from a file instead of GitHub, so the caller's
# convergence logic can be exercised against green / red / stuck days without
# waiting for a real one. A loop whose only test is production is untestable.
FIXTURE="${CI_SWEEP_PROBE_FIXTURE:-}"
# The trigger model. A lane is SILENT only if this says the workflow's OWN
# configuration means a commit in the window should have started it. Before
# 2026-09-09 the question asked here was "does the file contain the string
# `push:`", which reported local-guides-generator's `Build Starter Pack` as
# NEVER_RAN on every single run — a healthy workflow with a six-entry `paths:`
# filter that the day's CHANGELOG-only commit correctly did not match.
#
# A FALSE SILENT IS UNCLEARABLE BY CONSTRUCTION: no work an agent can do makes a
# correctly-filtered workflow run, so the loop cannot converge and burns the
# whole budget on a healthy repo before ending in MAIN-RED-EXHAUSTED.
TRIGGERS="${CI_SWEEP_TRIGGERS_BIN:-$HOME/bin/ci-sweep-triggers.py}"
# A push made 30 seconds ago has not had time to start a run. Commits newer than
# this are excluded from the "should have triggered" question so the probe cannot
# manufacture a SILENT out of its own timing.
GRACE_MIN="${CI_SWEEP_GRACE_MIN:-5}"

log() { echo "$*" >&2; }

# WHY A RUN ENDED BADLY (her words, 14 Dec 2026: "stop false alarms and wrong messaging that says failture when its
# something else"). "failure" from GitHub covers a test that broke, a job that ran out of time, and a job GitHub never
# had a machine for; that morning keepmyproof was called red for the last one. The cause is GitHub's own annotation and
# the failing step, never a guess. Prints `<KIND>\t<plain words>`: NO_MACHINE and STOPPED tested nothing; TIMEOUT and
# BROKE are real. What cannot be read prints UNKNOWN, and the lane stays RED (fail closed).
run_cause() { # repo run-id conclusion
  local jobs notes ids id step
  jobs="$(gh run view "$2" --repo "$OWNER/$1" --json jobs 2>/dev/null || true)"
  printf '%s' "$jobs" | jq -e '.jobs|type=="array"' >/dev/null 2>&1 || { printf 'UNKNOWN\tthe reason could not be read\n'; return 0; }
  ids="$(printf '%s' "$jobs" | jq -r '[.jobs[]|select(.conclusion!="success" and .conclusion!="skipped")|.databaseId // empty][0:5][]' 2>/dev/null)"
  notes=""
  for id in $ids; do
    notes="$notes$(gh api "repos/$OWNER/$1/check-runs/$id/annotations" -q '.[]|select(.annotation_level=="failure")|.message' 2>/dev/null || true)
"
  done
  step="$(printf '%s' "$jobs" | jq -r '[.jobs[]|select(.conclusion=="failure" or .conclusion=="timed_out")|select(.name|endswith(" / merge")|not)|.steps[]?|select(.conclusion=="failure")|.name][0] // empty' 2>/dev/null | tr '\t\n' '  ')"
  # The device gate's `merge` job also fails, at a step, when a Mac job never got a machine (five real runs, 23 Dec 2026):
  # its step counts only when no job went without one.
  if [ -z "$step" ] && [[ "$notes" != *"not acquired by Runner"* ]]; then
    step="$(printf '%s' "$jobs" | jq -r '[.jobs[]|select(.conclusion=="failure" or .conclusion=="timed_out")|.steps[]?|select(.conclusion=="failure")|.name][0] // empty' 2>/dev/null | tr '\t\n' '  ')"
  fi
  # A step that really failed is a break, whatever else GitHub noted about another job.
  if [ -n "$step" ]; then printf 'BROKE\tfailed at the step "%s"\n' "${step%% }"; return 0; fi
  case "$notes" in
    *"exceeded the maximum execution time"*)
      printf 'TIMEOUT\tran out of time%s before it finished\n' "$(sed -nE 's/.*maximum execution time of ([0-9hms]+).*/ (\1)/p' <<<"$notes" | head -1)" ;;
    *"not acquired by Runner"*|*"lost communication with the server"*)
      printf 'NO_MACHINE\tdid not run: GitHub had no machine for it, so nothing was tested\n' ;;
    *"run was canceled by"*|*"higher priority waiting request"*)
      printf 'STOPPED\twas stopped before it finished, so nothing was proven\n' ;;
    *) printf 'UNKNOWN\tended %s; the reason could not be read\n' "$3" ;;
  esac
}

# GitHub's run list is served from replicas that can lag: the SAME call, seconds
# apart, returns an older snapshot missing the newest runs. Confirmed 2026-10-05:
# three identical reads of sprylabs-hpc-site in the window gave 0, 0, then 9 runs
# (round 1 declared it SILENT), and hicks-consulting-canonical Content Publish
# read as its 09-28 failure while newer runs existed (declared RED twice). A stale
# snapshot only ever MISSES runs, so the union of several reads by run id was the
# freshest view, until the shared cache made the later reads copies of the first.
# ONE READ, NO SLEEPS (10 Dec 2026). The three reads were made one after another with `sleep 2` between them,
# but since 22 Nov every gh call goes through ~/bin/gh, whose shared cache answers the same read for 5 seconds:
# the 2nd and 3rd reads were the 1st one's cached answer (474 cache hits in the 9 Dec round-0 probe), so the
# union added nothing and the sleeps cost ~4 s per workflow outside the newest 80 runs. The probe still reads a
# RED lane again from its own workflow endpoint before calling it red (below).
runs_read() { # runs_read <gh run list args...>: one JSON array, newest first; returns 1 when the read failed
  local one
  one="$(gh run list "$@" 2>/dev/null)" || return 1
  printf '%s' "$one" | jq -e 'type=="array"' >/dev/null 2>&1 || return 1
  printf '%s' "$one" | jq 'unique_by(.databaseId)|sort_by(.createdAt)|reverse'
}
merged_runs() {
  runs_read --repo "$OWNER/$1" --branch "$2" --limit 80 --json workflowName,conclusion,status,createdAt,databaseId
}

# THE REPO-WIDE LIST IS A WINDOW, NOT THE HISTORY. `--limit 80` on a busy repo
# reaches back only hours. Confirmed 2026-10-26: local-guides-generator's newest
# 80 runs on main began 2026-10-25T20:46Z and p-n-p's at 18:48Z, so daily crons
# that ran green the afternoon before (Ingestion Sync 17:02Z, Rotating Refresh
# 17:10Z, Daily Authority Cycle 18:14Z) were absent from it and reported
# SILENT|NEVER_RAN — unclearable lanes that blocked convergence. A workflow
# missing from that list is therefore asked for its OWN newest run on the
# branch, read the same way as merged_runs: prints a JSON array
# (empty only when GitHub says the lane has never run there), returns 1 when
# every read failed, so an unreadable answer is never mistaken for "never ran".
workflow_runs() {
  runs_read --repo "$OWNER/$1" --workflow "$3" --branch "$2" --limit 1 --json workflowName,conclusion,status,createdAt,databaseId
}

WORKDIR="$(mktemp -d "${TMPDIR:-/tmp}/ci-sweep-probe.XXXXXX")"
trap 'rm -rf "$WORKDIR"' EXIT

if [ -n "$FIXTURE" ]; then
  [ -f "$FIXTURE" ] || { log "NAMED STOP [NO_FIXTURE] $FIXTURE"; exit 3; }
  cat "$FIXTURE"
  red=$(grep -cE '^(RED|SILENT)	' "$FIXTURE" || true)
  pend=$(grep -cE '^PENDING	' "$FIXTURE" || true)
  any=$(grep -cE '^(RED|SILENT|PENDING|GREEN)	' "$FIXTURE" || true)
  log "probe(fixture): $any lane(s), $red red/silent, $pend pending"
  [ "$any" -eq 0 ] && { log "NAMED STOP [PROBED_NOTHING] fixture has no lanes."; exit 3; }
  [ "$red" -gt 0 ] && exit 1
  [ "$pend" -gt 0 ] && exit 2
  exit 0
fi

# RULE 0 APPLIED TO THE PROBE'S OWN DEPENDENCY. Without the trigger model this
# script can only fall back to a string match, and the string match is the defect.
# It stops with a name rather than silently reverting to the broken behaviour.
#
# CHECKED BEFORE THE gh CHECKS ON PURPOSE: a missing dependency is a missing
# dependency whether or not anyone is logged in, and ordering it after `gh auth`
# meant the one machine most likely to be missing it — a CI runner, which has gh
# but no credentials — reported the wrong named stop and could never test this.
[ -x "$TRIGGERS" ] || { log "NAMED STOP [NO_TRIGGER_MODEL] $TRIGGERS is missing or not executable;"; \
  log "  without it a SILENT verdict would be a grep for 'push:' again, which is what it replaced."; exit 3; }
command -v gh >/dev/null 2>&1 || { log "NAMED STOP [NO_GH_CLI]"; exit 3; }
gh auth status >/dev/null 2>&1 || { log "NAMED STOP [GH_NOT_AUTHENTICATED]"; exit 3; }

# THE PROBE NEVER TAKES THE LAST OF THE HOUR'S GITHUB CALLS (13 Nov 2026). One probe is about
# 300 REST calls (4 per repo, plus one per workflow outside the newest 80 runs) and the sweep
# probes after every round: on a Friday with three sessions working, the account's 5,000 an hour
# ran out twice (08:34 and 09:44 CT) and `land` could not verify a green run for 26 minutes each
# time. Below the floor the probe waits for the reset instead of reading; an unreadable or
# non-numeric answer is not a reason to wait (the reads below have their own retries and stops).
RATE_FLOOR="${CI_SWEEP_RATE_FLOOR:-1500}"
rate_floor_wait() {
  local left waited=0
  while :; do
    left="$(gh api rate_limit --jq .resources.core.remaining 2>/dev/null)" || return 0
    case "$left" in ''|*[!0-9]*) return 0 ;; esac
    [ "$left" -ge "$RATE_FLOOR" ] && return 0
    if [ "$waited" -ge "${CI_SWEEP_RATE_WAIT_MAX:-3900}" ]; then
      log "rate floor: still $left GitHub calls left after ${waited}s; reading anyway (the reads name their own stops)"; return 0
    fi
    [ "$waited" -eq 0 ] && log "rate floor: $left GitHub calls left this hour (floor $RATE_FLOOR); waiting for the reset so land keeps its share"
    sleep 60; waited=$((waited + 60))
  done
}
rate_floor_wait

SINCE="$(date -u -v-"${SILENCE_HOURS}"H +%Y-%m-%dT%H:%M:%SZ 2>/dev/null \
       || date -u -d "${SILENCE_HOURS} hours ago" +%Y-%m-%dT%H:%M:%SZ)"

# One API call for the whole account rather than one per repo. Archived repos are
# excluded here: a red lane in an archive is not actionable and would keep the
# convergence loop running forever against something nobody intends to fix.
REPO_META="$(gh repo list "$OWNER" --limit 200 \
  --json name,isArchived,defaultBranchRef 2>/dev/null)"
if [ -z "$REPO_META" ]; then
  log "NAMED STOP [NO_REPO_LIST] gh returned no repositories for $OWNER."
  exit 3
fi

# Parked repos (her ruling, Boss OS maps/repos.json category "parked") are never
# probed, fixed or merged: "courtscope is parked we should skip any activity on
# this repo going forward" (18 Nov 2026).
PARKED_REPOS="$(python3 -c 'import json,sys
d=json.load(open(sys.argv[1])); rows=d if isinstance(d,list) else d.get("rows",d.get("repos",[]))
print(" ".join(r["repo"] for r in rows if r.get("category")=="parked"))' "${BOSS_OS_REPO:-$HOME/GitHub/boss-os}/src/shared/boss/maps/repos.json" 2>/dev/null || true)"
if [ -z "$PARKED_REPOS" ]; then log "NAMED NOTE [PARKED_LIST_UNREAD] could not read the parked list; nothing is skipped as parked this run."; fi

lanes=0; red=0; pending=0; noci=0

for dir in "$GITHUB_DIR"/*/; do
  [ -d "$dir/.git" ] || continue

  # boss-os has no git remote by design and must never be swept. Anything whose
  # origin is not this owner's GitHub is out of scope for the same reason.
  origin="$(git -C "$dir" remote get-url origin 2>/dev/null || true)"
  case "$origin" in
    *github.com[:/]"$OWNER"/*) ;;
    *) continue ;;
  esac
  repo="$(basename "${origin%.git}")"
  case " ${CI_SWEEP_EXCLUDED_REPOS:-} " in *" $(printf '%s' "$repo" | tr '[:upper:]' '[:lower:]') "*) continue ;; esac
  case " $PARKED_REPOS " in *" $repo "*) continue ;; esac

  if [ -n "$ONLY_REPOS" ]; then
    case " $ONLY_REPOS " in *" $repo "*) ;; *) continue ;; esac
  fi

  meta="$(printf '%s' "$REPO_META" | jq -c --arg n "$repo" '.[]|select(.name==$n)' 2>/dev/null)"
  [ -z "$meta" ] && continue
  [ "$(printf '%s' "$meta" | jq -r '.isArchived')" = "true" ] && continue
  branch="$(printf '%s' "$meta" | jq -r '.defaultBranchRef.name // "main"')"

  # --- no workflows at all: the strongest form of the silence defect ----------
  # A failed read is not "no workflows". On 2026-11-02 08:00 CT GitHub's secondary
  # rate limit answered `gh workflow list` with HTTP 403 for every repo, `|| echo '[]'`
  # turned each 403 into an empty list, and the probe declared 31 repos SILENT with
  # NO_WORKFLOWS — the same defect fixed for `gh run list` on 2026-09-23, one call
  # earlier. Retry; if GitHub still will not answer, the repo is unproven (PENDING).
  wf=""
  for attempt in 1 2 3; do
    # gh exits 0 with EMPTY stdout (not '[]') for a repo that has no workflows; only
    # a non-zero exit is a failed read.
    if wf="$(gh workflow list --all --repo "$OWNER/$repo" --json name,state,path 2>/dev/null)"; then
      [ -n "$wf" ] || wf='[]'
      printf '%s' "$wf" | jq -e 'type=="array"' >/dev/null 2>&1 && break
    fi
    wf=""; sleep $(( attempt * 5 ))
  done
  if [ -z "$wf" ]; then
    printf 'PENDING\t%s\t(all)\t%s|WORKFLOWS_UNREADABLE\tgh could not list workflows after 3 attempts; unproven, not silent\n' "$repo" "$repo"
    lanes=$((lanes+1)); pending=$((pending+1)); continue
  fi
  active="$(printf '%s' "$wf" | jq -r '[.[]|select(.state=="active")|.name]|.[]' 2>/dev/null)"
  # --- retired on purpose: every workflow switched off by a person ------------
  # 6 Nov 2026: mercedes-creator-dashboard moved to creator-studios on 23 Oct
  # ("One codebase"; spry brain) and every workflow was disabled by hand so the old
  # code can never redeploy over the live studio. A clean-up commit on 3 Nov then
  # put a commit in the window, and the probe reported it SILENT|NO_WORKFLOWS — a
  # lane no fix can clear without re-enabling the deploys that must stay off.
  # Every workflow `disabled_manually` is a human decision, not silence: reported on
  # every run (never hidden) and not blocking. An EMPTY list (west-peek-os: deploy.yml
  # deleted) and `disabled_inactivity` (GitHub's 60-day switch-off) stay findings.
  # `gh workflow list` hides disabled workflows unless asked with --all; without it a
  # retired repo reads as an empty list (the first version of this fix missed that).
  nwf="$(printf '%s' "$wf" | jq -r 'length' 2>/dev/null || echo 0)"
  nmanual="$(printf '%s' "$wf" | jq -r '[.[]|select(.state=="disabled_manually")]|length' 2>/dev/null || echo 0)"
  if [ -z "$active" ] && [ "${nwf:-0}" -gt 0 ] && [ "$nmanual" = "$nwf" ]; then
    printf 'NOCI\t%s\t(none)\t%s|ALL_WORKFLOWS_DISABLED_MANUALLY\tall %s workflows switched off by hand (retired repo) — standing condition, not a new break\n' \
      "$repo" "$repo" "$nwf"
    noci=$((noci+1))
    continue
  fi
  if [ -z "$active" ]; then
    if ! commits="$(gh api "repos/$OWNER/$repo/commits?since=$SINCE&sha=$branch" -q 'length' 2>/dev/null)" \
       || ! [ "$commits" -ge 0 ] 2>/dev/null; then
      printf 'PENDING\t%s\t(none)\t%s|COMMITS_UNREADABLE\tno active workflows, and gh could not count commits; unproven\n' "$repo" "$repo"
      lanes=$((lanes+1)); pending=$((pending+1)); continue
    fi
    if [ "$commits" -gt 0 ]; then
      # Somebody is pushing to a repo that has NO CI. This is the west-peek-os
      # shape exactly: deploy.yml deleted as collateral in a sync commit, three
      # weeks of commits, `gh workflow list` empty, nothing red because nothing
      # ran. A finding, and it converges like any other red lane.
      printf 'SILENT\t%s\t(none)\t%s|NO_WORKFLOWS\tno active workflows despite %s commit(s) since %s\n' \
        "$repo" "$repo" "$commits" "$SINCE"
      lanes=$((lanes+1)); red=$((red+1))
    else
      # No workflows AND nothing being pushed. Six of her repos are like this —
      # finished static client sites. The first version of this check called them
      # SILENT unconditionally, which would have made the fleet PERMANENTLY
      # un-green: every night the loop would spend all three rounds and the whole
      # budget on repos that have never had CI, nobody is touching, and nobody
      # wants CI for. "Do not stop until green" needs a reachable green.
      #
      # So it is reported on EVERY run as NOCI and never hidden — the prompt's
      # rule that an empty workflow list must never read as "nothing to do" still
      # holds — but a standing condition on a dormant repo is not a break that
      # appeared today, and it does not block convergence.
      printf 'NOCI\t%s\t(none)\t%s|NO_WORKFLOWS_DORMANT\tno workflows and no commits since %s — standing condition, not a new break\n' \
        "$repo" "$repo" "$SINCE"
      noci=$((noci+1))
    fi
    continue
  fi

  # A failed read is not "zero runs". On 2026-09-23 06:44 one failed call here
  # became '[]' and declared local-guides-citation-velocity SILENT while it had
  # 33 runs in the window; a whole sweep round went after it. Retry, and if
  # GitHub still will not answer, the repo is unproven (PENDING), never silent.
  runs=""
  for attempt in 1 2 3; do
    if runs="$(merged_runs "$repo" "$branch")" \
       && printf '%s' "$runs" | jq -e 'type=="array"' >/dev/null 2>&1; then
      break
    fi
    runs=""; sleep $(( attempt * 5 ))
  done
  if [ -z "$runs" ]; then
    printf 'PENDING\t%s\t(all)\t%s|RUNS_UNREADABLE\tgh could not list runs after 3 attempts; unproven, not silent\n' "$repo" "$repo"
    lanes=$((lanes+1)); pending=$((pending+1)); continue
  fi

  # --- what actually changed on the default branch inside the window ----------
  # The trigger model needs FILENAMES, not a commit count. "1 commit happened"
  # cannot answer "should a workflow with a six-path filter have started", and
  # answering it anyway is precisely the bug being removed.
  CUTOFF="$(date -u -v-"${GRACE_MIN}"M +%Y-%m-%dT%H:%M:%SZ 2>/dev/null \
          || date -u -d "${GRACE_MIN} minutes ago" +%Y-%m-%dT%H:%M:%SZ)"
  # One number, always (6 and 7 Dec 2026: a half-read answer plus the `|| echo` fallback made commits "1\n0", and the
  # arithmetic below died with "syntax error in expression").
  # A gh that printed its page and then exited non-zero is still that page; anything but ONE JSON array is no page.
  commits_json="$(gh api "repos/$OWNER/$repo/commits?since=$SINCE&sha=$branch&per_page=100" 2>/dev/null)"
  printf '%s' "$commits_json" | jq -se 'length==1 and (.[0]|type)=="array"' >/dev/null 2>&1 || commits_json='[]'
  commits="$(printf '%s' "$commits_json" | jq 'length' 2>/dev/null)"
  case "$commits" in ''|*[!0-9]*) commits=0 ;; esac
  CHANGED="$WORKDIR/changed.txt"
  : > "$CHANGED"
  # Only commits older than the grace period count. A push landed 30 seconds ago
  # has not had time to start a run, and calling that silence would be the probe
  # inventing a finding out of its own timing.
  #
  # AND ONLY COMMITS THAT CAN RAISE A `push` EVENT AT ALL. A push made by a
  # workflow using the default GITHUB_TOKEN does not raise one. That is a GitHub
  # rule, not a misconfiguration, and p-n-p's deploy-distribution.yml already
  # carries the confirmation for this fleet: `gh run list --commit <sha>` returns
  # an empty list for every bot commit on its main.
  #
  # Counting them here is not a detail. On 2026-09-09 local-guides-generator's
  # only commit in the window was `github-actions[bot]` recording citation probe
  # observations, and treating it as a trigger reported FOUR healthy lanes —
  # Validate, Integrity Build, Deploy Distribution, Complete Promoted Guides — as
  # SILENT. Four more unclearable findings, the same defect this file is being
  # repaired for, reintroduced one layer down.
  #
  # The test is deliberately narrow — committer type Bot/Organization, or one of
  # the two addresses GitHub's own runner commits under. A real person pushing
  # from a `12345+name@users.noreply.github.com` address must NOT be filtered out,
  # because that would hide genuine silences, so the whole noreply domain is not
  # matched. What is matched is what this fleet's automation actually commits as:
  #   github-actions[bot] <41898282+github-actions[bot]@users.noreply.github.com>
  #   hicks-self-heal-bot <actions@github.com>
  #   approvalprep-indexing-bot <actions@users.noreply.github.com>
  #   how-we-know loop      <loop@users.noreply.github.com>   (name ends -bot/loop)
  settled_shas="$(printf '%s' "$commits_json" \
    | jq -r --arg c "$CUTOFF" '[.[]|select(.commit.committer.date <= $c)
        |select((.committer.type // "") as $t
                | ($t != "Bot" and $t != "Organization"))
        |select((.commit.committer.email // "")
                | (. != "actions@github.com" and . != "actions@users.noreply.github.com"))
        |select((.commit.committer.name // "")
                | (test("(\\[bot\\]|[-. ]bot|[-. ]loop)$") | not))
        ][0:40]|.[].sha' 2>/dev/null || true)"
  # `grep -c` exits 1 on no match, so a `|| echo 0` fallback would append a
  # SECOND zero and make the arithmetic below a syntax error. Counted with awk,
  # which always exits 0 and always prints exactly one number.
  botskipped=$(( commits - $(printf '%s\n' "$settled_shas" | awk 'NF{n++} END{print n+0}') ))
  settled=0
  for sha in $settled_shas; do
    [ -z "$sha" ] && continue
    settled=$((settled+1))
    gh api "repos/$OWNER/$repo/commits/$sha" -q '.files[]?.filename' >>"$CHANGED" 2>/dev/null || true
  done
  sort -u -o "$CHANGED" "$CHANGED" 2>/dev/null || true
  if [ "$settled" -eq 0 ] && [ "$botskipped" -gt 0 ]; then
    log "  $repo: $botskipped commit(s) in the window were all github-actions[bot] pushes," \
        "which raise no push event — push lanes are correctly quiet, not silent."
  fi

  # --- trigger verdict for every active workflow, computed once ---------------
  # ASK EACH WORKFLOW'S OWN CONFIGURATION, not a grep. YES / NO / UNKNOWN, and
  # UNKNOWN is never a finding — a trigger the model cannot evaluate must not
  # become an unclearable red lane, which was the whole failure mode here.
  VERDICTS="$WORKDIR/verdicts.txt"
  : > "$VERDICTS"
  while IFS= read -r flow; do
    [ -z "$flow" ] && continue
    wpath="$(printf '%s' "$wf" | jq -r --arg n "$flow" '.[]|select(.name==$n and .state=="active")|.path' 2>/dev/null | head -1)"
    should="UNKNOWN"; why="workflow file not present in the local checkout"
    if [ -n "$wpath" ] && [ -f "$dir/$wpath" ]; then
      vline="$("$TRIGGERS" should-run --workflow "$dir/$wpath" --branch "$branch" \
               --changed-files "$CHANGED" --since "$SINCE" --until "$CUTOFF" 2>/dev/null || true)"
      if [ -n "$vline" ]; then
        should="$(printf '%s' "$vline" | cut -f1)"
        why="$(printf '%s' "$vline" | cut -f2-)"
      fi
    fi
    printf '%s\t%s\t%s\n' "$flow" "$should" "$why" >> "$VERDICTS"
  done <<< "$active"

  # --- silence, repo-wide: something should have run and NOTHING ran ----------
  # This is the west-peek-os shape — deploy.yml deleted as collateral in a sync
  # commit, three weeks of commits, nothing red because nothing ran. It is kept
  # at REPO scope rather than per workflow because that is where the evidence
  # supports it: requiring the entire repo to have produced zero runs makes it
  # nearly impossible to fire on a repo whose automation is alive, while still
  # catching a repo whose CI has stopped altogether.
  runs_in_window="$(printf '%s' "$runs" | jq --arg s "$SINCE" '[.[]|select(.createdAt>$s)]|length' 2>/dev/null || echo 0)"
  # A syntactically valid but stale-empty `gh run list` answer is not "zero
  # runs" — GitHub's list endpoint can lag its own writes by a few seconds.
  # Confirmed 2026-09-24: hicks-consulting-canonical was reported NO_RUNS with
  # 8 lanes expected, while a re-fetch moments later showed 12 runs in the
  # exact same window (same repo/branch/params). Three prior occurrences
  # (WPP-llm 10 Sep, p-n-p 17 Sep, local-guides-citation-velocity 22 Sep) are
  # the same shape: RUNS_UNREADABLE already guards a non-array answer, but an
  # empty array parses fine and slipped through as a real finding. Re-confirm
  # with fresh fetches before firing — a true silence stays silent 5s later;
  # a lag heals.
  if [ "$runs_in_window" -eq 0 ] && [ "$settled" -gt 0 ] && grep -q "	YES	" "$VERDICTS"; then
    for _ in 1 2; do
      sleep 5
      recheck="$(merged_runs "$repo" "$branch")"
      if printf '%s' "$recheck" | jq -e 'type=="array"' >/dev/null 2>&1; then
        runs="$recheck"
        runs_in_window="$(printf '%s' "$runs" | jq --arg s "$SINCE" '[.[]|select(.createdAt>$s)]|length' 2>/dev/null || echo 0)"
        [ "$runs_in_window" -gt 0 ] && break
      fi
    done
  fi
  if [ "$runs_in_window" -eq 0 ] && [ "$settled" -gt 0 ] && grep -q "	YES	" "$VERDICTS"; then
    printf 'SILENT\t%s\t(all)\t%s|NO_RUNS\t%s commit(s) since %s should have started %s but zero CI runs exist\n' \
      "$repo" "$repo" "$settled" "$SINCE" "$(grep -c "	YES	" "$VERDICTS") lane(s)"
    lanes=$((lanes+1)); red=$((red+1)); continue
  fi

  # --- newest run per active workflow ----------------------------------------
  while IFS=$'\t' read -r flow should why; do
    [ -z "$flow" ] && continue

    latest="$(printf '%s' "$runs" | jq -c --arg w "$flow" \
      '[.[]|select(.workflowName==$w)]|sort_by(.createdAt)|last // empty' 2>/dev/null)"

    # Not in the repo-wide window is not "never ran": ask the lane itself (see
    # workflow_runs). Unreadable is PENDING, never SILENT and never QUIET.
    if [ -z "$latest" ]; then
      wpath_n="$(printf '%s' "$wf" | jq -r --arg n "$flow" '.[]|select(.name==$n)|.path' 2>/dev/null | head -1)"
      if [ -n "$wpath_n" ]; then
        if own="$(workflow_runs "$repo" "$branch" "$(basename "$wpath_n")")"; then
          latest="$(printf '%s' "$own" | jq -c 'sort_by(.createdAt)|last // empty' 2>/dev/null)"
          [ -n "$latest" ] && log "  $repo/$flow: outside the newest 80 runs on $branch; its own newest is #$(printf '%s' "$latest" | jq -r '.databaseId')"
        else
          printf 'PENDING\t%s\t%s\t%s|%s|RUNS_UNREADABLE\tnot in the repo-wide run list and its own run list could not be read after 3 attempts; unproven, not silent\n' \
            "$repo" "$flow" "$repo" "$flow"
          lanes=$((lanes+1)); pending=$((pending+1)); continue
        fi
      fi
    fi

    # A LANE THAT SHOULD HAVE RUN IN THE WINDOW AND HAS NEVER RUN AT ALL is the
    # silence defect. The SCOPE OF THIS TEST IS DELIBERATE AND WAS NARROWED BACK
    # ON PURPOSE. The first version of this rewrite also fired when a workflow
    # merely held a run older than the window, on the theory that a stale GREEN
    # hides a lane that stopped firing. Measured against the fleet, that produced
    # EIGHT new findings — approvalprep/Validate, four in hicks-consulting-canonical,
    # horse-legal-guide-velocity/Validate Repo, dianne-place-recovery-services/CI,
    # how-we-know/loop · tests — and every one of them was checked and was FALSE:
    # each repo's only commits in the window were its own scheduled workflows
    # committing with GITHUB_TOKEN, which raises no push event.
    #
    # Eight unclearable red lanes across six healthy repos is a strictly worse
    # version of the single false positive this rewrite exists to remove. A
    # broader net that cannot tell true from false is not an improvement, so the
    # test stays where evidence supports it.
    if [ -z "$latest" ] && [ "$should" = "YES" ] && [ "$settled" -gt 0 ]; then
      # BUT ONLY IF THE WORKFLOW EXISTED WHEN THE TRIGGER CAME ROUND. A lane that
      # has never run is very often a lane that is NEW, and a new file cannot have
      # been fired by a cron tick or a commit that predates it. 2026-09-20:
      # creator-network's `Daily Creator Network` (cron 0 12 * * *) reached main
      # at 20:22Z inside a window that opened at 09:53Z; the 12:00 tick was in the
      # window, the file was not, and the probe reported NEVER_RAN — the
      # unclearable SILENT this file exists to never produce, reintroduced on the
      # one path where the lane has no history to contradict it.
      #
      # So the model is asked again from the branch's OLDEST commit touching the
      # workflow path, with a changed-file list rebuilt from only the settled
      # commits at or after that moment (the commit that adds a workflow does
      # fire it). Asked here and not for every lane because this is the one
      # verdict with no run to check against, and it costs one API page per lane
      # that reaches it. If the first appearance cannot be read, nothing is
      # clamped and the finding stands, exactly as before.
      wpath="$(printf '%s' "$wf" | jq -r --arg n "$flow" '.[]|select(.name==$n)|.path' 2>/dev/null | head -1)"
      first_seen=""
      [ -n "$wpath" ] && [ -f "$dir/$wpath" ] && \
      first_seen="$(gh api --paginate "repos/$OWNER/$repo/commits?path=$wpath&sha=$branch&per_page=100" 2>/dev/null \
        | jq -rs 'map(.[]?)|map(.commit.committer.date)|sort|first // empty' 2>/dev/null || true)"
      if [ -n "$first_seen" ]; then
        CHANGED_SINCE="$WORKDIR/changed-since-first-seen.txt"
        : > "$CHANGED_SINCE"
        for sha in $(printf '%s' "$commits_json" \
            | jq -r --arg f "$first_seen" '[.[]|select(.commit.committer.date >= $f)|.sha]|.[]' 2>/dev/null); do
          case " $settled_shas " in *" $sha "*) ;; *) continue ;; esac
          gh api "repos/$OWNER/$repo/commits/$sha" -q '.files[]?.filename' >>"$CHANGED_SINCE" 2>/dev/null || true
        done
        sort -u -o "$CHANGED_SINCE" "$CHANGED_SINCE" 2>/dev/null || true
        vline="$("$TRIGGERS" should-run --workflow "$dir/$wpath" --branch "$branch" \
                 --changed-files "$CHANGED_SINCE" --since "$SINCE" --until "$CUTOFF" \
                 --exists-since "$first_seen" 2>/dev/null || true)"
        if [ -n "$vline" ]; then
          should="$(printf '%s' "$vline" | cut -f1)"
          why="$(printf '%s' "$vline" | cut -f2-)"
        fi
      fi
    fi
    if [ -z "$latest" ] && [ "$should" = "YES" ] && [ "$settled" -gt 0 ]; then
      printf 'SILENT\t%s\t%s\t%s|%s|NEVER_RAN\tno run on %s at all, though a commit in the window should have started it: %s\n' \
        "$repo" "$flow" "$repo" "$flow" "$branch" "$why"
      lanes=$((lanes+1)); red=$((red+1)); continue
    fi

    if [ -z "$latest" ] && [ "$should" = "PENDING" ]; then
      # The trigger model saw the cron tick but it is younger than its grace period
      # (CRON_GRACE in ci-sweep-triggers.py): GitHub starts scheduled runs hours late.
      printf 'PENDING\t%s\t%s\t%s|%s|CRON_NOT_DUE\t%s\n' "$repo" "$flow" "$repo" "$flow" "$why"
      lanes=$((lanes+1)); pending=$((pending+1)); continue
    fi

    if [ -z "$latest" ]; then
      # A workflow that has never run on the default branch is only a finding if
      # it was SUPPOSED to run there. The first version of this check flagged
      # `Velocity Full Rebuild`, `Query Class Occupancy Probe` and how-we-know's
      # `owner override` — all workflow_dispatch-only lanes that are correct to be
      # quiet. That would have made the convergence loop UNABLE TO EVER GO GREEN:
      # it would exhaust its rounds every single day chasing manual lanes, and
      # sent agents to "fix" workflows that are working exactly as designed.
      #
      # The SILENT case is handled above, by the trigger model. Reaching here
      # means the model said NO or UNKNOWN, so the lane is quiet on purpose or
      # unproven — either way, printed and not blocking.
      printf 'QUIET\t%s\t%s\t%s|%s|QUIET\tno run on %s — %s\n' \
        "$repo" "$flow" "$repo" "$flow" "$branch" "$why"
      continue
    fi

    status="$(printf '%s' "$latest" | jq -r '.status')"
    concl="$(printf '%s' "$latest" | jq -r '.conclusion // ""')"
    rid="$(printf '%s' "$latest" | jq -r '.databaseId')"
    lanes=$((lanes+1))

    if [ "$status" != "completed" ]; then
      printf 'PENDING\t%s\t%s\t%s|%s|PENDING\trun #%s is %s\n' "$repo" "$flow" "$repo" "$flow" "$rid" "$status"
      pending=$((pending+1)); continue
    fi

    # A repo-wide `gh run list` answer can be an older snapshot that is missing
    # a lane's newest runs. Confirmed 2026-10-05: hicks-consulting-canonical
    # Content Publish was reported RED on the 09-28 run while six newer green
    # runs on main existed; the same call moments later listed them. A RED is
    # never declared off that list alone: it is re-read from the lane's own
    # workflow endpoint, and the newer answer wins.
    if [ "$status" = "completed" ] && ! printf '%s' "$concl" | grep -qxE 'success|skipped|neutral'; then
      wpath_r="$(printf '%s' "$wf" | jq -r --arg n "$flow" '.[]|select(.name==$n)|.path' 2>/dev/null | head -1)"
      if [ -n "$wpath_r" ]; then
        fresh="$(for _ in 1 2 3; do gh api "repos/$OWNER/$repo/actions/workflows/$(basename "$wpath_r")/runs?branch=$branch&per_page=1" \
              -q '.workflow_runs[0]|select(.)|{databaseId:.id,status,conclusion,createdAt:.created_at}' 2>/dev/null; sleep 1; done \
              | jq -sc 'sort_by(.createdAt)|last // empty' 2>/dev/null || true)"
        if [ -n "$fresh" ] && [ "$(printf '%s' "$fresh" | jq -r '.databaseId')" != "$rid" ] \
           && [ "$(printf '%s' "$fresh" | jq -r '.createdAt')" \> "$(printf '%s' "$latest" | jq -r '.createdAt')" ]; then
          log "  $repo/$flow: run list was stale (newest listed #$rid); lane's own endpoint has #$(printf '%s' "$fresh" | jq -r '.databaseId')"
          status="$(printf '%s' "$fresh" | jq -r '.status')"
          concl="$(printf '%s' "$fresh" | jq -r '.conclusion // ""')"
          rid="$(printf '%s' "$fresh" | jq -r '.databaseId')"
          if [ "$status" != "completed" ]; then
            printf 'PENDING\t%s\t%s\t%s|%s|PENDING\trun #%s is %s\n' "$repo" "$flow" "$repo" "$flow" "$rid" "$status"
            pending=$((pending+1)); continue
          fi
        fi
      fi
    fi

    # A MANUAL run a human cancelled, older than the whole window, is not a failure.
    # 2 Nov 2026: sprylabs-hpc-site `Spry Full Rebuild` is workflow_dispatch-only; its one
    # run (29 Aug) was cancelled 14 s in. Once the probe read each lane's own runs it
    # became a RED no agent can clear (re-running is forbidden; the tool must stay).
    # Narrow on purpose: cancelled AND event=workflow_dispatch AND before $SINCE. A
    # pushed/scheduled lane has newer runs, and a cancel inside the window stays RED.
    if [ "$concl" = "cancelled" ] \
       && [ "$(printf '%s' "$latest" | jq -r '.createdAt')" \< "$SINCE" ]; then
      # An unreadable event leaves ev empty, so the run stays RED: fail closed.
      ev=""
      if ! ev="$(gh api "repos/$OWNER/$repo/actions/runs/$rid" -q '.event' 2>/dev/null)"; then ev=""; fi
      if [ "$ev" = "workflow_dispatch" ]; then
        printf 'QUIET\t%s\t%s\t%s|%s|CANCELLED_MANUAL\tnewest run #%s was a manual dispatch cancelled before %s — not a failure; the next manual run clears it\n' \
          "$repo" "$flow" "$repo" "$flow" "$rid" "$SINCE"
        lanes=$((lanes-1)); continue
      fi
    fi

    case "$concl" in
      success|skipped|neutral)
        printf 'GREEN\t%s\t%s\t%s|%s|%s\trun #%s\n' "$repo" "$flow" "$repo" "$flow" "$concl" "$rid"
        ;;
      *)
        cause="$(run_cause "$repo" "$rid" "$concl")"; words="${cause#*	}"; cause="${cause%%	*}"
        case "$cause" in NO_MACHINE|STOPPED)
          printf 'QUIET\t%s\t%s\t%s|%s|%s\trun #%s %s\n' "$repo" "$flow" "$repo" "$flow" "$cause" "$rid" "$words"
          lanes=$((lanes-1)); continue ;;
        esac
        # The failing JOB names go into the signature. Two failures of the same
        # workflow in different jobs are different problems; two failures in the
        # same job after a round of fixes is a lane that did not move, which is
        # what the caller escalates on rather than burning its remaining rounds.
        jobs="$(gh run view "$rid" --repo "$OWNER/$repo" --json jobs \
              --jq '[.jobs[]|select(.conclusion!="success" and .conclusion!="skipped")|.name]|sort|join(",")' 2>/dev/null || true)"
        [ -z "$jobs" ] && jobs="(jobs-unreadable)"
        printf 'RED\t%s\t%s\t%s|%s|%s|%s\trun #%s concluded %s: %s\n' \
          "$repo" "$flow" "$repo" "$flow" "$concl" "$jobs" "$rid" "$concl" "$words"
        red=$((red+1))
        ;;
    esac
  done < "$VERDICTS"
done

# BOSS OS GRID TASKS (7 Oct 2026). A stale pull request Boss OS's grid watcher found is
# invisible to the lane scan above, so its task reaches the sweep through the grid inbox:
# RED while the PR is open, GREEN once it is merged or closed. See ci-sweep-grid-lanes.sh.
GRID_LANES="${CI_SWEEP_GRID_LANES_BIN:-$(dirname "$0")/ci-sweep-grid-lanes.sh}"
if [ -x "$GRID_LANES" ]; then
  grid_out="$("$GRID_LANES")"
  if [ -n "$grid_out" ]; then
    printf '%s\n' "$grid_out"
    lanes=$((lanes + $(printf '%s\n' "$grid_out" | grep -cE '^(RED|GREEN)	' || true)))
    red=$((red + $(printf '%s\n' "$grid_out" | grep -cE '^RED	' || true)))
  fi
else
  log "NAMED STOP [NO_GRID_LANES] $GRID_LANES is missing — Boss OS's grid tasks would reach no executor."
  exit 3
fi

# DIVINE 10 SECURITY ALERTS (23 Nov 2026, her words: "every repo that is a divine 10 business
# should get locked down and an audit"). Open code-scanning, secret-scanning and Dependabot alerts,
# and a missing main-branch ruleset, on the repos in ci-sweep-security.json become lanes here:
# RED to fix, PENDING when GitHub did not answer (unknown, never clean). See ci-sweep-alert-lanes.sh.
ALERT_LANES="${CI_SWEEP_ALERT_LANES_BIN:-$(dirname "$0")/ci-sweep-alert-lanes.sh}"
if [ -x "$ALERT_LANES" ]; then
  alert_out="$("$ALERT_LANES")"; alert_rc=$?
  if [ "$alert_rc" -ne 0 ]; then
    log "NAMED STOP [ALERT_LANES_FAILED] $ALERT_LANES exited $alert_rc — the Divine 10 security alerts were read by nothing."
    exit 3
  fi
  # A parked repo is never worked (her ruling 18 Nov 2026), its security lanes included.
  alert_out="$(printf '%s\n' "$alert_out" | awk -F'\t' -v p=" $PARKED_REPOS " 'NF && index(p, " " $2 " ") == 0')"
  if [ -n "$alert_out" ]; then
    printf '%s\n' "$alert_out"
    lanes=$((lanes + $(printf '%s\n' "$alert_out" | grep -cE '^(RED|GREEN|PENDING)	' || true)))
    red=$((red + $(printf '%s\n' "$alert_out" | grep -cE '^RED	' || true)))
    pending=$((pending + $(printf '%s\n' "$alert_out" | grep -cE '^PENDING	' || true)))
  fi
else
  log "NAMED STOP [NO_ALERT_LANES] $ALERT_LANES is missing — the Divine 10 security alerts would reach no executor."
  exit 3
fi

# RULE 0. Probing nothing is not a clean bill of health.
if [ "$lanes" -eq 0 ]; then
  log "NAMED STOP [PROBED_NOTHING] no repository under $GITHUB_DIR resolved to a non-archived $OWNER repo."
  log "  Zero lanes examined is not a green day; it means the probe could not see the fleet."
  exit 3
fi

# NOCI is counted out loud on every run so a repo without CI can never become
# invisible just because it is not blocking the loop.
log "probe: $lanes lane(s) across the fleet — $red red/silent, $pending pending, $noci repo(s) with no CI at all (dormant)"
[ "$red" -gt 0 ] && exit 1
[ "$pending" -gt 0 ] && exit 2
exit 0

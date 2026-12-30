#!/bin/bash
# Runs the partner-tail agent for one event, emails her the report, then releases the fix lock.
# Launched detached (nohup, disowned) by scooter-watch.sh so a long tail never blocks a tick.
#
# 25 Dec 2026, her words: "tail uses claude info@westpeek , then seq.taylor, then antigravity", Codex last, no free
# models and no paid credit. ai-run owns that order (AI_RUN_TAIL=1). Any named stop (69, 75, 76, 78) WAITS: the events
# are un-tailed so a later tick retries them and $STATE_DIR/codex-wait pauses dispatch for an hour at a time. With all
# four plans out (TAIL_NO_PAID_LANE) no email goes: the stop and each lane's reason go to report.log, which Wren's
# session note reads. Any other wait emails her once, naming the stop that actually happened.
#
# 6 Oct 2026: claude now runs as a background child whose PID is recorded in $FIXLOCK/claude_pid,
# because the watchdog used to kill THIS wrapper's PID and leave claude running orphaned. The
# watchdog kills claude; `wait` returns here; the report goes out either way (the watchdog writes
# an INCOMPLETE body into $REPORT_FILE before it kills). The lock is released here, last.
set -uo pipefail
PROMPT_FILE="$1" TAIL_LOG="$2" FIXLOCK="$3" AI_RUN="$4" REPORT_FILE="${5:-}" SUBJECT="${6:-}"
STATE_DIR="$(dirname "$TAIL_LOG")"
FIXLOG="$STATE_DIR/fix-log.md"
REPO="$HOME/GitHub/west-peek-os"
REPORT_LOG="$STATE_DIR/report.log"

# NO BACKGROUND WAITS IN A HEADLESS TAIL (17 Nov 2026, tail-20261117T193151Z, issue west-peek-os#494): the
# agent backgrounded its build wait, ended its turn on "the background wait will wake me", and idled
# to the 2h cap with its fix landed but no report, issue or fix-log entry. With background tasks off,
# every wait is one foreground call that returns to the agent.
# 27 Nov 2026 (tail-20261127T222243Z): ai-run's own default cap (3600 s) stopped the tail at 1 h, under
# the 2 h watchdog it was designed for, with no report. The run gets the watchdog's budget less 5 min,
# so ai-run stops it cleanly (rc 124) before the watchdog's hard kill.
# NO DAILY RUN CAP ON THE TAIL (her words 25 Dec 2026: "i dont want that it should run as much as is needed"). The 4/day
# cap of 14 Dec stopped the tail at 15:40 CT on Scooter's stuck /nye card. 1000 is ai-run's "no practical limit";
# the paid-lanes-only rule and the per-run time cap still apply.
TAIL_SECS="${SCOOTER_WATCH_FIX_CAP:-7200}"; TAIL_SECS=$(( TAIL_SECS > 600 ? TAIL_SECS - 300 : TAIL_SECS ))
AI_RUN_TAIL=1 CLAUDE_CODE_DISABLE_BACKGROUND_TASKS=1 AI_RUN_MAX_SECS="$TAIL_SECS" AI_RUN_MAX_RUNS="${SCOOTER_WATCH_MAX_RUNS:-1000}" AI_RUN_ADD_DIRS="$STATE_DIR" AI_RUN_CALLER="scooter-watch-run-fix.sh" \
  "$AI_RUN" --role brain --cwd "$REPO" --network --out "$TAIL_LOG" -- "$(cat "$PROMPT_FILE")" \
  < /dev/null > /dev/null 2>&1 &
echo $! > "$FIXLOCK/claude_pid"
wait $! ; RC=$?
echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) agent exited rc=$RC log=$TAIL_LOG" >> "$REPORT_LOG"

ENGINEERING_FILE="${TAIL_LOG%.log}.engineering.json"
ENGINEERING_REPORT=""
HANDOFF_REFUSED=""
if [ "$RC" -eq 0 ] && [ -f "$ENGINEERING_FILE" ]; then
  if HANDOFF="$( "$(dirname "$0")/night-repair" enqueue-partner "$ENGINEERING_FILE" )"; then
    printf '%s\n' "$HANDOFF" >> "$REPORT_LOG"
    # Partner repairs start now, at any hour, never at the night window (her words 24 Dec 2026). Detached: the
    # email goes out without waiting; the night run picks up whatever this one leaves.
    nohup "${SCOOTER_WATCH_NIGHT_REPAIR:-$(dirname "$0")/night-repair}" partner-now </dev/null >> "$STATE_DIR/partner-now.log" 2>&1 &
    disown "$!" 2>/dev/null
    ENGINEERING_REPORT="Engineering: code repair queued and started now. The original card stays open for follow-through."
  else
    printf '%s\n' "$HANDOFF" >> "$REPORT_LOG"
    ENGINEERING_REPORT="Engineering: the repair handoff could not be accepted. The original card still needs follow-through."
    HANDOFF_REFUSED="the code repair handoff was refused"
  fi
fi

CODEX_WAIT="$STATE_DIR/codex-wait"
if [ "$RC" -eq 69 ] || [ "$RC" -eq 75 ] || [ "$RC" -eq 76 ] || [ "$RC" -eq 78 ]; then
  STOPLINE="$(grep -o 'NAMED STOP \[[A-Z_]*\].*' "$TAIL_LOG" | tail -1)"
  [ -n "$STOPLINE" ] || STOPLINE="NAMED STOP [TAIL_UNAVAILABLE] ai-run exited $RC"
  FIRST_WAIT=1; [ -f "$CODEX_WAIT" ] && FIRST_WAIT=0
  echo "$STOPLINE" > "$CODEX_WAIT"
  TAILED_FILE="$STATE_DIR/tailed-message-ids.txt"
  if [ -s "$FIXLOCK/ids" ] && [ -f "$TAILED_FILE" ]; then
    grep -vxF -f "$FIXLOCK/ids" "$TAILED_FILE" > "$TAILED_FILE.tmp"; mv "$TAILED_FILE.tmp" "$TAILED_FILE"
  fi
  LOGLINE="$STOPLINE — events re-queued; dispatch waits"
  case "$STOPLINE" in
    *"[TAIL_NO_PAID_LANE]"*)
      # Every paid plan is out: no email (her ruling). Wren's note (west-peek-os partner-session.mjs) keeps only the
      # first 300 characters of a report.log line, so it carries each lane's stop name; the full text is in codex-wait.
      LANES_OUT="$(printf '%s' "${STOPLINE#*take the tail: }" | tr '|' '\n' | sed -E 's/^ *([^ ]+): *([A-Z0-9_]*).*/\1 \2/' | paste -sd, -)"
      LOGLINE="NAMED STOP [TAIL_NO_PAID_LANE] events re-queued; out: $LANES_OUT"
      REPORT_FILE="" ;;
  esac
  echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) $LOGLINE" >> "$REPORT_LOG"
  if [ "$FIRST_WAIT" -eq 1 ] && [ -n "$REPORT_FILE" ]; then
    WAIT_STOP="$(printf '%s' "$STOPLINE" | sed -E 's/^NAMED STOP \[([A-Z_]*)\].*/\1/')"
    { echo "${SUBJECT:-partner email}"; echo
      echo "WAITING: the tail could not run: $STOPLINE."
      echo "Nothing was changed. The email stays queued, is tried again every hour, and you hear from me next with the real report."
      echo; echo "FRICTION_FIXED: 0"; } > "$REPORT_FILE"
  else
    REPORT_FILE=""   # no email for this wait, or told once already
  fi
else
  rm -f "$CODEX_WAIT"
  # 27 Nov 2026: a run stopped by a cap or a kill (124 TIME_CAP, 137/143 killed) without its report used
  # to leave the email marked tailed, so nobody ever looked at it. It goes back on the queue ONCE
  # (retried-message-ids.txt); a second stop is reported as before and not retried again.
  if { [ "$RC" -eq 124 ] || [ "$RC" -eq 137 ] || [ "$RC" -eq 143 ]; } && [ -s "$FIXLOCK/ids" ] \
     && { [ ! -s "${REPORT_FILE:-/dev/null}" ] || grep -q 'INCOMPLETE' "$REPORT_FILE"; }; then
    TAILED_FILE="$STATE_DIR/tailed-message-ids.txt"; RETRIED="$STATE_DIR/retried-message-ids.txt"; touch "$RETRIED"
    NEW_IDS="$(grep -vxF -f "$RETRIED" "$FIXLOCK/ids" || true)"
    if [ -n "$NEW_IDS" ] && [ -f "$TAILED_FILE" ]; then
      printf '%s\n' "$NEW_IDS" > "$FIXLOCK/retry-ids"
      grep -vxF -f "$FIXLOCK/retry-ids" "$TAILED_FILE" > "$TAILED_FILE.tmp"; mv "$TAILED_FILE.tmp" "$TAILED_FILE"
      cat "$FIXLOCK/retry-ids" >> "$RETRIED"
      echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) rc=$RC without a report — $(wc -l < "$FIXLOCK/retry-ids" | tr -d ' ') email(s) re-queued for one retry" >> "$REPORT_LOG"
    fi
  fi
fi

if [ -n "$REPORT_FILE" ]; then
  sleep 2   # let a watchdog kill finish writing its INCOMPLETE body
  KIND=note   # a report that asks nothing of anyone; anything else clears this and is emailed
  if [ ! -s "$REPORT_FILE" ]; then
    KIND=""; NO_REPORT=1
    {
      echo "${SUBJECT:-partner email}"
      echo
      echo "The tail agent exited (rc=$RC) without writing its report. Its last fix-log entry, if any:"
      echo
      awk '/^## /{n++} {if (n==c) print} /^## /{c=n}' "$FIXLOG" 2>/dev/null | tail -n 12
      echo
      echo "Tail log: $TAIL_LOG"
      echo "FRICTION_FIXED: 0"
    } > "$REPORT_FILE"
  fi
  if [ -n "$ENGINEERING_REPORT" ]; then
    printf '\n%s\n' "$ENGINEERING_REPORT" >> "$REPORT_FILE"
  fi
  N="$(grep -oE '^FRICTION_FIXED: *[0-9]+' "$REPORT_FILE" | tail -1 | grep -oE '[0-9]+' || true)"
  SUBJ="Partner tail: ${SUBJECT:-partner email} — ${N:-0} fixed"
  [ -z "${WAIT_STOP:-}" ] || SUBJ="Partner tail: ${SUBJECT:-partner email} — waiting: $WAIT_STOP"
  # Her words 26 Dec 2026: "i do not want all these emails". What was fixed and a wait for a login stay on the Mac.
  # A report that could put something in front of her (a STUCK line, a tail that failed, nothing fixed with repairs
  # open) is read by a model, which alone says whether it is hers (scooter-watch-decide.mjs, her rule stuck-alarm).
  # Developer work goes to Wren (her words: "when wren finds issues w/the repos and tech she should just fix them");
  # the red email goes only for what nobody but her can act on, or when nothing else can take it.
  FINDING_LINE="$(grep -m1 -E '^STUCK: ' "$REPORT_FILE" | cut -c8- | tr -s '[:space:]' ' ')"
  FAILED="$HANDOFF_REFUSED"
  # A tail that died part-way left half a report; its last words are not its verdict, so the judge reads it as failed.
  [ -n "$FAILED" ] || [ "${RC:-0}" -eq 0 ] || FAILED="the tail stopped early (rc=$RC)"
  [ -z "${NO_REPORT:-}" ] || FAILED="the tail wrote no report"
  grep -q "INCOMPLETE" "$REPORT_FILE" && { SUBJ="Partner tail: ${SUBJECT:-partner email} — INCOMPLETE (killed at the 2h cap)"; FAILED="the tail was cut off at its 2h cap"; }
  OPEN=""; [ "${N:-0}" = "0" ] && [ -s "${TAIL_LOG%.log}.engineering.json" ] && OPEN=1
  STUCK_SENT=""
  if [ -z "${WAIT_STOP:-}" ] && [ -n "$FINDING_LINE$FAILED$OPEN" ]; then
    DECIDED="$(node "$(dirname "$0")/scooter-watch-decide.mjs" "$REPORT_FILE" --state "$STATE_DIR" --ai-run "$AI_RUN" --subject "${SUBJECT:-partner email}" --failed "$FAILED" 2>>"$REPORT_LOG")"
    VERDICT="$(printf '%s\n' "$DECIDED" | sed -n 1p)"
    STUCK_LINE="$(printf '%s\n' "$DECIDED" | sed -n 2p)"
    WHY="$(printf '%s\n' "$DECIDED" | sed -n 3p)"
    ACT="$(printf '%s\n' "$DECIDED" | sed -n 4p)"
    case "$VERDICT" in
      send|wren|wren-emailed|quiet) ;;
      *) VERDICT=send; STUCK_LINE="$(printf '%s' "${FINDING_LINE:-${SUBJECT:-partner email}: $FAILED}" | cut -c1-140)"; WHY="the decision script failed" ;;
    esac
    # "stuck decision" is only for a report a model really judged: with no judge every report is emailed, and a count
    # of these lines must not read that as the decision working.
    DECIDED_BY="stuck decision"
    case "$WHY" in "no model "*|"the decision script failed") DECIDED_BY="stuck fallback" ;; esac
    echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) $DECIDED_BY: $VERDICT — $WHY" >> "$REPORT_LOG"
    KIND=note # only a "send" verdict leaves the Mac, even for a run that wrote no report
    case "$VERDICT" in wren|wren-emailed)
      if HANDED="$(cd "$REPO" && node scripts/vault/vault.mjs run -- node "$HOME/bin/scooter-watch-finding.mjs" "$REPORT_FILE" "${FINDING_LINE:-$STUCK_LINE}" 2>&1)"; then
        echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) handed to Wren: $(printf '%s' "$HANDED" | grep -m1 '^to Wren:')" >> "$REPORT_LOG"
        if [ "$DECIDED_BY" = "stuck decision" ] && [ "$VERDICT" = wren ]; then
          echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) judged developer work accepted by Wren" >> "$REPORT_LOG"
        fi
      else
        echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) Wren's door did not take it: $(printf '%s' "$HANDED" | tr '\n' ' ' | cut -c1-200)" >> "$REPORT_LOG"
        [ "$VERDICT" = wren-emailed ] || VERDICT=send
      fi ;;
    esac
    if [ "$VERDICT" = send ]; then
      SUBJ="🔴 STUCK — NEEDS YOU: Partner tail: $STUCK_LINE"; KIND=""; STUCK_SENT=1
      if [ -n "$ACT" ]; then
        { printf 'Only you can do this: %s\n\n' "$ACT"; cat "$REPORT_FILE"; } > "$REPORT_FILE.act" && mv "$REPORT_FILE.act" "$REPORT_FILE"
      fi
    fi
  fi
  if OUT="$(cd "$REPO" && SCOOTER_WATCH_KIND="$KIND" node scripts/vault/vault.mjs run -- node "$HOME/bin/scooter-watch-report.mjs" "$REPORT_FILE" "$SUBJ" 2>&1)"; then
    echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) $OUT" >> "$REPORT_LOG"
    [ -z "$STUCK_SENT" ] || node "$(dirname "$0")/scooter-watch-decide.mjs" "$REPORT_FILE" --state "$STATE_DIR" --record "$STUCK_LINE" 2>>"$REPORT_LOG"
  else
    echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) FAILED to send $REPORT_FILE: $OUT" >> "$REPORT_LOG"
    /usr/bin/osascript -e "display notification \"Report email failed — see $REPORT_LOG\" with title \"Partner tail\" subtitle \"needs a look\" sound name \"Basso\"" >/dev/null 2>&1
  fi
fi

rm -rf "$FIXLOCK"
rm -f "$PROMPT_FILE"

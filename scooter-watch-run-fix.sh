#!/bin/bash
# Runs the partner-tail agent for one event, emails her the report, then releases the fix lock.
# Launched detached (nohup, disowned) by scooter-watch.sh so a long tail never blocks a tick.
#
# 14 Dec 2026, her words: "scooter watch agent should only be using the westpeek login since its for westpeek os and it
# can always use free models just mask names". The agent is Claude on the West Peek plan token (from West Peek's own
# vault), no other account and no paid credit. Any named stop (69, 75, 76, 78) WAITS: the events are un-tailed so a
# later tick retries them, $STATE_DIR/codex-wait pauses dispatch for an hour at a time, and she gets ONE email for the
# wait, with the partner's asks as a free model read them, names masked (scooter-watch-free-read.mjs).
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
TAIL_SECS="${SCOOTER_WATCH_FIX_CAP:-7200}"; TAIL_SECS=$(( TAIL_SECS > 600 ? TAIL_SECS - 300 : TAIL_SECS ))
WP_TOKEN="$(cd "$REPO" 2>/dev/null && node scripts/vault/vault.mjs run -- node -e 'process.stdout.write(process.env.WP_CLAUDE_CODE_OAUTH_TOKEN||"")' 2>/dev/null)"
if [ -z "$WP_TOKEN" ]; then
  echo "NAMED STOP [WP_SEAT_TOKEN_MISSING] West Peek's vault gave no Claude plan token; no other account is used" > "$TAIL_LOG"
  RC=75
else
CLAUDE_CODE_OAUTH_TOKEN="$WP_TOKEN" CLAUDE_CODE_DISABLE_BACKGROUND_TASKS=1 AI_RUN_MAX_SECS="$TAIL_SECS" AI_RUN_MAX_RUNS="${SCOOTER_WATCH_MAX_RUNS:-4}" AI_RUN_NO_CREDIT="${SCOOTER_WATCH_NO_CREDIT:-1}" AI_RUN_PLAN_FALLBACK=1 AI_RUN_ADD_DIRS="$STATE_DIR" AI_RUN_CALLER="scooter-watch-run-fix.sh" \
  "$AI_RUN" --role brain --cwd "$REPO" --network --out "$TAIL_LOG" -- "$(cat "$PROMPT_FILE")" \
  < /dev/null > /dev/null 2>&1 &
echo $! > "$FIXLOCK/claude_pid"
wait $! ; RC=$?
fi
unset WP_TOKEN
echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) agent exited rc=$RC log=$TAIL_LOG" >> "$REPORT_LOG"

ENGINEERING_FILE="${TAIL_LOG%.log}.engineering.json"
ENGINEERING_REPORT=""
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
  echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) $STOPLINE — events re-queued; dispatch waits" >> "$REPORT_LOG"
  if [ "$FIRST_WAIT" -eq 1 ] && [ -n "$REPORT_FILE" ]; then
    { echo "${SUBJECT:-partner email}"; echo
      echo "WAITING: the West Peek Claude login could not take this one: $STOPLINE."
      echo "Nothing was changed. The email stays queued, is tried again every hour, and you hear from me next with the real report."
      echo; echo "What was asked, as a free model read it with names masked:"
      (cd "$REPO" 2>/dev/null && node scripts/vault/vault.mjs run -- node "$HOME/bin/scooter-watch-free-read.mjs" "$PROMPT_FILE" 2>/dev/null) || echo "(not read)"
      echo; echo "FRICTION_FIXED: 0"; } > "$REPORT_FILE"
  else
    REPORT_FILE=""   # told once already; the real report follows when the login is back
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
  if [ ! -s "$REPORT_FILE" ]; then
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
  grep -q "^WAITING: " "$REPORT_FILE" && SUBJ="Partner tail: ${SUBJECT:-partner email} — waiting for the West Peek login"
  grep -q "INCOMPLETE" "$REPORT_FILE" && SUBJ="Partner tail: ${SUBJECT:-partner email} — INCOMPLETE (killed at the 2h cap)"
  # Her ruling 24 Dec 2026: a tail that cannot fix something must read red from the subject. The tail's own STUCK line
  # (a model's judgement) wins; a run that fixed nothing and left code repairs open is stuck too (fallback).
  STUCK_LINE="$(grep -m1 -E '^STUCK: ' "$REPORT_FILE" | cut -c8- | tr -s '[:space:]' ' ' | cut -c1-140)"
  if [ -z "$STUCK_LINE" ] && [ "${N:-0}" = "0" ] && [ -s "${TAIL_LOG%.log}.engineering.json" ]; then
    STUCK_LINE="${SUBJECT:-partner email}: $(python3 -c 'import json,sys;print(len(json.load(open(sys.argv[1]))))' "${TAIL_LOG%.log}.engineering.json" 2>/dev/null || echo some) code repair(s) not live, nothing fixed"
  fi
  [ -n "$STUCK_LINE" ] && SUBJ="🔴 STUCK — NEEDS YOU: Partner tail: $STUCK_LINE"
  if OUT="$(cd "$REPO" && node scripts/vault/vault.mjs run -- node "$HOME/bin/scooter-watch-report.mjs" "$REPORT_FILE" "$SUBJ" 2>&1)"; then
    echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) $OUT" >> "$REPORT_LOG"
  else
    echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) FAILED to send $REPORT_FILE: $OUT" >> "$REPORT_LOG"
    /usr/bin/osascript -e "display notification \"Report email failed — see $REPORT_LOG\" with title \"Partner tail\" subtitle \"needs a look\" sound name \"Basso\"" >/dev/null 2>&1
  fi
fi

rm -rf "$FIXLOCK"
rm -f "$PROMPT_FILE"

#!/bin/bash
#
# Partner tail (scooter-watch) — her 90-day tail on partner mail into the West Peek OS.
# Rewritten 6 Oct 2026 to her words that day: "when scooter cc me at her westpeek.ventures mailbox (OWNER_ADDR) it
# should be watched all the time now until i decide to stop it (like 90 days) and it should launch
# a tail agent that tails the work and fixes any friction and records it and sends me a report".
#
# WINDOW: through 15 Jan 2027 23:59 CST (2027-01-16T06:00:00Z). At expiry: FINAL_REPORT.md,
# emailed, then both launchd jobs (this one and com.seq.scooter-watch-digest) boot themselves out.
# Runs every 15 minutes (launchd StartInterval 900; 27 Sep 2026, was 4-hourly).
#
# TRIGGER (the only one since 6 Oct 2026): a row in west-peek-os D1 `inbound_message` (os@joinwestpeek.com,
# Cloudflare email routing into the Worker) whose from_address is Scooter's mailbox (PARTNER_ADDR) —
# cc'd to her or not. Her own os@ mail is not tailed, and her mailbox is not read (MAILBOX_SOURCE
# is off; 6 Oct 2026: "just make the tail for any email from scooter to the os@joinwestpeek"). Every such email dispatches ONE tail agent (queued if one is already in flight,
# picked up on the next free tick — the pre-6-Oct script marked queued mail seen and never
# returned to it).
#
# SOURCE 2 (read-only, no agent): her West Peek mailbox via the impersonation reader
# (scooter-watch-mail.mjs, metadata only, under the west-peek-os vault runner). A message from
# Scooter whose recipients do NOT include os@joinwestpeek.com is logged with source
# `direct-to-sequoia` and listed in the Monday digest as "went around Porter" — no work exists,
# nothing is tailed. This source's window starts at the first tick of this script (state/
# mailbox_since), not 24 Sep, so the first digest does not re-list three weeks of old threads.
#
# TAIL AGENT: one bounded, headless agent per event (her words 6 Nov 2026: "A partner tail is a Claude Job"), started by
# scooter-watch-run-fix.sh with AI_RUN_TAIL=1. Lane order (25 Dec 2026): West Peek's Claude, her Claude, Antigravity,
# Codex; never a free model. If the run cannot start, the events go back on the queue and dispatch retries hourly (a
# 2 h watchdog cap in scooter-watch-watchdog.sh). Scope = every work_card the email opened or
# steered, whichever employee owns it (Porter, Percy, Walker, ...). A genuine partner-decision
# wait is correct; friction (erroring, retrying without progress, re-asking for something already
# given, a "Blocked" email for an infrastructure wait, a repo the OS refused) is diagnosed here.
# Engineering work goes to the repair runner as code-only evidence. The tail owns the card and
# ends by writing state/report-<stamp>.txt.
#
# REPORTS: one email per event when the agent finishes (or is killed), plus a Monday 08:00 CT
# digest (scooter-watch-digest.sh, its own launchd job) — both from os@westpeek.ventures to
# her westpeek.ventures mailbox (OWNER_ADDR) through Resend via scooter-watch-report.mjs, which runs only under
# the vault runner (the key is injected by name, never on a command line, never logged).
#
# BANNERS: one on dispatch, one when mail queues, a heartbeat at most every 4 h otherwise.
set -uo pipefail

HOME_DIR="$HOME"
LOG_DIR="$HOME_DIR/Library/Logs/scooter-watch"
STATE_DIR="$LOG_DIR/state"
REPO="$HOME_DIR/GitHub/west-peek-os"
mkdir -p "$STATE_DIR"

RUN_LOG="$LOG_DIR/$(date -u +%Y%m%dT%H%M%SZ).log"
ln -sf "$RUN_LOG" "$LOG_DIR/latest.log" 2>/dev/null || true
# The daily check reads these lines from this run's own output (partner events owed a tail, and how many
# got one). They go to the script's own stdout on fd 3: tee runs behind the script and could still be
# writing after it has exited, when the record has already been read.
exec 3>&1
account() { printf '%s\n' "$@" >&3; }
exec > >(tee -a "$RUN_LOG") 2>&1

LOCK="$LOG_DIR/.lock"
# A run killed mid-check (9 Oct 2026: a lock left 8 Oct 07:44 silenced every tick for 25 h) must
# never wedge the tail: the lock records its pid, and a lock whose pid is gone is broken and logged.
if ! mkdir "$LOCK" 2>/dev/null; then
  HOLDER="$(cat "$LOCK/pid" 2>/dev/null)"
  if [ -n "$HOLDER" ] && kill -0 "$HOLDER" 2>/dev/null; then
    echo "[lock] a check is already running (pid $HOLDER); exiting"
    account "NOTHING OWED because another check is already running"
    exit 0
  fi
  echo "[lock] STALE lock (pid ${HOLDER:-none} not running) — breaking it and continuing"
  rm -rf "$LOCK"
  mkdir "$LOCK" || { echo "[lock] could not take the lock after breaking it"; exit 1; }
fi
echo $$ > "$LOCK/pid"
# A run that stops before it has counted (a missing address file, a failed inbox query) says unknown.
SAID=""
trap 'rm -rf "$LOCK" 2>/dev/null; [ -n "$SAID" ] || account "OWED unknown partner events handed to a tail"' EXIT

START_FILE="$STATE_DIR/started_at"
MAILBOX_SINCE_FILE="$STATE_DIR/mailbox_since"
SEEN_FILE="$STATE_DIR/seen-message-ids.txt"      # logged to mail-log (either source)
TAILED_FILE="$STATE_DIR/tailed-message-ids.txt"  # handed to a tail agent (os@ rows only)
MAILLOG="$STATE_DIR/mail-log.tsv"                # date \t from \t subject \t source \t message_id \t work_card_id
FIXLOG="$STATE_DIR/fix-log.md"
touch "$SEEN_FILE" "$MAILLOG" "$FIXLOG"

# Addresses live outside git (no owner emails in a public repo).
ADDR_FILE="$HOME/.config/seq-bin/addresses.env"
if [ ! -r "$ADDR_FILE" ]; then echo "[watch] STOP: $ADDR_FILE missing (OWNER_ADDR, PARTNER_ADDR)"; exit 1; fi
# shellcheck disable=SC1090
. "$ADDR_FILE"
PARTNER_A="$PARTNER_ADDR"
PARTNER_B="$OWNER_ADDR"
# 22 Oct 2026, her word ("it should be tailed"): her own mail to os@ is tailed too, from this moment only
# (no backfill of earlier mail), so jobs she sends — e.g. The Learning Club — get the same tail as Scooter's.
PARTNER_B_SINCE="2026-10-22T16:16:59"
# 22 Oct 2026, her word ("why am i getting stuck emails… the tail should have fixed the friction"): every
# STUCK email the OS sends a partner is tailed too, so a card the sweep opened (not an os@ email) gets the
# same root-cause-and-fix. From this moment only; the two STUCK notices of 17:28/17:44Z have their own fix.
STUCK_SINCE="2026-10-22T19:55:00"
MAILBOX_SOURCE="off"   # 6 Oct 2026: Scooter → os@ is the only trigger; her own os@ mail and her mailbox are not tailed. Set "on" to restore the direct-to-sequoia log.
OS_MAILBOX="os@joinwestpeek.com"

if [ ! -s "$START_FILE" ]; then
  date -u +%Y-%m-%dT%H:%M:%SZ > "$START_FILE"
  echo "[watch] first tick — window starts now"
fi
if [ ! -s "$MAILBOX_SINCE_FILE" ]; then
  date -u +%Y-%m-%dT%H:%M:%SZ > "$MAILBOX_SINCE_FILE"
  echo "[watch] mailbox source (direct-to-sequoia) starts now"
fi
# Migration from the pre-6-Oct script: everything already seen had its tail; never re-dispatch it.
if [ ! -f "$TAILED_FILE" ]; then
  cp "$SEEN_FILE" "$TAILED_FILE"
  echo "[watch] tailed-ids file created from $(wc -l < "$SEEN_FILE" | tr -d ' ') already-seen id(s)"
fi
STARTED_AT="$(cat "$START_FILE")"
MAILBOX_SINCE="$(cat "$MAILBOX_SINCE_FILE")"
NOW_EPOCH="$(date -u +%s)"
# Keep the partner tail running through 15 Jan 2027 Central (owner ruling 18 Dec 2026).
EXPIRES_EPOCH="$(date -u -j -f "%Y-%m-%dT%H:%M:%SZ" "2027-01-16T06:00:00Z" +%s 2>/dev/null || date -u -d "2027-01-16T06:00:00Z" +%s)"

banner() {
  local title="$1" subtitle="$2" sound="${3:-}"
  local snd=""
  [ -n "$sound" ] && snd="sound name \"$sound\""
  /usr/bin/osascript -e "display notification \"$(printf '%s' "$subtitle" | sed 's/\"/\\\"/g')\" with title \"$(printf '%s' "$title" | sed 's/\"/\\\"/g')\" subtitle \"Partner tail\" $snd" \
    >/dev/null 2>&1 || echo "[notify] banner failed (no GUI session?)"
}

# send_report <file> <subject> — Resend from os@westpeek.ventures, key injected by the vault runner.
send_report() {
  local file="$1" subject="$2" out
  if out="$(cd "$REPO" && node scripts/vault/vault.mjs run -- node "$HOME_DIR/bin/scooter-watch-report.mjs" "$file" "$subject" 2>&1)"; then
    echo "[report] $out"
  else
    echo "[report] FAILED: $out"
    banner "Partner tail — report email failed" "See $RUN_LOG" "Basso"
    return 1
  fi
}

finalize() {
  echo "[finalize] window (through 15 Jan 2027) ended at $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  {
    echo "Partner tail — final report"
    echo
    echo "Window: $STARTED_AT -> $(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo
    echo "## Partner emails into the OS (tailed)"
    awk -F'\t' '($4=="" || $4=="os@") {print "- "$1" — "$2" — "$3}' "$MAILLOG"
    echo
    echo "## Went around Porter (sent to Sequoia only, no work opened)"
    awk -F'\t' '$4=="direct-to-sequoia" {print "- "$1" — "$3}' "$MAILLOG"
    echo
    echo "## Work tailed and fixes made"
    if [ -s "$FIXLOG" ]; then cat "$FIXLOG"; else echo "- no fixes were needed"; fi
  } > "$LOG_DIR/FINAL_REPORT.md"
  echo "[finalize] wrote $LOG_DIR/FINAL_REPORT.md"
  send_report "$LOG_DIR/FINAL_REPORT.md" "Partner tail: final report — window ended 15 Jan 2027"
  banner "Partner tail complete" "Window ended 15 Jan 2027 — report emailed; $LOG_DIR/FINAL_REPORT.md" "Glass"
  launchctl bootout "gui/$(id -u)" "$HOME_DIR/Library/LaunchAgents/com.seq.scooter-watch-digest.plist" 2>/dev/null
  launchctl bootout "gui/$(id -u)" "$HOME_DIR/Library/LaunchAgents/com.seq.scooter-watch.plist" 2>/dev/null
  account "NOTHING OWED because the 90-day tail window has ended"; SAID=1
  exit 0
}

if [ "$NOW_EPOCH" -ge "$EXPIRES_EPOCH" ]; then
  finalize
fi

# ---------------------------------------------------------------------------------------------
# SOURCE 1 — OS inbound table (os@joinwestpeek.com), from Scooter. The primary trigger.
# ---------------------------------------------------------------------------------------------
# One retry (9 Oct 2026: 2 of 66 ticks failed on a transient D1 "success: false"; a failed tick only
# delays mail by 15 min, but a retry 20 s later costs nothing and keeps the log honest).
# Follow-through (22 Oct 2026, her word: "the tail is supposed to see every job through to completion"):
# every card a tailed email opened, and every card handed off from those, is followed to DONE. One left
# open and untouched 24h+ (not a partner's own decision) is re-tailed; and ANY card firm-wide that fails
# twice or blocks as "tried and could not finish" is tailed, whoever or whatever opened it.
# 13 Nov 2026: the D1 calls run under the vault runner (its CLOUDFLARE_API_TOKEN). They used this Mac's
# wrangler login, which expired 9 Nov 18:10 CT: 332 ticks failed in a row and a partner email of 13 Nov
# went untailed, with only a log line to show for it. A failed check is now counted, and an hour of
# them emails her (scooter-watch-fail.sh).
# shellcheck source=scooter-watch-fail.sh
. "$(dirname "$0")/scooter-watch-fail.sh"
CHECK_FAILS="$STATE_DIR/check-failures"
check_alert() { # <count> — the email an hour (then every 24 h) of failed checks sends her
  local f="$STATE_DIR/check-failed-report.txt" hours=$(( $1 / 4 ))
  {
    echo "The partner tail has been down for about $hours hour(s): it cannot check for new email."
    echo
    echo "What still works: an email Scooter or you send to os@ reaches Porter and the work starts."
    echo "What is missing: nobody is watching that work for friction, and no tail report comes to you."
    echo
    echo "To fix it: open Claude and say \"fix the partner tail\"."
    echo
    echo "For the repair (you can ignore this line): $(tr -s '[:space:]' ' ' < "$STATE_DIR/last-os-raw.json" 2>/dev/null | cut -c1-240)"
    echo "Log: $RUN_LOG"
  } > "$f"
  send_report "$f" "Partner tail is down ($hours hour(s)): say \"fix the partner tail\" to Claude"
}
TAILED_CARDS="$(awk -F'\t' '$6 ~ /^wc_/ {print $6}' "$MAILLOG" 2>/dev/null | tr ',' '\n' | sed '/^$/d' | sort -u | sed "s/.*/'&'/" | paste -sd, -)"
[ -z "$TAILED_CARDS" ] && TAILED_CARDS="''"
os_query() {
  (cd "$REPO" && node scripts/vault/vault.mjs run -- npx wrangler d1 execute west-peek-os-db --remote --env production --json \
    --command "SELECT message_id AS id, received_at AS date, from_address AS \"from\", to_address AS \"to\", subject, work_card_id FROM inbound_message WHERE ((from_address LIKE '%$PARTNER_A%' AND received_at > '$STARTED_AT') OR (from_address LIKE '%$PARTNER_B%' AND received_at > '$PARTNER_B_SINCE')) AND COALESCE((SELECT held_reason FROM work_card WHERE id = inbound_message.work_card_id),'') NOT LIKE 'A developer is doing this by hand%' UNION ALL SELECT 'stuck:' || n.id AS id, n.sent_at AS date, 'OS STUCK notice to ' || n.sent_to AS \"from\", n.sent_to AS \"to\", 'STUCK: ' || COALESCE(c.title, n.work_card_id) AS subject, n.work_card_id FROM work_card_notice n LEFT JOIN work_card c ON c.id = n.work_card_id WHERE n.kind = 'STUCK' AND n.sent_at > '$STUCK_SINCE' AND (n.sent_to LIKE '%$PARTNER_A%' OR n.sent_to LIKE '%$PARTNER_B%') UNION ALL SELECT 'friction:' || id || ':' || work_attempts || ':' || state AS id, COALESCE(blocked_at, work_last_failure_at) AS date, 'OS follow-through (friction)' AS \"from\", '' AS \"to\", 'FRICTION: ' || title AS subject, id AS work_card_id FROM work_card WHERE state NOT IN ('DONE','CANCELLED') AND COALESCE(held_reason,'') NOT LIKE 'A developer is doing this by hand%' AND ((work_attempts >= 2 AND work_last_failure_at > '$STUCK_SINCE' AND NOT (state = 'BLOCKED' AND COALESCE(block_reason,'') <> 'tried_and_could_not_finish')) OR (state = 'BLOCKED' AND block_reason = 'tried_and_could_not_finish' AND blocked_at > '$STUCK_SINCE')) UNION ALL SELECT 'stall:' || c.id || ':' || substr(c.updated_at,1,13) AS id, c.updated_at AS date, 'OS follow-through (stalled)' AS \"from\", '' AS \"to\", 'STALLED 24h+: ' || c.title AS subject, c.id AS work_card_id FROM work_card c WHERE c.id IN (WITH RECURSIVE fam(id) AS (SELECT id FROM work_card WHERE id IN ($TAILED_CARDS) UNION SELECT k.id FROM work_card k JOIN fam ON k.assigned_from_card_id = fam.id) SELECT id FROM fam) AND c.state NOT IN ('DONE','CANCELLED') AND COALESCE(c.held_reason,'') NOT LIKE 'A developer is doing this by hand%' AND c.updated_at < strftime('%Y-%m-%dT%H:%M:%fZ','now','-24 hours') AND NOT EXISTS (SELECT 1 FROM subscription_seat_run r WHERE r.work_card_id = c.id AND r.updated_at > strftime('%Y-%m-%dT%H:%M:%fZ','now','-24 hours')) AND NOT (COALESCE(c.waiting_for,'') <> '' AND COALESCE(c.waiting_until,'') > strftime('%Y-%m-%dT%H:%M:%fZ','now') AND c.waiting_until < strftime('%Y-%m-%dT%H:%M:%fZ','now','+8 days') AND c.updated_at > strftime('%Y-%m-%dT%H:%M:%fZ','now','-8 days')) AND NOT (c.state = 'BLOCKED' AND COALESCE(c.block_reason,'') <> 'tried_and_could_not_finish') ORDER BY date" 2>>"$RUN_LOG")
}
OS_JSON="$(os_query)"
if ! printf '%s' "$OS_JSON" | python3 -c 'import sys,json; d=json.load(sys.stdin); sys.exit(0 if isinstance(d,list) and d and d[0].get("success",True) else 1)' 2>/dev/null; then
  echo "[watch] OS inbound query failed once (transient D1); retrying in 20 s"
  sleep 20
  OS_JSON="$(os_query)"
fi
if [ -z "$OS_JSON" ]; then
  echo "[watch] OS inbound check (west-peek-os D1) produced no output — treating as a failed check, not zero mail"
  banner "Partner tail — check failed" "OS inbound query returned nothing; see $RUN_LOG" "Basso"
  check_failed "$CHECK_FAILS" check_alert
  exit 1
fi
echo "$OS_JSON" > "$STATE_DIR/last-os-raw.json"
OS_ROWS="$(python3 - "$OS_JSON" <<'PY'
import sys, json
d1 = json.loads(sys.argv[1])
if not (isinstance(d1, list) and d1 and d1[0].get("success", True)):
    sys.exit("OS inbound query did not report success")
for r in d1[0].get("results", []):
    print("\t".join(str(r.get(k) or "").replace("\t", " ").replace("\n", " ") for k in ("id", "date", "from", "subject", "work_card_id")))
PY
)" || { echo "[watch] OS inbound query did not report success"; check_failed "$CHECK_FAILS" check_alert; exit 1; }
check_ok "$CHECK_FAILS"
OS_TOTAL="$(printf '%s' "$OS_ROWS" | grep -c . || true)"
echo "[watch] source 1: OS inbound table ($OS_MAILBOX), from Scooter — $OS_TOTAL row(s) since the window started"

# shellcheck source=scooter-watch-named.sh
. "$(dirname "$0")/scooter-watch-named.sh"
NEW_OS=0
while IFS=$'\t' read -r id date from subject card; do
  [ -z "$id" ] && continue
  if ! grep -qxF "$id" "$SEEN_FILE"; then
    # 30 Oct 2026, her word ("tail should skip routine approved/skip replies"): her reply to a Wynn
    # brand-reply approval email (Ref TLR-xxxxxx) is not tailed when every reply it covers ended SENT or
    # SKIPPED. A FAILED send, or a change note (row back to DRAFTED/NOTIFIED), is still tailed.
    # 6 Nov 2026, her words ("cancel the tail that started on my own replies"): her REPLY to an email the OS
    # sent her (a Wynn/OS notice carrying a ref like TLP-/TLR-/TLC-xxxxxx: approve, changes, skip) is never
    # tailed. Jobs she sends to os@ herself (no ref, not a reply) are still tailed (22 Oct ruling).
    # 7 Nov 2026, her words ("put a tail on this pinecone job so u tail it goin forward"): a job she
    # names is tailed end to end, her own replies included. Its refs (every code the thread has carried)
    # are listed one per line in $STATE_DIR/tail-refs.txt; a subject carrying one skips both
    # exclusions below. The file lives in state, not the repo: it names brands.
    named="$(named_ref "$subject" "$STATE_DIR/tail-refs.txt")"
    if [ -n "$named" ]; then
      echo "[watch] named job ($named) — tailed, her reply included: $subject"
    elif printf '%s' "$from" | grep -qi "$PARTNER_B" && printf '%s' "$subject" | grep -qiE '^(re|fwd?):' \
       && printf '%s' "$subject" | grep -qE '\b[A-Z]{3}-[A-Z0-9]{6}\b'; then
      echo "$id" >> "$SEEN_FILE"
      echo "[watch] her own reply to an OS email — not tailed: $subject"
      continue
    fi
    ref="$(printf '%s' "$subject" | grep -oE 'TLR-[A-Z0-9]{6}' | head -1)"
    if [ -z "$named" ] && [ -n "$ref" ] && printf '%s' "$from" | grep -qi "$PARTNER_B"; then
      left="$(cd "$REPO" && node scripts/vault/vault.mjs run -- npx wrangler d1 execute west-peek-os-db --remote --env production --json \
        --command "SELECT COUNT(*) AS n FROM tlc_brand_reply WHERE notice_ref = '$ref' AND state NOT IN ('SENT','SKIPPED')" 2>>"$RUN_LOG" \
        | python3 -c 'import json,sys; print(json.load(sys.stdin)[0]["results"][0]["n"])' 2>/dev/null)"
      if [ "$left" = "0" ]; then
        echo "$id" >> "$SEEN_FILE"
        echo "[watch] routine approval reply skipped ($ref: all sent/skipped): $subject"
        continue
      fi
    fi
    echo "$id" >> "$SEEN_FILE"
    printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$date" "$from" "$subject" "os@" "$id" "$card" >> "$MAILLOG"
    NEW_OS=$((NEW_OS+1))
    echo "[watch] new OS mail from $from: $subject (card: ${card:-none yet})"
  fi
done <<< "$OS_ROWS"

# ---------------------------------------------------------------------------------------------
# SOURCE 2 — her West Peek mailbox, mail from Scooter (read-only, metadata). Anything without
# os@ among its recipients "went around Porter": logged for the digest, never tailed. A failure
# here is logged and counted, never fatal — source 1 is the trigger and still ran.
# ---------------------------------------------------------------------------------------------
NEW_DIRECT=0
MB_FAIL="$STATE_DIR/mailbox-failures"
WEEK_AGO="$(date -u -v-7d +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d '7 days ago' +%Y-%m-%dT%H:%M:%SZ)"
MB_SINCE="$MAILBOX_SINCE"; [ "$WEEK_AGO" \> "$MB_SINCE" ] && MB_SINCE="$WEEK_AGO"
if [ "$MAILBOX_SOURCE" != "on" ]; then
  : # 6 Oct 2026, her words: "just make the tail for any email from scooter to the os@joinwestpeek" — the mailbox source is off; only Scooter → os@ trips a tail.
elif MB_JSON="$(cd "$REPO" && node scripts/vault/vault.mjs run -- node "$HOME_DIR/bin/scooter-watch-mail.mjs" "$MB_SINCE" "$SEEN_FILE" 2>>"$RUN_LOG")" && [ -n "$MB_JSON" ]; then
  echo "$MB_JSON" > "$STATE_DIR/last-mail-raw.json"
  rm -f "$MB_FAIL"
  MB_ROWS="$(printf '%s' "$MB_JSON" | python3 -c '
import sys, json
for m in json.load(sys.stdin):
    rec = (m["to"] + " " + m["cc"]).lower()
    print("\t".join(x.replace("\t", " ").replace("\n", " ") for x in (m["id"], m["gmail_id"], m["date"], m["from"], m["subject"], "cc-os" if "os@joinwestpeek.com" in rec else "direct")))
')"
  MB_TOTAL="$(printf '%s' "$MB_ROWS" | grep -c . || true)"
  echo "[watch] source 2: her mailbox ($PARTNER_B), mail from Scooter since $MB_SINCE — $MB_TOTAL unseen row(s)"
  while IFS=$'\t' read -r id gmid date from subject kind; do
    [ -z "$id" ] && continue
    echo "gm:$gmid" >> "$SEEN_FILE"
    if [ "$kind" = "cc-os" ]; then
      echo "[watch] mailbox: os@ is on \"$subject\" — source 1 owns it"
      continue
    fi
    if ! grep -qxF "$id" "$SEEN_FILE"; then
      echo "$id" >> "$SEEN_FILE"
      printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$date" "$from" "$subject" "direct-to-sequoia" "$id" "" >> "$MAILLOG"
      NEW_DIRECT=$((NEW_DIRECT+1))
      echo "[watch] went around Porter (no os@): $subject"
    fi
  done <<< "$MB_ROWS"
else
  N=$(( $(cat "$MB_FAIL" 2>/dev/null || echo 0) + 1 )); echo "$N" > "$MB_FAIL"
  echo "[watch] source 2: her mailbox read FAILED ($N consecutive) — see $RUN_LOG; source 1 still ran"
  [ $((N % 16)) -eq 1 ] && banner "Partner tail — mailbox read failing" "$N consecutive failures; see $RUN_LOG" "Basso"
fi

# ---------------------------------------------------------------------------------------------
# DISPATCH — every os@ row not yet handed to a tail agent. One agent at a time; the rest wait.
# ---------------------------------------------------------------------------------------------
PENDING="$(printf '%s\n' "$OS_ROWS" | awk -F'\t' -v tailed="$TAILED_FILE" 'BEGIN{while((getline l < tailed)>0) t[l]=1} $1!="" && !($1 in t)')"
PENDING_COUNT="$(printf '%s' "$PENDING" | grep -c . || true)"

FIXLOCK="$STATE_DIR/.fix-lock"
CODEX_WAIT="$STATE_DIR/codex-wait"   # written by scooter-watch-run-fix.sh when the tail stopped with work waiting
FIX_CAP_SECONDS=7200   # 2h hard kill (watchdog) — a single event's diagnosis+fix; detached from this tick.

# 28 Nov 2026: a lock whose wrapper died with no exit is never removed silently; its emails go back on the queue
# (once) and are picked up on the next tick. Before this, the dispatch branch below did `rm -rf "$FIXLOCK"` and lost them.
"$HOME_DIR/bin/scooter-watch-dead-lock.sh" "$FIXLOCK" "$STATE_DIR"

if [ "$PENDING_COUNT" -gt 0 ] && [ -d "$FIXLOCK" ] && kill -0 "$(cat "$FIXLOCK/pid" 2>/dev/null)" 2>/dev/null; then
  RUNNING_SINCE="$(cat "$FIXLOCK/started_at" 2>/dev/null)"
  echo "[watch] $PENDING_COUNT email(s) waiting for a tail, but an agent is in flight (since $RUNNING_SINCE) — they stay queued for the next free tick"
  account "OWED $PENDING_COUNT partner events handed to a tail" "OUTPUT 0 partner events handed to a tail" \
    "WAITING until $(date -u -v+2H +%FT%TZ 2>/dev/null || date -u -d '+2 hours' +%FT%TZ) for the tail agent in flight to finish"; SAID=1
  [ "$NEW_OS" -gt 0 ] && banner "Partner emailed the OS ($NEW_OS new)" "A tail agent is already working a prior email — this one queues" "Ping"
elif [ "$PENDING_COUNT" -gt 0 ] && [ -f "$CODEX_WAIT" ] && [ $(( $(date +%s) - $(stat -f %m "$CODEX_WAIT" 2>/dev/null || stat -c %Y "$CODEX_WAIT") )) -lt 3600 ]; then
  echo "[watch] $PENDING_COUNT email(s) queued, the tail is stopped: $(cat "$CODEX_WAIT"). Retried hourly."
  account "OWED $PENDING_COUNT partner events handed to a tail" "OUTPUT 0 partner events handed to a tail" \
    "WAITING until $(date -u -v+1H +%FT%TZ 2>/dev/null || date -u -d '+1 hour' +%FT%TZ) for the hourly retry of the stopped tail"; SAID=1
elif [ "$PENDING_COUNT" -gt 0 ]; then
  rm -rf "$FIXLOCK"
  AI_RUN="${SCOOTER_WATCH_AI_RUN_BIN:-$HOME_DIR/bin/ai-run}"
  STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
  TAIL_LOG="$STATE_DIR/tail-$STAMP.log"
  PROMPT_FILE="$STATE_DIR/tail-$STAMP.prompt.txt"
  REPORT_FILE="$STATE_DIR/report-$STAMP.txt"
  EVENT_LINES="$(printf '%s\n' "$PENDING" | awk -F'\t' '{printf "  - %s | from %s | message_id %s | work_card_id %s | subject: %s\n", $2, $3, $1, ($5==""?"(none recorded)":$5), $4}')"
  SUBJECT_LINE="$(printf '%s\n' "$PENDING" | awk -F'\t' '{print $4}' | paste -sd ';' - | sed 's/;/; /g')"
  SENDER_LINE="$(printf '%s\n' "$PENDING" | awk -F'\t' '{print $3}' | sort -u | paste -sd ',' - | sed 's/,/, /g')"
  echo "[watch] dispatching a tail for $PENDING_COUNT email(s) from $SENDER_LINE: $SUBJECT_LINE"
  ENGINEERING_FILE="${TAIL_LOG%.log}.engineering.json"

  if ! ISSUE_ROWS="$(gh issue list --repo seq23/west-peek-os --label partner-tail --state open --limit 1000 --json number,title 2>/dev/null)" \
    || ! ISSUE_INDEX="$(printf '%s' "$ISSUE_ROWS" | python3 -B "$(dirname "$0")/job-evidence.py" tail-issues 2>/dev/null)"; then
    echo "[watch] NAMED STOP [TAIL_ISSUES_UNREAD] the open-issue index was unavailable; the agent will read it"
    ISSUE_INDEX="Index unavailable. Run gh issue list --repo seq23/west-peek-os --label partner-tail --state open --json number,title,body before you diagnose."
  fi

  cat > "$PROMPT_FILE" <<PROMPT
You are the partner tail for the West Peek OS. A partner ($SENDER_LINE) just emailed the OS
mailbox ($OS_MAILBOX). $PENDING_COUNT event(s). Rows whose "from" starts with "OS " are follow-through events, not emails:
that card failed, blocked as tried-and-could-not-finish, or stalled 24h+. Own the partner follow-through.
Resolve operational problems you can verify now. Hand code repairs to the repair runner:
$EVENT_LINES

Repo: $REPO (production D1: west-peek-os-db, env production). Query it read-only with
  cd $REPO && npm run vault:run -- npx wrangler d1 execute west-peek-os-db --remote --env production --json --command "..."
Worker logs if useful: a bounded 'npx wrangler tail --env production' from the same directory.

SCOPE — every work_card this mail opened or steered, whichever employee owns it (Porter, Percy,
Walker, Wren, ...):
  1. inbound_message.work_card_id for each message_id above (the door's own link);
  2. email_thread rows whose subject/token matches a reply, and the object_id card they point at;
  3. work_card rows created or updated within 10 minutes of each received_at whose title, body,
     requested_by_email, secondary_partner_email or cc_emails mention the partner;
  4. any card those cards handed off to (assigned_from_card_id, work_card_hand_off).
Read the current notes, instructions, handoffs, notices and outbound thread for the cards in scope.
If a card or deployment is still running, record the current result in your report and finish.
The recurring tail will see subsequent card events. Do not poll jobs, GitHub checks or deployments.

CORRECT (leave alone): a card BLOCKED on block_who = a partner waiting for HIS/HER decision,
answer or approval; preview-before-landing (preview_first, approval gates); a plan waiting on
the partner's word to land. That is the OS working as designed.

FRICTION (fix at the root):
  - an agent erroring, or retrying without progress (work_attempts climbing, state unchanged,
    work_last_failure set);
  - the OS asking the partner for something the email already gave (a file, an answer, a link);
  - a "Blocked" email sent for an infrastructure wait (a sleeping Mac, a queue, a rate limit, a
    deploy) rather than a partner decision;
  - a repo or site the OS refused or could not map, when the partner named it plainly;
  - a reply that opened a stray new card instead of steering the open one;
  - anything AGENTS.md Rule 0 calls "runs but inert" on the path this work took;
  - A DROPPED ASK (ruling 13 Nov 2026; 14 Nov: Walker's November note left out Scooter's past-client check).
    For EVERY partner email and reply in scope (inbound_message, work_steer.body, the raw .eml in R2 under
    inbound-email/<day>/ — his own words, never the interpretation), list each separate thing he asked for.
    Then read what was actually delivered (the outbound email after his message: the card description after
    the last deliverable.emailed_to_partner, or the provider's copy) and mark each ask DONE in it, or NAMED in
    it as not done with a reason. An ask that is neither is a silent drop: reopen the card so the same
    employee builds it and emails it, and fix why it was dropped. Report "ASKS: <accounted>/<asked>".
KNOWN-BAD INPUT: STOP THE BUILD FIRST, PREVIEW SECOND (her rule, 9 Oct 2026). If you find that a
run in flight is working from input you KNOW is wrong or incomplete (a partner's answer cut
short, a brief missing items he wrote, the wrong repo, a stale file), do not let it finish and
email a preview you will have to correct: the partner must never get a known-wrong preview
followed by a corrected one (9 Oct 2026: a change list cut at 1,000 chars produced a preview at
18:38 CT and a corrected one at 18:56 CT). Order of work: (1) STOP the live run — set the
CLAIMED subscription_seat_run to status 'ABANDONED' with a resolution that names the bad input
(the Mac's claimer stops the job at its next progress ping, logged as "no longer ours"); (2) fix
the input on the card (block_answer, rebuilt_for, the brief) from the stored inbound message;
(3) hand any code defect to the repair runner as below; (4) queue ONE rebuild after the root cause is resolved.
Exactly one preview email reaches
the partner for that reply. Record the stopped run id in the fix-log entry.

TAKEN OVER MEANS STOP (her rule, 15 Nov 2026: "always take it over"). When Sequoia talks to a session about a
card, that session takes it over with developer-takeover.mjs, and the card's held_reason then starts
"A developer is doing this by hand". Re-read it before EVERY build you queue, card you change,
engineering handoff you write or email you send:
  node scripts/vault/vault.mjs run -- npx wrangler d1 execute west-peek-os-db --remote --env production --json --command "SELECT held_reason FROM work_card WHERE id = '<card>'"
If it reads that way, stop right there for that card. Report what you saw and leave the card and its work
with the developer.

KNOWN FRICTION FIRST: open issues labelled partner-tail are friction already found and not yet fixed
(a tail killed at its cap, or a session that saw it). The runner read the open issue index:
$ISSUE_INDEX
Open each issue that may apply with gh issue view <number> --repo seq23/west-peek-os. Read its body before deciding.
Use existing issues to avoid duplicate diagnosis. After independently confirming an older issue's deployed fix,
close it with gh issue close <n> and the public PR link.

ENGINEERING HANDOFF: inspect the public source read-only to name the component. Do not edit the repo,
open a worktree, push, open a PR, build, merge or deploy from the partner session. For a confirmed
code defect, write $ENGINEERING_FILE as a JSON array, one object per distinct defect:
  [{"component":"src/path/to/file.ts","observed":"code behavior seen with synthetic input",
    "expected":"expected code behavior","proof":"a local test scenario using synthetic input"}]
Use only code facts reproducible without partner messages, production data or credentials.
Include no names, addresses, message or work-card IDs, subjects, URLs, raw logs or copied partner text.
Keep each field to one short line. If a defect cannot be described this way, report why it needs
private review and leave the file unwritten for that defect. The wrapper validates and queues the
handoff. A queued repair is still open. Keep the original card and existing approval flow in place.

RECORD, for every event (fixed or not):
  a. APPEND one dated entry to $FIXLOG (never overwrite earlier entries), under 150 words:
     ## $(date -u +%Y-%m-%dT%H:%M:%SZ) — <card id(s) or "no card found">
     - **Partner's email:** <sender> — <subject>
     - **What the OS did:** <which employee took it, what state it reached>
     - **Friction:** <what, or "none — correctly waiting on the partner" / "none — done">
     - **Fix:** <PR link and what changed, or "none needed"> — CONFIRMED or SUSPECTED
     - **Issue:** <west-peek-os issue URL per friction fixed, or "none">
  b. For engineering, record the handoff in the private fix log. Use a public issue link only if
     one already exists. Do not publish partner details.
  c. FINISH by writing a plain-text report of at most 25 lines to $REPORT_FILE — it is emailed to
     Sequoia as-is. First line: the partner's subject(s). Then: what was asked, what the OS did
     (employee, card ids, final state), friction resolved and repairs still open,
     and one line "FRICTION_FIXED: <n>" counting only verified fixes. No markdown tables.
     When anything is still stopping the partner's work and you could not fix it yourself this run (a card
     still BLOCKED or failing, a repair not live, an email he never got), the report's SECOND line is
     "STUCK: <what is stopped, for whom, and the one thing that unsticks it>" in plain words. Judge it by
     meaning: a genuine wait on the partner's own decision is not STUCK; anything else that leaves his ask
     undone is.
     When there is a STUCK line, the THIRD line is "STUCK_KIND: repair" or "STUCK_KIND: owner", judged by meaning.
     repair: everything still stopped is a fault in West Peek OS or its repos that an engineer can fix without her;
     the report then goes to Wren to fix instead of to her inbox. owner: anything that touches security, a site or app
     that is down, money, a sign-in, password or code, legal, an investor or brokerage matter, or something only she
     or a partner can do or decide, and whenever you are not sure. Write "STUCK_KIND: owner" too, with or without a
     STUCK line, when anything in the report needs her.
PROMPT

  mkdir -p "$FIXLOCK"
  date -u +%Y-%m-%dT%H:%M:%SZ > "$FIXLOCK/started_at"
  printf '%s\n' "$PENDING" | awk -F'\t' '{print $1}' >> "$TAILED_FILE"
  printf '%s\n' "$PENDING" | awk -F'\t' '{print $1}' > "$FIXLOCK/ids"   # un-tailed again if the run cannot start

  SCOOTER_WATCH_FIX_CAP="$FIX_CAP_SECONDS" nohup "$HOME_DIR/bin/scooter-watch-run-fix.sh" "$PROMPT_FILE" "$TAIL_LOG" "$FIXLOCK" "$AI_RUN" "$REPORT_FILE" "$SUBJECT_LINE" \
    </dev/null >/dev/null 2>&1 3>&- &
  AGENT_PID=$!
  echo "$AGENT_PID" > "$FIXLOCK/pid"
  disown "$AGENT_PID" 2>/dev/null

  nohup "$HOME_DIR/bin/scooter-watch-watchdog.sh" "$AGENT_PID" "$FIX_CAP_SECONDS" "$FIXLOCK" "$FIXLOG" "$TAIL_LOG" "$REPORT_FILE" "$SUBJECT_LINE" \
    </dev/null >/dev/null 2>&1 3>&- &
  disown "$!" 2>/dev/null

  echo "[watch] tail agent dispatched detached (pid $AGENT_PID); log: $TAIL_LOG"
  account "OWED $PENDING_COUNT partner events handed to a tail" "OUTPUT $PENDING_COUNT partner events handed to a tail"; SAID=1
  banner "Partner emailed the OS ($PENDING_COUNT)" "Tail agent dispatched (up to 2h) — report by email when done" "Ping"
else
  echo "[watch] nothing new to tail this tick (Scooter → os@ only)"
  account "NOTHING OWED because no new partner email reached the OS"; SAID=1
  HB="$STATE_DIR/last-heartbeat"
  if [ ! -s "$HB" ] || [ $(( NOW_EPOCH - $(cat "$HB") )) -ge 14400 ]; then
    echo "$NOW_EPOCH" > "$HB"
    banner "Partner tail check" "No new partner email into the OS in the last 4 hours" ""
  fi
fi
exit 0

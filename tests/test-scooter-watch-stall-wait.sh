#!/usr/bin/env bash
# A card parked on a dated, named wait (both AI plans out of usage until a known reset) is not raised as
# "STALLED 24h+": a tail cannot shorten a plan reset and only burns a run (2 Dec 2026, wc_e1d13d5c waited
# for the 4 Dec reset and still drew a tail). A wait with no reason, one already past, or one dated more
# than 8 days out still raises it, and so does a card whose wait keeps rolling forward (the seat-wait
# re-parks a few minutes ahead without touching updated_at) once it has not moved for 8 days, so a wrong
# or endlessly renewed waiting_until never hides a stuck card.
# A card whose build run on the Mac moved in the last 24h is not stalled either (4 Dec 2026, wc_76e6d7ff: the plan
# reset passed, the rebuild was queued and claimed, and work_card.updated_at still said 1 Dec, so a tail was raised
# on a build in progress). A run that last moved more than 24h ago does not hide the card.
# Runs the watcher's own stall query against a tiny SQLite copy of the table.
set -u
here="$(dirname "$0")"; fail=0
db="$(mktemp)"; trap 'rm -f "$db"' EXIT
sql="$(grep -o "SELECT 'stall:'.* ORDER BY date" "$here/../scooter-watch.sh" | head -1 | sed -e 's/ ORDER BY date$//' -e "s/\\\\\"/\"/g" -e "s/\$TAILED_CARDS/'wc_root'/g")"
[ -n "$sql" ] || { echo "FAIL: stall query not found in scooter-watch.sh"; exit 1; }
sqlite3 "$db" "CREATE TABLE work_card (id TEXT, title TEXT, state TEXT, held_reason TEXT, updated_at TEXT, block_reason TEXT, assigned_from_card_id TEXT, waiting_for TEXT, waiting_until TEXT);
CREATE TABLE subscription_seat_run (id TEXT, work_card_id TEXT, status TEXT, updated_at TEXT);
INSERT INTO subscription_seat_run VALUES
 ('ccr_live','wc_building','CLAIMED',strftime('%Y-%m-%dT%H:%M:%fZ','now','-10 minutes')),
 ('ccr_old','wc_oldrun','REPORTED',strftime('%Y-%m-%dT%H:%M:%fZ','now','-3 days'));
INSERT INTO work_card VALUES
 ('wc_building','building now','IN_PROGRESS',NULL,'2026-01-01T00:00:00.000Z',NULL,'wc_root',NULL,NULL),
 ('wc_oldrun','old run','IN_PROGRESS',NULL,'2026-01-01T00:00:00.000Z',NULL,'wc_root',NULL,NULL),
 ('wc_root','root','IN_PROGRESS',NULL,'2026-01-01T00:00:00.000Z',NULL,NULL,NULL,NULL),
 ('wc_planwait','plan wait','IN_PROGRESS',NULL,strftime('%Y-%m-%dT%H:%M:%fZ','now','-2 days'),NULL,'wc_root','Both AI plans are out of usage',strftime('%Y-%m-%dT%H:%M:%fZ','now','+2 days')),
 ('wc_pastwait','past wait','IN_PROGRESS',NULL,'2026-01-01T00:00:00.000Z',NULL,'wc_root','Both AI plans are out of usage',strftime('%Y-%m-%dT%H:%M:%fZ','now','-1 hours')),
 ('wc_farwait','far wait','IN_PROGRESS',NULL,'2026-01-01T00:00:00.000Z',NULL,'wc_root','something',strftime('%Y-%m-%dT%H:%M:%fZ','now','+30 days')),
 ('wc_rolling','rolling wait','IN_PROGRESS',NULL,strftime('%Y-%m-%dT%H:%M:%fZ','now','-10 days'),NULL,'wc_root','Waiting for the subscription seat',strftime('%Y-%m-%dT%H:%M:%fZ','now','+5 minutes')),
 ('wc_noreason','no reason','IN_PROGRESS',NULL,'2026-01-01T00:00:00.000Z',NULL,'wc_root',NULL,strftime('%Y-%m-%dT%H:%M:%fZ','now','+2 days'));"
ids="$(sqlite3 "$db" "$sql" | cut -d'|' -f6 | sort | paste -sd, -)"
[ "$ids" = "wc_farwait,wc_noreason,wc_oldrun,wc_pastwait,wc_rolling,wc_root" ] || { echo "FAIL: expected wc_farwait,wc_noreason,wc_oldrun,wc_pastwait,wc_rolling,wc_root raised, got '$ids'"; fail=1; }
[ $fail = 0 ] && echo "test-scooter-watch-stall-wait: OK (dated named wait and a build moving in the last 24h skipped; past, far, rolling and unexplained waits still raised)"; exit $fail

#!/usr/bin/env bash
# status: every row comes from a live source, and a source it cannot read is UNREAD with exit 3, never a clean list.
set -u; cd "$(dirname "$0")/.." || exit 1; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; fail=0
ok(){ echo "ok   $1"; }; bad(){ echo "FAIL $1"; fail=1; }
mkdir -p "$T/agents" "$T/logs" "$T/tasks" "$T/bin"
# two jobs: one ran and printed an OUTPUT line, one paused; a third plist with no log
for j in alpha beta gamma delta; do printf '{"Label":"com.seq.%s","StandardOutPath":"%s/logs/%s.log"}' "$j" "$T" "$j" > "$T/agents/com.seq.$j.plist"; done
printf 'start\nOUTPUT sent 3 replies\ntrailing noise\n' > "$T/logs/alpha.log"; touch -t 202612041000 "$T/logs/alpha.log"
printf 'old line\n' > "$T/logs/beta.log"; touch -t 202612011200 "$T/logs/beta.log"
# delta: an older run's NAMED STOP, then the latest run skipped (paused): the skip is the result shown
printf '[04:59:18] NAMED STOP [PROMO_NOT_SCHEDULED] old run\nOUTPUT 0 files published\n2026-12-04 15:45:25 SKIPPED [PAUSED] com.seq.delta: paused until retired\n2026-12-04 15:50:00 OUTSIDE_WINDOW woken\n' > "$T/logs/delta.log"
cat > "$T/bin/launchctl" <<'S'
#!/bin/bash
[ -n "${FAIL_LC:-}" ] && exit 1
case "$1" in list) printf 'PID\tStatus\tLabel\n-\t0\tcom.seq.alpha\n-\t1\tcom.seq.gamma\n';;
print-disabled) printf 'disabled services = {\n\t"com.seq.beta" => disabled\n}\n';; esac
S
printf '#!/bin/bash\ncat "$5"\n' > "$T/bin/plutil"
printf '#!/bin/bash\n[ -n "${FAIL_GH:-}" ] && exit 1\necho %s\n' "'[{\"repository\":{\"nameWithOwner\":\"seq23/x\"},\"number\":7,\"title\":\"Fix it\",\"updatedAt\":\"2026-12-04T09:00:00Z\",\"isDraft\":false}]'" > "$T/bin/gh"
chmod +x "$T/bin/"*
printf 'STATUS: building o/r#1 abc 2026-12-04\n' > "$T/tasks/live.md"; touch -t 202612041100 "$T/tasks/live.md"
printf 'STATUS: PASS o/r#2 abc 2026-12-03\n' > "$T/tasks/done.md"
printf 'STATUS: FAIL o/r#4 abc 2026-12-03 outcome NOT WORKING\n' > "$T/tasks/failed.md"
printf 'STATUS: LANDED-UNCHECKED o/r#5 abc 2026-12-03\n' > "$T/tasks/unchecked.md"
printf 'STATUS: LANDED o/r#6 abc 2026-12-02 — live, checked by curl\n' > "$T/tasks/landed.md"
printf 'STATUS: DONE o/r#8 abc 2026-12-02 — outcome checked live\n' > "$T/tasks/proven.md"
printf 'STATUS: PASS-PENDING o/r#9 abc 2026-12-02\n' > "$T/tasks/passish.md"
printf 'STATUS: building o/r#3 abc 2026-11-01\n' > "$T/tasks/old.md"; touch -t 202611010000 "$T/tasks/old.md"
printf '{"ok":true,"data":{"duties":[{"id":"duty_a","executor":"local_job","suspended":0,"last_run_at":%s,"last_outcome":"failed","last_failure_reason":"no rows"},{"id":"duty_b","suspended":1,"last_run_at":null,"runs_recorded":0}]}}' "$(node -e 'console.log(Date.parse("2026-12-04T15:00:00Z"))')" > "$T/duties.json"
S(){ STATUS_NOW=2026-12-04T18:00:00Z STATUS_AGENTS_DIR="$T/agents" STATUS_LAUNCHCTL="$T/bin/launchctl" STATUS_PLUTIL="$T/bin/plutil" STATUS_GH="$T/bin/gh" STATUS_TASKS_DIR="$T/tasks" STATUS_DUTIES_JSON="$T/duties.json" node status "$@" > "$T/out" 2>&1; echo $?; }
rc=$(S); O="$(cat "$T/out")"
[ "$rc" = 0 ] && ok "every source read: exit 0" || bad "exit $rc"
grep -q 'com.seq.alpha .*loaded, last exit 0.*OUTPUT sent 3 replies' <<<"$O" && ok "a job's last output is its OUTPUT line, from its own log" || bad "alpha row: $(grep alpha <<<"$O")"
grep -q 'com.seq.beta .*paused (disabled).*3d *old line' <<<"$O" && ok "a paused job says paused, with its real idle time" || bad "beta row: $(grep beta <<<"$O")"
grep -q 'com.seq.gamma .*last exit 1.*no log.*(no log file)' <<<"$O" && ok "a job with no log says so, never a made-up time" || bad "gamma row: $(grep gamma <<<"$O")"
grep -q 'duty_a .*failed: no rows' <<<"$O" && grep -q 'duty_b .*suspended.*never/unknown.*no runs recorded' <<<"$O" && ok "duties: last outcome and failure reason; never-run is said" || bad "duties"
grep -q 'live .*building o/r#1' <<<"$O" && ! grep -q '^  done ' <<<"$O" && ! grep -q '^  old ' <<<"$O" && ok "in flight: unfinished sheets only, finished and 7+ day-old ones left out" || bad "tasks"
grep -q 'com.seq.delta .*SKIPPED \[PAUSED\]' <<<"$O" && ok "a skipped latest run is the result shown, never an older run's line" || bad "delta row: $(grep delta <<<"$O")"
grep -q '^  failed .*FAIL o/r#4' <<<"$O" && grep -q '^  unchecked .*LANDED-UNCHECKED' <<<"$O" && grep -q '^  landed .*LANDED o/r#6' <<<"$O" && grep -q '^  passish ' <<<"$O" && ! grep -q '^  proven ' <<<"$O" && ok "in flight: FAIL and every LANDED form shown (landed, not proven); DONE finished; PASS-PENDING is not PASS" || bad "stalled sheets: $(grep -E 'failed|unchecked|proven' <<<"$O")"
grep -q 'seq23/x#7 .*9h .*Fix it' <<<"$O" && ok "open PRs with idle time" || bad "prs"
rc=$(FAIL_LC=1 S); grep -q '^UNREAD jobs' "$T/out" && [ "$rc" = 3 ] && ok "launchctl down: UNREAD jobs, exit 3" || bad "launchctl outage rc=$rc"
rc=$(FAIL_GH=1 S prs); grep -q '^UNREAD prs' "$T/out" && [ "$rc" = 3 ] && ok "gh down: UNREAD prs, exit 3" || bad "gh outage rc=$rc"
echo 'not json' > "$T/bad.json"
rc=$(STATUS_NOW=2026-12-04T18:00:00Z STATUS_DUTIES_JSON="$T/bad.json" node status duties > "$T/out" 2>&1; echo $?); grep -q '^UNREAD duties' "$T/out" && [ "$rc" = 3 ] && ok "Boss OS answer with no duties: UNREAD, exit 3" || bad "duties outage rc=$rc"
rc=$(S nope); [ "$rc" = 64 ] && ok "an unknown section is a usage error" || bad "usage rc=$rc"
exit $fail

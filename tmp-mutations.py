#!/usr/bin/env python3
# Undo each counting line in turn and run its test: every one must go red. Never merged.
import pathlib
import subprocess
import sys


def t(name):
    return ["bash", f"tests/{name}.sh"]


E = "partner events handed to a tail"
NIGHT, WB, WBD, PL, SW = (t("test-night-shift"), t("test-whats-broken"), t("test-whats-broken-day"), t("test-post-land-check"), t("test-scooter-watch-owed"))
MWT, PNP = t("test-mac-window"), t("test-pnp-listings")

LINUX = [
    ("night shift: OWED line gone", "night-shift", 'print("OWED 1 morning reports")', "pass", NIGHT),
    ("night shift: unsent report counts 1", "night-shift", "(0 if unsent else 1)", "1", NIGHT),
    ("whats-broken: unreadable PRs counted as checked", "whats-broken", "local did=$(($1 - $2))", "local did=$1", WBD),
    ("whats-broken: day pass says nothing", "whats-broken", '  owed_prs "$OPEN" "$UNK"\n  echo "OUTPUT whats-broken day', '  echo "OUTPUT whats-broken day', WBD),
    ("whats-broken: night scan says nothing", "whats-broken", '    owed_prs "$OPEN" "$UNK"\n', "", WB),
    ("whats-broken: night drops the scan's lines", "whats-broken", "grep -E '^(OWED |OUTPUT [0-9]|NOTHING OWED )' <<<\"$out\" || echo \"OWED unknown open pull requests checked\"", "true", WB),
    ("whats-broken: unreadable list says no OWED", "whats-broken", '    echo "OWED unknown open pull requests checked"\n', "", WBD),
    ("whats-broken: day window says nothing", "whats-broken", 'echo "NOTHING OWED because it is outside the day window"; ', "", WBD),
    ("whats-broken: night window says nothing", "whats-broken", 'echo "NOTHING OWED because it is outside the night window"; ', "", WB),
    ("whats-broken: NOT READ list says nothing", "whats-broken", 'echo "OWED 1 What\'s broken lists written"; echo "OUTPUT 0 What\'s broken lists written"', "true", WB),
    ("whats-broken: written list says nothing", "whats-broken", 'echo "OWED 1 What\'s broken lists written"; echo "OUTPUT $(', 'echo "$(', WB),
    ("whats-broken: unwritten HANDOFF counts 1", "whats-broken", '"$hrc" -eq 0 ] && echo 1 || echo 0', '"$hrc" -eq 0 ] && echo 1 || echo 1', WB),
    ("post-land: no report at exit", "post-land-check", "provenance_census; owed_report; for d", "provenance_census; for d", PL),
    ("post-land: nothing due not tallied", "post-land-check", 'in $DUE_FILE"; TALLIED=1; exit', 'in $DUE_FILE"; exit', PL),
    ("post-land: a finished pass not tallied", "post-land-check", "unproved=$((unproved + ounproved)); TALLIED=1", "unproved=$((unproved + ounproved))", PL),
    ("post-land: unjudged counted as judged", "post-land-check", "local did=$((ran - unproved))", "local did=$ran", PL),
    ("post-land: unreadable list says no OWED", "post-land-check", 'provenance_census; echo "OWED unknown due checks judged"; say', "provenance_census; say", PL),
    ("tail: already running says nothing", "scooter-watch.sh", 'account "NOTHING OWED because another check is already running"', ":", SW),
    ("tail: a stop before counting says nothing", "scooter-watch.sh", '[ -n "$SAID" ] || account "OWED unknown', '[ -n "$SAID" ] || : "OWED unknown', SW),
    ("tail: ended window says nothing", "scooter-watch.sh", 'account "NOTHING OWED because the 90-day tail window has ended"; SAID=1', "SAID=1", SW),
    ("tail: agent in flight says nothing", "scooter-watch.sh", f'account "OWED $PENDING_COUNT {E}" "OUTPUT 0 {E}" \\\n    "WAITING until $(date -u -v+2H', f': "OWED $PENDING_COUNT {E}" "OUTPUT 0 {E}" \\\n    "WAITING until $(date -u -v+2H', SW),
    ("tail: stopped tail says nothing", "scooter-watch.sh", f'account "OWED $PENDING_COUNT {E}" "OUTPUT 0 {E}" \\\n    "WAITING until $(date -u -v+1H', f': "OWED $PENDING_COUNT {E}" "OUTPUT 0 {E}" \\\n    "WAITING until $(date -u -v+1H', SW),
    ("tail: a handover says nothing", "scooter-watch.sh", f'account "OWED $PENDING_COUNT {E}" "OUTPUT $PENDING_COUNT {E}"; SAID=1', "SAID=1", SW),
    ("tail: no new email says nothing", "scooter-watch.sh", 'account "NOTHING OWED because no new partner email reached the OS"; SAID=1', "SAID=1", SW),
]

MAC = [
    ("record: nothing is sent", "mac-window", "record_run(a[1], (a[3], int(a[4])), int(a[2]))", "pass", MWT),
    ("record: a hand run records", "mac-window", 'if os.environ.get("MAC_WINDOW_LAUNCHD_JOB") == a[1] and not', "if not", MWT),
    ("record: the wrapper does not pass the name on", "mac-window", 'os.environ["MAC_WINDOW_LAUNCHD_JOB"] = a[2]', "pass", MWT),
    ("record: the old service name check comes back", "mac-window", 'os.environ.get("MAC_WINDOW_LAUNCHD_JOB") == a[1]', 'os.environ.get("XPC_SERVICE_NAME") == a[1]', MWT),
    ("record: any run names itself launchd's", "mac-window", 'if os.environ.get("XPC_SERVICE_NAME") == a[2]:', "if True:", MWT),
    ("record: records twice inside a recorded run", "mac-window", ' == a[1] and not os.environ.get("MAC_WINDOW_RECORDING"):', " == a[1]:", MWT),
    ("listings: no record asked for", "pnp-listings.sh", '  ~/bin/mac-window record com.seq.boss-fb-renew "$rc" "$LOG" "$from" >> "$LOG" 2>&1\n', "", PNP),
    ("listings: idle day says nothing", "pnp-listings.sh", 'owed="NOTHING OWED because no weekly renewal, site change, retry or season turn is due"; ', "", PNP),
    ("listings: a confirmed run not counted", "pnp-listings.sh", '  owed="OWED 1 Marketplace listing checks"; produced="OUTPUT 1 Marketplace listing checks confirmed"\n', "", PNP),
    ("listings: a shortfall counted as done", "pnp-listings.sh", '\nowed="OWED 1 Marketplace listing checks"; produced="OUTPUT 0', '\nowed="OWED 1 Marketplace listing checks"; produced="OUTPUT 1', PNP),
    ("listings: the stop line left out of the record", "pnp-listings.sh", 'from=$(( $(wc -c < "$LOG" 2>/dev/null || echo 0) ))   # the stop line', ": # the stop line", PNP),
]

MUTATIONS = MAC if sys.argv[1:] == ["mac"] else LINUX


def run(cmd):
    return subprocess.run(cmd, capture_output=True, text=True, timeout=900)


def fails(r):
    return [line.strip() for line in (r.stdout + r.stderr).splitlines() if line.strip().startswith(("FAIL", "not ok", "BAD", "✗", "no:", "NO "))]


bad = 0
for cmd in sorted({tuple(m[4]) for m in MUTATIONS}):
    r = run(list(cmd))
    print(f"BASELINE {cmd[-1]} exit {r.returncode}", flush=True)
    if r.returncode != 0:
        print(r.stdout[-3000:], r.stderr[-2000:])
        bad += 1
for name, file, old, new, cmd in MUTATIONS:
    p = pathlib.Path(file)
    text = p.read_text()
    if text.count(old) != 1:
        print(f"NOT APPLIED {name}: {text.count(old)} matches")
        bad += 1
        continue
    p.write_text(text.replace(old, new))
    r = run(cmd)
    p.write_text(text)
    first = fails(r)[0] if fails(r) else (r.stdout.strip().splitlines() or [""])[-1]
    print(f"{'RED' if r.returncode else 'GREEN'} {name} | {cmd[-1]} | {first[:160]}", flush=True)
    bad += r.returncode == 0
sys.exit(1 if bad else 0)

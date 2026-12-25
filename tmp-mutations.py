"""Throwaway: undo each counting line in turn and require its test to go red. Never merged."""
import pathlib
import subprocess
import sys

TZ = ["bash", "tests/test-tz-watch.sh"]
RS = ["bash", "tests/test-paused-jobs.sh"]
DB = ["zsh", "tests/test-drive-backup-guards.sh"]
RD = ["bash", "tests/test-restore-drill.sh"]
HK = ["bash", "tests/test-housekeeping.sh"]
DG = ["bash", "tests/test-scooter-watch-digest.sh"]

MUTATIONS = [
    ("tz-watch prints no OUTPUT", "tz-watch.sh", 'echo "OUTPUT $done_n installers', ': "OUTPUT $done_n installers', TZ),
    ("tz-watch drops WAITING", "tz-watch.sh", 'if [ -n "$deferred" ] && [ -z "$failed" ]; then', "if false; then", TZ),
    ("resume-paused quiet day loses its reason", "resume-paused", '"NOTHING OWED because no paused job is due today" ', "", RS),
    ("resume-paused counts tried as done", "resume-paused", 'echo "OUTPUT $ok paused', 'echo "OUTPUT $n paused', RS),
    ("drive-backup claims the backup before doing it", "drive-backup.sh", 'echo "OWED 1 nightly Drive backup"', 'echo "OWED 1 nightly Drive backup"; echo "OUTPUT 1 nightly Drive backup"', DB),
    ("restore-drill prints no OWED", "restore-drill.sh", 'echo "OWED ${#drills[@]}', ': "OWED ${#drills[@]}', RD),
    ("housekeeping counts failed posts as done", "housekeeping.mjs", "OUTPUT ${posts.length - failed.length} Open", "OUTPUT ${posts.length} Open", HK),
    ("digest lines go to its own log", "scooter-watch-digest.sh", "tell() { printf '%s\\n' \"$@\" >&3; }", "tell() { printf '%s\\n' \"$@\"; }", DG),
    ("digest counts a failed send", "scooter-watch-digest.sh", 'tell "OUTPUT 0 weekly partner digests sent"\n  /usr', 'tell "OUTPUT 1 weekly partner digests sent"\n  /usr', DG),
]


def run(cmd):
    return subprocess.run(cmd, capture_output=True, text=True, timeout=900)


bad = 0
for cmd in {tuple(m[4]) for m in MUTATIONS}:
    r = run(list(cmd))
    print(f"BASELINE {cmd[-1]} exit {r.returncode}", flush=True)
    if r.returncode != 0:
        print(r.stdout[-2000:], r.stderr[-2000:])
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
    fails = [line for line in r.stdout.splitlines() if line.startswith("FAIL") or line.startswith("not ok")]
    print(f"{'RED' if r.returncode else 'GREEN'} {name} | {cmd[-1]} | {(fails[0] if fails else '')[:120]}", flush=True)
    bad += r.returncode == 0
sys.exit(1 if bad else 0)

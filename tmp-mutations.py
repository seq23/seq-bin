"""Throwaway: undo each counting line in turn and require its test to go red. Never merged."""
import pathlib
import subprocess
import sys

DS = ["bash", "tests/test-disk-sweep.sh"]
MS = ["bash", "tests/test-mac-snapshot.sh"]
CG = ["bash", "tests/test-chatgpt-searches.sh"]
CS = ["bash", "tests/test-claude-scout.sh"]
TR = ["bash", "tests/test-token-report.sh"]
LA = ["bash", "tests/test-lessons-adopt.sh"]

LINUX = [
    ("disk-sweep full run prints no OUTPUT", "disk-sweep.sh", '[ "$DRY" = 1 ] || echo "OUTPUT 1 disk sweeps run"\necho', ":\necho", DS),
    ("disk-sweep space-fine loses its count lines", "disk-sweep.sh", 'not_owed "free space is at or above ${LOW_GB} GB"', ":", DS),
    ("disk-sweep behind a lock loses its count lines", "disk-sweep.sh", 'not_owed "another sweep is running"', ":", DS),
    ("disk-sweep unreadable df drops unknown", "disk-sweep.sh", '[ "$DRY" = 1 ] || echo "OWED unknown disk sweeps"', ":", DS),
    ("chatgpt counts checked questions as still owed", "chatgpt-searches", 'filter((r) => r.status === "CHECKED" || (r.tries || 0) >= MAX_TRIES).length;', 'filter((r) => (r.tries || 0) >= MAX_TRIES).length;', CG),
    ("chatgpt nothing-due night says nothing owed lines", "chatgpt-searches", 'console.log("OWED 0 questions to check\\n', 'void ("', CG),
    ("claude-scout counts unjudged finds as done", "claude-scout", "OUTPUT ${cands.length - missing.length} finds", "OUTPUT ${cands.length} finds", CS),
    ("claude-scout weekly prints no OWED", "claude-scout", 'console.log(unread.length ? "OWED unknown', 'void (unread.length ? "OWED unknown', CS),
    ("claude-scout owes a number with a source unread", "claude-scout", '"OWED unknown finds to judge"', '"OWED 0 finds to judge"', CS),
    ("claude-scout quarterly prints no OWED", "claude-scout", "console.log(`OWED ${names.length}", "void (`OWED ${names.length}", CS),
    ("token-report nightly prints no OUTPUT", "token-report.mjs", 'console.log("OUTPUT 1 nightly token reports");', "", TR),
    ("lessons-adopt owes every theme, not those to build", "lessons-adopt", 'print(f"OWED {len(go)} adopt-prs"', 'print(f"OWED {len(themes)} adopt-prs"', LA),
    ("lessons-adopt no groups read owes 0", "lessons-adopt", 'if not groups:   # Rule 0: zero examined is a stop, never a green "nothing new"\n            print("OWED unknown adopt-prs")', 'if not groups:   # Rule 0: zero examined is a stop, never a green "nothing new"\n            print("OWED 0 adopt-prs")', LA),
    ("lessons-adopt silent model drops unknown", "lessons-adopt", 'if lane is None:\n            print("OWED unknown adopt-prs")', "if lane is None:\n            pass", LA),
    ("lessons-adopt unreadable ledger drops unknown", "lessons-adopt", 'if ledger is None:\n            print("OWED unknown adopt-prs")', "if ledger is None:\n            pass", LA),
    ("lessons-adopt all used says no reason", "lessons-adopt", "\\nNOTHING OWED because every lesson group is already used by an adopted theme", "", LA),
]

MAC = [
    ("mac-snapshot prints no OUTPUT", "mac-snapshot.sh", 'echo "OUTPUT 1 Mac snapshots"', ":", MS),
    ("mac-snapshot claims the snapshot before making it", "mac-snapshot.sh", 'echo "OWED 1 Mac snapshots"  #', 'printf "OWED 1 Mac snapshots\\nOUTPUT 1 Mac snapshots\\n"  #', MS),
]

MUTATIONS = [m for m in LINUX if m[0] == "chatgpt counts checked questions as still owed"]


def run(cmd):
    return subprocess.run(cmd, capture_output=True, text=True, timeout=900)


def fails(r):
    return [line for line in (r.stdout + r.stderr).splitlines() if line.startswith(("FAIL", "not ok", "BAD", "✗"))]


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

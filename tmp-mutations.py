#!/usr/bin/env python3
# Undo each porch-break guard in turn and run the test: every one must go red. Never merged.
import pathlib
import subprocess
import sys

CMD = ["bash", "tests/test-pnp-listings.sh"]
J = "pnp-listings.sh"
MUTATIONS = [
    ("the field is ignored", J, "local left=$((10#${BASH_REMATCH[6]:-0})) porch=0", "local left=0 porch=0"),
    ("no date check: left counts all year", J, "local left=$((10#${BASH_REMATCH[6]:-0})) porch=0", "local left=$((10#${BASH_REMATCH[6]:-0})) porch=1; today=none"),
    ("no cap: any number may be left", J, "porch=1;; esac", "porch=99;; esac"),
    ("February falls out of the break", J, "|*-02-??) porch=1", ") porch=1"),
    ("renewed plus left may pass offered", J, "[ $((r + left)) -gt \"$e\" ]", "[ \"$r\" -gt \"$e\" ]"),
    ("the instructions lose the field", "pnp-listings-job.md", "renewed <confirmed count>, left for porch break <", "renewed <confirmed count>, porch <"),
]


def run():
    return subprocess.run(CMD, capture_output=True, text=True, timeout=900)


bad = 0
r = run()
print(f"BASELINE exit {r.returncode}", flush=True)
if r.returncode != 0:
    print(r.stdout[-3000:], r.stderr[-2000:])
    bad += 1
for name, file, old, new in MUTATIONS:
    p = pathlib.Path(file)
    text = p.read_text()
    if text.count(old) != 1:
        print(f"NOT APPLIED {name}: {text.count(old)} matches")
        bad += 1
        continue
    p.write_text(text.replace(old, new))
    r = run()
    p.write_text(text)
    lines = [x.strip() for x in (r.stdout + r.stderr).splitlines()]
    fails = [x for x in lines if x.startswith(("FAIL", "not ok", "BAD"))]
    first = fails[0] if fails else (lines or [""])[-1]
    print(f"{'RED' if r.returncode else 'GREEN'} {name} | {len(fails)} failed | {first[:160]}", flush=True)
    bad += r.returncode == 0
sys.exit(1 if bad else 0)

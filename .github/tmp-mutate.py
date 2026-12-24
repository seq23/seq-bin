"""THROWAWAY (never merged): break one check of PR 441 in place; its named test must go red."""
import os, re, subprocess, sys

MUTS = {
    "M1": ("job-steps", "        out.append((sid, \"waits \" + waits if waiting else state))\n", "        pass\n",
           "test-land-after.sh", "phases 5 and 6 open: line 1 reads OPEN naming both"),
    "M2": ("land", "body_warn NOT_BUILT_REASON_MISSING", ": NOT_BUILT_REASON_MISSING",
           "test-land-check.sh", "an item with no reason: WARNED by name"),
    "M3": ("land-after", "add_not_built \"$SLUG\" \"$PR\" \"$nb\"; add_next_steps \"$SLUG\" \"$PR\" \"$nb\"\n",
           "add_not_built \"$SLUG\" \"$PR\" \"$nb\"\n",
           "test-land-after.sh", "a Not built item marked next becomes a todo step"),
    "M4": ("night-shift", "job_steps(\"settle\", path) == \"settled\\n\"", "False",
           "test-night-shift.sh", "marking the last open step done by hand finishes an OPEN sheet at once"),
    "M5": ("post-land-check",
           "line=\"$(\"$HERE/job-steps\" line \"$f\" \"$3\" --tasks \"$TASKS\" 2>>\"$LOG\")\"; rc=$?",
           "line=\"$3\"; rc=0",
           "test-post-land-check.sh", "a live PASS over an open step"),
    "M6": ("job-steps", " or sid == \"land\":", ":",
           "test-land-after.sh", "every step done or dropped"),
    "M7": ("land-after", "\"${2#STATUS: PASS }\"; return 3\n",
           "\"${2#STATUS: PASS }\" >/dev/null; printf '%s\\n' \"$2\"; return 0\n",
           "test-land-after.sh", "job-steps gives no answer: the land still lands"),
    "M8": ("post-land-check", "*) line=\"\"; done=\"\" ;;", "*) line=\"$3\" ;;",
           "test-post-land-check.sh", "job-steps gives no answer: the sheet reads OPEN"),
    "M9": ("job-steps", "r\"^\\W*(nothing( was)?( else)? cut|(nothing|none)( else)?)\\W*$\", re.I)",
           "r\"^\\W*(nothing( was)?( else)? cut\\b.*|(nothing|none)( else)?\\W*)$\", re.I | re.S)",
           "test-land-check.sh", "is read for its meaning, never taken as nothing cut"),
}

name = sys.argv[1]
path, old, new, test, expect = MUTS[name]
text = open(path).read()
if text.count(old) != 1:
    sys.exit("%s BAD MUTATION: found %d times" % (name, text.count(old)))
open(path, "w").write(text.replace(old, new))
env = {k: v for k, v in os.environ.items() if not k.endswith("_UNDER_TEST")}
r = subprocess.run(["bash", "tests/" + test], capture_output=True, text=True, env=env)
out = r.stdout + r.stderr
red = [ln.strip() for ln in out.split("\n") if re.match(r"\s*FAIL\b", ln)]
tail = [ln.strip() for ln in out.split("\n") if re.search(r"\d+ (passed|ok), \d+ failed", ln)]
hit = [ln for ln in red if expect in ln]
print("%s %s tests/%s rc %d %s" % (name, path, test, r.returncode, tail[-1:]))
for ln in red[:6]:
    print("   ", ln[:200])
if r.returncode == 0 or not hit:
    print("\n".join(out.split("\n")[-25:]))
    sys.exit("%s NOT PROVEN: the named test did not go red (%s)" % (name, expect))
print("%s PROVEN: red on '%s'" % (name, expect))

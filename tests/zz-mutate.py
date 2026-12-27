import pathlib
import subprocess
import sys

ROWS = {
    "none": None,
    "batch-cap": ('max(1, int(CONFIG.get("notes_per_worker", 3)))', "99"),
    "cut-saves-work": ('        bad = self.save_work()\n        if bad:\n            return self.put("held", "%s, and its', '        bad = ""\n        if bad:\n            return self.put("held", "%s, and its'),
    "carried-prompt": ("extra = CARRIED + extra", "pass"),
    "start-saves-loose": ('bad = self.save_work()\n        if bad:\n            return self.put("held", "an earlier', 'bad = ""\n        if bad:\n            return self.put("held", "an earlier'),
    "branch-not-reset": ("if not from_branch and self.holds_cut_work():", "if False:"),
    "deleted-file-stage": ("stage = [f for f in paths if f not in earlier or f in tracked or os.path.lexists(os.path.join(self.wt, f))]", "stage = paths"),
    "finished-work-publishes": ("if not paths and not (earlier and isinstance(paths, list)):", "if not paths:"),
    "alone-cannot-is-final": (", cuts=cuts, final=True)", ", cuts=cuts)"),
    "shared-cuts-go-alone": ('alone=together >= CONFIG["max_tries"])', "alone=False)"),
    "release-left-behind": ("        self.release()\n", "        pass\n"),
    "old-verdict-retried": ("return True   # written before 27 Dec", "return False   # written before 27 Dec"),
    "count-logged": ("%d of at most %d notes)", "%d, cap %d)"),
    "secret-not-committed": ("        if bad:\n            return bad\n        must([*git, \"commit\"", "        must([*git, \"commit\""),
}

name = sys.argv[1]
if ROWS[name]:
    old, new = ROWS[name]
    path = pathlib.Path("night-repair")
    text = path.read_text()
    if text.count(old) != 1:
        sys.exit("ROW %s: the text to mutate is there %d times" % (name, text.count(old)))
    path.write_text(text.replace(old, new, 1))
done = subprocess.run(["bash", "tests/test-night-repair.sh"], capture_output=True, text=True)
lines = [x for x in done.stdout.splitlines() if x.startswith(("  FAIL", "OUTPUT"))]
print("\n".join(lines))
if ROWS[name] is None:
    sys.exit(done.returncode)
red = done.returncode != 0 and any(x.startswith("  FAIL") for x in lines)
print("ROW %s: %s" % (name, "RED as it should be" if red else "STAYED GREEN"))
sys.exit(0 if red else 1)

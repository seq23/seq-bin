#!/usr/bin/env python3
"""morning-lander, run whole against stub gh, ai-run, land and friends, and a real little boss-os.

Every outside program is one stub (STUB below) reached through the lander's ML_* variables; it answers from
world.json and logs what it was asked. Nothing here reaches GitHub, a model or this machine's state.
"""
import json
import os
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.realpath(__file__)))
LANDER = os.path.join(ROOT, "morning-lander")
NOW = "2026-03-10T11:00:00+00:00"
FAILS = []

STUB = r'''#!/usr/bin/env python3
import json, os, re, sys

T = os.environ["T"]
WORLD = os.path.join(T, "world.json")
me = os.path.basename(sys.argv[0])
args = sys.argv[1:]
w = json.load(open(WORLD))


def log(**more):
    with open(os.path.join(T, "calls.log"), "a") as f:
        f.write(json.dumps(dict(tool=me, args=args, cwd=os.getcwd(), **more)) + "\n")


def save():
    with open(WORLD, "w") as f:
        json.dump(w, f)


def opt(name):
    return args[args.index(name) + 1]


def pr(repo, n):
    return w["prs"]["%s#%s" % (repo, n)]


if me == "gh":
    log()
    if args[:2] == ["search", "prs"]:
        print(json.dumps([{"repository": {"nameWithOwner": k.split("#")[0]}, "number": int(k.split("#")[1])}
                          for k, p in w["prs"].items() if p["state"] == "OPEN"]))
    elif args[:2] == ["repo", "list"]:
        print(json.dumps([{"nameWithOwner": r, "defaultBranchRef": {"name": "main"}} for r in w["repos"]]))
    elif args[:2] == ["pr", "view"]:
        print(json.dumps(pr(opt("-R"), args[2])))
    elif args[:2] == ["pr", "diff"]:
        print("diff --git a/x b/x\n+one line of PR %s" % args[2])
    elif args[:2] == ["pr", "comment"]:
        if w.get("comment_fails"):
            sys.exit("HTTP 502 while commenting")
    elif args[0] == "api":
        print(json.dumps({"sha": "c" * 40}))
    elif args[:2] == ["run", "list"]:
        print(json.dumps(w["runs"].get(opt("-R"), [])))
    elif args[:2] == ["run", "rerun"]:
        for row in w["runs"][opt("-R")]:
            row["attempt"] += 1
        save()
    elif args[:2] == ["run", "view"]:
        print(json.dumps([x for x in w["runs"][opt("-R")] if str(x["databaseId"]) == args[2]][0]))
    else:
        sys.exit("stub gh: unknown %r" % args)
elif me == "ai-run":
    prompt = sys.stdin.read()
    repo, n = re.search(r"Repository: (\S+)\s+PR #(\d+)", prompt).groups()
    nonce = re.search(r"^BEGIN (\w+)$", prompt, re.M).group(1)
    log(pr="%s#%s" % (repo, n), api_key="ANTHROPIC_API_KEY" in os.environ,
        no_credit=os.environ.get("AI_RUN_NO_CREDIT"),
        prompt=prompt, env=sorted(k for k in os.environ if k.startswith("AI_RUN_")))
    p = pr(repo, n)
    if w.get("model_down"):
        sys.exit("NO_LANE: every plan is out")
    if w.get("claude_limit"):  # ai-run's real shape: the named stop on stdout, nothing on stderr, exit 76
        print("NAMED STOP [CLAUDE_LIMIT] %s" % w["claude_limit"])
        sys.exit(76)
    if p.get("moves_during_review"):
        p["headRefOid"] = "f" * 40
        save()
    if p.get("taken_during_review"):
        w.setdefault("holds", {})["%s#%s" % (repo, n)] = 0
        save()
    if p.get("during_review"):
        p.update(p["during_review"])
        save()
    print("VERDICT: %s" % p.get("verdict", "PASS"))
    print("CLASS: %s" % p.get("class", "none"))
    print("WHY: the diff does what it says it does")
    print("EXPERT: a small change that a veteran would accept as it is")
    print("BUYER: the person using this gets the fix they asked for")
    print("LAWYER: no new exposure because nothing public or personal moves")
    if not p.get("unfinished"):
        print("MORNING-LANDER-REVIEW-COMPLETE: %s" % nonce)
elif me == "land":
    log()
    repo = "o1/" + os.path.basename(os.getcwd())
    p = pr(repo, args[0])
    if p.get("land_stops"):
        print("NAMED STOP [MUTATION_PROOF_MISSING] no proof table")
        sys.exit(1)
    p["state"] = "MERGED"
    save()
    print("landed")
elif me == "land-after":
    log()
    sys.exit(w.get("holds", {}).get("%s#%s" % (args[1], args[2]), 1))
elif me == "pass-line":
    log()
    if pr(args[0], args[1]).get("pass_refused"):
        sys.exit("NAMED STOP [REFUSED] the PASS line is not trusted")
elif me == "loop":
    log()
elif me == "push":
    log(body=json.load(sys.stdin))
'''


def check(name, ok, detail=""):
    print("%s %s%s" % ("ok  " if ok else "FAIL", name, "" if ok else "  -> %s" % str(detail)[:600]))
    if not ok:
        FAILS.append(name)


def git(path, *args):
    subprocess.run(["git", "-C", path, "-c", "user.name=t", "-c", "user.email=t@example.invalid", *args],
                   check=True, capture_output=True)


def make_pr(n, **more):
    p = {"number": n, "title": "Fix thing %d" % n, "body": "A fix.", "isDraft": False, "labels": [],
         "author": {"login": "o1"}, "isCrossRepository": False,
         "statusCheckRollup": [{"__typename": "CheckRun", "name": "validate", "status": "COMPLETED",
                                "conclusion": "SUCCESS"}],
         "mergeable": "MERGEABLE", "headRefOid": ("%x" % n) * 40, "createdAt": "2026-03-09T0%d:00:00Z" % (n % 10),
         "baseRefName": "main", "files": [{"path": "x"}], "comments": [], "reviewDecision": "",
         "commits": [{"committedDate": "2026-03-09T12:00:00Z"}], "state": "OPEN"}
    p.update(more)
    return p


class Box:
    """One throwaway world: stubs, a boss-os with a real origin, a checkout per repo."""

    def __init__(self, prs, runs=None, maps_ok=True, **world):
        self.t = tempfile.mkdtemp(prefix="ml-test-")
        repos = ["o1/alpha", "o1/parked-app", "o1/old-app"]
        self.world = dict(prs=prs, repos=repos, runs=runs or {}, **world)
        self.save()
        bin_dir = os.path.join(self.t, "bin")
        os.makedirs(bin_dir)
        stub = os.path.join(bin_dir, "stub.py")
        with open(stub, "w") as f:
            f.write(STUB)
        os.chmod(stub, 0o755)
        for name in ("gh", "ai-run", "land", "land-after", "pass-line", "loop", "push"):
            os.symlink(stub, os.path.join(bin_dir, name))
        github = os.path.join(self.t, "GitHub")
        for repo in repos:
            path = os.path.join(github, repo.split("/")[1])
            os.makedirs(path)
            git(path, "init", "-q")
            git(path, "remote", "add", "origin", "https://github.com/%s.git" % repo)
        seed = os.path.join(self.t, "seed")
        os.makedirs(os.path.join(seed, "src/shared/boss/maps"))
        git(seed, "init", "-q", "-b", "main")
        business = {"businesses": [{"key": "alpha", "status": "live"},
                                   {"key": "parked-app", "status": "parked"}]}
        with open(os.path.join(seed, "src/shared/boss/business-map.json"), "w") as f:
            f.write(json.dumps(business) if maps_ok else "not json")
        with open(os.path.join(seed, "src/shared/boss/maps/repos.json"), "w") as f:
            json.dump({"rows": [{"repo": "o1/old-app", "category": "retired"}]}, f)
        git(seed, "add", "-A")
        git(seed, "commit", "-q", "-m", "maps")
        origin = os.path.join(self.t, "origin.git")
        subprocess.run(["git", "clone", "-q", "--bare", seed, origin], check=True, capture_output=True)
        subprocess.run(["git", "clone", "-q", origin, os.path.join(github, "boss-os")], check=True,
                       capture_output=True)
        config = {"owner": "o1", "authors": ["o1", "app/dependabot"], "hold_labels": ["hold"],
                  "quiet_minutes": 30, "max_diff_bytes": 200000, "review_seconds": 60, "parallel_reviews": 2,
                  "land_seconds": 60, "review_start_minutes": 60, "land_start_minutes": 75, "finish_minutes": 1,
                  "held": {"o1/alpha#9": "held by name"}}
        with open(os.path.join(self.t, "config.json"), "w") as f:
            json.dump(config, f)

    def save(self):
        with open(os.path.join(self.t, "world.json"), "w") as f:
            json.dump(self.world, f)

    def run(self, *args, now=NOW, extra=None):
        b = os.path.join(self.t, "bin")
        env = dict(os.environ, T=self.t, ML_GH=b + "/gh", ML_AI_RUN=b + "/ai-run", ML_LAND=b + "/land",
                   ML_LAND_AFTER=b + "/land-after", ML_PASS_LINE=b + "/pass-line", ML_LOOP=b + "/loop",
                   ML_PUSH=b + "/push", ML_GITHUB=self.t + "/GitHub", ML_STATE=self.t + "/state",
                   ML_RECORDS=self.t + "/records", ML_CONFIG=self.t + "/config.json", ML_NOW=now,
                   ML_RETRY_SECONDS="0", ANTHROPIC_API_KEY="not-a-real-key")
        env.update(extra or {})
        try:
            os.remove(os.path.join(self.t, "calls.log"))
        except FileNotFoundError:
            pass
        r = subprocess.run([sys.executable, "-B", LANDER, *args], env=env, capture_output=True, text=True,
                           timeout=300)
        try:
            with open(os.path.join(self.t, "calls.log")) as f:
                calls = [json.loads(x) for x in f]
        except FileNotFoundError:
            calls = []
        return r, calls

    def merged(self):
        with open(os.path.join(self.t, "world.json")) as f:
            return sorted(k for k, p in json.load(f)["prs"].items() if p["state"] == "MERGED")

    def close(self):
        shutil.rmtree(self.t, ignore_errors=True)


def of(calls, tool, *head):
    return [c for c in calls if c["tool"] == tool and c["args"][:len(head)] == list(head)]


def red_run():
    return {"o1/alpha": [{"databaseId": 77, "workflowName": "validate", "status": "completed",
                          "conclusion": "failure", "attempt": 1, "createdAt": "2026-03-10T01:00:00Z"}]}


def everything():
    prs = {
        "o1/alpha#1": make_pr(1),
        "o1/alpha#2": make_pr(2, verdict="FAIL"),
        "o1/alpha#3": make_pr(3, verdict="HOLD"),
        "o1/alpha#4": make_pr(4, unfinished=True),
        "o1/alpha#5": make_pr(5, isDraft=True),
        "o1/alpha#6": make_pr(6, statusCheckRollup=[{"__typename": "CheckRun", "name": "validate",
                                                     "status": "COMPLETED", "conclusion": "FAILURE"}]),
        "o1/alpha#7": make_pr(7, body="A build.\nReview class: store — sends a build"),
        "o1/alpha#8": make_pr(8, body="A price.\nReview class: money — new price"),
        "o1/alpha#9": make_pr(9),
        "o1/alpha#10": make_pr(10, commits=[{"committedDate": "2026-03-10T10:50:00Z"}]),
        "o1/alpha#11": make_pr(11, author={"login": "stranger"}),
        "o1/alpha#12": make_pr(12, labels=[{"name": "hold"}]),
        "o1/alpha#13": make_pr(13),
        "o1/alpha#14": make_pr(14),
        "o1/alpha#15": make_pr(15, baseRefName="other"),
        "o1/parked-app#1": make_pr(1),
        "o1/old-app#1": make_pr(1),
    }
    return Box(prs, runs=red_run(), holds={"o1/alpha#13": 0, "o1/alpha#14": 2})


def test_full_run():
    box = everything()
    r, calls = box.run()
    out = r.stdout + r.stderr
    record = "".join(open(os.path.join(box.t, "records", n)).read() for n in os.listdir(box.t + "/records"))
    why = [x for x in record.splitlines() if x.startswith("- o1/alpha#1:")]
    check("only the passed, eligible PR is merged", box.merged() == ["o1/alpha#1"], (box.merged(), why, out))
    reviewed = sorted(c["pr"] for c in calls if c["tool"] == "ai-run")
    check("held, skipped and parked PRs are never reviewed",
          reviewed == ["o1/alpha#1", "o1/alpha#2", "o1/alpha#3", "o1/alpha#4"], reviewed)
    lands = of(calls, "land")
    check("land runs once, never with --owner",
          len(lands) == 1 and lands[0]["args"][0] == "1" and not any("--owner" in a for a in lands[0]["args"]), lands)
    check("land is given the reviewer's three reads",
          bool(lands) and all(w in lands[0]["args"][1] for w in ("--reads=expert:", "buyer:", "lawyer:")), lands)
    check("a PASS line is posted only for the passed PR",
          [c["args"][1] for c in of(calls, "pass-line")] == ["1"], of(calls, "pass-line"))
    seq = [(c["tool"], tuple(c["args"][:2])) for c in calls
           if c["tool"] in ("land", "pass-line") or (c["tool"] == "gh" and c["args"][:2] == ["pr", "comment"])]
    check("the Review class line is posted before the PASS line and the land",
          [s[0] for s in seq] == ["gh", "pass-line", "land"], seq)
    comment = of(calls, "gh", "pr", "comment")
    check("the posted line is a reasoned none",
          bool(comment) and comment[0]["args"][-1].startswith("Review class: none — "), comment)
    check("the review never gets the paid API key and never spends credit",
          all(not c["api_key"] and c["no_credit"] == "1" for c in calls if c["tool"] == "ai-run"), calls[:1])
    for key, words in (("alpha#5", "draft"), ("alpha#6", "not green"), ("alpha#7", "store submission"),
                       ("alpha#8", "money class"), ("alpha#9", "held by name"), ("alpha#10", "pushed 10 min ago"),
                       ("alpha#11", "not written by"), ("alpha#12", "marked HOLD"), ("alpha#13", "already holds"),
                       ("alpha#14", "could not tell"), ("alpha#15", "merges into other"),
                       ("parked-app#1", "parked"), ("old-app#1", "retired")):
        text = ""
        for name in os.listdir(box.t + "/records"):
            text += open(os.path.join(box.t, "records", name)).read()
        line = next((x for x in text.splitlines() if x.startswith("- o1/%s:" % key)), "")
        check("record says why %s was left" % key, words in line, line or text[:400])
    check("a red main is re-run once", len(of(calls, "gh", "run", "rerun")) == 1, of(calls, "gh", "run", "rerun"))
    rows = of(calls, "loop", "add")
    check("a still-red main gets one Open Loops row for Simone",
          len(rows) == 1 and rows[0]["args"][1].startswith("Simone: main is still red in alpha"), rows)
    pushed = of(calls, "push")
    check("one line goes to the morning email", len(pushed) == 1 and pushed[0]["body"]["body"]["lines"], pushed)
    check("leftovers end the run non-zero with the count last",
          r.returncode == 1 and r.stdout.strip().splitlines()[-1] == "OUTPUT 1 prs-landed", (r.returncode, out))

    r2, calls2 = box.run()
    again = sorted(c["pr"] for c in calls2 if c["tool"] == "ai-run")
    check("a FAIL or HOLD at the same head is not reviewed again; an unfinished review is",
          again == ["o1/alpha#4"], again)
    check("the second run lands nothing", not of(calls2, "land"), of(calls2, "land"))
    check("the same red commit is not re-run or listed twice",
          not of(calls2, "gh", "run", "rerun") and not of(calls2, "loop", "add"), calls2)
    box.close()


def records(box):
    top = os.path.join(box.t, "records")
    return "".join(open(os.path.join(top, n)).read() for n in sorted(os.listdir(top)))


def said(c):
    return [{"authorAssociation": "OWNER", "body": b} for b in c]


def test_review_findings():
    fail = "**VERDICT: FAIL** data is lost"
    box = Box({"o1/alpha#1": make_pr(1, comments=said([fail])),
               "o1/alpha#2": make_pr(2, comments=said([fail, "VERDICT: PASS fixed"])),
               "o1/alpha#3": make_pr(3, title="WIP: half of it"),
               "o1/alpha#4": make_pr(4, body="Do not merge until Monday.\nA fix."),
               "o1/alpha#5": make_pr(5, body="A price.\nReview class: money\nPanel: pending"),
               "o1/alpha#6": make_pr(6, body="A price.\nReview class: private-data, money \u2014 both")})
    r, calls = box.run()
    reviewed = sorted(c["pr"] for c in calls if c["tool"] == "ai-run")
    check("an uncleared FAIL, hold wording, a pending panel and a second class word are never reviewed",
          reviewed == ["o1/alpha#2"], (reviewed, r.stdout, r.stderr))
    check("a FAIL comment is named as the reason", "fail comment on it is not cleared" in records(box), records(box))
    box.close()

    box = Box({"o1/alpha#1": make_pr(1, comments=[{"authorAssociation": "NONE", "body": "stranger-says-pass"},
                                                  {"authorAssociation": "OWNER", "body": "owner-note-kept"}]),
               "o1/alpha#2": make_pr(2, author={"login": "app/dependabot"}, body="upstream-release-words")})
    r, calls = box.run(extra={"AI_RUN_PLAN_FALLBACK": "1", "AI_RUN_SEAT": "login"})
    asked = {c["pr"]: c for c in calls if c["tool"] == "ai-run"}
    one, two = asked.get("o1/alpha#1", {}), asked.get("o1/alpha#2", {})
    check("only the owner's comments reach the reviewer",
          "owner-note-kept" in one.get("prompt", "") and "stranger-says-pass" not in one.get("prompt", ""),
          (r.stderr, sorted(asked)))
    check("a Dependabot body never reaches the reviewer",
          bool(two) and "upstream-release-words" not in two["prompt"], sorted(asked))
    check("the review takes no fallback or borrowed seat",
          bool(one) and not {"AI_RUN_PLAN_FALLBACK", "AI_RUN_SEAT"} & set(one["env"]), one.get("env"))
    box.close()

    for name, change in (("made a draft", {"isDraft": True}),
                         ("re-classed store", {"body": "A build.\nReview class: store"}),
                         ("re-pointed at another base", {"baseRefName": "other"}),
                         ("given a FAIL comment", {"comments": said([fail])})):
        box = Box({"o1/alpha#1": make_pr(1, during_review=change)})
        r, calls = box.run()
        check("a PR %s during its review is not landed" % name,
              not of(calls, "land") and not box.merged(), (r.stdout, r.stderr))
        box.close()

    queued = {"o1/alpha": [{"databaseId": 88, "workflowName": "validate", "status": "in_progress",
                            "conclusion": "", "attempt": 1, "createdAt": "2026-03-10T10:00:00Z"}]}
    box = Box({"o1/alpha#1": make_pr(1)}, runs=queued)
    r, calls = box.run()
    line = json.dumps(of(calls, "push")[0]["body"]) if of(calls, "push") else ""
    check("a main still running is never called green",
          "still running" in line and "every main checked is green" not in line, (line, r.stderr))
    check("the record lists the running main", "### Main still running" in records(box), records(box))
    box.close()

    box = Box({"o1/alpha#1": make_pr(1, verdict="HOLD")})
    box.run()
    box.world["prs"]["o1/alpha#1"]["body"] = "B fix."
    box.save()
    r, calls = box.run()
    check("an edited body of the same length is reviewed again",
          [c["pr"] for c in calls if c["tool"] == "ai-run"] == ["o1/alpha#1"], (r.stdout, r.stderr))
    box.close()

    box = Box({"o1/alpha#1": make_pr(1)})
    with open(os.path.join(box.t, "state-is-a-file"), "w") as f:
        f.write("")
    r, calls = box.run(extra={"ML_STATE": os.path.join(box.t, "state-is-a-file")})
    check("a crash still says so in the morning email",
          r.returncode == 1 and "CRASHED" in r.stderr and len(of(calls, "push")) == 1, (r.returncode, r.stderr))
    box.close()


def test_last_second_stops():
    box = Box({"o1/alpha#1": make_pr(1, taken_during_review=True)})
    r, calls = box.run()
    check("a PR another land took during its review is not landed",
          not of(calls, "land") and not of(calls, "pass-line"), (r.stdout, r.stderr))
    box.close()

    box = Box({"o1/alpha#1": make_pr(1, pass_refused=True)})
    r, calls = box.run()
    check("a refused PASS line stops the land",
          len(of(calls, "pass-line")) == 1 and not of(calls, "land"), (r.stdout, r.stderr))
    box.close()


def test_dry_run():
    box = everything()
    r, calls = box.run("--dry-run")
    acted = of(calls, "land") + of(calls, "pass-line") + of(calls, "loop") + of(calls, "push") + \
        of(calls, "ai-run") + of(calls, "gh", "pr", "comment") + of(calls, "gh", "run", "rerun")
    check("a dry run reviews, posts, lands and re-runs nothing", r.returncode == 0 and not acted, (r.stderr, acted))
    check("a dry run writes no state or record",
          not os.path.exists(box.t + "/records") and not os.path.exists(box.t + "/state/state.json"))
    check("a dry run lists what it would review and re-run",
          "WOULD REVIEW o1/alpha#1" in r.stdout and "WOULD RE-RUN o1/alpha validate" in r.stdout, r.stdout)
    box.close()


def test_nothing_lands_when_unsure():
    box = Box({"o1/alpha#1": make_pr(1)}, maps_ok=False)
    r, calls = box.run()
    check("an unreadable business map stops the run before any review or land",
          r.returncode == 75 and "BUSINESS_MAP_UNREADABLE" in r.stderr
          and not of(calls, "ai-run") and not of(calls, "land"), (r.returncode, r.stderr))
    check("the stop reaches the morning email", len(of(calls, "push")) == 1, calls)
    box.close()

    box = Box({"o1/alpha#1": make_pr(1)}, model_down=True)
    r, calls = box.run()
    check("no model: nothing is passed or landed and the run says so",
          r.returncode == 1 and "NOTHING_LANDED" in r.stderr and not of(calls, "pass-line")
          and not of(calls, "land") and not box.merged(), (r.returncode, r.stderr))
    box.close()

    box = Box({"o1/alpha#1": make_pr(1)}, claude_limit="resets Jan 4 at 12am (America/Chicago)")
    r, calls = box.run()
    check("no model: the run's record says why the runner stopped, not 'no output'",
          "ai-run exit 76: NAMED STOP [CLAUDE_LIMIT] resets Jan 4" in records(box)
          and not of(calls, "land") and not box.merged(), records(box))
    box.close()

    for name, more, world in (
            ("a PR that moves during its review is not landed", {"moves_during_review": True}, {}),
            ("no Review class comment, no land", {}, {"comment_fails": True})):
        box = Box({"o1/alpha#1": make_pr(1, **more)}, **world)
        r, calls = box.run()
        check(name, r.returncode == 1 and not of(calls, "land") and not of(calls, "pass-line"),
              (r.returncode, r.stdout, r.stderr))
        box.close()

    box = Box({"o1/alpha#1": make_pr(1, land_stops=True)})
    r, calls = box.run()
    record = "".join(open(os.path.join(box.t, "records", n)).read() for n in os.listdir(box.t + "/records"))
    check("a land that stops was still owed", "\nOWED 1 prs-landed\n" in r.stdout, r.stdout)
    check("a land that stops is reported with its stop, not as landed",
          r.returncode == 1 and "MUTATION_PROOF_MISSING" in record and "OUTPUT 0 prs-landed" in r.stdout,
          (r.returncode, record))
    box.close()


def test_owed():
    import importlib.machinery, importlib.util
    path = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "morning-lander")
    loader = importlib.machinery.SourceFileLoader("morning_lander", path)
    mod = importlib.util.module_from_spec(importlib.util.spec_from_loader("morning_lander", loader))
    loader.exec_module(mod)

    def out(**kw):
        return dict({"landed": {}, "running": {}, "waiting": {}, "failed": {}, "unread": []}, **kw)
    check("landed, late, unreviewed and refused changes were all owed",
          mod.owed_line(out(landed={"a": 1}, waiting={"b": 1}, failed={"c": "not reviewed: x", "d": "MUTATION"}))
          == "OWED 4 prs-landed")
    check("a change the reviewer turned down was not owed",
          mod.owed_line(out(landed={"a": 1}, failed={"c": "reviewer said FAIL: broken"})) == "OWED 1 prs-landed")
    check("a quiet morning says why nothing was owed", mod.owed_line(out()).startswith("OWED 0 prs-landed\nNOTHING OWED because "))
    check("an unread list is unknown, never 0", mod.owed_line(out(unread=["repo x"])) == "OWED unknown prs-landed")


test_owed()
test_full_run()
test_review_findings()
test_last_second_stops()
test_dry_run()
test_nothing_lands_when_unsure()
if FAILS:
    print("FAIL: %d check(s)" % len(FAILS))
    sys.exit(1)
print("PASS: morning-lander")

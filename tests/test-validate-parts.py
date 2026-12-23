#!/usr/bin/env python3
"""validate.yml is split into parallel parts. This holds what the split must never lose:
every test file in tests/ is run by exactly one part; a step that runs one holds only test commands and the
few setup commands listed here; no part has `if:`, `continue-on-error:`, `needs:` or a matrix, except that the
Mac job may be left out when tests/mac-needed.sh says so; and the job named `validate` needs every part.
Then it breaks the real workflow on purpose, one way at a time, and requires each break to be refused."""
import json
import os
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TESTS = ROOT / "tests"
# run from inside another test, which must still name it
NESTED = {"test_job_evidence.py": "test-sweep-daily.sh"}
# run by a tool's own self-test: {test file: (the step's command, the tool that must still name the file)}
ALIASES = {"test-land-after.sh": ("./land-after --self-test", "land-after")}
# a command that runs test files, with nothing after them (`x.sh || true` does not count as running x.sh)
RUN = re.compile(r"^(?:(?:zsh|bash|node|python3)(?: -{1,2}[\w-]+)* )?(?:\./)?tests/[\w.-]+(?: tests/[\w.-]+)*$")
# What else a step that runs a test may hold. Anything not here is refused, so `set +e`, an early `exit`, a
# `trap` or a `|| true` cannot sit beside a test.
SETUP = re.compile(r"^(?:set -euo pipefail|(?:shellcheck|npm ci|npx) [\w./ =-]+|\./[\w.-]+ --self-test)$")
# a shell of its own, or a default one, drops GitHub's stop-on-first-error
SHELL = re.compile(r"""^\s*(?:- )?["']?(?:shell|defaults)["']?\s*:""", re.M)
# the one way the Mac job may be skipped, and the step that makes its list honest
MAC_KEYS = {"needs": "[mac-needed]", "if": "${{ needs.mac-needed.outputs.needed != 'false' }}"}
NARROW = "git sparse-checkout set --no-cone --stdin < tests/mac-reads.txt"


def test_files():
    found = [p.name for p in TESTS.iterdir() if p.is_file() and re.match(r"test[-_]", p.name)]
    return sorted(found + ["validation-only.sh", "lint-shell.sh"])


def commands(cmds):
    """A step's commands. `a && b` is two only on the step's last line: earlier, bash -e forgives a."""
    for i, line in enumerate(cmds):
        yield from line.split(" && ") if i == len(cmds) - 1 else [line]


def tests_run(cmds):
    """The test files a step really runs."""
    ran = []
    for cmd in commands(cmds):
        if RUN.match(cmd):
            ran += re.findall(r"tests/([\w.-]+)", cmd)
        ran += [f for f, (alias, _) in ALIASES.items() if cmd == alias]
    return ran


def parse(text):
    """{job: {"keys": {key: value}, "steps": [{key: value, "cmds": [..]}]}}, read by indentation."""
    jobs, job, step, block, plain = {}, None, None, False, False
    in_jobs = False
    for line in text.split("\n"):
        if line == "jobs:":
            in_jobs = True
            continue
        if not in_jobs or not line.strip() or line.lstrip().startswith("#"):
            continue
        if block and line.startswith("          "):
            step["cmds"].append(line.strip())
            continue
        block = False
        if plain and line.startswith("          "):
            step["carried"] = line.strip()
            continue
        plain = False
        if m := re.match(r"^  ([\w-]+):\s*$", line):
            job = jobs[m.group(1)] = {"keys": {}, "steps": []}
            step = None
        elif m := re.match(r"^    ([\w-]+):\s*(.*)$", line):
            job["keys"][m.group(1)] = m.group(2)
        elif m := re.match(r"^      (- |  )([\w-]+):\s*(.*)$", line):
            if m.group(1) == "- ":
                step = {"cmds": []}
                job["steps"].append(step)
            key, value = m.group(2), m.group(3)
            step[key] = value
            if key == "run" and value in ("|", ">"):
                block = True
            elif key == "run":
                step["cmds"].append(value)
                plain = True
        elif step is not None and line.startswith("          "):
            key, _, value = line.strip().partition(":")
            step[f"env.{key}"] = value.strip()
    return jobs


def problems(text):
    jobs = parse(text)
    found = []
    parts = [name for name in jobs if name != "validate"]
    runs = {}
    if SHELL.search(text):
        found.append("the workflow sets `shell:` or `defaults:`, which can switch off stop-on-first-error")
    for name in parts:
        job = jobs[name]
        for key in ("if", "continue-on-error", "needs", "strategy"):
            if key in job["keys"] and not (name == "mac-snapshot" and job["keys"][key] == MAC_KEYS.get(key)):
                found.append(f"part {name} has `{key}:`, so it can be skipped, forgiven or run twice")
        for step in job["steps"]:
            ran = tests_run(step["cmds"])
            for f in ran:
                runs.setdefault(f, []).append(name)
            if step.get("run", "").startswith(">") or "carried" in step:
                found.append(f"{name}: a `run:` is folded or carries on to a second line; use one line or `run: |`")
            if step["cmds"] == [NARROW] or not any(ran) and not any("tests/" in c for c in step["cmds"]):
                continue
            label = ran[0] if ran else "a test"
            if "if" in step or "continue-on-error" in step:
                found.append(f"{name}: the step running {label} has `if:` or `continue-on-error:`")
            for cmd in commands(step["cmds"]):
                if not (RUN.match(cmd) or SETUP.match(cmd) or any(cmd == a for a, _ in ALIASES.values())):
                    found.append(f"{name}: the step running {label} also holds `{cmd}`, which is not allowed there")
    if "mac-snapshot" in jobs and "if" in jobs["mac-snapshot"]["keys"]:
        picker = jobs.get("mac-needed", {"steps": []})["steps"]
        if not any(s["cmds"] == ["./tests/mac-needed.sh"] and s.get("id") == "pick"
                   and s.get("env.EVENT") == "${{ github.event_name }}" for s in picker):
            found.append("mac-snapshot may be skipped only on the word of ./tests/mac-needed.sh, told the event")
        if "\n      needed: ${{ steps.pick.outputs.needed }}\n" not in text:
            found.append("mac-needed must pass on what that step said, as its `needed` output")
        narrow = [s for s in jobs["mac-snapshot"]["steps"] if s["cmds"] == [NARROW] and "if" not in s]
        if len(narrow) != 1 or jobs["mac-snapshot"]["steps"].index(narrow[0]) != 1:
            found.append("mac-snapshot must narrow its checkout to tests/mac-reads.txt, right after checking out")
    files = test_files()
    if not parts or not runs:
        found.append("RULE 0 [EXAMINED_NOTHING] no part runs any test")
    for f in files:
        where = runs.get(f, [])
        if f in ALIASES and f"tests/{f}" not in (ROOT / ALIASES[f][1]).read_text():
            found.append(f"tests/{f} is not named by {ALIASES[f][1]}, whose self-test was to run it")
        if f in NESTED:
            host = NESTED[f]
            if f not in (TESTS / host).read_text():
                found.append(f"tests/{f} is not named by {host}, which was to run it")
            if where:
                found.append(f"tests/{f} is run by {host} and also by {where}")
        elif len(where) != 1:
            found.append(f"tests/{f} is run {len(where)} times ({', '.join(where) or 'by no part'}), not exactly once")

    gate = jobs.get("validate")
    if gate is None:
        return found + ["there is no job named validate"]
    keys = gate["keys"]
    needs = sorted(x.strip() for x in keys.get("needs", "").strip("[]").split(",") if x.strip())
    if needs != sorted(parts):
        found.append(f"validate must need every part; missing {sorted(set(parts) - set(needs))}")
    if keys.get("if") != "${{ always() }}":
        found.append("validate must run `if: ${{ always() }}`, or a red part leaves it skipped, which reads as success")
    if keys.get("name", "validate") != "validate" or "continue-on-error" in keys:
        found.append("validate must keep its name and never be forgiven")
    judge = [s for s in gate["steps"] if s["cmds"] == ["./tests/validate-gate.sh"]]
    if (len(judge) != 1 or judge[0].get("env.RESULTS") != "${{ toJSON(needs) }}"
            or "if" in judge[0] or "continue-on-error" in judge[0]):
        found.append("validate must judge every part's result with ./tests/validate-gate.sh")
    return found


def gate_exit(results):
    env = dict(os.environ, RESULTS=results)
    return subprocess.run([str(TESTS / "validate-gate.sh")], env=env, capture_output=True).returncode


def block(*lines):
    return "        run: |\n" + "".join(f"          {line}\n" for line in lines)


def self_test(text):
    step = "        run: ./tests/test-land-gates.sh\n"
    flow = "        run: ./tests/test-land-flow.sh\n"
    broken = {
        "a test dropped": text.replace(step, "        run: 'true'\n"),
        "a test run twice": text.replace(flow, flow + "      - name: again\n" + step),
        "a failure swallowed": text.replace(step, step.rstrip("\n") + " || true\n"),
        "a test step skipped": text.replace(step, "        if: ${{ false }}\n" + step),
        "a part forgiven": text.replace("  validate-flow:\n", "  validate-flow:\n    continue-on-error: true\n"),
        "a part left out of validate": text.replace("needs: [validate-gates, ", "needs: ["),
        "validate skipped on a red part": text.replace("if: ${{ always() }}", "if: ${{ !cancelled() }}"),
        "validate judging nothing": text.replace("run: ./tests/validate-gate.sh", "run: 'true'"),
        "errors switched off": text.replace(step, block("set +e", "./tests/test-land-gates.sh")),
        "an exit before the test": text.replace(step, block("exit 0", "./tests/test-land-gates.sh")),
        "a shell of its own": text.replace(step, "        shell: bash {0}\n" + step),
        "a shell for every step": text.replace("jobs:\n", "defaults:\n  run:\n    shell: bash {0}\njobs:\n", 1),
        "a folded command": text.replace(step, "        run: >\n          set -euo pipefail\n"
                                               "          ./tests/test-land-gates.sh\n"),
        "a command carried to a second line": text.replace(step, step + "          || true\n"),
        "a swallow hidden in an argument": text.replace(step, step.rstrip("\n") + " tests/;true\n"),
        "the Mac job skipped on another word": text.replace("outputs.needed != 'false'", "outputs.needed == 'true'"),
        "the Mac job's answer made up": text.replace("needed: ${{ steps.pick.outputs.needed }}", "needed: 'false'"),
        "the Mac job's picker not told the event": text.replace("EVENT: ${{ github.event_name }}", "EVENT: pull_request"),
        "the Mac job's list not enforced": text.replace(f"run: {NARROW}", "run: 'true'"),
        "another part skippable": text.replace("  validate-flow:\n", "  validate-flow:\n    needs: [mac-needed]\n"),
    }
    bad = [name for name, new in broken.items() if new == text or not problems(new)]
    ok = {"a": {"result": "success"}, "b": {"result": "success"}}
    if gate_exit(json.dumps(ok)) != 0:
        bad.append("gate refuses all-green")
    for result in ("failure", "cancelled", "skipped", ""):
        if gate_exit(json.dumps({**ok, "b": {"result": result}})) == 0:
            bad.append(f"gate passes a part that ended {result!r}")
    for junk in ("", "{}", "not json", "[]"):
        if gate_exit(junk) == 0:
            bad.append(f"gate passes {junk!r}")

    def mac(picked, needed, result, other="success"):
        return json.dumps({"a": {"result": other}, "mac-snapshot": {"result": result},
                           "mac-needed": {"result": picked, "outputs": {"needed": needed} if needed else {}}})

    if gate_exit(mac("success", "false", "skipped")) != 0:
        bad.append("gate refuses a Mac job that was not needed")
    for name, results in {
        "the Mac job skipped though needed": mac("success", "true", "skipped"),
        "the Mac job skipped with no answer": mac("success", "", "skipped"),
        "the Mac job skipped after its picker failed": mac("failure", "false", "skipped"),
        "the Mac job failed though not needed": mac("success", "false", "failure"),
        "the Mac job cancelled though not needed": mac("success", "false", "cancelled"),
        "another part red while the Mac job is not needed": mac("success", "false", "skipped", "failure"),
        "another part skipped while the Mac job is not needed": mac("success", "false", "skipped", "skipped"),
    }.items():
        if gate_exit(results) == 0:
            bad.append(f"gate passes {name}")
    return bad


def main():
    text = (ROOT / ".github/workflows/validate.yml").read_text()
    found = problems(text)
    for line in found:
        print(f"  x {line}")
    bad = [] if found else self_test(text)
    for line in bad:
        print(f"  x self-test: not refused: {line}")
    if found or bad:
        print("test-validate-parts: FAIL")
        return 1
    print(f"test-validate-parts: PASS, {len(test_files())} test files each run once, validate needs every part")
    return 0


if __name__ == "__main__":
    sys.exit(main())

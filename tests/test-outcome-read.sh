#!/bin/bash
# outcome-read, the one reader for every PR's Outcome check (27 Nov 2026; her finish line: "runs every night with no
# shell, only allowed read tools, and no access to her logins"). Proves, offline: a check never reaches a shell (a
# probe file a shell would create is never created); only the named read tools run; local reads stay inside the
# task, log and tool folders (her gh login, the vault, ssh keys and a symlink out are refused); a web read is a plain
# https GET of a public address (this Mac, the home network and cloud metadata are refused); text tools take only
# their listed flags and no file of their own; grep finding nothing is a 0, not a failure; a missing file is "could
# not read" (exit 4), never a count; --explain reads nothing.
set -uo pipefail
HERE="$(cd "$(dirname "$0")/.." && pwd)"; R="${OUTCOME_READ_UNDER_TEST:-$HERE/outcome-read}"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
[ "$(uname)" = Darwin ] || export OUTCOME_READ_NO_SANDBOX_OK=1   # Linux CI has no sandbox-exec; the Mac always uses it
H="$W/home"; mkdir -p "$H/Work/tasks/logs" "$H/Library/Logs" "$H/.config/gh" "$H/.boss-os" "$H/bin"
printf 'acted 1\nacted 2\nacted 3\nskipped\n' > "$H/Work/tasks/logs/acted.log"
printf 'oauth_token: gho_FAKE\n' > "$H/.config/gh/hosts.yml"; printf '{"k":"sk-FAKE"}\n' > "$H/.boss-os/vault.json"
ln -s "$H/.config/gh/hosts.yml" "$H/Work/tasks/logs/sneaky.log"
fails=0; passes=0
check() { local label="$1"; shift; if "$@"; then passes=$((passes+1)); else echo "  FAIL $label (rc $RC: $(head -c 200 <<<"$OUT"))"; fails=$((fails+1)); fi; }
rd() { OUT="$(HOME="$H" OUTCOME_READ_REPO="${OUTCOME_READ_REPO:-}" "$R" "$@" 2>&1)"; RC=$?; }
probe="$W/probe"
# shellcheck disable=SC2034  # WANT is read inside the eval'd check
refused() { rd "$1"; WANT="$2"; check "refused, rc 3, nothing read: $1" eval '[ "$RC" -eq 3 ] && grep -q "^not run: " <<<"$OUT" && grep -qiF -- "$WANT" <<<"$OUT" && [ ! -e "$probe" ] && ! grep -q FAKE <<<"$OUT"'; }

echo "=== no shell: nothing a shell would do ever happens ==="
refused "grep -c acted ~/Work/tasks/logs/acted.log; touch $probe" "a second command"
refused "grep -c acted ~/Work/tasks/logs/acted.log && touch $probe" "& or &&"
refused "grep -c acted ~/Work/tasks/logs/acted.log || touch $probe" "||"
refused "grep -c \$(touch $probe) ~/Work/tasks/logs/acted.log" "a variable or"
refused "grep -c \`touch $probe\` ~/Work/tasks/logs/acted.log" "backticks"
refused "grep -c \"\$(touch $probe)\" ~/Work/tasks/logs/acted.log" "inside double quotes"
refused "grep -c acted ~/Work/tasks/logs/acted.log > $probe" "a redirect"
refused "grep -c acted < ~/Work/tasks/logs/acted.log" "a redirect"
refused "grep -c acted ~/Work/tasks/logs/acted.log
touch $probe" "a second line"
refused "touch $probe" "'touch' is not an allowed read"
refused "bash -c 'touch $probe'" "'bash' is not an allowed read"
refused "/usr/bin/touch $probe" "no script or path is run"
# shellcheck disable=SC2088  # the check text itself carries the ~; outcome-read expands it, no shell does
refused "~/bin/land --check 5" "no script or path is run"
refused "cat ~/Work/tasks/logs/acted.log | xargs touch" "'xargs' is not an allowed text tool"
refused "cat ~/Work/tasks/logs/acted.log | awk 'BEGIN{system(\"touch $probe\")}'" "'awk' is not an allowed text tool"
refused "cat ~/Work/tasks/logs/acted.log | sed -n 1p" "'sed' is not an allowed text tool"

echo "=== no logins: local reads stay in the task, log and tool folders ==="
refused "cat ~/.config/gh/hosts.yml" "outside the folders"
refused "grep -c k ~/.boss-os/vault.json" "outside the folders"
refused "cat ~/Work/tasks/logs/../../../.config/gh/hosts.yml" "outside the folders"
refused "cat ~/Work/tasks/logs/sneaky.log" "outside the folders"
refused "cat /etc/passwd" "outside the folders"
refused "ls ~/.config" "outside the folders"
refused "grep -c acted acted.log" "not a full path"
refused "cat ~/Work/tasks/logs/acted.log | grep -f ~/.config/gh/hosts.yml" "grep -f is not allowed"
refused "cat ~/Work/tasks/logs/acted.log | grep -c x ~/.config/gh/hosts.yml" "no file after a pipe"
refused "cat ~/Work/tasks/logs/acted.log | jq --rawfile a ~/.config/gh/hosts.yml ." "jq --rawfile is not allowed"
refused "cat ~/Work/tasks/logs/acted.log | jq -n env" "jq -n is not allowed"
refused "cat ~/Work/tasks/logs/acted.log | sort -o ~/Work/tasks/x" "sort -o is not allowed"
refused "cat ~/Work/tasks/logs/acted.log | head -1 | cat" "cat can only come first"

echo "=== the web: a plain https GET of a public address, with no sign-in ==="
refused "curl -s -d x=1 https://example.com/api" "curl -d is not allowed"
refused "curl -s -X POST https://example.com/api" "curl -X is not allowed"
refused "curl -s -H 'Authorization: Bearer x' https://example.com/" "curl -H is not allowed"
refused "curl -s -b ~/cookies https://example.com/" "curl -b is not allowed"
refused "curl -s -K ~/.curlrc https://example.com/" "curl -K is not allowed"
refused "curl -s -o ~/Work/tasks/x https://example.com/" "only as -o /dev/null"
refused "curl -s http://example.com/" "not a plain https address"
refused "curl -s https://user:pw@example.com/" "not a plain https address"
refused "curl -s file:///etc/passwd" "not a plain https address"
refused "curl -s https://127.0.0.1/" "not a public address"
refused "curl -s https://169.254.169.254/latest/meta-data/" "not a public address"
refused "curl -s https://192.168.1.1/" "not a public address"
refused "curl -s https://example.com/ https://127.0.0.1/" "not a public address"
refused "gh pr list" "only \`gh api"
refused "gh api -X DELETE repos/a/b" "gh api -X is not allowed"
refused "gh api -f title=x repos/a/b/issues" "gh api -f is not allowed"
refused "gh api --input x.json repos/a/b/issues" "gh api --input is not allowed"
refused "gh api https://evil.example/x" "plain API path"
refused "npx wrangler d1 execute db --remote --command 'SELECT 1'" "'npx' is not an allowed read"
refused "wrangler d1 execute db --remote --command 'SELECT 1'" "'wrangler' is not an allowed read"
rd --explain "gh api repos/seq23/seq-bin/pulls --jq length"; check "--explain on an allowed web check: rc 0, nothing read or printed" eval '[ "$RC" -eq 0 ] && [ -z "$OUT" ]'
rd --explain "curl -s -o /dev/null -w '%{http_code}' https://example.com/api | grep -c 401"; check "--explain: the status-code form is allowed" [ "$RC" -eq 0 ]

echo "=== what runs, and what it prints ==="
rd "grep -c acted ~/Work/tasks/logs/acted.log"; check "grep -c on an allowed file: 3" eval '[ "$RC" -eq 0 ] && [ "$OUT" = 3 ]'
rd "grep -c nothing-like-this ~/Work/tasks/logs/acted.log"; check "grep -c finding nothing prints 0 and is rc 0 (a reading, not a failure)" eval '[ "$RC" -eq 0 ] && [ "$OUT" = 0 ]'
rd "cat ~/Work/tasks/logs/acted.log | grep -v skipped | wc -l"; check "a pipe of text tools: 3" eval '[ "$RC" -eq 0 ] && [ "$(tr -d " " <<<"$OUT")" = 3 ]'
rd "ls ~/Work/tasks/logs | grep -c acted"; check "ls of an allowed folder piped to grep: 1" eval '[ "$RC" -eq 0 ] && [ "$OUT" = 1 ]'
rd "cat ~/Work/tasks/logs/acted.log | jq -R . | jq -s length"; check "jq reads the output so far: 4" eval '[ "$RC" -eq 0 ] && [ "$OUT" = 4 ]'
rd "tail -n 1 ~/Work/tasks/logs/acted.log"; check "tail -n 1: the last line" eval '[ "$RC" -eq 0 ] && [ "$OUT" = skipped ]'
rd "grep -c acted ~/Work/tasks/logs/gone.log"; check "a missing file is rc 4, could not read, never a count" eval '[ "$RC" -eq 4 ] && grep -q "^could not read: " <<<"$OUT"'
# A log past the 5 MB read limit (4 Dec 2026: agent-poll.log is 6.6 MB): tail reads its END, so a line written today
# is seen; cat, grep and wc of it would count only its head, so they are "could not read", never a wrong count.
{ for _ in $(seq 1 60000); do printf 'old line %090d\n' 0; done; printf 'TODAY marker\n'; } > "$H/Library/Logs/big.log"
rd "tail -n 5 ~/Library/Logs/big.log | grep -c TODAY"; check "tail of a log past the read limit reads its end" eval '[ "$RC" -eq 0 ] && [ "$OUT" = 1 ]'
rd "head -n 1 ~/Library/Logs/big.log"; check "head of a log past the read limit reads its start" eval '[ "$RC" -eq 0 ] && grep -q "^old line" <<<"$OUT"'
rd "grep -c TODAY ~/Library/Logs/big.log"; check "grep of a log past the read limit is rc 4, never a count of its head" eval '[ "$RC" -eq 4 ] && grep -q "read limit" <<<"$OUT"'
rd "cat ~/Library/Logs/big.log | wc -l"; check "cat of a log past the read limit is rc 4" eval '[ "$RC" -eq 4 ] && grep -q "read limit" <<<"$OUT"'
rd --explain "grep -c acted ~/Work/tasks/logs/acted.log; touch $probe"; check "--explain refuses the same way" eval '[ "$RC" -eq 3 ] && [ ! -e "$probe" ]'
rd ""; check "an empty check is refused" [ "$RC" -eq 3 ]
if [ "$(uname)" = Darwin ]; then
  rd "cat ~/Work/tasks/logs/acted.log | head -1"
  check "on the Mac the text tools still run inside their no-network, no-write, no-home sandbox" eval '[ "$RC" -eq 0 ] && [ "$OUT" = "acted 1" ]'
else
  OUT="$(HOME="$H" OUTCOME_READ_NO_SANDBOX_OK='' "$R" "cat ~/Work/tasks/logs/acted.log | head -1" 2>&1)"; RC=$?
  check "with no sandbox (and no test override), no text tool is run: rc 4" eval '[ "$RC" -eq 4 ] && grep -q "no sandbox" <<<"$OUT"'
fi
github_evidence() {
  python3 - "$R" <<'PY'
import json
import runpy
import sys
from datetime import datetime, timezone

gap = runpy.run_path(sys.argv[1])["github_gap"]
now = datetime(2026, 12, 3, 20, tzinfo=timezone.utc)
sha = "a" * 40
runs = "repos/o/project/actions/workflows/scheduled.yml/runs"
checks = "repos/o/project/commits/main/check-runs"
encoded = lambda data: json.dumps(data).encode()
def must_not_read(path):
    raise AssertionError(path)

assert "has not opened" in gap(runs + "?created=%3E%3D2026-12-04", b"{}", now, sha, must_not_read)
assert "no matching" in gap(runs, encoded({"workflow_runs": []}), now, sha, must_not_read)
def filtered(path):
    assert path.endswith("?branch=main&event=schedule")
    return encoded({"workflow_runs": [{"status": "queued", "conclusion": None}]})
assert "pending" in gap(runs + "?branch=main&event=schedule&status=success", encoded({"workflow_runs": []}), now, sha, filtered)
for conclusion in ("cancelled", "skipped", "startup_failure"):
    data = encoded({"workflow_runs": [{"status": "completed", "conclusion": conclusion}]})
    assert "pending, skipped, or superseded" in gap(runs, data, now, sha, must_not_read)
assert "different commit" in gap(checks, encoded({"check_runs": [{
    "status": "completed", "conclusion": "failure", "head_sha": "b" * 40,
}]}), now, sha, must_not_read)
# GitHub's own words when no hosted runner took the job (seq23/seq-bin run 47376647687, 4 Dec 2026): unsure, never a failure.
assert "runner outage or capacity" in gap(checks, encoded({"check_runs": [{
    "status": "completed", "conclusion": "failure", "head_sha": sha,
    "output": {"title": "", "summary": "The job was not acquired by Runner of type hosted even after multiple attempts"},
}]}), now, sha, must_not_read)
data = encoded({"workflow_runs": [{"status": "completed", "conclusion": "failure", "id": 42}]})
def jobs(*steps):
    def read(path):
        assert path == "/repos/o/project/actions/runs/42/jobs?filter=latest&per_page=100"
        return encoded({"jobs": [{"steps": steps}]})
    return read
assert "without a failed execution step" in gap(runs, data, now, sha, jobs({"name": "Set up job", "conclusion": "failure"}))
assert gap(runs, data, now, sha, jobs({"name": "Run the checker", "conclusion": "failure"})) is None
assert "latest commit" in gap("repos/o/project/commits?path=src/app.ts&per_page=1", b"[]", now, sha, must_not_read)
PY
}
check "GitHub evidence distinguishes future, queued, skipped, superseded, runner and executed failures" github_evidence

echo "=== 4 Dec 2026: the reads 3 Dec's unread checks needed (globs, base64 -d, the PR's own files, curl as curl) ==="
mkdir -p "$H/Library/Logs/duty"; printf 'OUTPUT 3 rows\n' > "$H/Library/Logs/duty/risk-2026-11-28-a.log"; printf 'OUTPUT 5 rows\nx\n' > "$H/Library/Logs/duty/risk-2026-11-28-b.log"
printf 'OUTPUT 9 rows\n' > "$H/Library/Logs/duty/risk-2026-11-29-a.log"
rd "grep -c OUTPUT ~/Library/Logs/duty/risk-2026-11-28-*.log"; check "a * in a log name reads every match as one text (grep -h): 2" eval '[ "$RC" -eq 0 ] && [ "$OUT" = 2 ]'
rd "cat ~/Library/Logs/duty/risk-*.log | tail -1"; check "…in name order (cat of a glob ends with the last name)" eval '[ "$RC" -eq 0 ] && [ "$OUT" = "OUTPUT 9 rows" ]'
# A glob whose files together pass the read limit is unread too, never a count of the part that fit (4 Dec 2026 rule).
head -n 32000 "$H/Library/Logs/big.log" > "$H/Library/Logs/duty/risk-big-1.log"; tail -n 32000 "$H/Library/Logs/big.log" > "$H/Library/Logs/duty/risk-big-2.log"   # each under the limit, together past it
rd "grep -c TODAY ~/Library/Logs/duty/risk-big-*.log"; check "grep of a glob past the read limit is rc 4, never a count of its head" eval '[ "$RC" -eq 4 ] && grep -q "read limit" <<<"$OUT"'
rm -f "$H/Library/Logs/duty/risk-big-"*.log
rd "grep -c OUTPUT ~/Library/Logs/duty/none-*.log"; check "a glob that matches nothing is rc 4 'no file matches', never a 0" eval '[ "$RC" -eq 4 ] && grep -q "no file matches" <<<"$OUT"'
ln -s "$H/.config/gh/hosts.yml" "$H/Library/Logs/duty/risk-2026-11-30-z.log"
rd "cat ~/Library/Logs/duty/risk-*.log"; check "a glob match that is a symlink out (her gh login) is refused, nothing read" eval '[ "$RC" -eq 3 ] && ! grep -q gho_FAKE <<<"$OUT"'
rm -f "$H/Library/Logs/duty/risk-2026-11-30-z.log"
refused "cat ~/.config/gh/*.yml" "outside the folders"
refused "cat ~/*/gh/hosts.yml" "outside the folders"
printf 'aGVsbG8gcG9zdGVyLTEKcG9zdGVyLTIK\n' > "$H/Work/tasks/logs/b64.txt"
rd "cat ~/Work/tasks/logs/b64.txt | base64 -d | grep -c poster-"; check "base64 -d decodes a contents read's .content after a pipe: 2" eval '[ "$RC" -eq 0 ] && [ "$OUT" = 2 ]'
refused "cat ~/Work/tasks/logs/b64.txt | base64" "only as base64 -d"
refused "cat release/device-gate.json" "is not a full path"
OUT="$(HOME="$H" OUTCOME_READ_REPO=seq23/keepmyproof "$R" "cat ../../.config/gh/hosts.yml" 2>&1)"; RC=$?
check "with the PR's repo named, a relative path with .. is refused" eval '[ "$RC" -eq 3 ] && grep -q "not a plain path inside seq23/keepmyproof" <<<"$OUT"'
OUT="$(HOME="$H" OUTCOME_READ_REPO=seq23/keepmyproof "$R" --explain "cat release/device-gate.json | jq -r .ownerWaiver.build" 2>&1)"; RC=$?
check "with the PR's repo named, a relative path is allowed (read from GitHub, nothing local)" eval '[ "$RC" -eq 0 ]'
curl_semantics() { # the GET itself is faked (no network here): only how outcome-read treats an answer is checked
  python3 - "$R" <<'PY'
import importlib.machinery, importlib.util, io, sys
spec = importlib.util.spec_from_loader("orx", importlib.machinery.SourceFileLoader("orx", sys.argv[1])); m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
m.public_host = lambda h: None
class Opener:
    def open(self, req, timeout=None):
        raise m.urllib.error.HTTPError(req.full_url, 404, "Not Found", {}, io.BytesIO(b'{"error":"NOT_FOUND"}'))
built = []
m.urllib.request.build_opener = lambda *h: (built.append(h), Opener())[1]
ok = m.get("https://p.test/api", "a", True, False, False) == b'{"error":"NOT_FOUND"}'          # curl -s: the body
try: m.get("https://p.test/api", "a", True, False, True); ok = False                          # curl -f: unread
except m.CouldNot: pass
seen = []
m.get = lambda url, agent, follow=True, status_only=False, fail=True: (seen.append((follow, status_only, fail)), b"")[1]
m.src_curl(["-s", "https://p.test/a"], True); m.src_curl(["-fsS", "https://p.test/a"], True)
m.src_curl(["-s", "-o", "/dev/null", "-w", "%{http_code}", "https://p.test/a"], True)
m.src_curl(["-sL", "-o", "/dev/null", "-w", "%{http_code}", "https://p.test/a"], True)
ok &= seen == [(True, False, False), (True, False, True), (False, True, False), (True, True, False)]
print("" if ok else f"seen {seen}")
sys.exit(0 if ok else 1)
PY
}
check "curl as curl: without -f an error page is the reading, -f makes it unread, a page read follows a redirect and the status form does not" curl_semantics
echo "=== parse-only targets ==="
rd --targets "curl -fsSL https://site.example/about | grep -c 'href=' | wc -l"
check "only the source of a pipeline is reported" eval '[ "$RC" = 0 ] && [ "$OUT" = "host site.example" ]'
rd --targets "curl -fsSL https://raw.githubusercontent.com/o/r/main/x.json https://api.github.com/repos/z/q/issues"
check "all URLs are reported, and GitHub URLs name their repo" eval '[ "$RC" = 0 ] && [ "$OUT" = "$(printf "github o/r\ngithub z/q")" ]'
rd --targets "gh api /repos/o/r/actions/runs --jq .total_count"
check "gh API paths name their repo" eval '[ "$RC" = 0 ] && [ "$OUT" = "github o/r" ]'
rd --targets "gh api rate_limit"
check "repo-neutral GitHub API paths have no repo" eval '[ "$RC" = 0 ] && [ "$OUT" = "github -" ]'
rd --targets "cat ~/Work/tasks/logs/missing.log"
check "targets identifies a local file without opening it" eval '[ "$RC" = 0 ] && [ "$OUT" = "local $(cd "$H/Work/tasks/logs" && pwd -P)/missing.log" ]'
OUTCOME_READ_REPO=o/r rd --targets "grep -c yes config/main.json"
check "relative paths are reads from the PR repo" eval '[ "$RC" = 0 ] && [ "$OUT" = "repofile config/main.json" ]'
rd --targets "curl https://unresolvable.invalid/ | grep -c ok && touch $probe"
check "refused checks return the shared parser error and never run" eval '[ "$RC" = 3 ] && [[ "$OUT" == "not run:"* ]] && [ ! -e "$probe" ]'
rd --targets "curl https://unresolvable.invalid/"
check "asking for targets never fetches the address" eval '[ "$RC" = 0 ] && [ "$OUT" = "host unresolvable.invalid" ]'

echo "=== GitHub provenance for a reusable workflow ==="
source_repo="$W/source"; consumer_repo="$H/GitHub/consumer"
mkdir -p "$source_repo" "$consumer_repo/.github/workflows"
git -C "$source_repo" init -q
git -C "$source_repo" -c user.name=Tester -c user.email=tester@example.test commit --allow-empty -qm source
source_sha="$(git -C "$source_repo" rev-parse HEAD)"
git -C "$consumer_repo" init -q
git -C "$consumer_repo" remote add origin https://github.com/o/consumer.git
printf 'jobs:\n  validate:\n    uses: o/source/.github/workflows/validate.yml@v1\n' > "$consumer_repo/.github/workflows/ci.yml"
git -C "$consumer_repo" add .github/workflows/ci.yml
git -C "$consumer_repo" -c user.name=Tester -c user.email=tester@example.test commit -qm consumer
git -C "$consumer_repo" update-ref refs/remotes/origin/main HEAD
OUTCOME_READ_REPO=o/source rd --provenance "$source_repo" "$source_sha" "gh api repos/o/consumer/actions/runs"
check "a committed reusable workflow caller is proof of its provider's output" eval '[ "$RC" = 0 ]'
OUTCOME_READ_REPO=o/source rd --provenance "$source_repo" "$source_sha" "gh api repos/o/other/actions/runs"
check "a repo with no committed integration is foreign" eval '[ "$RC" = 6 ] && [ "$OUT" = o/other ]'
mkdir -p "$source_repo/docs"
printf 'an old incident read https://foreign.example/about and o/other\n' > "$source_repo/docs/history.txt"
printf 'see https://foreign.example/ and o/other\n' > "$source_repo/NOTES.MD"
printf 'url = "https://own.example/"\n' > "$source_repo/wrangler.toml"
git -C "$source_repo" add docs NOTES.MD wrangler.toml
git -C "$source_repo" -c user.name=Tester -c user.email=tester@example.test commit -qm mentions
mention_sha="$(git -C "$source_repo" rev-parse HEAD)"
OUTCOME_READ_REPO=o/source rd --provenance "$source_repo" "$mention_sha" "curl -fsS https://foreign.example/about"
check "a host mentioned only in documentation is foreign" eval '[ "$RC" = 6 ] && [ "$OUT" = foreign.example ]'
OUTCOME_READ_REPO=o/source rd --provenance "$source_repo" "$mention_sha" "gh api repos/o/other/actions/runs"
check "a repo mentioned only in documentation is foreign" eval '[ "$RC" = 6 ] && [ "$OUT" = o/other ]'
OUTCOME_READ_REPO=o/source rd --provenance "$source_repo" "$mention_sha" "curl -fsS https://own.example/"
check "a host named in committed configuration is owned" eval '[ "$RC" = 0 ]'
mkdir "$source_repo/no-checkout"
OUTCOME_READ_REPO=o/source rd --provenance "$source_repo/no-checkout" "$source_sha" "gh api repos/o/other/actions/runs"
check "a directory inside another checkout cannot establish provenance" eval '[ "$RC" = 7 ]'

echo "=== a short count that does not show a break (21 Dec 2026: 7 NOT WORKING lines in her email, all 7 fine) ==="
sheet="$H/Work/tasks/logs/short-gap.md"; mkdir -p "$H/Work/tasks/logs"
printf 'uses: seq23/search-loop/.github/workflows/search-loop.yml@v1.26.0\nuses: actions/checkout@v6.0.1\n' > "$sheet"
rd --floor 1 0000000 "cat $sheet | grep -c v1.25.0"
check "the pin was upgraded since: inconclusive, naming the newer version" eval '[ "$RC" = 5 ] && grep -q "moved on to v1.26.0" <<<"$OUT"'
rd --floor 1 0000000 "cat $sheet | grep -c 'v1\.25\.0'"
check "…an escaped version reads the same" eval '[ "$RC" = 5 ]'
rd --floor 1 0000000 "cat $sheet | grep -c v1.27.0"
check "an OLDER pin than the one promised is still a plain 0" eval '[ "$RC" = 0 ] && [ "$OUT" = 0 ]'
rd --floor 1 0000000 "cat $sheet | grep -c v2.0.0"
check "another tool's higher major version is not this pin's upgrade" eval '[ "$RC" = 0 ] && [ "$OUT" = 0 ]'
rd --floor 1 0000000 "grep -c OUTCOME-SEEN $sheet"
check "an event nobody has recorded: inconclusive, not broken" eval '[ "$RC" = 5 ] && grep -q "may simply not have happened" <<<"$OUT"'
rd --floor 1 0000000 "grep -c nothing-like-this $sheet"
check "any other word missing from a file is still a plain 0" eval '[ "$RC" = 0 ] && [ "$OUT" = 0 ]'
rd "cat $sheet | grep -c v1.25.0"
check "without --floor nothing changes: the count is printed" eval '[ "$RC" = 0 ] && [ "$OUT" = 0 ]'
check "a redirect to another page is named; www and a trailing slash are the same page" python3 - "$R" <<'PY'
import importlib.machinery, importlib.util, sys
loader = importlib.machinery.SourceFileLoader("outcome_read", sys.argv[1])
m = importlib.util.module_from_spec(importlib.util.spec_from_loader("outcome_read", loader)); sys.dont_write_bytecode = True; loader.exec_module(m)
assert m.moved_to("https://a.co/cards/new", "https://a.co/cards") == "a.co/cards"
assert m.moved_to("https://a.co/x", "https://www.a.co/x/") is None
assert m.moved_to("https://a.co/x", "https://a.co/x") is None
assert "a.co/cards" in m.short_gap([["curl", "-s"], ["grep", "-c", "new"]], b"", [("https://a.co/cards/new", "a.co/cards")])
assert m.short_gap([["curl", "-s"], ["grep", "-c", "new"]], b"", []) is None
PY

echo "=== 28 Dec 2026: a failed run of a workflow since switched off is not a live failure (approvalprep #264) ==="
switched_off() {   # the whole program, as post-land-check runs it; only the GET is faked
  python3 - "$R" <<'PY'
import contextlib, importlib.machinery, importlib.util, io, json, sys
loader = importlib.machinery.SourceFileLoader("orw", sys.argv[1]); sys.dont_write_bytecode = True
m = importlib.util.module_from_spec(importlib.util.spec_from_loader("orw", loader)); loader.exec_module(m)
# The check approvalprep #264 declared, with a counting stage that needs no jq.
check = "gh api repos/o/r/actions/workflows/social.yml/runs | grep -c '\"conclusion\": \"success\"'"
state, conclusion = [""], [""]
def fake(url, agent, follow=True, status_only=False, fail=True, merge_read=False):
    if url.endswith("/actions/workflows/social.yml/runs"):
        return json.dumps({"workflow_runs": [{"status": "completed", "conclusion": conclusion[0], "id": 42, "workflow_id": 7}]}).encode()
    if url.endswith("/actions/workflows/7"):
        if state[0] == "unreadable": raise m.CouldNot("HTTP 500")
        return b"<html>" if state[0] == "junk" else json.dumps({"state": state[0]} if state[0] else {}).encode()
    if url.endswith("/actions/runs/42/jobs?filter=latest&per_page=100"):
        return json.dumps({"jobs": [{"steps": [{"name": "Send receipts", "conclusion": "failure"}]}]}).encode()
    if "/commits/" in url:
        return json.dumps({"files": []}).encode()
    raise AssertionError(url)
m.get = fake
bad = []
for now, ran, want, words in (
    ("disabled_manually", "failure", 5, "switched off"),
    ("disabled_manually", "timed_out", 5, "switched off"),
    ("active", "failure", 0, "0"),                 # still a counted shortfall: post-land-check FAILs it
    ("disabled_inactivity", "failure", 0, "0"),    # nobody chose that stop
    ("unreadable", "failure", 4, "could not read"),
    ("junk", "failure", 5, "readable workflow execution evidence"),
    ("", "failure", 5, "readable workflow execution evidence"),
):
    state[0], conclusion[0] = now, ran
    out = io.TextIOWrapper(io.BytesIO())
    with contextlib.redirect_stdout(out):
        rc = m.main(["--floor", "1", "a" * 40, check]); out.flush()
    said = out.buffer.getvalue().decode().strip()
    if rc != want or words not in said: bad.append(f"{now}/{ran}: rc {rc} not {want}: {said[:200]}")
print("; ".join(bad))
sys.exit(1 if bad else 0)
PY
}
OUT="$(switched_off 2>&1)"; RC=$?
check "a switched-off workflow's failed run is could-not-check (switched off); an active one still counts" [ "$RC" -eq 0 ]

echo "=== 24 Dec 2026: a check proves what runs: no source line, file list, sheet, hand-off or claude.ai page ==="
mkdir -p "$H/Work/tasks/lessons" "$H/Work/tasks/measure"
printf 'x\n' > "$H/HANDOFF.md"; printf 'x\n' > "$H/Work/tasks/post-land-checks.md"; printf 'x\n' > "$H/bin/tool"
printf 'x\n' > "$H/Work/tasks/lessons/l.log"; printf 'x\n' > "$H/Work/tasks/measure/m.log"
refused "grep -c x ~/HANDOFF.md" "rewritten by every session"
refused "grep -c x ~/Work/tasks/post-land-checks.md" "is a task sheet"
refused "cat ~/Work/tasks/*.md" "is a task sheet"
refused "ls ~/Work/tasks" "is a task sheet"
refused "cat ~/Work/tasks/logs/../post-land-checks.md" "is a task sheet"
refused "grep -c x ~/bin/tool" "installed source"
refused "ls ~/bin" "installed source"
rd "cat ~/Work/tasks/lessons/l.log ~/Work/tasks/measure/m.log | grep -c x"; check "a job's own output under tasks/lessons and tasks/measure is still read: 2" eval '[ "$RC" -eq 0 ] && [ "$OUT" = 2 ]'
refused "curl -s https://claude.ai/artifact/abc" "claude.ai page"
refused "curl -sL https://www.claude.ai/code/artifact/abc" "claude.ai page"
refused "curl -s https://page.claude.site/x" "claude.ai page"
for c in "gh api repos/o/r/pulls/5/files --jq length" "gh api repos/o/r/commits/abc1234 --jq .files" "gh api repos/o/r/commits/main" \
  "curl -s https://api.github.com/repos/o/r/compare/a...b" "gh api repos/o/r/git/trees/main?recursive=1" \
  "curl -sL https://github.com/o/r/pull/5/files" "curl -sL https://github.com/o/r/pull/5.diff" "curl -sL https://github.com/o/r/commit/abc1234.patch" \
  "curl -sL https://patch-diff.githubusercontent.com/raw/o/r/pull/5.diff"; do refused "$c" "file list is not live proof"; done
for c in "curl -s https://raw.githubusercontent.com/o/r/main/src/app.ts" "curl -s https://raw.githubusercontent.com/o/r/refs/heads/main/disk-sweep.sh" \
  "gh api repos/o/r/contents/disk-sweep.sh" "gh api repos/o/r/contents/outcome%2Dread.py" "curl -sL https://github.com/o/r/blob/main/README.md" \
  "gh api repos/o/r/readme" "curl -s https://raw.githubusercontent.com/o/r/main/outcome-read" \
  "curl -s https://raw.githubusercontent.com/o/r/main/docs/WORKING_RULES.md"; do refused "$c" "source file in a repo is not live proof"; done
for c in "grep -c x disk-sweep.sh" "grep -c x outcome-read" "grep -c x .github/workflows/ci.yml" "grep -c x docs/OPERATIONS.md"; do
  OUTCOME_READ_REPO=o/r rd --explain "$c"; check "a source file named from the PR's repo is refused: $c" eval '[ "$RC" -eq 3 ] && grep -q "source file in a repo is not live proof" <<<"$OUT"'
done
for c in "gh api repos/o/r/commits/main/check-runs" "gh api 'repos/o/r/commits?path=src/app.ts&per_page=1'" "gh api repos/o/r/pulls?state=all" \
  "gh api repos/o/r/contents/templates/new-site" "curl -s https://raw.githubusercontent.com/o/r/main/data/listings.json" \
  "curl -s https://raw.githubusercontent.com/seq23/boss-os/main/docs/WORKING_RULES.md" "gh api repos/seq23/boss-os/contents/docs/WORKING_RULES.md" \
  "curl -sL https://github.com/o/r/pull/5" "curl -s https://site.example/pricing.html"; do
  rd --explain "$c"; check "still a live reading: $c" [ "$RC" -eq 0 ]
done
OUTCOME_READ_REPO=seq23/boss-os rd --explain "grep -c x docs/WORKING_RULES.md"; check "her published rules page stays readable from a boss-os PR" [ "$RC" -eq 0 ]
# --explain reads nothing and is what `land --check` asks, so it must refuse the same things on its own.
for c in "gh api repos/o/r/pulls/5/files --jq length" "gh api repos/o/r/contents/disk-sweep.sh" "curl -s https://claude.ai/artifact/abc"; do
  rd --explain "$c"; check "--explain refuses it too, before anything is read: $c" eval '[ "$RC" -eq 3 ] && grep -q "^not run: " <<<"$OUT"'
done
merge_and_answers() { # the network is faked: what outcome-read does with GitHub's answers, and with a redirect
  python3 - "$R" <<'PY'
import contextlib, importlib.machinery, importlib.util, io, json, sys
loader = importlib.machinery.SourceFileLoader("orm", sys.argv[1]); sys.dont_write_bytecode = True
m = importlib.util.module_from_spec(importlib.util.spec_from_loader("orm", loader)); loader.exec_module(m)
m.public_host = lambda h: None; m.REPO = "o/r"
bad = []
# A redirect to a claude.ai page or a source file is refused like the address itself.
for to in ("https://claude.ai/login", "https://raw.githubusercontent.com/o/r/main/app.ts"):
    try:
        m.Redirects().redirect_request(m.urllib.request.Request("https://a.example/x"), io.BytesIO(), 302, "Found", {}, to); bad.append("followed " + to)
    except m.Refuse: pass
# The contents API answers a file as an object and a folder as a list: with no extension only the folder is read.
class Answer(io.BytesIO):
    status = 200
    def __exit__(self, *a): return False
    def geturl(self): return self.url
body = [b""]
class Opener:
    def open(self, req, timeout=None):
        answer = Answer(body[0]); answer.url = req.full_url
        return answer
real_build, m.urllib.request.build_opener = m.urllib.request.build_opener, lambda *h: Opener()
body[0] = b'{"type":"file","content":""}'
try: m.get("https://api.github.com/repos/o/r/contents/outcome%2Dread", "a"); bad.append("read a script with no extension")
except m.Refuse: pass
body[0] = b'[{"name":"a"}]'
if m.get("https://api.github.com/repos/o/r/contents/templates", "a") != body[0]: bad.append("a folder listing was not read")
# The merge's own lines: a data file the checked merge changed reads back what the merge wrote.
changed, asked = [], []
def fake(url, agent, follow=True, status_only=False, fail=True, merge_read=False):
    if merge_read:
        asked.append(url)
        if changed and changed[0] == "junk": return b"<html>"
        return json.dumps({"files": [{"filename": f} for f in changed]}).encode()
    return b'{"build": 7}\n'
m.get = fake
sha = "a" * 40
def run(*args):
    m.READS.clear()
    out = io.TextIOWrapper(io.BytesIO())
    with contextlib.redirect_stdout(out):
        rc = m.main(list(args)); out.flush()
    return rc, out.buffer.getvalue().decode()
check = "cat release/gate.json | grep -c build"
for files, argv, want in (
    (["release/gate.json"], ("--floor", "1", sha, check), 3),
    (["src/app.ts"], ("--floor", "1", sha, check), 0),
    (["junk"], ("--floor", "1", sha, check), 4),
    (["x"] * 300, ("--floor", "1", sha, check), 4),
    (["release/gate.json"], (check,), 0),
    (["release/gate.json"], ("--floor", "1", sha, "curl -s https://api.github.com/repos/o/r/contents/release | grep -c build"), 3),
    (["release/gate.json"], ("--floor", "1", sha, "curl -s https://api.github.com/repos/o/other/contents/release | grep -c build"), 0),
):
    changed[:] = files
    rc, out = run(*argv)
    if rc != want: bad.append(f"{files[:1]} {argv[-1]}: rc {rc} not {want}: {out[:200]}")
if not asked or not asked[0].startswith(f"https://api.github.com/repos/o/r/commits/{sha}"): bad.append(f"asked {asked[:1]}")
print("; ".join(bad))
sys.exit(1 if bad else 0)
PY
}
OUT="$(merge_and_answers 2>&1)"; RC=$?
check "redirects, extension-less contents and the merge's own files are refused; other reads are not" [ "$RC" -eq 0 ]

echo "outcome-read: $passes ok, $fails failed"
[ "$fails" -eq 0 ]

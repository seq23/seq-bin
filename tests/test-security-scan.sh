#!/bin/bash
# The weekly security scan (security-scan/*.sh) must catch what it claims and must never pass while seeing nothing.
# Everything runs on fixtures in a temp folder: planted traps in throwaway git repos, fake GitHub answers, and two
# local web servers on 127.0.0.1 (closed at the end). No network, no real key. Fixture keys are built at run time,
# so no full key shape is ever written into this repo.
# Proves: T1 T2 T2b T3 T4 T5 are each caught with repo, file and line; a guarded route and an authed admin route are
# NOT flagged; the allowlist clears a hit and an unused entry is noted; a bad or missing allowlist, an empty root and
# a root under the floor are exit 3 (never a pass); no key value is ever printed. github-alerts: an OFF feature, an
# open alert, an unreadable feature (exit 3) and an empty repo list (exit 3), and no alert value printed. site-probe:
# exposed .env and .git/config, admin with no login, a key and a source map in a bundle, CORS *, missing headers
# are caught; a single-page app that answers 200 to everything is NOT flagged; a closed port is exit 3.
set -u
# The scripts print counts only in CI, so the checks below that read each finding run locally-shaped (--detail); the CI-mode section sets CI itself.
unset CI GITHUB_ACTIONS GH_TOKEN GITHUB_TOKEN
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TS="$ROOT/security-scan/trap-scan.sh"; GA="$ROOT/security-scan/github-alerts.sh"; SP="$ROOT/security-scan/site-probe.sh"
T=$(mktemp -d); SRV1=""; SRV2=""
cleanup() { [ -z "$SRV1" ] || { kill "$SRV1"; wait "$SRV1"; } 2>/dev/null; [ -z "$SRV2" ] || { kill "$SRV2"; wait "$SRV2"; } 2>/dev/null; rm -rf "$T"; }
trap cleanup EXIT
fail=0; ok(){ echo "  ok   $1"; }; bad(){ echo "  FAIL $1"; fail=1; }
has() { grep -qE "$2" "$1" && ok "$3" || { bad "$3 (wanted: $2)"; sed 's/^/       | /' "$1" | head -12; }; }
hasnt() { grep -qE "$2" "$1" && { bad "$3 (found: $2)"; grep -E "$2" "$1" | head -3 | sed 's/^/       | /'; } || ok "$3"; }
code() { [ "$1" = "$2" ] && ok "$3" || bad "$3 (exit $1, wanted $2)"; }

# fixture secrets, assembled here so this file never holds a whole key shape
LIVE="sk_li""ve_$(printf 'Q%.0s' $(seq 1 26))"
RK="rk_li""ve_$(printf 'Z%.0s' $(seq 1 26))"
PKT="pk_te""st_$(printf 'T%.0s' $(seq 1 26))"
mk() { # mk NAME : an empty repo with one branch
  mkdir -p "$T/root/$1"; git -C "$T/root/$1" init -q -b main; git -C "$T/root/$1" config user.email t@example.invalid; git -C "$T/root/$1" config user.name t
}
commit() { git -C "$T/root/$1" add -A; git -C "$T/root/$1" commit -q -m "$2"; }

echo "== trap-scan"
mk fx-bad
printf 'module.exports = { productionBrowserSourceMaps: true }\n' >"$T/root/fx-bad/next.config.js"
mkdir -p "$T/root/fx-bad/src" "$T/root/fx-bad/functions/api/admin"
printf 'export const KEY = "%s";\n' "$LIVE" >"$T/root/fx-bad/src/config.js"
printf 'SECRET_TOKEN=abc\nNEXT_PUBLIC_URL=https://x.invalid\n' >"$T/root/fx-bad/.env"
cat >"$T/root/fx-bad/functions/api/ask.js" <<'EOF'
export async function onRequestPost({ request }) {
  const r = await fetch("https://api.anthropic.com/v1/messages", { method: "POST", body: await request.text() });
  return new Response(await r.text());
}
EOF
cat >"$T/root/fx-bad/functions/api/admin/users.js" <<'EOF'
export async function onRequestGet({ env }) {
  return new Response(JSON.stringify(await env.DB.prepare("select * from users").all()));
}
EOF
GOOG="AI""za$(printf 'G%.0s' $(seq 1 35))"
printf '      "resolved": "https://x.invalid/a.tgz?key=%s",\n' "$GOOG" >"$T/root/fx-bad/package-lock.json"
printf 'const old = "%s";\n' "$RK" >"$T/root/fx-bad/old.js"
commit fx-bad "add old key"
git -C "$T/root/fx-bad" rm -q old.js; commit fx-bad "remove old key"

mk fx-good
mkdir -p "$T/root/fx-good/functions/api/admin"
cat >"$T/root/fx-good/functions/api/ask.js" <<'EOF'
export async function onRequestPost({ request, env }) {
  if (!(await env.LIMITER.limit({ key: "ip" })).success) return new Response("slow down", { status: 429 }); // rate limit
  const r = await fetch("https://api.anthropic.com/v1/messages", { method: "POST", body: await request.text() });
  return new Response(await r.text());
}
EOF
cat >"$T/root/fx-good/functions/api/admin/users.js" <<'EOF'
export async function onRequestGet({ request, env }) {
  if (request.headers.get("authorization") !== env.ADMIN_PASSCODE) return new Response("no", { status: 401 });
  return new Response("ok");
}
EOF
printf 'export function helper() { return 1 }\n' >"$T/root/fx-good/index.js"
printf '      "integrity": "sha512-%s%s==",\n' "$(printf 'E%.0s' $(seq 1 47))" "$GOOG" >"$T/root/fx-good/package-lock.json"
commit fx-good "good"

mk fx-wall
mkdir -p "$T/root/fx-wall/functions/admin" "$T/root/fx-wall/functions/_lib"
printf 'import { guard } from "./_lib/guard.js";\nexport const onRequest = guard;\n' >"$T/root/fx-wall/functions/_middleware.js"
printf 'export async function guard({ request, env, next }) {\n  if (request.headers.get("cookie") !== env.SESSION) return new Response("no", { status: 401 });\n  return next();\n}\n' >"$T/root/fx-wall/functions/_lib/guard.js"
printf 'export async function onRequestGet({ env }) { return new Response(JSON.stringify(await env.DB.prepare("select 1").all())); }\n' >"$T/root/fx-wall/functions/admin/list.js"
commit fx-wall "admin walled by a middleware that hands over to a guard"

mk fx-allow
mkdir -p "$T/root/fx-allow/src"
printf 'export const KEY = "%s";\n' "$LIVE" >"$T/root/fx-allow/src/probe.js"
commit fx-allow "known false positive"

printf '' >"$T/empty.tsv"
printf 'fx-allow\tsrc/probe.js\tfixture: a probe that only checks the key prefix\n' >"$T/allow-ok.tsv"
printf 'fx-allow\tsrc/probe.js\tfixture: a probe that only checks the key prefix\nfx-gone\tnothing.js\tthis file is gone\n' >"$T/allow-unused.tsv"
printf 'fx-allow\tsrc/probe.js\n' >"$T/allow-bad.tsv"

bash "$TS" --detail --root "$T/root" --allowlist "$T/empty.tsv" --no-fetch --min-repos 4 >"$T/o1" 2>&1; rc=$?
code $rc 1 "trap-scan on the planted fixture exits 1"
has "$T/o1" '^T1 fx-bad next\.config\.js:1 ' "T1 caught: source maps on"
has "$T/o1" '^T2 fx-bad src/config\.js:1 .*sk_live_' "T2 caught: a live Stripe key shape in tracked code"
has "$T/o1" '^T2 fx-bad package-lock\.json:1 .*AIza' "T2 caught: a real key shape in a lock file, outside a checksum"
hasnt "$T/o1" 'fx-good package-lock\.json' "a checksum line that spells a key's first letters is not a key"
has "$T/o1" '^T2b fx-bad old\.js:[0-9a-f]+ .*rk_live_' "T2b caught: a key added in history and deleted from main"
has "$T/o1" '^T3 fx-bad \.env:1 .*SECRET_TOKEN' "T3 caught: a tracked .env with a private name"
has "$T/o1" '^T4 fx-bad functions/api/ask\.js:[0-9]+ ' "T4 caught: a paid endpoint with no rate limit"
has "$T/o1" '^T5 fx-bad functions/api/admin/users\.js:[0-9]+ ' "T5 caught: an admin route with no auth"
hasnt "$T/o1" '^T[0-9b]+ fx-good ' "the guarded paid route and the authed admin route are not flagged"
hasnt "$T/o1" "^T[0-9b]+ fx-wall " "an admin route behind a middleware wall (via an imported guard) is not flagged"
hasnt "$T/o1" 'QQQQQQQQ|ZZZZZZZZ' "no key value is printed"
hasnt "$T/o1" 'NAMED STOP' "no stop on a normal run"
has "$T/o1" '^trap-scan: 4 repos read' "the summary says how many repos were read"

bash "$TS" --detail --root "$T/root" --allowlist "$T/allow-ok.tsv" --no-fetch --min-repos 3 >"$T/o2" 2>&1
hasnt "$T/o2" '^T2 fx-allow ' "the allowlist clears the known false positive"
has "$T/o2" '1 cleared by the allowlist' "the summary counts what the allowlist cleared"
has "$T/o2" '^T2 fx-bad src/config\.js' "the allowlist clears only its own repo and path"
bash "$TS" --detail --root "$T/root" --allowlist "$T/allow-unused.tsv" --no-fetch --min-repos 3 >"$T/o3" 2>&1
has "$T/o3" '^note: allowlist entry fx-gone nothing\.js matched nothing' "an allowlist entry that matches nothing is noted"
bash "$TS" --detail --root "$T/root" --allowlist "$T/allow-bad.tsv" --no-fetch --min-repos 3 >"$T/o4" 2>&1; rc=$?
code $rc 3 "an allowlist line with no reason is exit 3"; has "$T/o4" 'NAMED STOP \[ALLOWLIST_BAD\]' "...and names ALLOWLIST_BAD"
bash "$TS" --detail --root "$T/root" --allowlist "$T/nope.tsv" --no-fetch >"$T/o5" 2>&1; rc=$?
code $rc 3 "a missing allowlist is exit 3"; has "$T/o5" 'NAMED STOP \[ALLOWLIST_MISSING\]' "...and names ALLOWLIST_MISSING"
mkdir -p "$T/emptyroot/notarepo"
bash "$TS" --detail --root "$T/emptyroot" --allowlist "$T/empty.tsv" --no-fetch >"$T/o6" 2>&1; rc=$?
code $rc 3 "a root with no repo is exit 3, never clean"; has "$T/o6" 'NAMED STOP \[READ_NOTHING\]' "...and names READ_NOTHING"
bash "$TS" --detail --root "$T/root" --allowlist "$T/empty.tsv" --no-fetch --min-repos 20 >"$T/o7" 2>&1; rc=$?
code $rc 3 "3 repos read against a floor of 20 is exit 3"; has "$T/o7" 'NAMED STOP \[BELOW_FLOOR\]' "...and names BELOW_FLOOR"
mk fx-clean; printf 'x\n' >"$T/root/fx-clean/a.txt"; commit fx-clean "c"
bash "$TS" --detail --root "$T/root" --allowlist "$T/empty.tsv" --no-fetch --repo fx-clean --min-repos 1 >"$T/o8" 2>&1; rc=$?
code $rc 0 "a clean repo is exit 0"

echo "== github-alerts"
F="$T/ga"; mkdir -p "$F"
printf 'r-bad\tPUBLIC\nr-ok\tPUBLIC\nr-unread\tPUBLIC\n' >"$F/repos.tsv"
SECRETVAL="FAKE-ALERT-VALUE-$(printf '7%.0s' $(seq 1 12))"
printf 'HTTP/2.0 200 OK\n\n[{"secret_type":"stripe_api_key","secret":"%s","first_location_detected":{"path":"src/x.js"}}]\n' "$SECRETVAL" >"$F/r-bad.secret.http"
printf 'HTTP/2.0 200 OK\n\n[]\n' >"$F/r-bad.dependabot.http"
printf 'HTTP/2.0 404 Not Found\n\n{"message":"no analysis found"}\n' >"$F/r-bad.code.http"
for f in secret dependabot code; do printf 'HTTP/2.0 200 OK\n\n[]\n' >"$F/r-ok.$f.http"; done
printf 'HTTP/2.0 403 Forbidden\n\n{"message":"Resource not accessible by integration"}\n' >"$F/r-unread.secret.http"
printf 'HTTP/2.0 200 OK\n\n[]\n' >"$F/r-unread.dependabot.http"; printf 'HTTP/2.0 200 OK\n\n[]\n' >"$F/r-unread.code.http"
GA_FAKE_DIR="$F" bash "$GA" --detail --repo r-ok --min-repos 1 >"$T/g1" 2>&1; rc=$?
code $rc 0 "a repo with everything on and no alert is exit 0"
GA_FAKE_DIR="$F" bash "$GA" --detail --repo r-bad --min-repos 1 >"$T/g2" 2>&1; rc=$?
code $rc 1 "an open alert and an OFF feature are exit 1"
has "$T/g2" '^GA r-bad: secret-scanning 1 open alert' "the open secret-scanning alert is reported"
has "$T/g2" '^GA r-bad: code-scanning is OFF' "a feature that is OFF is a finding, not a silent skip"
hasnt "$T/g2" "$SECRETVAL" "the alert's secret value is never printed"
GA_FAKE_DIR="$F" bash "$GA" --detail --repo r-unread --min-repos 1 >"$T/g3" 2>&1; rc=$?
code $rc 3 "a feature the token cannot read is exit 3"; has "$T/g3" 'NAMED STOP \[ALERTS_UNREAD\]' "...and names ALERTS_UNREAD"
has "$T/g3" 'secret-scanning UNREAD' "...and says which feature was not read"
# no token: the built-in Actions token (ghs_...) reads no other repo's alerts, so the answer is "NOT READ", never a pass, never red
FAKETOK="ghs_FAKE$(printf 'z%.0s' $(seq 1 20))"
GH_TOKEN="$FAKETOK" GA_FAKE_DIR="$F" bash "$GA" --repo r-ok --min-repos 1 >"$T/g3a" 2>&1; rc=$?
code $rc 4 "only the built-in Actions token is exit 4, not 0 and not 3"
has "$T/g3a" '^alerts: NOT READ \(no token\)$' "...and the cell says alerts: NOT READ (no token)"
has "$T/g3a" 'NAMED STOP \[ALERTS_NOT_READ\]' "...and names ALERTS_NOT_READ"
hasnt "$T/g3a" 'repos read|clean result' "...and reports no repo count that could be read as a pass"
hasnt "$T/g3a" "$FAKETOK" "...and never prints the token"
GITHUB_TOKEN="$FAKETOK" GA_FAKE_DIR="$F" bash "$GA" --repo r-ok --min-repos 1 >"$T/g3b" 2>&1; rc=$?
code $rc 4 "the built-in token in GITHUB_TOKEN is exit 4 too"
GH_TOKEN="github_pat_FAKE" GA_FAKE_DIR="$F" bash "$GA" --repo r-ok --min-repos 1 >"$T/g3c" 2>&1; rc=$?
code $rc 0 "a real token (not ghs_) reads as before: exit 0 on a clean repo"
GH_TOKEN="github_pat_FAKE" GA_FAKE_DIR="$F" bash "$GA" --detail --repo r-unread --min-repos 1 >"$T/g3d" 2>&1; rc=$?
code $rc 3 "a real token that cannot read a feature is still red (exit 3)"
WF="$ROOT/.github/workflows/security-scan.yml"
has "$WF" '4\) echo "NOTE alerts: NOT READ \(no token\)' "the workflow's gate does not fail on exit 4 and says NOT READ"
has "$WF" '"\*\*alerts: NOT READ \(no token\)\.\*\*' "the summary carries the NOT READ cell for exit 4"

echo "== scan gate (a late run still scans; a dropped 03:00 run is made up and red)"
GATE="$ROOT/security-scan/scan-gate.sh"; mkdir -p "$T/gbin"
printf '#!/bin/sh\n[ -n "$GH_STUB_FAIL" ] && exit 1\ncat "$GH_STUB_RUNS"\n' >"$T/gbin/gh"; chmod +x "$T/gbin/gh"
gate() { # $1 the cron that fired  $2 runs JSON -> $T/gout
  : >"$T/gout"; printf '%s' "$2" >"$T/gruns.json"
  PATH="$T/gbin:$PATH" GH_STUB_RUNS="$T/gruns.json" GH_STUB_FAIL="${GH_STUB_FAIL:-}" GITHUB_OUTPUT="$T/gout" \
    CRON="$1" CHECK_CRON='0 12 * * 0' RUN_ID=9 GITHUB_REPOSITORY=o/r bash "$GATE" >"$T/glog" 2>&1
  tr '\n' ' ' <"$T/gout" >"$T/gres"
}
run_row() { # $1 id  $2 age in seconds  $3 status  $4 conclusion
  jq -nc --argjson id "$1" --argjson age "$2" --arg s "$3" --arg c "$4" '{databaseId: $id, createdAt: ((now - $age) | floor | todate), status: $s, conclusion: $c}'
}
is() { [ "$(cat "$T/gres")" = "$1" ] && ok "$2" || { bad "$2 (got: $(cat "$T/gres"))"; sed 's/^/       | /' "$T/glog" | head -5; }; }
gate '0 3 * * 0' '[]'; is "go=yes " "the 03:00 cron scans whatever hour it starts (the gate reads no clock)"
gate '' '[]'; is "go=yes " "a manual run scans"
gate '0 12 * * 0' "[$(run_row 8 32400 completed success)]"; is "go=no " "the noon check stands down when the 03:00 run scanned"
gate '0 12 * * 0' "[$(run_row 8 32400 completed failure)]"; is "go=no " "...and when it ran red (already visible)"
gate '0 12 * * 0' "[$(run_row 8 60 in_progress '')]"; is "go=no " "...and while it is still running"
gate '0 12 * * 0' '[]'; is "go=yes missed=yes " "no 03:00 run: the noon check scans and marks the run red"
gate '0 12 * * 0' "[$(run_row 9 60 in_progress '')]"; is "go=yes missed=yes " "the noon check never counts itself"
gate '0 12 * * 0' "[$(run_row 8 604800 completed success)]"; is "go=yes missed=yes " "last week's run does not count"
gate '0 12 * * 0' "[$(run_row 8 32400 completed cancelled)]"; is "go=yes missed=yes " "a cancelled run scanned nothing"
GH_STUB_FAIL=1 gate '0 12 * * 0' "[$(run_row 8 32400 completed success)]"; is "go=yes missed=yes " "an unreadable run list is never taken as scanned"
crons="$(grep -E "^ *- cron:" "$WF" | wc -l | tr -d ' ')"; zones="$(grep -cE "^ *timezone: America/Chicago" "$WF")"
[ "$crons" = 2 ] && [ "$zones" = 2 ] && ok "both crons are Central time by GitHub's timezone key" || bad "both crons are Central time by GitHub's timezone key (crons $crons, zones $zones)"
has "$WF" "^ *- cron: '0 12 \* \* 0'" "the noon cron exists"
has "$WF" "CHECK_CRON: '0 12 \* \* 0'" "...and the gate is told the same one"
has "$WF" 'run: bash security-scan/scan-gate.sh' "the workflow runs the gate"
has "$WF" 'outputs\.missed.*SCAN_MISSED.*bad=1' "a made-up run ends red"
! grep -q '%H' "$WF" && ok "no step reads the clock hour" || bad "no step reads the clock hour"
printf '' >"$F/repos.tsv"
GA_FAKE_DIR="$F" bash "$GA" --detail --min-repos 1 >"$T/g4" 2>&1; rc=$?
code $rc 3 "no repo listed is exit 3, never clean"; has "$T/g4" 'NAMED STOP \[NO_REPO_LIST\]' "...and names NO_REPO_LIST"
printf 'r-bad\tPUBLIC\nr-ok\tPUBLIC\n' >"$F/repos.tsv"
GA_FAKE_DIR="$F" bash "$GA" --detail --min-repos 5 >"$T/g5" 2>&1; rc=$?
code $rc 3 "2 repos read against a floor of 5 is exit 3"; has "$T/g5" 'NAMED STOP \[BELOW_FLOOR\]' "...and names BELOW_FLOOR"
printf 'r-arch\tPUBLIC\n' >"$F/repos.tsv"
printf 'HTTP/2.0 200 OK\n\n[]\n' >"$F/r-arch.secret.http"; printf 'HTTP/2.0 200 OK\n\n[]\n' >"$F/r-arch.code.http"
printf 'HTTP/2.0 403 Forbidden\n\n{"message":"Dependabot alerts are not available for archived repositories."}\n' >"$F/r-arch.dependabot.http"
GA_FAKE_DIR="$F" bash "$GA" --detail --repo r-arch --min-repos 1 >"$T/g6" 2>&1; rc=$?
code $rc 0 "an archived repo (GitHub refuses Dependabot there) is a note, not unread and not a finding"; has "$T/g6" 'note: archived repo' "...and the note says why"

echo "== site-probe"
cat >"$T/srv.py" <<'EOF'
import sys, http.server
mode, portfile, live, pkt = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
HDRS = {"Content-Security-Policy": "default-src 'self'", "X-Content-Type-Options": "nosniff",
        "X-Frame-Options": "DENY", "Referrer-Policy": "no-referrer"}
INDEX = b'<html><head><script src="/app.js"></script></head><body>home</body></html>'
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def send(self, code, body, ctype="text/html", extra=None, hdrs=True):
        self.send_response(code); self.send_header("Content-Type", ctype); self.send_header("Content-Length", str(len(body)))
        if hdrs:
            for k, v in HDRS.items(): self.send_header(k, v)
        for k, v in (extra or {}).items(): self.send_header(k, v)
        self.end_headers(); self.wfile.write(body)
    def do_GET(self):
        p = self.path.split("?")[0]
        if mode == "spa":
            if p == "/app.js": return self.send(200, b"console.log('clean bundle')", "application/javascript")
            # a single-page app answers every path with its home page; that page happens to hold look-alike signatures and allows any origin
            return self.send(200, INDEX + b"\nSECRET_KEY=abc\nwp-content\n", extra={"Access-Control-Allow-Origin": "*"})
        if p == "/": return self.send(200, INDEX, hdrs=False)
        if p == "/app.js": return self.send(200, ('var k="%s";var p="%s";fetch("/api/data");' % (live, pkt)).encode(), "application/javascript")
        if p == "/app.js.map": return self.send(200, b'{"version":3,"sources":["a.js"]}', "application/json")
        if p == "/.env": return self.send(200, b"SECRET_KEY=abc\nOTHER=1\n", "text/plain")
        if p == "/.git/config": return self.send(200, b"[core]\n\trepositoryformatversion = 0\n", "text/plain")
        if p == "/admin": return self.send(200, b"<html>Admin dashboard: all customers and orders listed here</html>")
        if p == "/api/data": return self.send(200, b'{"rows":[1,2,3]}', "application/json", {"Access-Control-Allow-Origin": "*"})
        return self.send(404, b"not found")
s = http.server.HTTPServer(("127.0.0.1", 0), H)
open(portfile, "w").write(str(s.server_address[1]))
s.serve_forever()
EOF
python3 -I "$T/srv.py" bad "$T/port1" "$LIVE" "$PKT" & SRV1=$!
python3 -I "$T/srv.py" spa "$T/port2" "$LIVE" "$PKT" & SRV2=$!
for _ in $(seq 1 50); do [ -s "$T/port1" ] && [ -s "$T/port2" ] && break; sleep 0.1; done
P1=$(cat "$T/port1" 2>/dev/null); P2=$(cat "$T/port2" 2>/dev/null)
[ -n "$P1" ] && [ -n "$P2" ] && ok "two local fixture servers are up" || bad "the fixture servers did not start"

bash "$SP" --detail --domain "127.0.0.1:$P1" --scheme http --delay 0 >"$T/s1" 2>&1; rc=$?
code $rc 1 "site-probe on the planted site exits 1"
has "$T/s1" 'FAIL exposed: /\.env serves an \.env file' "an exposed .env is caught"
has "$T/s1" 'FAIL exposed: /\.git/config serves a git config' "an exposed .git/config is caught"
has "$T/s1" 'FAIL admin: /admin answered 200 with content and no login wall' "an admin page with content and no login is caught"
has "$T/s1" 'FAIL bundle: /app\.js holds a live-key shape: sk_live_\(Stripe\)' "a live Stripe key in a bundle is caught"
has "$T/s1" 'FAIL sourcemap: /app\.js\.map is served' "a served source map is caught"
has "$T/s1" 'FAIL cors: /api/data returns data and allows any website' "CORS * on a data route is caught"
has "$T/s1" 'INFO stripe: .*test' "a pk_test key is reported as INFO"
hasnt "$T/s1" 'FAIL .*pk_te' "...and never a fail"
has "$T/s1" 'WARN headers: no Content-Security-Policy' "a missing CSP is a warning"
hasnt "$T/s1" 'FAIL exposed: /wp-admin|FAIL exposed: /backup' "files that do not exist are not flagged"
hasnt "$T/s1" 'QQQQQQQQ|TTTTTTTT' "no key value is printed"

bash "$SP" --detail --domain "127.0.0.1:$P2" --scheme http --delay 0 >"$T/s2" 2>&1; rc=$?
code $rc 0 "a single-page app that answers 200 to every path, with every header, is exit 0"
has "$T/s2" ' 0 FAIL, 0 WARN, 0 UNREAD' "...with no fail and no warning"
bash "$SP" --detail --domain "127.0.0.1:1" --scheme http --delay 0 >"$T/s3" 2>&1; rc=$?
code $rc 3 "a site that does not answer is exit 3, never clean"; has "$T/s3" 'NAMED STOP \[READ_NOTHING\]' "...and names READ_NOTHING"
printf '{"sites":[{"id":"a","domains":["127.0.0.1:%s"]},{"id":"b","domains":["127.0.0.1:%s"]}]}\n' "$P2" "$P2" >"$T/sites.json"
bash "$SP" --detail --sites "$T/sites.json" --week 1 --scheme http --delay 0 >"$T/s4" 2>&1
has "$T/s4" 'ISO week 1, site 1 of 2: a' "one site per ISO week: week 1 is the first site"
bash "$SP" --detail --sites "$T/sites.json" --week 2 --scheme http --delay 0 >"$T/s5" 2>&1
has "$T/s5" 'ISO week 2, site 2 of 2: b' "...and week 2 is the second"
printf '{"sites":[]}\n' >"$T/nosites.json"
bash "$SP" --detail --sites "$T/nosites.json" --all --scheme http >"$T/s6" 2>&1; rc=$?
code $rc 3 "an empty site list is exit 3, never clean"; has "$T/s6" 'NAMED STOP \[NO_SITES\]' "...and names NO_SITES"

echo "== CI mode: counts only, nothing that names a repo, a path or a site (this repo is public)"
# Every run above used --detail with CI unset. Here CI=true and no --detail, the way the weekly workflow runs the scripts,
# against the same planted fixtures: the findings are real (exit 1, kind lines with counts), and the output names none of them.
CI=true bash "$TS" --root "$T/root" --allowlist "$T/empty.tsv" --no-fetch --min-repos 4 >"$T/c1" 2>&1; rc=$?
code $rc 1 "CI mode: trap-scan still finds the planted traps (exit 1)"
has "$T/c1" '^  kind T1: [1-9][0-9]* hit' "CI mode: trap-scan reports a count for kind T1"
has "$T/c1" '^  kind T2: [1-9][0-9]* hit' "CI mode: ...and for kind T2"
has "$T/c1" '^  kind T2b: [1-9][0-9]* hit' "CI mode: ...and for kind T2b (history)"
hasnt "$T/c1" 'fx-bad|fx-good|fx-clean|src/config\.js|ask\.js|users\.js|next\.config|old\.js|\.env|functions/' "CI mode: trap-scan names no repo, path or file"
hasnt "$T/c1" 'QQQQQQQQ|ZZZZZZZZ' "CI mode: trap-scan prints no key value"
CI=true bash "$TS" --root "$T/root" --allowlist "$T/allow-unused.tsv" --no-fetch --min-repos 3 >"$T/c7" 2>&1
has "$T/c7" ', 1 unused allowlist entries' "CI mode: an unused allowlist entry is counted"
hasnt "$T/c7" 'fx-gone|nothing\.js|fx-allow|probe\.js' "CI mode: the unused-entry note names no repo or path"
printf 'r-bad\tPUBLIC\n' >"$F/repos.tsv"
GA_FAKE_DIR="$F" CI=true bash "$GA" --repo r-bad --min-repos 1 >"$T/c2" 2>&1; rc=$?
code $rc 1 "CI mode: github-alerts still finds the planted alert and OFF feature (exit 1)"
has "$T/c2" '^  kind [a-z-]+: [1-9]' "CI mode: github-alerts reports counts per kind"
hasnt "$T/c2" 'r-bad|r-ok|r-unread|src/x\.js|stripe_api_key|FAKE-ALERT-VALUE' "CI mode: github-alerts names no repo, path, alert type or value"
CI=true bash "$SP" --domain "127.0.0.1:$P1" --scheme http --delay 0 >"$T/c3" 2>&1; rc=$?
code $rc 1 "CI mode: site-probe still finds the planted site's failures (exit 1)"
has "$T/c3" '^  kind FAIL-(admin|exposed): [1-9]' "CI mode: site-probe reports counts per severity and check"
hasnt "$T/c3" '127\.0\.0\.1|/admin|/\.env|/\.git|app\.js|/api/data|sk_live' "CI mode: site-probe names no host, path or key kind"
CI=true bash "$SP" --sites "$T/sites.json" --week 1 --scheme http --delay 0 >"$T/c4" 2>&1
has "$T/c4" 'ISO week 1, site 1 of 2$' "CI mode: the week's site is a number, not a name"
hasnt "$T/c4" 'site 1 of 2: a|127\.0\.0\.1' "CI mode: site-probe's rotation line names no site"
# The refusal tests carry fixture-only arguments, so a refusal that broke would scan a fixture, never the real machine or network.
for v in CI GITHUB_ACTIONS; do
  env "$v=true" bash "$TS" --detail --root "$T/emptyroot" --no-fetch >"$T/c5" 2>&1; rc=$?
  code $rc 3 "--detail is refused when $v=true (trap-scan)"; has "$T/c5" 'NAMED STOP \[DETAIL_REFUSED_IN_CI\]' "...and names DETAIL_REFUSED_IN_CI (trap-scan, $v)"
  env "$v=true" GA_FAKE_DIR="$F" bash "$GA" --detail --repo r-bad --min-repos 1 >"$T/c5" 2>&1; rc=$?
  code $rc 3 "--detail is refused when $v=true (github-alerts)"; has "$T/c5" 'NAMED STOP \[DETAIL_REFUSED_IN_CI\]' "...and names DETAIL_REFUSED_IN_CI (github-alerts, $v)"
  env "$v=true" bash "$SP" --detail --domain "127.0.0.1:1" --scheme http --delay 0 >"$T/c5" 2>&1; rc=$?
  code $rc 3 "--detail is refused when $v=true (site-probe)"; has "$T/c5" 'NAMED STOP \[DETAIL_REFUSED_IN_CI\]' "...and names DETAIL_REFUSED_IN_CI (site-probe, $v)"
done
bash "$TS" --root "$T/root" --allowlist "$T/empty.tsv" --no-fetch --min-repos 4 >"$T/c6" 2>&1
hasnt "$T/c6" 'fx-bad|src/config\.js' "locally without --detail the default is counts too"

echo "== the real files"
jq -e '.sites | length >= 10' "$ROOT/security-scan/sites.json" >/dev/null 2>&1 && ok "sites.json lists at least 10 sites" || bad "sites.json is missing or short"
! jq -r '.sites[].domains[]' "$ROOT/security-scan/sites.json" | grep -qiE 'horselegal|wisecovington|hicksconsulting' && ok "no client or friend site is in sites.json" || bad "a client or friend site is in sites.json"
awk -F'\t' '!/^#/ && NF>0 && (NF<3 || $3=="")' "$ROOT/security-scan/allowlist.tsv" | grep -q . && bad "an allowlist line has no reason" || ok "every allowlist line has a reason"

[ "$fail" -eq 0 ] && echo "test-security-scan: PASS" || { echo "test-security-scan: FAIL"; exit 1; }

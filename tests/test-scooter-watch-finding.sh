#!/usr/bin/env bash
# 26 Dec 2026, her words: "when wren finds issues w/the repos and tech she should just fix them". A technical STUCK
# finding goes to Wren's door instead of the owner's inbox; anything else, and any door that does not fully accept it,
# is emailed exactly as before. No mail is sent and nothing outside this machine is called: the OS is a local fake.
set -u
here="$(cd "$(dirname "$0")/.." && pwd)"; fail=0
d="$(mktemp -d)"; SERVER=""; trap '[ -n "$SERVER" ] && { kill "$SERVER"; wait "$SERVER"; } 2>/dev/null; rm -rf "$d"' EXIT
mkdir -p "$d/GitHub/west-peek-os/scripts/vault" "$d/state" "$d/bin" "$d/fake-repair"
printf '#!/usr/bin/env bash\nexit "$(cat "$HOME/ai.rc" 2>/dev/null || echo 0)"\n' > "$d/ai-run"; chmod +x "$d/ai-run"
cat > "$d/GitHub/west-peek-os/scripts/vault/vault.mjs" <<'FAKE'
import { spawnSync } from "node:child_process";
import { existsSync } from "node:fs";
const token = existsSync(process.env.HOME + "/no-token") ? {} : { WP_OS_MAC_ACCESS_CLIENT_ID: "test-id", WP_OS_MAC_ACCESS_CLIENT_SECRET: "test-secret" };
const r = spawnSync(process.argv[4], process.argv.slice(5), { stdio: "inherit", env: { ...process.env, ...token } });
process.exit(r.status ?? 1);
FAKE
cat > "$d/bin/scooter-watch-report.mjs" <<'FAKE'
import { writeFileSync } from "node:fs"; writeFileSync(process.env.HOME + "/subject.seen", process.argv[3] ?? ""); writeFileSync(process.env.HOME + "/kind.seen", process.env.SCOOTER_WATCH_KIND ?? ""); console.log("sent id=x");
FAKE
cp "$here/scooter-watch-finding.mjs" "$d/bin/"
printf '#!/bin/sh\nexit 0\n' > "$d/fake-repair/night-repair"; chmod +x "$d/fake-repair/night-repair"
export SCOOTER_WATCH_NIGHT_REPAIR="$d/fake-repair/night-repair"
cat > "$d/server.mjs" <<'FAKE'
import { appendFileSync, readFileSync, writeFileSync } from "node:fs";
import { createServer } from "node:http";
const home = process.argv[2];
let n = 0;
const server = createServer((req, res) => {
  let raw = "";
  req.on("data", (c) => (raw += c));
  req.on("end", () => {
    const body = JSON.parse(raw);
    appendFileSync(`${home}/posts`, JSON.stringify({ url: req.url, client: req.headers["cf-access-client-id"], ...body }) + "\n");
    const mode = readFileSync(`${home}/mode`, "utf8").trim();
    const say = (status, b) => { res.writeHead(status, { "content-type": "application/json" }); res.end(JSON.stringify(b)); };
    n += 1;
    if (mode === "500") return say(500, { error: "boom" });
    if (mode === "500once" && n === 1) return say(500, { error: "boom" });
    if (mode === "chief_off") return say(503, { ok: false, id: body.id, state: "CHIEF_OFF" });
    if (mode === "404") return say(404, { error: "not_found" });
    if (mode === "login") { res.writeHead(302, { location: "https://login.example/" }); return res.end(); }
    if (mode === "page") { res.writeHead(200, { "content-type": "text/html" }); return res.end("<html>sign in</html>"); }
    if (mode === "part2" && /\.p2of/.test(body.id)) return say(400, { ok: false, error: "invalid_input" });
    say(200, { ok: true, id: body.id, state: "IN_PROGRESS" });
  });
});
server.listen(0, "127.0.0.1", () => writeFileSync(`${home}/port`, String(server.address().port)));
process.on("SIGUSR1", () => (n = 0));
FAKE
node "$d/server.mjs" "$d" & SERVER=$!
for _ in $(seq 1 100); do [ -s "$d/port" ] && break; sleep 0.1; done
[ -s "$d/port" ] || { echo "FAIL: the fake OS did not start"; exit 1; }
port="$(cat "$d/port")"; export WP_OS_BASE_URL="http://127.0.0.1:$port" TAIL_FINDING_RETRY_MS=0

run() { # <mode> <report text>
  echo "$1" > "$d/mode"; : > "$d/posts"; rm -f "$d/subject.seen" "$d/kind.seen" "$d/state/report.log"; kill -USR1 "$SERVER"
  mkdir -p "$d/lock"; echo prompt > "$d/prompt"; echo "<m1@x>" > "$d/lock/ids"
  printf '%s' "$2" > "$d/state/report.txt"
  HOME="$d" bash "$here/scooter-watch-run-fix.sh" "$d/prompt" "$d/state/tail.log" "$d/lock" "$d/ai-run" "$d/state/report.txt" "West Peek: test page" >/dev/null 2>&1; }
bad() { echo "FAIL: $1"; fail=1; }
posts() { grep -c . "$d/posts"; }
emailed() { [ "$(cat "$d/kind.seen" 2>/dev/null)" = "" ] && grep -q '^🔴 STUCK — NEEDS YOU:' "$d/subject.seen" || bad "$1 (subject: $(cat "$d/subject.seen" 2>/dev/null), kind: $(cat "$d/kind.seen" 2>/dev/null))"; }
kept() { [ "$(cat "$d/kind.seen" 2>/dev/null)" = "note" ] && ! grep -q '🔴' "$d/subject.seen" || bad "$1 (subject: $(cat "$d/subject.seen" 2>/dev/null), kind: $(cat "$d/kind.seen" 2>/dev/null))"; }
REPAIR="$(printf 'West Peek: test page\nSTUCK: TEST the preview route answers 500; its repair must go live\nSTUCK_KIND: repair\nFRICTION_FIXED: 0')"

run ok "$REPAIR"
kept "an accepted repair finding was still emailed"
[ "$(posts)" = 1 ] || bad "a repair finding was posted $(posts) times"
python3 - "$d/posts" <<'PY' || bad "the post was not the door's shape"
import json, sys
p = json.loads(open(sys.argv[1]).readline())
assert p["url"] == "/api/chiefs/tail-finding" and p["client"] == "test-id"
assert p["line"] == "TEST the preview route answers 500; its repair must go live", p["line"]
assert "STUCK_KIND: repair" in p["report"] and p["id"].startswith("tail:")
assert set(p) == {"url", "client", "id", "line", "report"}
PY
grep -q 'handed to Wren: to Wren: id=tail:' "$d/state/report.log" || bad "the hand-over was not logged"
first="$(python3 -c 'import json,sys;print(json.loads(open(sys.argv[1]).readline())["id"])' "$d/posts")"
run ok "$REPAIR"
again="$(python3 -c 'import json,sys;print(json.loads(open(sys.argv[1]).readline())["id"])' "$d/posts")"
[ -n "$first" ] && [ "$first" = "$again" ] || bad "the same finding got a new id on a retry: $first then $again"

run 500once "$REPAIR"
kept "one server fault lost the hand-over"
[ "$(posts)" = 2 ] && [ "$(python3 -c 'import json,sys;print(len({json.loads(l)["id"] for l in open(sys.argv[1])}))' "$d/posts")" = 1 ] || bad "the retry was not the same id twice"

for mode in 500 chief_off 404 login page; do
  run "$mode" "$REPAIR"
  emailed "door $mode: the finding was not emailed"
done
WP_OS_BASE_URL="http://127.0.0.1:1" run ok "$REPAIR"; emailed "door unreachable: the finding was not emailed"
touch "$d/no-token"; run ok "$REPAIR"; emailed "no service token: the finding was not emailed"; rm -f "$d/no-token"

# Not Wren's: emailed directly and never posted.
never() { emailed "$1: not emailed"; [ "$(posts)" = 0 ] || bad "$1: it was posted to Wren"; }
run ok "$(printf 'x\nSTUCK: TEST the site is down\nSTUCK_KIND: owner\nFRICTION_FIXED: 0')"; never "an owner finding"
run ok "$(printf 'x\nSTUCK: TEST something is stopped\nFRICTION_FIXED: 0')"; never "a finding with no kind"
run ok "$(printf 'x\nSTUCK: TEST a\nSTUCK_KIND: repair\nSTUCK_KIND: owner\nFRICTION_FIXED: 0')"; never "two kinds"
run ok "$(printf 'x\nSTUCK: TEST a\nSTUCK_KIND: repair\nINCOMPLETE: killed at the cap\nFRICTION_FIXED: 0')"; never "a tail cut off at its cap"
echo 1 > "$d/ai.rc"; run ok "$REPAIR"; never "a tail that failed"; rm -f "$d/ai.rc"
echo '[{"component":"src/a.ts","observed":"x","expected":"y","proof":"z"}]' > "$d/state/tail.engineering.json"
run ok ""; [ "$(posts)" = 0 ] || bad "a run that wrote no report was posted to Wren"
[ "$(cat "$d/kind.seen")" = "" ] || bad "a run that wrote no report was kept quiet"
run ok "$(printf 'x\nFRICTION_FIXED: 0')"; kept "repairs left open (code by construction) were still emailed"
[ "$(posts)" = 1 ] || bad "repairs left open were not posted once"
run ok "$(printf 'x\nSTUCK_KIND: owner\nFRICTION_FIXED: 0')"; never "repairs open on a report that needs her"
rm -f "$d/state/tail.engineering.json"

# Over the door's limits: further ids, nothing cut.
LONG="$(python3 - <<'PY'
line = "TEST " + "long stuck words " * 25 + "END-OF-LINE"
body = "\n".join(f"row {i} " + "r" * 500 for i in range(50))
print(f"x\nSTUCK: {line}\nSTUCK_KIND: repair\n{body}\nLAST-ROW\nFRICTION_FIXED: 0", end="")
PY
)"
run ok "$LONG"; kept "a long finding was emailed"
python3 - "$d/posts" "$d/state/report.txt" <<'PY' || bad "a long finding was cut or over the limits"
import json, sys
ps = [json.loads(l) for l in open(sys.argv[1])]
assert len(ps) > 1 and len({p["id"] for p in ps}) == len(ps)
assert all(len(p["line"]) <= 300 and len(p["report"]) <= 12000 for p in ps)
whole = "".join(p["report"] for p in ps)
report = open(sys.argv[2]).read()
assert report in whole and "END-OF-LINE" in whole.split("\n\n")[0]
PY
run part2 "$LONG"; emailed "one refused part: the finding was not emailed"

# The prompt asks the tail for the very tokens the fix runner reads.
grep -q '"STUCK_KIND: repair" or "STUCK_KIND: owner"' "$here/scooter-watch.sh" || bad "the tail is not asked to declare STUCK_KIND"

# The weekly digest counts this week's hand-overs from report.log: not older ones, not refusals.
W="$d/week"; S="$W/Library/Logs/scooter-watch/state"; mkdir -p "$S" "$W/GitHub/west-peek-os" "$d/stubbin"
: > "$S/mail-log.tsv"; : > "$S/fix-log.md"
printf '#!/bin/sh\n[ "$*" = "-u +%%s" ] && { echo 1796000000; exit 0; }\nexec /bin/date "$@"\n' > "$d/stubbin/date"
printf '#!/bin/sh\necho sent\n' > "$d/stubbin/node"; chmod +x "$d/stubbin/date" "$d/stubbin/node"
stamp() { python3 -c 'import datetime as dt,sys;print((dt.datetime.now(dt.timezone.utc)-dt.timedelta(days=int(sys.argv[1]))).strftime("%Y-%m-%dT%H:%M:%SZ"))' "$1"; }
{ echo "$(stamp 1) handed to Wren: to Wren: id=tail:a parts=1"; echo "$(stamp 2) handed to Wren: to Wren: id=tail:b parts=2"
  echo "$(stamp 10) handed to Wren: to Wren: id=tail:old parts=1"; echo "$(stamp 1) Wren's door did not take it, emailing as before: x"; } > "$S/report.log"
HOME="$W" PATH="$d/stubbin:$PATH" bash "$here/scooter-watch-digest.sh" >/dev/null 2>&1
grep -qx 'Technical findings sent to Wren instead of your inbox: 2' "$S"/digest-*.txt || bad "the digest did not count this week's two hand-overs: $(grep -h 'sent to Wren' "$S"/digest-*.txt 2>/dev/null)"

[ $fail = 0 ] && echo "test-scooter-watch-finding: OK (repair to Wren, owner and failed tails emailed, door faults emailed, stable ids, split not cut)"; exit $fail

#!/usr/bin/env bash
# 26 Dec 2026, her words: "when wren finds issues w/the repos and tech she should just fix them". Developer work goes to
# Wren's door instead of the owner's inbox; what only she can do (a model's reading, faked here) and any door that does
# not fully accept it are emailed. No mail is sent and nothing outside this machine is called: the OS is a local fake.
set -u
here="$(cd "$(dirname "$0")/.." && pwd)"; fail=0
d="$(mktemp -d)"; SERVER=""; trap '[ -n "$SERVER" ] && { kill "$SERVER"; wait "$SERVER"; } 2>/dev/null; rm -rf "$d"' EXIT
mkdir -p "$d/GitHub/west-peek-os/scripts/vault" "$d/state" "$d/bin" "$d/fake-repair"
cat > "$d/ai-run" <<'FAKE'
#!/usr/bin/env bash
# The tail's own run, or the second model that decides the email (no judge.json: it cannot answer).
if [ "${AI_RUN_CALLER:-}" = scooter-watch-decide.mjs ]; then
  cat > "$HOME/judge.prompt"; [ -f "$HOME/judge.json" ] || exit 75; cat "$HOME/judge.json"; exit 0
fi
exit "$(cat "$HOME/ai.rc" 2>/dev/null || echo 0)"
FAKE
chmod +x "$d/ai-run"
cat > "$d/GitHub/west-peek-os/scripts/vault/vault.mjs" <<'FAKE'
import { spawnSync } from "node:child_process";
import { existsSync } from "node:fs";
const token = existsSync(process.env.HOME + "/no-token") ? {} : { WP_OS_MAC_ACCESS_CLIENT_ID: "test-id", WP_OS_MAC_ACCESS_CLIENT_SECRET: "test-secret" };
const r = spawnSync(process.argv[4], process.argv.slice(5), { stdio: "inherit", env: { ...process.env, ...token } });
process.exit(r.status ?? 1);
FAKE
cat > "$d/bin/scooter-watch-report.mjs" <<'FAKE'
import { writeFileSync } from "node:fs"; writeFileSync(process.env.HOME + "/subject.seen", process.argv[3] ?? ""); writeFileSync(process.env.HOME + "/kind.seen", process.env.SCOOTER_WATCH_KIND ?? ""); writeFileSync(process.env.HOME + "/body.seen", (await import("node:fs")).readFileSync(process.argv[2], "utf8"));
if ((await import("node:fs")).existsSync(process.env.HOME + "/report.fail")) process.exit(1);
console.log("sent id=x");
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
  echo "$1" > "$d/mode"; : > "$d/posts"; rm -f "$d/subject.seen" "$d/kind.seen" "$d/state/report.log" "$d/judge.prompt" "$d/state/codex-wait"; kill -USR1 "$SERVER"
  [ -n "${KEEP:-}" ] || rm -f "$d/state/stuck-emailed.jsonl"
  mkdir -p "$d/lock"; echo prompt > "$d/prompt"; echo "<m1@x>" > "$d/lock/ids"
  printf '%s' "$2" > "$d/state/report.txt"
  HOME="$d" bash "$here/scooter-watch-run-fix.sh" "$d/prompt" "$d/state/tail.log" "$d/lock" "$d/ai-run" "$d/state/report.txt" "West Peek: test page" >/dev/null 2>&1; }
bad() { echo "FAIL: $1"; fail=1; }
posts() { grep -c . "$d/posts"; }
emailed() { [ "$(cat "$d/kind.seen" 2>/dev/null)" = "" ] && grep -q '^🔴 STUCK — NEEDS YOU:' "$d/subject.seen" || bad "$1 (subject: $(cat "$d/subject.seen" 2>/dev/null), kind: $(cat "$d/kind.seen" 2>/dev/null))"; }
kept() { [ "$(cat "$d/kind.seen" 2>/dev/null)" = "note" ] && ! grep -q '🔴' "$d/subject.seen" || bad "$1 (subject: $(cat "$d/subject.seen" 2>/dev/null), kind: $(cat "$d/kind.seen" 2>/dev/null))"; }
REPAIR="$(printf 'West Peek: test page\nSTUCK: TEST the preview route answers 500; its repair must go live\nFRICTION_FIXED: 0')"
judge() { # <act_kind> <act> <urgent> <stuck> [same_as] [taken_by]
  python3 -c 'import json,sys;a=sys.argv[1:]+["",""];print(json.dumps({"act_kind":a[0],"act":a[1],"urgent":a[2],"stuck":a[3]=="true","same_as":a[4] or None,"taken_by":a[5] or None,"line":"TEST judged line","why":"TEST why"}))' "$@" > "$d/judge.json"; }
developer() { judge none "" none true; }
developer

run ok "$REPAIR"
kept "an accepted repair finding was still emailed"
[ "$(posts)" = 1 ] || bad "a repair finding was posted $(posts) times"
python3 - "$d/posts" <<'PY' || bad "the post was not the door's shape"
import json, sys
p = json.loads(open(sys.argv[1]).readline())
assert p["url"] == "/api/chiefs/tail-finding" and p["client"] == "test-id"
assert p["line"] == "TEST the preview route answers 500; its repair must go live", p["line"]
assert "STUCK: TEST the preview route" in p["report"] and p["id"].startswith("tail:")
assert set(p) == {"url", "client", "id", "line", "report"}
PY
grep -q 'handed to Wren: to Wren: id=tail:' "$d/state/report.log" || bad "the hand-over was not logged"
grep -q 'judged developer work accepted by Wren' "$d/state/report.log" || bad "the successful judged hand-over was not counted"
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
  grep -q 'judged developer work accepted by Wren' "$d/state/report.log" && bad "door $mode: a refused hand-over was counted"
done
WP_OS_BASE_URL="http://127.0.0.1:1" run ok "$REPAIR"; emailed "door unreachable: the finding was not emailed"
touch "$d/no-token"; run ok "$REPAIR"; emailed "no service token: the finding was not emailed"; rm -f "$d/no-token"

# Not Wren's: emailed directly and never posted.
never() { emailed "$1: not emailed"; [ "$(posts)" = 0 ] || bad "$1: it was posted to Wren"; }
wrens() { kept "$1: it was emailed"; [ "$(posts)" = 1 ] || bad "$1: posted $(posts) times"; }
ledger() { [ -f "$d/state/stuck-emailed.jsonl" ] || { echo 0; return; }; grep -c . "$d/state/stuck-emailed.jsonl"; }
judge sign-in "TEST sign in to the mail account" none true; run ok "$REPAIR"; never "an act only she can do"
[ "$(head -1 "$d/body.seen")" = "Only you can do this: TEST sign in to the mail account" ] || bad "the email did not open on the one act: $(head -1 "$d/body.seen")"
[ "$(ledger)" = 1 ] || bad "the sent email was not written down"
id="$(python3 -c 'import json,sys;print(json.loads(open(sys.argv[1]).readline())["id"])' "$d/state/stuck-emailed.jsonl")"
judge sign-in "TEST sign in to the mail account" none true "$id"
KEEP=1 run ok "$REPAIR"; kept "the same block was emailed twice"; [ "$(posts)" = 0 ] || bad "a block already hers was posted to Wren"
judge none "" none true "$id"
KEEP=1 run 500 "$REPAIR"; kept "Wren's door down re-sent a block she already has"
KEEP=1 run ok ""; kept "a run with no report on a block she already has was emailed"
KEEP=1 run 500 ""; kept "no report, door down, re-sent a block she already has"
judge none "" outage true; run ok "$REPAIR"; never "an outage"
touch "$d/report.fail"; run ok "$REPAIR"; rm -f "$d/report.fail"; [ "$(ledger)" = 0 ] || bad "an email that did not send was written down as sent"
rm -f "$d/judge.json"; run ok "$REPAIR"; never "no model could answer"
grep -q 'stuck fallback: send' "$d/state/report.log" && ! grep -q 'stuck decision:' "$d/state/report.log" || bad "an email sent with no judge was counted as a judge's decision"
judge sign-in "TEST sign in to the mail account" none true; run ok "$REPAIR"
grep -q 'stuck decision: send' "$d/state/report.log" || bad "a judged verdict was not written as a decision"
judge sign-in "" none true; run ok "$REPAIR"; wrens "a kind with no act named"
developer
run ok "$(printf 'x\nSTUCK: TEST a\nINCOMPLETE: killed at the cap\nFRICTION_FIXED: 0')"; wrens "a tail cut off at its cap"
echo 1 > "$d/ai.rc"; run ok "$REPAIR"; wrens "a tail that failed"; rm -f "$d/ai.rc"
for rc in 1 137; do echo $rc > "$d/ai.rc"; run ok "$(printf 'x\nTEST the checkout charged a buyer twice')"; [ -e "$d/judge.prompt" ] && grep -q "stopped early (rc=$rc)" "$d/judge.prompt" || bad "half a report from a tail that died (rc=$rc) was never read"; done; rm -f "$d/ai.rc"
echo 75 > "$d/ai.rc"; run ok ""; kept "a wait for a login was emailed"; [ ! -e "$d/judge.prompt" ] || bad "a wait for a login was put to the judge"; rm -f "$d/ai.rc"
# No report at all (rc 0, nothing written): the decision still rules, and only "send" leaves the Mac.
run ok ""; wrens "a run that wrote no report, developer work"
mkdir -p "$d/Work/tasks"; printf 'STATUS: building - now\nGoal: West Peek TEST the preview route\n' > "$d/Work/tasks/test-preview.md"
judge none "" none true "" test-preview; run ok "$REPAIR"; kept "work a live session has was raised"; [ "$(posts)" = 0 ] || bad "work a live session has was posted to Wren"
run ok ""; kept "a run with no report that a live session has was emailed"
rm -rf "$d/Work/tasks"; developer
echo '[{"component":"src/a.ts","observed":"x","expected":"y","proof":"z"}]' > "$d/state/tail.engineering.json"
run ok "$(printf 'x\nFRICTION_FIXED: 0')"; wrens "repairs left open (code by construction)"
rm -f "$d/judge.json"; run ok ""; never "a run that wrote no report, no model"
judge pay "TEST pay the invoice" none true; run ok "$(printf 'x\nFRICTION_FIXED: 0')"; never "repairs open on a report that needs her"
rm -f "$d/state/tail.engineering.json"; developer
run ok "$(printf 'x\nNothing is stuck.\nFRICTION_FIXED: 0')"; kept "a plain report was emailed"; [ ! -e "$d/judge.prompt" ] && [ "$(posts)" = 0 ] || bad "a report with nothing stuck was put to the judge or to Wren"

# Over the door's limits: further ids, nothing cut.
LONG="$(python3 - <<'PY'
line = "TEST " + "long stuck words " * 25 + "END-OF-LINE"
body = "\n".join(f"row {i} " + "r" * 500 for i in range(50))
print(f"x\nSTUCK: {line}\n{body}\nLAST-ROW\nFRICTION_FIXED: 0", end="")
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

# Nothing reads a declared kind any more, so the tail is not asked for one.
! grep -q 'STUCK_KIND' "$here/scooter-watch.sh" || bad "the tail is still asked for a STUCK_KIND nothing reads"

# The weekly digest counts this week's hand-overs from report.log: not older ones, not refusals.
W="$d/week"; S="$W/Library/Logs/scooter-watch/state"; mkdir -p "$S" "$W/GitHub/west-peek-os" "$d/stubbin"
: > "$S/mail-log.tsv"; : > "$S/fix-log.md"
printf '#!/bin/sh\n[ "$*" = "-u +%%s" ] && { echo 1796000000; exit 0; }\nexec /bin/date "$@"\n' > "$d/stubbin/date"
printf '#!/bin/sh\necho sent\n' > "$d/stubbin/node"; chmod +x "$d/stubbin/date" "$d/stubbin/node"
stamp() { python3 -c 'import datetime as dt,sys;print((dt.datetime.now(dt.timezone.utc)-dt.timedelta(days=int(sys.argv[1]))).strftime("%Y-%m-%dT%H:%M:%SZ"))' "$1"; }
{ echo "$(stamp 1) handed to Wren: to Wren: id=tail:a parts=1"; echo "$(stamp 2) handed to Wren: to Wren: id=tail:b parts=2"
  echo "$(stamp 10) handed to Wren: to Wren: id=tail:old parts=1"; echo "$(stamp 1) Wren's door did not take it: x"; } > "$S/report.log"
HOME="$W" PATH="$d/stubbin:$PATH" bash "$here/scooter-watch-digest.sh" >/dev/null 2>&1
grep -qx 'Technical findings sent to Wren instead of your inbox: 2' "$S"/digest-*.txt || bad "the digest did not count this week's two hand-overs: $(grep -h 'sent to Wren' "$S"/digest-*.txt 2>/dev/null)"

[ $fail = 0 ] && echo "test-scooter-watch-finding: OK (developer work to Wren, her acts and urgent ones emailed once, door faults and no model emailed, stable ids, split not cut)"; exit $fail

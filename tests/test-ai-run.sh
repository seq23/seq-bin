#!/bin/bash
# ai-run, against stub `codex` and `claude` binaries on PATH.
#
# OWNER RULING (3 Nov 2026): Codex does the hands-on work, Claude is only the brains, and a Codex
# usage limit hands the run to Claude (her yes, 6 Nov 2026, replacing the 3 Nov "waits" rule). What is under test:
#   · --role worker runs `codex exec -s workspace-write` with stdin </dev/null and never claude;
#     network only with --network; --cwd and the repo's .git (writable) reach codex;
#   · a Codex usage-limit message is exit 75 and `NAMED STOP [CODEX_LIMIT] resets <time>`, with NO
#     claude call; a run that merely printed such a line and finished is not a limit;
#   · codex missing, logged out, or logged in with a (billing) API key is CODEX_UNAVAILABLE, no claude;
#   · --role brain runs `claude -p --model opus` and never codex;
#   · a Claude usage limit (any exit code) runs the same prompt ONCE more on the free API credit (her
#     words 27 Nov 2026: "only after plan runs out"), through a stub `npm run -s vault:run`; a long
#     answer that merely discusses limits is not a limit;
#   · the plan is always asked first: no limit, no vault call, and a key in the caller's environment
#     never reaches claude; the credit run's answer is the job's output and its cost is in the usage log;
#   · a credit that cannot run (vault locked or missing, no key, credit used up, key or org refused,
#     network down, a limit of its own, an empty or unreadable answer) is exit 76 and
#     `NAMED STOP [CLAUDE_LIMIT] resets <time>` with one line saying why; never a second try, never Codex;
#   · AI_RUN_NO_CREDIT=1 is the old named stop, byte for byte; the test-only switch is refused for a
#     caller whose name does not start with test-;
#   · the key's value is in no file, stream or argument the run leaves, even when claude prints it;
#   · --out appends as it happens and survives a kill, which reaches the engine;
#   · every run appends one usage-log line; no tracked job sets AI_RUN_WORKER.
# The stubs never touch the network or the real vault (AI_RUN_VAULT_REPO points at a fake checkout).
# RULE 0: zero assertions is a failure.
set -uo pipefail
export AI_RUN_NO_COOLDOWN=1
ROOT="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
AI="$ROOT/ai-run"
[ -x "$AI" ] || { echo "NAMED STOP [MISSING] $AI is missing or not executable."; exit 3; }

TMP="$(mktemp -d)"; trap 'pkill -f "$TMP" 2>/dev/null; rm -rf "$TMP"' EXIT
asserts=0; failed=0
ok()  { asserts=$((asserts + 1)); echo "  o $*"; }
bad() { asserts=$((asserts + 1)); failed=$((failed + 1)); echo "  x $*"; }
check()  { local w="$1"; shift; if "$@" >/dev/null 2>&1; then ok "$w"; else bad "$w"; fi; }
absent() { local w="$1"; shift; if "$@" >/dev/null 2>&1; then bad "$w"; else ok "$w"; fi; }

BIN="$TMP/bin"; mkdir -p "$BIN"
GATES="$(node "$ROOT/ai-run-gates.mjs" claude-settings)"   # the gates every Claude run gets (THE GATES in ai-run)
cat > "$BIN/codex" <<'SH'
#!/bin/bash
if [ "$1" = --version ]; then cat "$FAKE/codex-version" 2>/dev/null || echo "codex-cli 0.180.0"; exit 0; fi
if [ "$1 $2" = "login status" ]; then
  case "$(cat "$FAKE/codex-login" 2>/dev/null)" in
    out) echo "Not logged in"; exit 1 ;;
    apikey) echo "Logged in using an API key - sk-proj-***"; exit 0 ;;
    *) echo "Logged in using ChatGPT"; exit 0 ;;
  esac
fi
printf '%s\n' "$*" >> "$FAKE/codex-args.log"; echo codex >> "$FAKE/order.log"
echo "REPLY_CHECK_HARD_ONLY=${REPLY_CHECK_HARD_ONLY:-unset}" >> "$FAKE/codex-env.log"
stdin="$(cat)"; printf '%s' "$stdin" > "$FAKE/codex-stdin"
pwd > "$FAKE/codex-pwd"
{ echo "CODEX_HOME=${CODEX_HOME:-}"; echo "HOME=$HOME"; echo "CODEX_API_KEY=${CODEX_API_KEY:-unset}"; echo "OPENAI_API_KEY=${OPENAI_API_KEY:-unset}"
  ls -A "${CODEX_HOME:-/nonexistent}" 2>/dev/null | sed 's/^/has /'
  if [ -L "${CODEX_HOME:-}/auth.json" ]; then echo "auth-link=$(readlink "$CODEX_HOME/auth.json")"; fi; } > "$FAKE/codex-home-seen"
if [ -f "$FAKE/codex-refresh" ]; then echo refreshed > "$CODEX_HOME/auth.json"; fi
# The brain role's Codex lane asks for its last message with -o FILE. Its mode is $FAKE/codex-brain-mode, and by default
# Codex is out there too (limit), so a brain test whose Claude is out reaches the API credit unless it says otherwise.
answer=""; prev=""; for a in "$@"; do [ "$prev" = -o ] && answer="$a"; prev="$a"; done
if [ -n "$answer" ]; then
  case "$(cat "$FAKE/codex-brain-mode" 2>/dev/null || echo limit)" in
    limit) echo "ERROR: You've hit your usage limit. Upgrade to Pro (https://chatgpt.com/explore/pro) or try again at Nov 7th, 2026 3:05 PM."; exit 1 ;;
    empty) echo "codex transcript only"; exit 0 ;;
    pass)  echo '{"verdict":"pass","why":"fine","quote":"We set up this porch in Lakeland"}' > "$answer"; exit 0 ;;
    slow)  echo "first line"; sleep 60 & wait $!; echo "LATE-ANSWER" > "$answer"; exit 0 ;;
    *)     echo "codex transcript line"; echo "CODEX-BRAIN-DONE" > "$answer"; exit 0 ;;
  esac
fi
case "$(cat "$FAKE/codex-mode" 2>/dev/null)" in
  limit)   echo "codex working"; echo "ERROR: You've hit your usage limit. Upgrade to Pro (https://chatgpt.com/explore/pro) or try again at Nov 7th, 2026 3:05 PM."; exit 1 ;;
  limit-in) echo "■ You've hit your usage limit. Try again in 2 days 3 hours."; exit 1 ;;
  limit-2h) echo "ERROR: You've hit your usage limit. Upgrade to Pro or try again in 2 hours 10 minutes."; exit 1 ;;
  limit-3d) echo "ERROR: You've hit your usage limit. Upgrade to Pro or try again in 3 days 4 hours."; exit 1 ;;
  limit-clock) echo "ERROR: You've hit your usage limit. Upgrade to Pro or try again at 3:05 PM."; exit 1 ;;
  limit-noreset) echo "ERROR: You've hit your usage limit."; exit 1 ;;
  printed) echo "cat fixture: ERROR: You've hit your usage limit. try again at 9 PM."; echo "done"; exit 0 ;;
  slow)    echo "first line"; sleep 60 & wait $!; echo "never" ;;
  fail)    echo "boom"; exit 3 ;;
  *)       echo "WORKER-DONE" ;;
esac
SH
cat > "$BIN/claude" <<'SH'
#!/bin/bash
printf '%s\n' "$*" >> "$FAKE/claude-args.log"
n=0; v=""; prev=""; for a in "$@"; do [ "$prev" = --settings ] && { n=$((n + 1)); v="$a"; }; prev="$a"; done
printf '%s\t%s\n' "$n" "$v" >> "$FAKE/claude-settings.log"   # how many --settings this call had, and the last one's value
if [ -n "${ANTHROPIC_API_KEY:-}" ]; then echo credit >> "$FAKE/order.log"; else echo claude >> "$FAKE/order.log"; fi
cat > "$FAKE/claude-stdin"; pwd > "$FAKE/claude-pwd"
cat "$FAKE/claude-stdin" >> "$FAKE/claude-stdins.log"; echo >> "$FAKE/claude-stdins.log"
# What this call could see: a checksum of the key (never its value), and whether the vault's other
# secret, npm's own variables and npm's PATH came through.
key=unset; [ -n "${ANTHROPIC_API_KEY:-}" ] && key="$(printf '%s' "$ANTHROPIC_API_KEY" | cksum | tr ' ' '-')"
path=own; [ "${PATH#/fake/node_modules/.bin:}" = "$PATH" ] || path=npm
env | sed -n 's/^\([A-Za-z_][A-Za-z0-9_]*\)=.*/\1/p' | grep -vxE '_|SHLVL|PWD|OLDPWD' | sort -u | tr '\n' ' ' >> "$FAKE/claude-names.log"; echo >> "$FAKE/claude-names.log"
printf 'key=%s other=%s npm=%s path=%s\n' "$key" "${FAKE_OTHER_SECRET:+set}" "${npm_lifecycle_event:+set}" "$path" >> "$FAKE/claude-env.log"
tok=unset; [ -n "${CLAUDE_CODE_OAUTH_TOKEN:-}" ] && tok="$(printf '%s' "$CLAUDE_CODE_OAUTH_TOKEN" | cksum | tr ' ' '-')"
echo "$tok" >> "$FAKE/claude-token.log"   # the sign-in this call could see, as a checksum (never its value)
if [ -n "${ANTHROPIC_API_KEY:-}" ]; then   # a run on a key: Claude's event stream, as --output-format stream-json prints it
  res() { # res <is_error> <result> <cost> [api_error_status]
    printf '{"type":"system","subtype":"init","apiKeySource":"ANTHROPIC_API_KEY","model":"m"}\n'
    printf '{"type":"result","subtype":"success","is_error":%s,"result":"%s","total_cost_usd":%s,"api_error_status":%s}\n' "$1" "$2" "$3" "${4:-null}"
  }
  case "$(cat "$FAKE/credit-mode" 2>/dev/null)" in
    low)     echo "a warning on stderr" >&2; res true "Credit balance is too low" 0 400; exit 1 ;;
    invalid) res true "Invalid API key · Fix external API key" 0 401; exit 1 ;;
    refused) res true "This organization has been disabled." 0 403; exit 1 ;;
    netdown) res true "API Error: Connection error." 0; exit 1 ;;
    limit)   res false "You've hit your weekly limit · resets 9am" 0; exit 0 ;;
    empty)   res false "" 0.01; exit 0 ;;
    garbage) echo "Segmentation fault"; exit 139 ;;
    apierr)  res false "API Error: 529 Overloaded. This is a server-side issue, usually temporary" 0; exit 0 ;;
    silent)  exit 0 ;;
    okbutrc) res false "CREDIT-DONE" 0.002; exit 3 ;;
    leak)    echo "debug: the key is $ANTHROPIC_API_KEY" >&2; res false "CREDIT-DONE and my key is $ANTHROPIC_API_KEY" 0.0041; exit 0 ;;
    errleak) echo "auth failed for $ANTHROPIC_API_KEY" >&2; res true "rejected key $ANTHROPIC_API_KEY" 0 401; exit 1 ;;
    crashleak) echo "fatal: bad key $ANTHROPIC_API_KEY" >&2; exit 2 ;;
    foreign) echo "FOREIGN LINE" >> "$FAKE/out.log"; res false "CREDIT-DONE" 0.0032; exit 0 ;;
    slow)    echo started > "$FAKE/credit-started"; sleep 60 & wait $!; echo "never" ;;
    *)       res false "CREDIT-DONE line one\\nline two" 0.0032; exit 0 ;;
  esac
fi
# A plan token Claude refuses (expired or revoked): its real notice.
if [ -n "${CLAUDE_CODE_OAUTH_TOKEN:-}" ] && [ "$(cat "$FAKE/token-mode" 2>/dev/null)" = refused ]; then echo "OAuth token has expired · Please run /login"; exit 1; fi
# The same refusal under --output-format stream-json, as claude 2.1.358 really prints it: far longer than 600 characters.
tm="$(cat "$FAKE/token-mode" 2>/dev/null)"; pad="$(head -c 1500 /dev/zero | tr '\0' 'x')"
if [ -n "${CLAUDE_CODE_OAUTH_TOKEN:-}" ] && [ "$tm" = streamrefused ]; then
  printf '{"type":"system","subtype":"init","pad":"%s"}\n' "$pad"
  echo '{"type":"system","subtype":"api_retry","attempt":1,"max_retries":10,"error_status":401,"error":"authentication_failed"}'
  echo '{"type":"assistant","error":"authentication_failed","message":{"content":[{"type":"text","text":"Failed to authenticate. API Error: 401 OAuth access token is invalid."}]}}'
  echo '{"type":"result","subtype":"success","is_error":true,"api_error_status":401,"result":"Failed to authenticate. API Error: 401 OAuth access token is invalid."}'
  exit 1
fi
if [ "$tm" = streamtalk ]; then
  printf '{"type":"system","subtype":"init","pad":"%s"}\n' "$pad"
  echo '{"type":"result","subtype":"success","is_error":false,"result":"If a job says Not logged in, please run /login: it failed to authenticate."}'
  exit 0
fi
# The Mac's own sign-in has ended: Claude's real notice ("Not logged in · Please run /login"), unless a sign-in token came with the call.
if [ -z "${CLAUDE_CODE_OAUTH_TOKEN:-}" ] && [ "$(cat "$FAKE/mac-login" 2>/dev/null)" = ended ]; then echo "Not logged in · Please run /login"; exit 1; fi
# Asked for --output-format json by ai-run itself (the send gates; it comes after --settings), the real CLI hands back
# one result object, is_error when the run
# failed (claude 2.1.358, measured against a stand-in API); $iserr marks a failed result that still exits 0.
iserr=""
case " $* " in *" --settings "*" --output-format json "*)
  said="$FAKE/claude-said.$$"; exec 3>&1 >"$said"
  trap 'rc=$?; exec >&3; e=false; [ "$rc" -eq 0 ] && [ -z "$iserr" ] || e=true; node -e "const [f, e] = process.argv.slice(1); console.log(JSON.stringify({type: \"result\", subtype: \"success\", is_error: e === \"true\", result: require(\"fs\").readFileSync(f, \"utf8\").replace(/\n$/, \"\")}))" "$said" "$e"; exit "$rc"' EXIT ;;
esac
# One seat can be out while the other works: claude-mode-<checksum of the sign-in> wins over claude-mode.
mode="$FAKE/claude-mode"; seat="$FAKE/claude-mode-$(printf '%s' "${CLAUDE_CODE_OAUTH_TOKEN:-}" | cksum | tr ' ' '-')"
[ -f "$seat" ] && mode="$seat"
case "$(cat "$mode" 2>/dev/null)" in
  refused) echo "OAuth token has expired · Please run /login"; exit 1 ;;
  mention-limit) echo "The email asks what happens when you've hit your weekly limit. That is no reason to fail it." ;;
  mention-login) echo "The email says Not logged in, please run /login. That is no reason to fail it." ;;
  holdplain) echo "Hit your limit with folding chairs: hold this post, the offer is not in the facts." ;;
  holdwords) echo '{"verdict":"hold","why":"it tells people they hit your weekly limit and were not logged in"}' ;;
  holdthenlimit) echo '{"verdict":"hold","why":"a claim nobody can prove"}'; echo "You've hit your weekly limit · resets 9am (America/New_York)"; exit 1 ;;
  weekly0) echo "You've hit your weekly limit · resets Oct 30 at 9am (America/New_York)"; exit 0 ;;
  weekly1) echo "You've hit your weekly limit · resets 9am (America/New_York)"; exit 1 ;;
  hour5)   echo "5-hour limit reached ∙ resets 3pm"; exit 1 ;;
  epoch)   echo "Claude AI usage limit reached|1764000000"; exit 1 ;;
  noreset) echo "You've hit your session limit"; exit 1 ;;
  partial) echo "Step 1 of 3 is done."; echo "You've hit your weekly limit · resets 9am (America/New_York)"; exit 1 ;;
  essay)   for i in $(seq 1 30); do echo "Paragraph $i: we discussed how you've hit your weekly limit in planning and what resets 9am means for the schedule."; done; exit 0 ;;
  slow)    echo "STARTED"; sleep 30; echo "LATE-ANSWER" ;;
  broken)  echo "API Error: subscription access is disabled for this organization"; exit 1 ;;
  passjson)   echo '{"verdict":"pass","why":"every claim is in the facts","quote":"We set up this porch in Lakeland."}' ;;
  holdlogin)  echo "Not logged in yet? is a false claim. Hold this email." ;;
  holdbusy)    echo "API Error: Server is temporarily limiting requests is an unsupported claim. Hold this email." ;;
  hold529)     echo "API Error: 529 Overloaded. This is a server-side issue, says the email, and nobody can prove it. Hold." ;;
  holdupgrade) echo "You've hit your limit, /upgrade to keep going is a false claim so hold this email" ;;
  hold401)     echo "Failed to authenticate. API Error: 401 is what the email shows the reader. Hold it." ;;
  holdlimit3) printf '%s\n' "This email cannot go out." "Usage limit reached." "That line is a claim nobody can prove; hold it." ;;
  spend0)  echo "You've hit your monthly spend limit · /usage-credits to raise it" ;;
  e529)    echo "API Error: 529 Overloaded. This is a server-side issue, usually temporary — try again in a moment. If it persists, check your inference gateway (https://gateway.example)." ;;
  failed0) iserr=1; echo "Claude could not finish this request." ;;
  silent)  exit 0 ;;
  killed)  echo "STARTED"; kill -TERM $$; sleep 5 ;;
  *)       echo "BRAIN-DONE" ;;
esac
SH
# Antigravity, faked: `agy usage --json` reads $FAKE/agy-usage-<gemini|claude> (a remaining fraction; default 0, as both
# groups are until 9 Dec 2026), `agy … --print=<prompt>` reads $FAKE/agy-mode. Every call is logged, so "skipped, not called" is provable.
cat > "$BIN/agy" <<'SH'
#!/bin/bash
if [ "$1" = usage ]; then
  echo usage >> "$FAKE/agy-usage.log"
  case "$(cat "$FAKE/agy-usage-mode" 2>/dev/null)" in hang) sleep 60 & wait $!; exit 0 ;; garbage) echo "not json"; exit 0 ;; fail) exit 1 ;; esac
  g="$(cat "$FAKE/agy-usage-gemini" 2>/dev/null || echo 0)"; c="$(cat "$FAKE/agy-usage-claude" 2>/dev/null || echo 0)"
  printf '{"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":[{"id":"gemini-weekly","name":"Weekly Limit Remaining","window":"weekly","remaining_fraction":%s,"reset_time":"2026-12-09T13:08:57Z"},{"id":"gemini-5h","window":"5h","disabled":true,"remaining_fraction":1}]},{"name":"Claude and GPT models","buckets":[{"id":"3p-weekly","name":"Weekly Limit Remaining","window":"weekly","remaining_fraction":%s,"reset_time":"2026-12-09T17:00:09Z"},{"id":"3p-5h","window":"5h","disabled":true,"remaining_fraction":1}]}]}}}\n' "$g" "$c"
  exit 0
fi
printf '%s\n' "$*" >> "$FAKE/agy-args.log"
echo "${REPLY_CHECK_HARD_ONLY:-unset}" >> "$FAKE/agy-hardonly.log"
prev=""; for a in "$@"; do [ "$prev" = --add-dir ] && [ -f "$a/.agents/hooks.json" ] && { cp "$a/.agents/hooks.json" "$FAKE/agy-hooks.json"; echo "$a" > "$FAKE/agy-gate-dir"; }; prev="$a"; done
m=""; prev=""; for a in "$@"; do [ "$prev" = --model ] && m="$a"; prev="$a"; done; echo "agy:$m" >> "$FAKE/order.log"
stdin="$(cat)"; printf '%s' "$stdin" > "$FAKE/agy-stdin"; pwd > "$FAKE/agy-pwd"
case "$(cat "$FAKE/agy-mode" 2>/dev/null)" in
  limit)  echo "error: Individual quota reached. Please upgrade your subscription to increase your limits. Resets in 117h55m23s." >&2
          echo 'AGY_ERROR: {"short_error":"RESOURCE_EXHAUSTED (code 429): Individual quota reached.","status":"RESOURCE_EXHAUSTED","error_code":429}' >&2; exit 3 ;;
  hang)   echo "agy started"; sleep 60 & wait $!; echo never ;;
  fail)   echo "error: something else broke" >&2; exit 3 ;;
  narrate-fail) echo "I'll start by checking GitHub's current state."; echo "error: something else broke" >&2; exit 1 ;;
  # agy's own --print-timeout firing (the real 6-9 Dec runs): narration, work, then "error: interrupted" a moment before it.
  selfcap) pt=""; prev=""; for a in "$@"; do [ "$prev" = --print-timeout ] && pt="${a%s}"; prev="$a"; done
          echo "I'll start by checking GitHub's current state."; sleep $(( ${pt:-2} > 1 ? pt - 1 : 1 )) & wait $!
          echo "error: interrupted" >&2; exit 1 ;;
  empty)  exit 0 ;;
  *)      echo "AGY-DONE" ;;
esac
SH
# The Boss OS vault, faked: `npm run -s vault:run -- <command…>` in the fake checkout. Like the real one
# it puts EVERY secret it holds into the command's environment, and npm's own variables and PATH with them.
# No vault-mode file means a locked vault, so a test that did not open it can never be handed a key.
cat > "$BIN/npm" <<'SH'
#!/bin/bash
printf '%s\n' "$*" >> "$FAKE/npm-args.log"; pwd >> "$FAKE/npm-pwd.log"
[ "$1 $2 $3 $4" = "run -s vault:run --" ] || { echo "fake npm: unexpected: $*" >&2; exit 2; }
shift 4
export npm_lifecycle_event=vault:run PATH="/fake/node_modules/.bin:$PATH"
# The real npm exports NODE and INIT_CWD, and a vault may hold ANY name, the ones ai-run's own code uses
# included (27 Nov 2026: npm's NODE, dropped with the rest, took the credit child's own $NODE with it and
# the first real run was thrown away). None of them may break the run or reach claude.
export NODE=/fake/node INIT_CWD=/fake S=x KEEP=x DIR=/fake PATH0=x RAW_ANSWER=x READER=x CPID=x v=x
# West Peek OS's own vault holds its own names only, never Boss OS's key or token.
case "$PWD|$(cat "$FAKE/vault-mode" 2>/dev/null)" in */west-peek-os\|open)
  [ -s "$FAKE/vault/wptoken" ] && { WP_CLAUDE_CODE_OAUTH_TOKEN="$(cat "$FAKE/vault/wptoken")"; export WP_CLAUDE_CODE_OAUTH_TOKEN; }
  "$@"; exit $? ;; esac
case "$(cat "$FAKE/vault-mode" 2>/dev/null)" in
  open)  ANTHROPIC_API_KEY="$(cat "$FAKE/vault/key")" FAKE_OTHER_SECRET="$(cat "$FAKE/vault/other")"; export ANTHROPIC_API_KEY FAKE_OTHER_SECRET
         # Her one-year Claude sign-in, when the vault holds it, under its vault name AND the CLI's (boss-os #608 maps it).
         [ -s "$FAKE/vault/token" ] && { ANTHROPIC_CLAUDE_CODE_OAUTH_TOKEN="$(cat "$FAKE/vault/token")"; CLAUDE_CODE_OAUTH_TOKEN="${CLAUDE_CODE_OAUTH_TOKEN:-$ANTHROPIC_CLAUDE_CODE_OAUTH_TOKEN}"
           export ANTHROPIC_CLAUDE_CODE_OAUTH_TOKEN CLAUDE_CODE_OAUTH_TOKEN; }
         "$@"; exit $? ;;   # a child, never exec: like the real npm and vault, a kill of this process is NOT passed on
  hang)  sleep 60 & wait $!; exit 1 ;;   # a vault that never answers (a Keychain that waits for a person)
  gated) echo "VAULT GATE: NAMED STOP [CLAUDE_API_CREDIT_OUT] Anthropic says the Claude API has no credit left this month" >&2; exit 1 ;;   # vault open, its API gate said no
  nokey) FAKE_OTHER_SECRET="$(cat "$FAKE/vault/other")"; export FAKE_OTHER_SECRET; "$@"; exit $? ;;
  *)     echo "VAULT GATE: No vault master key in Keychain. Run \`vault:init\` first." >&2; exit 1 ;;
esac
SH
chmod +x "$BIN"/*
export FAKE="$TMP" AI_RUN_LOG="$TMP/ai-run.log" AI_RUN_PAUSE_FILE="$TMP/no-pause-file" AI_RUN_VAULT_REPO="$TMP/boss-os"
mkdir -p "$TMP/boss-os" "$TMP/vault" "$TMP/tmp" "$TMP/home" "$TMP/west-peek-os"
# Nothing of this Mac decides a case: never the real West Peek vault, its token, or her plan-usage file.
export AI_RUN_WP_VAULT_REPO="$TMP/west-peek-os" AI_RUN_CLAUDE_USAGE_FILE="$TMP/no-usage"
unset WP_CLAUDE_CODE_OAUTH_TOKEN AI_RUN_NO_CLAUDE_SEAT
export TMPDIR="$TMP/tmp"   # ai-run's own temp files land inside what the key search reads
# THE ONE MODEL ORDER: the real boss-os chains pair (tests/model-plan.sh). The chain tests read their expected order from it.
. "$ROOT/tests/model-plan.sh"; model_plan "$TMP"
[ -f "$AI_RUN_CHAINS_MJS" ] && [ -f "$(dirname "$AI_RUN_CHAINS_MJS")/chains.json" ] ||
  { echo "NAMED STOP [NO_PLAN] $AI_RUN_CHAINS_MJS (boss-os chains.mjs + chains.json) is missing."; exit 3; }
# The Codex-lane sections below run on the Codex-first walk (model_plan_codex_first, tests/model-plan.sh); section 21
# reads the live plan as it is, and proves a worker walks it from its first lane.
model_plan_codex_first "$TMP"; CODEX_FIRST="$AI_RUN_CHAINS_MJS"
# plan_lanes <kind> [mjs]: the kind's ai-run lanes straight from the plan file (the test's own reading, not ai-run's).
plan_lanes() { node --input-type=module -e '
  const [f, k] = process.argv.slice(-2); const { pathToFileURL } = await import("node:url");
  const { chainFor } = await import(pathToFileURL(f).href);
  console.log(chainFor(k).flatMap((s) => s.lane === "claude_seat" ? ["claude"] : s.lane === "wp_claude_seat" ? ["wp-claude"] : s.lane === "claude_api" ? ["credit"]
    : s.lane === "codex_seat" ? ["codex"] : s.lane.startsWith("agy_") ? ["agy:" + s.modelId] : []).join(" "));' "${2:-$AI_RUN_CHAINS_MJS}" "$1"; }
plan_model() { node --input-type=module -e '
  const [f, k, lane] = process.argv.slice(-3); const { pathToFileURL } = await import("node:url");
  const { chainFor } = await import(pathToFileURL(f).href); console.log(chainFor(k).find((s) => s.lane === lane).modelId);' "$AI_RUN_CHAINS_MJS" "$1" "$2"; }
KEY="sk-ant-api03-FAKE-test-only-9f3c1e"; printf '%s' "$KEY" > "$TMP/vault/key"
OTHER="other-vault-secret-7b2d"; printf '%s' "$OTHER" > "$TMP/vault/other"
TOKEN="sk-ant-oat01-FAKE-signin-test-only-4e8a2c"; printf '%s' "$TOKEN" > "$TMP/vault/token"
TOKSUM="$(printf '%s' "$TOKEN" | cksum | tr ' ' '-')"
# THE SEAT (9 Dec 2026): every seat run needs a plan token. The tests' callers carry one, as a caller under boss-os
# vault:run does, so a test about something else never opens the vault for it; section 13b is the seat itself.
CALLTOK="sk-ant-oat01-FAKE-caller-test-only-71d0aa"; export CLAUDE_CODE_OAUTH_TOKEN="$CALLTOK"
CALLSUM="$(printf '%s' "$CALLTOK" | cksum | tr ' ' '-')"
KEYSUM="$(printf '%s' "$KEY" | cksum | tr ' ' '-')"
reset() { rm -f "$TMP/order.log" "$TMP"/agy-* "$TMP"/codex-* "$TMP"/claude-* "$TMP"/npm-* "$TMP/out.log" "$TMP/vault-mode" "$TMP/credit-mode" "$TMP/credit-started" "$TMP/so" "$TMP/se" "$TMP/mac-login" "$TMP/token-mode"; }
run() { env PATH="$BIN:$PATH" "$@"; }
npm_calls() { calls npm; }
no_vault() { [ ! -s "$TMP/npm-args.log" ]; }
env_of() { sed -n "${1}p" "$TMP/claude-env.log" 2>/dev/null; }   # what claude call N could see
token_of() { sed -n "${1}p" "$TMP/claude-token.log" 2>/dev/null; }   # the sign-in claude call N could see (a checksum, or unset)
names_of() { sed -n "${1}p" "$TMP/claude-names.log" 2>/dev/null | tr ' ' '\n' | grep .; }   # the environment NAMES claude call N had
last_log() { tail -n "${1:-1}" "$AI_RUN_LOG" | head -1; }
STOP_WEEKLY0="NAMED STOP [CLAUDE_LIMIT] resets Oct 30 at 9am (America/New_York) — the work waits for the reset; no Codex or free fallback."
# The brain's whole chain spent (her plan, 4 Dec 2026): Claude, both Antigravity lanes (0% here), Codex, then the credit.
STOP_WEEKLY0_CHAIN="NAMED STOP [CLAUDE_LIMIT] resets Oct 30 at 9am (America/New_York) — the work waits for the reset; every lane was tried (claude CLAUDE_LIMIT, agy:claude-opus-5-5-high AGY_LIMIT, agy:gemini-4-neon-high AGY_LIMIT, codex CODEX_LIMIT)."
NOTICE_WEEKLY0="You've hit your weekly limit · resets Oct 30 at 9am (America/New_York)"
calls() { local n; n="$(grep -c . "$TMP/$1-args.log" 2>/dev/null)"; echo "${n:-0}"; }   # one number, also for a missing or empty log
codex_calls()  { calls codex; }
claude_calls() { calls claude; }
no_claude() { [ ! -s "$TMP/claude-args.log" ]; }

REPO="$TMP/github/alpha"; mkdir -p "$REPO"; git -C "$REPO" init -q

echo "=== 1. worker -> codex exec -s workspace-write, never claude ==="
reset
out="$(echo "STDIN-MUST-NOT-REACH-CODEX" | run "$AI" --role worker --cwd "$TMP/github" -- "fix the build"; echo "rc=$?")"
check "exit 0 (${out##*rc=})" grep -q 'rc=0$' <<<"$out"
check "codex was called exactly once" [ "$(codex_calls)" -eq 1 ]
check "…as exec -s workspace-write" grep -q '^exec -s workspace-write ' "$TMP/codex-args.log"
check "…with the prompt" grep -q 'fix the build$' "$TMP/codex-args.log"
check "…in --cwd (-C)" grep -q -- "-C $TMP/github" "$TMP/codex-args.log"
check "…with the repo's .git writable (workspace-write keeps .git read-only)" grep -q "writable_roots=\[.*$REPO/.git" "$TMP/codex-args.log"
absent "…and no network without --network" grep -q 'network_access' "$TMP/codex-args.log"
check "codex's stdin was /dev/null (the caller's stdin never reached it)" [ ! -s "$TMP/codex-stdin" ]
check "claude was never called" no_claude
check "without --out the output is on stdout" grep -q 'WORKER-DONE' <<<"$out"
check "a usage-log line: role, engine, caller, exit" grep -qE $'\trole=worker\tengine=codex\tcaller=[^\t]+\texit=0\tbytes=[1-9][0-9]*\tsecs=[0-9]+$' "$AI_RUN_LOG"

echo "=== 2. --network and --out ==="
reset
echo "earlier line" > "$TMP/out.log"
run "$AI" --role worker --network --out "$TMP/out.log" -- "go"; rc=$?
check "exit 0 (rc=$rc)" [ "$rc" -eq 0 ]
check "--network turns sandbox network on" grep -q 'sandbox_workspace_write.network_access=true' "$TMP/codex-args.log"
check "--out is appended to, not truncated" grep -q '^earlier line$' "$TMP/out.log"
check "…and holds the run's output" grep -q 'WORKER-DONE' "$TMP/out.log"
echo "prompt from stdin" | run "$AI" --role worker --out "$TMP/out.log" >/dev/null;
check "the prompt may come on stdin" grep -q 'prompt from stdin$' "$TMP/codex-args.log"

echo "=== 3. a Codex usage limit hands the run down the chain (Antigravity at 0% is skipped) to Claude; never waits ==="
reset; echo limit > "$TMP/codex-mode"
out="$(run "$AI" --role worker --out "$TMP/out.log" -- "fix it")"; rc=$?
absent "claude WAS called after the limit" no_claude
check "…with the same prompt" grep -q 'fix it' "$TMP/claude-stdin"
check "the run ends with claude's exit code, not 75 (rc=$rc)" [ "$rc" -eq 0 ]
absent "no CODEX_LIMIT wait stop" grep -q 'NAMED STOP \[CODEX_LIMIT\]' "$TMP/out.log"
check "the hand-off is written into --out with the reset time" grep -qF 'ai-run: lane codex could not answer (CODEX_LIMIT: resets Nov 7th, 2026 3:05 PM' "$TMP/out.log"
check "codex ran once, not retried" [ "$(codex_calls)" -eq 1 ]
check "the usage log records the hand-off, lane and next lane" grep -qE $'\tengine=codex\tcaller=[^\t]+\texit=1\tstop=CODEX_LIMIT_TO_AGY\tlane=codex\tnext=agy:gemini-4-carbon-medium\twhy=resets Nov 7th' "$AI_RUN_LOG"
reset; echo limit-in > "$TMP/codex-mode"
out="$(AI_RUN_NO_CLAUDE_FALLBACK=1 run "$AI" --role worker -- "x")"; rc=$?
check "with the fallback switched off, a limit is still exit 75 with its reset (rc=$rc)" grep -q 'CODEX_LIMIT\] resets in 2 days 3 hours' <<<"$out"
check "…and no claude" no_claude
reset; echo limit-in > "$TMP/codex-mode"
run env AI_RUN_NO_CLAUDE_SEAT=1 AI_RUN_NO_CREDIT=1 AI_RUN_AGY_BIN="$TMP/nope/agy" "$AI" --role worker -- "x" > "$TMP/noseat" 2>&1; rc=$?
check "AI_RUN_NO_CLAUDE_SEAT: Codex out, Antigravity gone: a named stop (rc=$rc)" eval '[ "$rc" -eq 69 ] && grep -q "NAMED STOP \[AGY_UNAVAILABLE\]" "$TMP/noseat"'
check "…and never her Claude seat or the credit" eval 'no_claude && ! tail -3 "$AI_RUN_LOG" | grep -qE "next=(claude|credit)"'
reset; echo printed > "$TMP/codex-mode"
out="$(run "$AI" --role worker -- "x")"; rc=$?
check "a run that only PRINTED a limit line and finished is exit 0, not a limit (rc=$rc)" [ "$rc" -eq 0 ]
absent "…and no CODEX_LIMIT stop" grep -q CODEX_LIMIT <<<"$out"
reset; echo fail > "$TMP/codex-mode"
run "$AI" --role worker -- "x" >/dev/null; rc=$?
check "any other codex failure passes its own exit code through (rc=$rc)" [ "$rc" -eq 3 ]
check "…no claude" no_claude

echo "=== 4. Codex unavailable: CODEX_UNAVAILABLE falls through by name; with AI_RUN_NO_CLAUDE_FALLBACK=1 it is the stop ==="
reset
out="$(run env AI_RUN_CODEX_BIN="$TMP/nope/codex" "$AI" --role worker -- "x")"; rc=$?
check "codex missing -> the chain goes on and Claude answers (rc=$rc)" [ "$rc|$out" = "0|$(printf 'ai-run: lane codex could not answer (CODEX_UNAVAILABLE: no codex CLI at %s/nope/codex — install it (brew install codex) and run: codex login); next lane: agy:gemini-4-carbon-medium.\nai-run: lane agy:gemini-4-carbon-medium could not answer (AGY_LIMIT: agy usage shows Gemini Models Weekly Limit Remaining 0%%, resets 2026-12-09T13:08:57Z — skipped, not called); next lane: agy:claude-sonnet-5-5-high.\nai-run: lane agy:claude-sonnet-5-5-high could not answer (AGY_LIMIT: agy usage shows Claude and GPT models Weekly Limit Remaining 0%%, resets 2026-12-09T17:00:09Z — skipped, not called); next lane: claude.\nBRAIN-DONE' "$TMP")" ]
check "…logged by name" grep -q $'\tstop=CODEX_UNAVAILABLE_TO_AGY\tlane=codex\tnext=agy:gemini-4-carbon-medium\t' "$AI_RUN_LOG"
reset
out="$(run env AI_RUN_CODEX_BIN="$TMP/nope/codex" AI_RUN_NO_CLAUDE_FALLBACK=1 "$AI" --role worker -- "x")"; rc=$?
check "codex missing, Codex-only job -> exit 69 CODEX_UNAVAILABLE (rc=$rc)" [ "$rc" -eq 69 ]
check "…named" grep -q 'NAMED STOP \[CODEX_UNAVAILABLE\]' <<<"$out"
check "…no claude, no agy" [ "$(claude_calls)$(calls agy)" = "00" ]
reset; echo out > "$TMP/codex-login"
out="$(run env AI_RUN_NO_CLAUDE_FALLBACK=1 "$AI" --role worker -- "x")"; rc=$?
check "codex logged out -> 69 CODEX_UNAVAILABLE (rc=$rc)" grep -q 'CODEX_UNAVAILABLE' <<<"$out"
check "…and codex exec never ran" [ "$(codex_calls)" -eq 0 ]
reset; echo apikey > "$TMP/codex-login"
out="$(run env AI_RUN_NO_CLAUDE_FALLBACK=1 "$AI" --role worker -- "x")"; rc=$?
check "codex on an API key (paid) -> 69 CODEX_UNAVAILABLE (rc=$rc)" [ "$rc" -eq 69 ]
check "…no claude, no exec" [ "$(claude_calls)$(codex_calls)" = "00" ]
reset; echo apikey > "$TMP/codex-login"
out="$(run "$AI" --role worker -- "x")"; rc=$?
check "codex on an API key in the full chain: never exec'd, the run goes on to Claude (rc=$rc)" [ "$rc|$(codex_calls)$(claude_calls)" = "0|01" ]
rm -f "$TMP/codex-login"

echo "=== 5. brain -> claude -p --model opus, never codex ==="
reset
out="$(run "$AI" --role brain --cwd "$REPO" -- "summarise the week")"; rc=$?
check "exit 0 (rc=$rc)" [ "$rc" -eq 0 ]
check "claude was called once" [ "$(claude_calls)" -eq 1 ]
check "…as -p --model opus --dangerously-skip-permissions, with the gates" grep -qxF -- "-p --model opus --dangerously-skip-permissions --settings $GATES" "$TMP/claude-args.log"
check "…with the prompt on its stdin" grep -qx 'summarise the week' "$TMP/claude-stdin"
check "…in --cwd" grep -qx "$(cd "$REPO" && pwd)" "$TMP/claude-pwd"
check "codex was never called" [ "$(codex_calls)" -eq 0 ]
check "the output came back" grep -q BRAIN-DONE <<<"$out"
reset
run env AI_RUN_CLAUDE_ARGS='--chrome --allowedTools=mcp__claude-in-chrome__*' "$AI" --role brain -- "list" >/dev/null
check "AI_RUN_CLAUDE_ARGS replaces the permission flag, unglobbed (the gates still added)" grep -qxF -- "-p --model opus --chrome --allowedTools=mcp__claude-in-chrome__* --settings $GATES" "$TMP/claude-args.log"

echo "=== 6. a kill reaches the engine; --out keeps what it printed ==="
reset; echo slow > "$TMP/codex-mode"
env PATH="$BIN:$PATH" "$AI" --role worker --out "$TMP/out.log" -- "long" & AIPID=$!
for _ in $(seq 1 50); do grep -q 'first line' "$TMP/out.log" 2>/dev/null && break; sleep 0.1; done
kill -TERM "$AIPID"; wait "$AIPID"; rc=$?
sleep 0.3
check "ai-run ends when killed (rc=$rc)" [ "$rc" -ne 0 ]
check "the line printed before the kill is in --out" grep -q 'first line' "$TMP/out.log"
absent "the codex child did not survive the kill" pgrep -f "$BIN/codex exec"

echo "=== 7. AI_RUN_WORKER=claude is her override; only the partner tail sets it (ci-sweep's own hand-off removed 4 Dec 2026: ai-run's chain is its one fallback) ==="
reset
run env AI_RUN_WORKER=claude "$AI" --role worker -- "by hand" >/dev/null
check "the override runs the worker on claude" [ "$(claude_calls)" -eq 1 ]
check "…logged as engine=claude-override" grep -q $'engine=claude-override' "$AI_RUN_LOG"
setters="$(cd "$ROOT" && git ls-files 2>/dev/null | grep -vxE 'ai-run|tests/test-ai-run.sh|README.md|docs/.*|scooter-watch-run-fix.sh' | while IFS= read -r f; do [ -f "$f" ] && grep -lE 'AI_RUN_WORKER=' "$f"; done)"
if [ -n "$(cd "$ROOT" && git ls-files 2>/dev/null | head -1)" ]; then
  check "no tracked job sets AI_RUN_WORKER (found: ${setters:-none})" [ -z "$setters" ]
else
  bad "could not list tracked files to look for AI_RUN_WORKER setters"
fi

echo "=== 7b. AI_RUN_WORKER=agy (her words 19 Dec 2026): Antigravity lanes only, never Claude, Codex or the credit ==="
reset
run env AI_RUN_WORKER=agy "$AI" --role worker -- "by hand" >/dev/null
check "the agy override never calls claude" [ "$(claude_calls)" -eq 0 ]
check "…never calls codex" [ "$(calls codex)" -eq 0 ]
check "…runs an agy lane" grep -qE 'lane=agy:' "$AI_RUN_LOG"
reset
out="$(run env AI_RUN_WORKER=bogus "$AI" --role worker -- "x" 2>&1)"; rc=$?
check "an unknown AI_RUN_WORKER is refused (rc=$rc)" [ "$rc" -eq 64 ]

# 9 Nov 2026: a reused PID (alive, not our child) made the wait loop spin at 100% CPU for 50 minutes.
reset; sleep 60 & FOREIGN=$!
( sleep 1; true ) & SUB=$!; wait "$SUB"
START=$(date +%s)
env PATH="$BIN:$PATH" AI_RUN_TEST_FOREIGN_PID="$FOREIGN" timeout 15 "$AI" --role worker --out "$TMP/out.log" -- "quick" >/dev/null 2>&1; rc=$?
check "a reused, foreign PID ends the wait instead of spinning (rc $rc)" test "$rc" -ne 124
check "a reused, foreign PID ends the wait within 10 s" test $(( $(date +%s) - START )) -lt 10
kill "$FOREIGN" 2>/dev/null
# 21 Nov 2026: a 100 KB prompt (a review with a PR's changed lines) must start the engine in seconds;
# the old whitespace check was quadratic in bash 3.2 and spun past the 20-minute seat cap.
reset; BIG="$(head -c 100000 /dev/zero | tr '\0' 'a' | fold -w 80)"
START=$(date +%s)
env PATH="$BIN:$PATH" timeout 30 /bin/bash "$AI" --role worker --out "$TMP/out.log" -- "$BIG" >/dev/null 2>&1; rc=$?
check "a 100 KB prompt reaches the engine (rc $rc)" test "$rc" -eq 0
check "a 100 KB prompt starts within 10 s" test $(( $(date +%s) - START )) -lt 10
reset; out="$(env PATH="$BIN:$PATH" /bin/bash "$AI" --role worker -- "$(printf '  \n\t ')"; echo "rc=$?")"
check "a blank prompt is still a NAMED STOP [NO_PROMPT] (rc 64)" grep -q 'rc=64$' <<<"$out"
echo "=== 8. a Claude usage limit, with the free credit unusable (vault locked), is exit 76 NAMED STOP [CLAUDE_LIMIT] resets <time>; after every other lane ==="
reset; echo weekly0 > "$TMP/claude-mode"
out="$(run "$AI" --role brain --out "$TMP/out.log" -- "plan the week")"; rc=$?
check "a limit notice with exit 0 is still exit 76 (rc=$rc)" [ "$rc" -eq 76 ]
check "…named, with Claude's own reset time" grep -q 'NAMED STOP \[CLAUDE_LIMIT\] resets Oct 30 at 9am (America/New_York)' <<<"$out"
check "…and the stop line is in --out too" grep -q 'NAMED STOP \[CLAUDE_LIMIT\]' "$TMP/out.log"
check "…codex was tried once, as the brain's fourth lane, after both Antigravity lanes were skipped at 0% unasked" [ "$(codex_calls)|$(calls agy)|$(grep -c . "$TMP/agy-usage.log")" = "1|0|2" ]
check "…claude ran once, not retried (the vault was locked, so no run on the key)" [ "$(claude_calls)" -eq 1 ]
check "…the vault was asked exactly once" [ "$(npm_calls)" -eq 1 ]
check "…the usage log's last line is exit 76 stop=CLAUDE_LIMIT with why the credit did not run" \
  grep -qE $'\tengine=claude-credit\tcaller=[^\t]+\texit=76\tstop=CLAUDE_LIMIT\tcredit=VAULT_UNREADABLE\tbytes=[1-9][0-9]*\tsecs=[0-9]+$' <<<"$(last_log)"
check "…after the plan's own line, stop=CLAUDE_LIMIT_TO_AGY with its lane, next lane and why" grep -qE $'\tengine=claude\tcaller=[^\t]+\texit=0\tstop=CLAUDE_LIMIT_TO_AGY\tseat=caller-token\tlane=claude\tnext=agy:claude-opus-5-5-high\twhy=resets Oct 30 at 9am[^\t]*\tbytes=[1-9][0-9]*\tsecs=[0-9]+$' <<<"$(last_log 5)"
reset; echo weekly1 > "$TMP/claude-mode"
out="$(run "$AI" --role brain -- "x")"; rc=$?
check "a limit notice with exit 1 is exit 76 (rc=$rc)" grep -q 'CLAUDE_LIMIT\] resets 9am (America/New_York)' <<<"$out"
reset; echo hour5 > "$TMP/claude-mode"
out="$(run "$AI" --role brain -- "x")"; rc=$?
check "the 5-hour wording is a CLAUDE_LIMIT (rc=$rc)" [ "$rc" -eq 76 ]
check "…resets 3pm" grep -q 'CLAUDE_LIMIT\] resets 3pm' <<<"$out"
reset; echo epoch > "$TMP/claude-mode"
out="$(run "$AI" --role brain -- "x")"; rc=$?
check "the epoch wording is a CLAUDE_LIMIT with a readable time (rc=$rc)" grep -qE 'CLAUDE_LIMIT\] resets [A-Z][a-z]{2} [0-9]+ at ' <<<"$out"
reset; echo noreset > "$TMP/claude-mode"
out="$(run "$AI" --role brain -- "x")"; rc=$?
check "no reset time is still a CLAUDE_LIMIT saying so (rc=$rc)" grep -q 'CLAUDE_LIMIT\] resets unknown (Claude gave no reset time' <<<"$out"
reset; echo essay > "$TMP/claude-mode"
out="$(run "$AI" --role brain -- "x")"; rc=$?
check "a long answer that only DISCUSSES limits is exit 0, not a stop (rc=$rc)" [ "$rc" -eq 0 ]
absent "…no CLAUDE_LIMIT" grep -q CLAUDE_LIMIT <<<"$out"
reset; echo limit > "$TMP/codex-mode"; echo weekly1 > "$TMP/claude-mode"
out="$(run "$AI" --role worker -- "fix")"; rc=$?
check "a Codex limit handed to a Claude that is also out ends at 76 CLAUDE_LIMIT (rc=$rc)" [ "$rc" -eq 76 ]
check "…codex ran once, claude once, nothing else" [ "$(codex_calls)$(claude_calls)" = "11" ]

echo "=== her pause: one date file stops every ai-run call, Codex and Claude, and nothing is lost ==="
tomorrow="$(date -v+1d +%Y-%m-%d 2>/dev/null || date -d tomorrow +%Y-%m-%d)"; yesterday="$(date -v-1d +%Y-%m-%d 2>/dev/null || date -d yesterday +%Y-%m-%d)"
reset; echo "$tomorrow" > "$TMP/pause"
out="$(AI_RUN_PAUSE_FILE="$TMP/pause" run "$AI" --role brain -- "summarise the week")"; rc=$?
check "paused brain: exit 75 (rc=$rc), the same 'work waits' code as a limit" [ "$rc" -eq 75 ]
check "…NAMED STOP [PAUSED] naming the date" grep -q "NAMED STOP \[PAUSED\] by the owner until $tomorrow" <<<"$out"
check "…and claude never ran" no_claude
out="$(AI_RUN_PAUSE_FILE="$TMP/pause" run "$AI" --role worker -- "fix it")"; rc=$?
check "paused worker: exit 75 and codex never ran (rc=$rc)" eval '[ "$rc" -eq 75 ] && [ ! -s "$TMP/codex-args.log" ]'
check "…the usage log records stop=PAUSED" grep -q 'stop=PAUSED' "$AI_RUN_LOG"
out="$(AI_RUN_IGNORE_PAUSE=1 AI_RUN_PAUSE_FILE="$TMP/pause" run "$AI" --role brain -- "her own run")"; rc=$?
check "a run she starts by hand (AI_RUN_IGNORE_PAUSE=1) still runs (rc=$rc)" eval '[ "$rc" -eq 0 ] && [ "$(claude_calls)" -eq 1 ]'
reset; echo "$yesterday" > "$TMP/pause"
out="$(AI_RUN_PAUSE_FILE="$TMP/pause" run "$AI" --role brain -- "summarise the week")"; rc=$?
check "an expired pause date runs as usual (rc=$rc)" eval '[ "$rc" -eq 0 ] && [ "$(claude_calls)" -eq 1 ]'
reset; echo "sometime soon" > "$TMP/pause"
out="$(AI_RUN_PAUSE_FILE="$TMP/pause" run "$AI" --role brain -- "summarise the week")"; rc=$?
check "a pause file with no readable date is still a pause, never 'no pause' (rc=$rc)" eval '[ "$rc" -eq 75 ] && no_claude && grep -q "does not hold a date" <<<"$out"'

echo "=== ai-pause: the one command that sets, shows and ends the pause ==="
PAUSE="$ROOT/ai-pause"; PF="$TMP/pause2"
out="$(AI_RUN_PAUSE_FILE="$PF" "$PAUSE" 1)"; check "ai-pause 1 writes tomorrow's date and says PAUSED until it" eval '[ "$(cat "$PF")" = "$tomorrow" ] && grep -q "PAUSED until $tomorrow" <<<"$out"'
reset; out="$(AI_RUN_PAUSE_FILE="$PF" run "$AI" --role brain -- "x")"; rc=$?
check "…and ai-run then stops on that file (rc=$rc)" eval '[ "$rc" -eq 75 ] && no_claude'
out="$(AI_RUN_PAUSE_FILE="$PF" "$PAUSE" "$yesterday")"; rc=$?
check "a date that is not ahead is refused and the pause is left as it was (rc=$rc)" eval '[ "$rc" -eq 64 ] && [ "$(cat "$PF")" = "$tomorrow" ]'
out="$(AI_RUN_PAUSE_FILE="$PF" "$PAUSE" banana)"; rc=$?
check "a word that is not a date is refused, nothing changed (rc=$rc)" eval '[ "$rc" -eq 64 ] && [ "$(cat "$PF")" = "$tomorrow" ]'
out="$(AI_RUN_PAUSE_FILE="$PF" "$PAUSE" off)"; check "ai-pause off removes the file and says no pause" eval '[ ! -e "$PF" ] && grep -q "no pause" <<<"$out"'
reset; out="$(AI_RUN_PAUSE_FILE="$PF" run "$AI" --role brain -- "x")"; rc=$?
check "…and ai-run runs again (rc=$rc)" eval '[ "$rc" -eq 0 ] && [ "$(claude_calls)" -eq 1 ]'

echo "=== the usage caps: runs a day per caller, and seconds per run (Claude only) ==="
reset; : > "$AI_RUN_LOG"
for i in 1 2 3; do AI_RUN_CALLER=loopy AI_RUN_MAX_RUNS=3 run "$AI" --role brain -- "round $i" >/dev/null; done
out="$(AI_RUN_CALLER=loopy AI_RUN_MAX_RUNS=3 run "$AI" --role brain -- "round 4")"; rc=$?
check "the 4th Claude run of a caller capped at 3 a day: exit 75, NAMED STOP [RUN_CAP] (rc=$rc)" eval '[ "$rc" -eq 75 ] && grep -q "NAMED STOP \[RUN_CAP\] loopy has already made 3 Claude runs today" <<<"$out"'
check "…and claude ran exactly 3 times" [ "$(claude_calls)" -eq 3 ]
out="$(AI_RUN_CALLER=other AI_RUN_MAX_RUNS=3 run "$AI" --role brain -- "someone else")"; rc=$?
check "another caller is not held by loopy's count (rc=$rc)" [ "$rc" -eq 0 ]
out="$(AI_RUN_CALLER=loopy AI_RUN_MAX_RUNS=3 run "$AI" --role worker -- "codex work")"; rc=$?
check "the run cap counts Claude runs only: the same caller's Codex run still runs (rc=$rc)" [ "$rc" -eq 0 ]
reset; echo slow > "$TMP/claude-mode"; t0=$SECONDS
out="$(AI_RUN_MAX_SECS=2 run "$AI" --role brain -- "think for a long time")"; rc=$?
check "a Claude run past its 2-second cap is stopped: exit 124 in well under the engine's 30 s (rc=$rc, $((SECONDS-t0)) s)" eval '[ "$rc" -eq 124 ] && [ $((SECONDS-t0)) -lt 15 ]'
check "…NAMED STOP [TIME_CAP], with what it printed before the cap kept and the late answer absent" eval 'grep -q "NAMED STOP \[TIME_CAP\]" <<<"$out" && grep -q STARTED <<<"$out" && ! grep -q LATE-ANSWER <<<"$out"'
reset
out="$(AI_RUN_MAX_SECS=2 run "$AI" --role brain -- "quick")"; rc=$?
check "a run that finishes inside its cap is untouched (rc=$rc)" eval '[ "$rc" -eq 0 ] && grep -q BRAIN-DONE <<<"$out" && ! grep -q TIME_CAP <<<"$out"'

echo "=== AI_RUN_MCP=none: Claude starts with no connectors ==="
reset
AI_RUN_MCP=none run "$AI" --role brain -- "judge this diff" >/dev/null
check "claude is started with --strict-mcp-config and an empty server list" grep -qF -- '--strict-mcp-config --mcp-config {"mcpServers":{}}' "$TMP/claude-args.log"
reset
run "$AI" --role brain -- "needs her connectors" >/dev/null
absent "without it the connectors are left as they are" grep -q -- '--strict-mcp-config' "$TMP/claude-args.log"
reset
out="$(AI_RUN_MCP=some run "$AI" --role brain -- "x" 2>&1)"; rc=$?
check "an unknown AI_RUN_MCP value is refused, never guessed (rc=$rc)" eval '[ "$rc" -eq 64 ] && no_claude'

echo "=== AI_RUN_BARE=1: a judge with no tools, no connectors and none of her settings (post-land-check, 27 Nov 2026) ==="
reset
AI_RUN_BARE=1 AI_RUN_CLAUDE_ARGS="--dangerously-skip-permissions --chrome" run "$AI" --role brain -- "judge this output" >/dev/null
check "claude is started with no tools, none of her settings and no connectors, but with the gates" grep -qxF -- "-p --model opus --tools  --setting-sources  --settings $GATES --strict-mcp-config --mcp-config {\"mcpServers\":{}}" "$TMP/claude-args.log"
absent "…and never with skipped permissions or Chrome, even if a caller asked (AI_RUN_CLAUDE_ARGS is ignored)" grep -qE -- '--dangerously-skip-permissions|--chrome' "$TMP/claude-args.log"
reset
out="$(AI_RUN_BARE=yes run "$AI" --role brain -- "x" 2>&1)"; rc=$?
check "an unknown AI_RUN_BARE value is refused, never guessed (rc=$rc)" eval '[ "$rc" -eq 64 ] && no_claude'

# From here on the day's run cap is off (it is proven above, and with the credit below): these sections make
# more Claude runs under one caller name than a real job may in a day.
export AI_RUN_MAX_RUNS=0
echo "=== 9. the plan is asked first, always: no limit, no vault, and a caller's key never reaches claude ==="
reset; echo open > "$TMP/vault-mode"
out="$(run env ANTHROPIC_API_KEY="caller-carried-key" "$AI" --role brain -- "summarise")"; rc=$?
check "a plan that answers is exit 0 with its answer (rc=$rc)" [ "$rc $out" = "0 BRAIN-DONE" ]
check "…the vault was never asked for the key" no_vault
check "…claude ran once" [ "$(claude_calls)" -eq 1 ]
check "…and saw NO key, though the caller's environment carried one ($(env_of 1))" [ "$(env_of 1)" = "key=unset other= npm= path=own" ]
check "…the usage log has one plain line for it, naming the seat" grep -qE $'\tengine=claude\tcaller=[^\t]+\texit=0\tseat=caller-token\tbytes=[1-9][0-9]*\tsecs=[0-9]+$' <<<"$(last_log)"
reset; echo open > "$TMP/vault-mode"; echo essay > "$TMP/claude-mode"
run "$AI" --role brain -- "x" > /dev/null; rc=$?
check "a long answer that discusses limits never opens the vault (rc=$rc)" no_vault

echo "=== 10. the plan is out: exactly ONE run on the free API credit, and its answer is the job's output ==="
reset; echo open > "$TMP/vault-mode"; echo weekly0 > "$TMP/claude-mode"
run env HOME="$TMP/home" "$AI" --role brain --cwd "$REPO" -- "plan the week" > "$TMP/so" 2> "$TMP/se"; rc=$?
check "exit 0 (rc=$rc)" [ "$rc" -eq 0 ]
check "stdout is exactly the credit run's answer: no limit notice, no stop, nothing added" [ "$(cat "$TMP/so")" = "$(printf 'CREDIT-DONE line one\nline two')" ]
check "…and stderr holds only the four hand-off lines, one per lane, in the brain's order" [ "$(sed -E 's/^ai-run: lane ([^ ]+) could not answer \(([A-Z_]+):.*; next lane: ([^ ]+)\.$/\1>\2>\3/' "$TMP/se" | tr '\n' ' ')" = "claude>CLAUDE_LIMIT>agy:claude-opus-5-5-high agy:claude-opus-5-5-high>AGY_LIMIT>agy:gemini-4-neon-high agy:gemini-4-neon-high>AGY_LIMIT>codex codex>CODEX_LIMIT>credit " ]
check "claude ran exactly twice: the plan, then once on the key" [ "$(claude_calls)" -eq 2 ]
check "…the vault was opened exactly once" [ "$(npm_calls)" -eq 1 ]
check "…from the vault's checkout, as npm run -s vault:run" [ "$(cat "$TMP/npm-pwd.log")" = "$TMP/boss-os" ]
check "the plan run saw no key ($(env_of 1))" [ "$(env_of 1)" = "key=unset other= npm= path=own" ]
check "the credit run saw the vault's key and NOTHING else the vault or npm added ($(env_of 2))" [ "$(env_of 2)" = "key=$KEYSUM other= npm= path=own" ]
check "the credit run's environment is the plan run's, name for name, the plan token swapped for the one key" \
  [ "$(names_of 2 | grep -vx ANTHROPIC_API_KEY)|$(names_of 2 | grep -cx ANTHROPIC_API_KEY)|$(names_of 1 | grep -cx CLAUDE_CODE_OAUTH_TOKEN)|$(names_of 2 | grep -cx CLAUDE_CODE_OAUTH_TOKEN)" = "$(names_of 1 | grep -vx CLAUDE_CODE_OAUTH_TOKEN)|1|1|0" ]
check "…and that comparison saw real environments (PATH and HOME are in both)" [ "$(names_of 1 | grep -cxE 'PATH|HOME')$(names_of 2 | grep -cxE 'PATH|HOME')" = "22" ]
check "both runs got the same prompt on stdin (the prompt starts again)" [ "$(grep -c '^plan the week$' "$TMP/claude-stdins.log")" -eq 2 ]
check "the credit run is the plan's command, on the plan's claude_api model, plus the event stream that carries the cost" \
  [ "$(sed -n 2p "$TMP/claude-args.log")" = "$(sed -n 1p "$TMP/claude-args.log" | sed "s/--model $(plan_model 1 claude_seat) /--model $(plan_model 1 claude_api) /") --output-format stream-json --verbose" ]
check "…and ran in --cwd, not in the vault's checkout" grep -qx "$(cd "$REPO" && pwd)" "$TMP/claude-pwd"
check "the usage log: the plan's line says it moved on to Antigravity" grep -qE $'\trole=brain\tengine=claude\tcaller=[^\t]+\texit=0\tstop=CLAUDE_LIMIT_TO_AGY\tseat=caller-token\tlane=claude\tnext=agy:claude-opus-5-5-high\t' <<<"$(last_log 5)"
check "…and Codex's line, the last before the credit, says it moved to the credit" grep -qE $'\trole=brain\tengine=codex\tcaller=[^\t]+\texit=1\tstop=CODEX_LIMIT_TO_CREDIT\tlane=codex\tnext=credit\twhy=resets Nov 7th' <<<"$(last_log 2)"
check "…and the credit run's line has the date, caller, reported cost, key source and that the prompt restarted" \
  grep -qE $'^20[0-9-]+T[0-9:+-]+\trole=brain\tengine=claude-credit\tcaller=[^\t]+\texit=0\tcost_usd=0\\.003200\tkey_source=ANTHROPIC_API_KEY\tprompt=restarted\tbytes=[1-9][0-9]*\tsecs=[0-9]+$' <<<"$(last_log)"
check "the private directory of the run is gone" [ -z "$(ls "$TMP/tmp")" ]
check "nothing was written under HOME (no profile, no settings, no shell file)" [ -z "$(find "$TMP/home" -mindepth 1)" ]
reset; echo open > "$TMP/vault-mode"; echo weekly0 > "$TMP/claude-mode"
echo "earlier line" > "$TMP/out.log"
echo "prompt from stdin" | run "$AI" --role brain --out "$TMP/out.log" > "$TMP/so" 2> /dev/null; rc=$?
check "--out and the prompt on stdin: exit 0 (rc=$rc), nothing on stdout" [ "$rc|$(cat "$TMP/so")" = "0|" ]
check "…--out is what was there before plus the answer; the plan's notice is gone" [ "$(cat "$TMP/out.log")" = "$(printf 'earlier line\nCREDIT-DONE line one\nline two')" ]
check "…the credit run got the stdin prompt" grep -qx 'prompt from stdin' "$TMP/claude-stdin"
reset; echo open > "$TMP/vault-mode"; echo weekly0 > "$TMP/claude-mode"; echo foreign > "$TMP/credit-mode"
echo "earlier line" > "$TMP/out.log"
run "$AI" --role brain --out "$TMP/out.log" -- "x" > /dev/null 2>&1; rc=$?
check "something else wrote to --out meanwhile: it is kept, and the answer is appended after it (rc=$rc)" \
  [ "$(cat "$TMP/out.log")" = "$(printf 'earlier line\nFOREIGN LINE\nCREDIT-DONE')" ]
reset; echo open > "$TMP/vault-mode"; echo partial > "$TMP/claude-mode"
out="$(run "$AI" --role brain -- "three steps")"; rc=$?
check "a limit after partial output: the answer is the credit run's, from the start (rc=$rc)" [ "$rc $out" = "0 $(printf 'CREDIT-DONE line one\nline two')" ]
check "…and the record says the prompt restarted" grep -qE $'\tprompt=restarted\tbytes=[1-9][0-9]*\tsecs=[0-9]+$' <<<"$(last_log)"
reset; echo open > "$TMP/vault-mode"; echo weekly1 > "$TMP/claude-mode"; echo limit > "$TMP/codex-mode"
out="$(run env AI_RUN_WORKER=claude "$AI" --role worker -- "by hand")"; rc=$?
check "the worker role on Claude, with Antigravity and Codex out too, takes the same one credit run (rc=$rc)" [ "$rc|$(claude_calls)$(npm_calls)" = "0|21" ]
check "…its plan line keeps engine=claude-override and exit 1, and hands on to Antigravity Claude, never straight to the credit" grep -qE $'\trole=worker\tengine=claude-override\tcaller=[^\t]+\texit=1\tstop=CLAUDE_LIMIT_TO_AGY\tseat=caller-token\tlane=claude\tnext=agy:claude-[^\t]+\twhy=[^\t]+\tbytes=[1-9][0-9]*\tsecs=[0-9]+$' "$AI_RUN_LOG"
reset; echo open > "$TMP/vault-mode"; echo limit > "$TMP/codex-mode"; echo weekly1 > "$TMP/claude-mode"
out="$(run "$AI" --role worker -- "fix")"; rc=$?
check "Codex out, then Claude's plan out: still ONE credit run, and it answers (rc=$rc)" [ "$rc|$(codex_calls)$(claude_calls)$(npm_calls)" = "0|121" ]
check "…the answer follows the Codex hand-off line" grep -q 'CREDIT-DONE line one' <<<"$out"
absent "…and no limit notice or stop is left in it" grep -qE 'weekly limit|NAMED STOP' <<<"$out"
reset; echo open > "$TMP/vault-mode"; echo weekly0 > "$TMP/claude-mode"
out="$(run env AI_RUN_CLAUDE_ARGS='--max-turns 3 --output-format json' "$AI" --role brain -- "x")"; rc=$?
check "a job with its own --output-format gets Claude's own output back, no second format added (rc=$rc)" \
  [ "$rc|$(sed -n 2p "$TMP/claude-args.log")" = "0|-p --model $(plan_model 1 claude_api) --max-turns 3 --output-format json --settings $GATES" ]
check "…the answer is the raw result event" grep -q '^{"type":"result".*"result":"CREDIT-DONE' <<<"$out"
check "…and its cost is still recorded" grep -q $'\tcost_usd=0\\.003200\t' <<<"$(last_log)"

echo "=== 11. the credit cannot run: the named stop with its own reason; never success, never a second try ==="
outage() { # outage <label> <vault-mode> <credit-mode> <credit code> <claude calls> <reason regex> [cost logged: a number, unknown, or nothing when claude never started]
  reset; echo "$2" > "$TMP/vault-mode"; echo "$3" > "$TMP/credit-mode"; echo weekly0 > "$TMP/claude-mode"
  run "$AI" --role brain --out "$TMP/out.log" -- "plan" > "$TMP/so" 2> "$TMP/se"; local rc=$?
  check "$1: exit 76 (rc=$rc)" [ "$rc" -eq 76 ]
  check "$1: stdout is the reason line, then the unchanged named stop as the LAST line" \
    [ "$(sed -n 1p "$TMP/so" | grep -cE "^The free API credit was tried once and did not run: $6")$(sed -n 2p "$TMP/so")$(grep -c . "$TMP/so")" = "1${STOP_WEEKLY0_CHAIN}2" ]
  check "$1: --out holds the reason and the stop, and no answer (the plan's notice went at the hand-off)" \
    [ "$(sed -n 1p "$TMP/out.log" | cut -c1-48)|$(sed -n 2p "$TMP/out.log")|$(grep -c . "$TMP/out.log")" = "The free API credit was tried once and did not r|$STOP_WEEKLY0_CHAIN|2" ]
  absent "$1: no answer text anywhere" grep -q 'CREDIT-DONE' "$TMP/so" "$TMP/out.log"
  check "$1: claude ran $5 time(s) in all, the vault was asked once at most" [ "$(claude_calls)|$(npm_calls | sed 's/^[01]$/at-most-1/')" = "$5|at-most-1" ]
  check "$1: the usage log ends exit 76 stop=CLAUDE_LIMIT credit=$4${7:+ cost_usd=$7}" grep -qE $'\tengine=claude-credit\tcaller=[^\t]+\texit=76\tstop=CLAUDE_LIMIT\tcredit='"$4${7:+$'\t'cost_usd=${7//./\\.}}"$'\tbytes=[1-9][0-9]*\tsecs=[0-9]+$' <<<"$(last_log)"
  check "$1: the private directory of the run is gone" [ -z "$(ls "$TMP/tmp")" ]
}
outage "vault locked"        locked  ok      VAULT_UNREADABLE 1 'the Boss OS vault did not open \(vault:run exit 1: VAULT GATE: No vault master key in Keychain'
outage "API gate refused"   gated   ok      GATE_REFUSED     1 'the Claude API gate refused the run \(NAMED STOP \[CLAUDE_API_CREDIT_OUT\]'
outage "no key in the vault" nokey   ok      NO_KEY           1 'the Boss OS vault holds no ANTHROPIC_API_KEY\.$'
outage "credit used up"      open    low     REFUSED          2 'Claude on the key said: Credit balance is too low \(HTTP 400\)$' 0.000000
outage "key invalid"         open    invalid REFUSED          2 'Claude on the key said: Invalid API key · Fix external API key \(HTTP 401\)$' 0.000000
outage "org refuses"         open    refused REFUSED          2 'Claude on the key said: This organization has been disabled\. \(HTTP 403\)$' 0.000000
outage "network down"        open    netdown REFUSED          2 'Claude on the key said: API Error: Connection error\.$' 0.000000
outage "a limit of its own"  open    limit   LIMIT            2 'the run on the key reported a limit of its own: You.ve hit your weekly limit' 0.000000
outage "an empty answer"     open    empty   NO_ANSWER        2 'Claude on the key handed back an empty answer\.$' 0.010000
outage "only an API error"   open    apierr  NO_ANSWER        2 'the run on the key handed back only an API error\.$' 0.000000
outage "an unreadable answer" open   garbage NO_ANSWER        2 'Claude on the key gave no answer \(exit 139\): Segmentation fault$' unknown
outage "silence with exit 0" open    silent  NO_ANSWER        2 'Claude on the key gave no answer \(exit 0\): it printed nothing$' unknown
outage "an answer but a failed exit" open okbutrc NO_ANSWER   2 'Claude on the key answered but ended with exit 3, so its answer is not used\.$' 0.002000
reset; echo weekly0 > "$TMP/claude-mode"
out="$(run env AI_RUN_VAULT_REPO="$TMP/no-such-checkout" "$AI" --role brain -- "x")"; rc=$?
check "no vault checkout on this machine: exit 76 (rc=$rc)" [ "$rc" -eq 76 ]
check "…said so" grep -q 'did not run: the Boss OS vault cannot be run on this machine' <<<"$out"
check "…and nothing was run in its place" no_vault
check "…the usage log says credit=VAULT_UNREADABLE, and no cost: claude never started" grep -qE $'\tstop=CLAUDE_LIMIT\tcredit=VAULT_UNREADABLE\tbytes=[1-9][0-9]*\tsecs=[0-9]+$' <<<"$(last_log)"

echo "=== 12. AI_RUN_NO_CREDIT=1 (a job that needs her claude.ai sign-in): the old named stop, byte for byte ==="
reset; echo open > "$TMP/vault-mode"; echo weekly0 > "$TMP/claude-mode"
echo "earlier line" > "$TMP/out.log"
run env AI_RUN_NO_CREDIT=1 "$AI" --role brain --out "$TMP/out.log" -- "read her mail" > "$TMP/so" 2> "$TMP/se"; rc=$?
check "exit 76 (rc=$rc)" [ "$rc" -eq 76 ]
check "stdout is the named stop alone" [ "$(cat "$TMP/so")" = "$STOP_WEEKLY0" ]
check "--out is the earlier line, the plan's notice and the stop, nothing else" [ "$(cat "$TMP/out.log")" = "$(printf 'earlier line\n%s\n%s' "$NOTICE_WEEKLY0" "$STOP_WEEKLY0")" ]
check "the vault was never asked" no_vault
check "claude ran once" [ "$(claude_calls)" -eq 1 ]
check "the usage log line is the old one: exit 76 stop=CLAUDE_LIMIT, then only the seat" grep -qE $'\tengine=claude\tcaller=[^\t]+\texit=76\tstop=CLAUDE_LIMIT\tseat=caller-token\tbytes=[1-9][0-9]*\tsecs=[0-9]+$' <<<"$(last_log)"
reset; echo open > "$TMP/vault-mode"; echo weekly1 > "$TMP/claude-mode"
out="$(run env AI_RUN_NO_CREDIT=1 "$AI" --role brain -- "x")"; rc=$?
check "without --out: the notice then the stop, as before (rc=$rc)" \
  [ "$rc|$out" = "76|$(printf "You've hit your weekly limit · resets 9am (America/New_York)\nNAMED STOP [CLAUDE_LIMIT] resets 9am (America/New_York) — the work waits for the reset; no Codex or free fallback.")" ]
check "…and no vault" no_vault

check "pnp-listings (Claude in Chrome is on the Mac's login only) runs on the login seat: its ai-run call sets AI_RUN_SEAT=login" \
  grep -qE "AI_RUN_SEAT=login .*AI_RUN_CLAUDE_ARGS='--chrome " "$ROOT/pnp-listings.sh"
shorts_worker_is_routine() { # exactly one worker call in shorts-arm.sh: kind 4 (public writing in bulk), with --routine
  local calls; calls="$(grep -E '^[^#]*"\$AI_RUN" --kind 4' "$ROOT/shorts-arm.sh")"
  [ "$(printf '%s\n' "$calls" | grep -c .)" -eq 1 ] && grep -q -- '--kind 4 --routine ' <<<"$calls"
}
check "the scheduled shorts-arm worker is kind 4 routine work: its one worker call passes --kind 4 --routine (her model plan, 4 Dec 2026)" shorts_worker_is_routine
check "pnp-listings runs on kind 4 (public writing in bulk), on Claude for its Chrome tools" grep -qE '^[^#]*ai-run --kind 4 --role brain ' "$ROOT/pnp-listings.sh"
check "the shorts-arm email (Gmail connector, on the Mac's login only) runs on the login seat: its brain call sets AI_RUN_SEAT=login" \
  grep -qE '^AI_RUN_SEAT=login "\$AI_RUN" --role brain .*Gmail connector' "$ROOT/shorts-arm.sh"
connector_calls="$(cd "$ROOT" && git ls-files 2>/dev/null | grep -vE '^(tests/|docs/|README\.md$|ai-run$)' | while IFS= read -r f; do
  [ -f "$f" ] && [ ! -L "$f" ] && grep -nE '(ai-run|AI_RUN"?) .*(--chrome|connector)|--chrome.*(ai-run|AI_RUN)' "$f" | grep -vE '^[0-9]+:[[:space:]]*#' | grep -v 'AI_RUN_SEAT=login' | sed "s|^|$f:|"; done)"
# (The symlinked runners, such as mailbox-sweep.sh, are Boss OS's files: that repo sets the flag in them, and its
# validate:claude-runs CONNECTOR_SEATS check holds it there.)
check "no job of this repo hands ai-run a connector or Chrome prompt without AI_RUN_SEAT=login (found: ${connector_calls:-none})" [ -z "$connector_calls" ]

echo "=== 13. the test-only switch: refused for any caller not named test-…; never a real job's road to the credit ==="
reset; echo open > "$TMP/vault-mode"
out="$(run env AI_RUN_TEST_PLAN_LIMITED=1 AI_RUN_CALLER=ship-review "$AI" --role brain -- "x")"; rc=$?
check "a real caller is refused: exit 64 NAMED STOP [TEST_ONLY] (rc=$rc)" [ "$rc|${out%%]*}" = "64|NAMED STOP [TEST_ONLY" ]
check "…claude never ran" no_claude
check "…nor the vault" no_vault
out="$(run env AI_RUN_TEST_PLAN_LIMITED=1 "$AI" --role brain -- "x")"; rc=$?
check "no caller name at all is refused too (rc=$rc)" [ "$rc|$(claude_calls)|$(npm_calls)" = "64|0|0" ]
out="$(run env AI_RUN_TEST_PLAN_LIMITED=1 AI_RUN_CALLER=attest-x "$AI" --role brain -- "x")"; rc=$?
check "a name that only CONTAINS test- is refused (rc=$rc)" [ "$rc|$(claude_calls)|$(npm_calls)" = "64|0|0" ]
reset; echo open > "$TMP/vault-mode"
out="$(run env AI_RUN_TEST_PLAN_LIMITED=1 AI_RUN_CALLER=test-credit "$AI" --role brain -- "reply with the word ok")"; rc=$?
check "a test- caller: the plan is not asked, ONE run on the key answers (rc=$rc)" [ "$rc|$(claude_calls)$(npm_calls)|$(env_of 1)" = "0|11|key=$KEYSUM other= npm= path=own" ]
check "…logged as the test switch" grep -qE $'\tstop=TEST_PLAN_LIMITED_TO_CREDIT\tbytes=[1-9][0-9]*\tsecs=[0-9]+$' <<<"$(last_log 2)"
check "…then the credit run, under the test caller's name" grep -q $'\tengine=claude-credit\tcaller=test-credit\texit=0\tcost_usd=' <<<"$(last_log)"
reset
out="$(run env AI_RUN_TEST_PLAN_LIMITED=1 AI_RUN_CALLER=test-credit "$AI" --role brain -- "x")"; rc=$?
check "a test- caller with the vault locked: exit 76 and claude never ran (rc=$rc)" [ "$rc|$(claude_calls)" = "76|0" ]
check "…the stop says the plan was not asked" grep -q 'NAMED STOP \[CLAUDE_LIMIT\] resets unknown (test-only switch: the plan was not asked)' <<<"$out"

echo "=== 13b. THE SEAT: every seat run on her seq.taylor plan token; the Mac's login only for Chrome or a connector; never a silent fall between them ==="
keep_signin() { for f in out.log so se claude-args.log npm-args.log claude-names.log ai-run.log; do [ -e "$TMP/$f" ] && cp "$TMP/$f" "$TMP/kept-signin-$1-$f"; done; }
seat_of() { grep -oE $'\tseat=[^\t]+' <<<"$(last_log "${1:-1}")" | cut -d= -f2; }
# (a) a caller with no token (a launchd job): the vault's token, read for this one run
reset; echo open > "$TMP/vault-mode"; echo ended > "$TMP/mac-login"; echo "earlier line" > "$TMP/out.log"
run env -u CLAUDE_CODE_OAUTH_TOKEN ANTHROPIC_API_KEY="caller-carried-key" "$AI" --role brain --out "$TMP/out.log" -- "plan the week" > "$TMP/so" 2> "$TMP/se"; rc=$?
keep_signin ok
check "no caller token: exit 0 on the vault's plan token, though the Mac's login has ended (rc=$rc)" [ "$rc" -eq 0 ]
check "…--out is the earlier line and the answer" [ "$(cat "$TMP/out.log")" = "$(printf 'earlier line\nBRAIN-DONE')" ]
check "…claude ran ONCE, on the vault's token, with no key though the caller carried one ($(token_of 1), $(env_of 1))" [ "$(claude_calls)|$(token_of 1)|$(env_of 1)" = "1|$TOKSUM|key=unset other= npm= path=own" ]
check "…the vault was asked once, from its checkout" [ "$(npm_calls)|$(cat "$TMP/npm-pwd.log")" = "1|$TMP/boss-os" ]
check "…claude's environment carries the token under CLAUDE_CODE_OAUTH_TOKEN alone (not the vault's name)" [ "$(names_of 1 | grep -cx CLAUDE_CODE_OAUTH_TOKEN)$(names_of 1 | grep -cx ANTHROPIC_CLAUDE_CODE_OAUTH_TOKEN)" = "10" ]
check "…the usage log says which account paid: seat=seq.taylor-token" grep -qE $'\tengine=claude\tcaller=[^\t]+\texit=0\tseat=seq.taylor-token\tbytes=[1-9][0-9]*\tsecs=[0-9]+$' <<<"$(last_log)"
check "…and stdout and stderr are empty (the answer went to --out)" [ "$(cat "$TMP/so" "$TMP/se")" = "" ]
# (b) a caller under boss-os vault:run carries the vault's token under both names: used as is, no second vault read
reset
out="$(run env CLAUDE_CODE_OAUTH_TOKEN="$TOKEN" ANTHROPIC_CLAUDE_CODE_OAUTH_TOKEN="$TOKEN" "$AI" --role brain -- "x")"; rc=$?
check "a caller under vault:run: one run on the vault's token, vault not reopened (rc=$rc)" [ "$rc|$out|$(claude_calls)|$(token_of 1)|$(npm_calls)" = "0|BRAIN-DONE|1|$TOKSUM|0" ]
check "…logged seat=seq.taylor-token, and ANTHROPIC_CLAUDE_CODE_OAUTH_TOKEN never reached claude" [ "$(seat_of)|$(names_of 1 | grep -cx ANTHROPIC_CLAUDE_CODE_OAUTH_TOKEN)" = "seq.taylor-token|0" ]
# (c) a caller that set its own token: used first, and named as the caller's
reset; echo open > "$TMP/vault-mode"
out="$(run "$AI" --role brain -- "x")"; rc=$?
check "a token the caller set is used first: one run on it, vault never opened (rc=$rc)" [ "$rc|$out|$(claude_calls)|$(token_of 1)|$(npm_calls)" = "0|BRAIN-DONE|1|$CALLSUM|0" ]
check "…logged seat=caller-token" [ "$(seat_of)" = caller-token ]
# (d) the worker's Claude lane takes the token too
reset; echo limit > "$TMP/codex-mode"
run env -u CLAUDE_CODE_OAUTH_TOKEN ANTHROPIC_CLAUDE_CODE_OAUTH_TOKEN="$TOKEN" "$AI" --role worker -- "fix" > /dev/null 2>&1; rc=$?
check "a worker that reaches Claude runs it on the plan token (rc=$rc, $(token_of 1))" [ "$rc|$(token_of 1)|$(seat_of)" = "0|$TOKSUM|seq.taylor-token" ]
# (e) NO TOKEN: a named fall, never the Mac's login
seat_missing() { # seat_missing <label> <signin code> <why regex>
  run env -u CLAUDE_CODE_OAUTH_TOKEN AI_RUN_VAULT_SECS=1 AI_RUN_NO_CREDIT=1 "$AI" --role brain --out "$TMP/out.log" -- "x" > "$TMP/so" 2> "$TMP/se"; rc=$?
  check "$1: exit 78 NAMED STOP [SEAT_TOKEN_MISSING], never success (rc=$rc)" [ "$rc" -eq 78 ]
  check "…claude NEVER ran (no run on the Mac's login)" no_claude
  check "…the stop names why" grep -qE "^NAMED STOP \[SEAT_TOKEN_MISSING\] no plan token for the Claude seat \($3\); this run was not moved to the Mac's login" "$TMP/so"
  check "…the usage log says seat=none signin=$2" grep -qE $'\texit=78\tstop=SEAT_TOKEN_MISSING\tseat=none\tsignin='"$2"$'\tbytes=' <<<"$(last_log)"
}
reset; seat_missing "vault locked" VAULT_UNREADABLE 'the Boss OS vault did not open or did not answer within 1 s'
reset; echo open > "$TMP/vault-mode"; mv "$TMP/vault/token" "$TMP/vault-token.away"
seat_missing "the vault holds no token" NO_TOKEN 'the Boss OS vault holds no ANTHROPIC_CLAUDE_CODE_OAUTH_TOKEN'
mv "$TMP/vault-token.away" "$TMP/vault/token"
reset; echo hang > "$TMP/vault-mode"; t0=$SECONDS
seat_missing "a vault that never answers" VAULT_UNREADABLE 'the Boss OS vault did not open or did not answer within 1 s'
check "…given up on within its bound ($((SECONDS - t0)) s)" [ "$((SECONDS - t0))" -lt 10 ]
reset; echo open > "$TMP/vault-mode"; mv "$TMP/vault/token" "$TMP/vault-token.away"; printf 'not a token' > "$TMP/vault/token"
seat_missing "the vault's sign-in is not a token" BAD_TOKEN "the vault's Claude sign-in is not a token"
mv "$TMP/vault-token.away" "$TMP/vault/token"
reset
AI_RUN_VAULT_REPO="$TMP/no-such-checkout" seat_missing "no vault checkout on this machine" VAULT_UNREADABLE 'the Boss OS vault cannot be run on this machine \(it needs [^)]*\)'
reset
out="$(run env CLAUDE_CODE_OAUTH_TOKEN="short" AI_RUN_NO_CREDIT=1 "$AI" --role brain -- "x")"; rc=$?
check "a caller's value that is not a token: exit 78, claude never ran (rc=$rc)" [ "$rc" -eq 78 ] && no_claude
check "…logged signin=BAD_TOKEN" [ "$(grep -oE $'\tsignin=[^\t]+' <<<"$(last_log)")" = $'\tsignin=BAD_TOKEN' ]
reset; echo open > "$TMP/vault-mode"; mv "$TMP/vault/token" "$TMP/vault-token.away"
out="$(run env -u CLAUDE_CODE_OAUTH_TOKEN "$AI" --role brain -- "x" 2> "$TMP/se")"; rc=$?
mv "$TMP/vault-token.away" "$TMP/vault/token"
check "no token in the brain's whole chain: the seat falls BY NAME to the next lane, and the chain answers (rc=$rc)" [ "$rc|$(head -1 "$TMP/se" | grep -c 'lane claude could not answer (SEAT_TOKEN_MISSING')" = "0|1" ]
check "…the hand-off is in the usage log, and claude ran only on the key at the end ($(claude_calls) call, $(env_of 1))" \
  [ "$(grep -c $'\tstop=SEAT_TOKEN_MISSING_TO_AGY\tseat=none\tsignin=NO_TOKEN\tlane=claude' "$AI_RUN_LOG")|$(claude_calls)|$(env_of 1)" = "1|1|key=$KEYSUM other= npm= path=own" ]
# (f) Claude refuses the token: a named fall, never retried on the Mac's login
reset; echo refused > "$TMP/token-mode"
out="$(run env AI_RUN_NO_CREDIT=1 "$AI" --role brain -- "x")"; rc=$?
check "a refused token: exit 78 NAMED STOP [SEAT_TOKEN_REFUSED] (rc=$rc)" [ "$rc" -eq 78 ] && grep -q '^NAMED STOP \[SEAT_TOKEN_REFUSED\] Claude refused the plan token (caller-token)' <<<"$out"
check "…claude ran once, on the token, and was not retried on the login ($(claude_calls), $(token_of 1))" [ "$(claude_calls)|$(token_of 1)" = "1|$CALLSUM" ]
# (f2) the same refusal in a stream-json run (Simone's turns): found in the CLI's failed result, however long the output
reset; echo streamrefused > "$TMP/token-mode"
out="$(run env AI_RUN_NO_CREDIT=1 "$AI" --role brain -- "x")"; rc=$?
check "a refused token in a stream-json run: exit 78 NAMED STOP [SEAT_TOKEN_REFUSED] (rc=$rc)" [ "$rc" -eq 78 ] && grep -q '^NAMED STOP \[SEAT_TOKEN_REFUSED\]' <<<"$out"
check "…and the stop quotes the CLI's own error, not the start of the stream" grep -q '^NAMED STOP \[SEAT_TOKEN_REFUSED\].*: Failed to authenticate. API Error: 401 OAuth access token is invalid. —' <<<"$out"
reset; echo streamtalk > "$TMP/token-mode"
out="$(run env AI_RUN_NO_CREDIT=1 "$AI" --role brain -- "x")"; rc=$?
check "a stream-json answer that only talks about signing in is an answer, not a refusal (rc=$rc)" [ "$rc|$(grep -c '^NAMED STOP' <<<"$out")" = "0|0" ]
# (g) AI_RUN_SEAT=login (a Gmail connector job): the Mac's login, no token even when the caller carries one, no credit
reset; echo open > "$TMP/vault-mode"
out="$(run env -u CLAUDE_CONFIG_DIR ANTHROPIC_CLAUDE_CODE_OAUTH_TOKEN="$TOKEN" AI_RUN_SEAT=login "$AI" --role brain -- "read my mail")"; rc=$?
check "AI_RUN_SEAT=login: one run on the Mac's login (rc=$rc)" [ "$rc|$out|$(claude_calls)" = "0|BRAIN-DONE|1" ]
check "…with NO token in claude's environment, though the caller carried both names" [ "$(token_of 1)|$(names_of 1 | grep -cE '^(ANTHROPIC_)?CLAUDE_CODE_OAUTH_TOKEN$')" = "unset|0" ]
check "…the vault never opened, and the log names the login's account: seat=login:seq.taylor" [ "$(npm_calls)|$(seat_of)" = "0|login:seq.taylor" ]
reset
run env CLAUDE_CONFIG_DIR="$TMP/home/.claude-wp" AI_RUN_SEAT=login "$AI" --role brain -- "x" > /dev/null 2>&1
check "…on the West Peek config dir the log says seat=login:west-peek" [ "$(seat_of)" = login:west-peek ]
reset; echo open > "$TMP/vault-mode"; echo weekly0 > "$TMP/claude-mode"
out="$(run env AI_RUN_SEAT=login "$AI" --role brain -- "x")"; rc=$?
check "a login run at its limit is the plain CLAUDE_LIMIT stop: no Antigravity, Codex or credit, no vault (rc=$rc)" [ "$rc|$(claude_calls)|$(npm_calls)|$(calls agy)|$(calls codex)" = "76|1|0|0|0" ]
reset; echo ended > "$TMP/mac-login"
out="$(run env AI_RUN_SEAT=login "$AI" --role brain -- "x")"; rc=$?
check "a login run whose sign-in has ended: exit 69 NAMED STOP [CLAUDE_SIGNED_OUT], never moved to the token (rc=$rc)" \
  [ "$rc|$(claude_calls)|$(token_of 1)|$(npm_calls)" = "69|1|unset|0" ] && grep -q '^NAMED STOP \[CLAUDE_SIGNED_OUT\]' <<<"$out"
# (h) Claude in Chrome implies the login; the knob takes nothing else
reset
run env AI_RUN_CLAUDE_ARGS="--chrome --allowedTools=mcp__claude-in-chrome__*" "$AI" --role brain -- "x" > /dev/null 2>&1; rc=$?
check "--chrome runs on the login with no token (rc=$rc, $(token_of 1))" [ "$rc|$(token_of 1)" = "0|unset" ] && [ "$(seat_of)" != caller-token ]
reset
out="$(run env AI_RUN_SEAT=token AI_RUN_CLAUDE_ARGS="--chrome" "$AI" --role brain -- "x" 2>&1)"; rc=$?
check "AI_RUN_SEAT=token with --chrome is refused before any run (rc=$rc)" [ "$rc" -eq 64 ] && no_claude
out="$(run env AI_RUN_SEAT=westpeek "$AI" --role brain -- "x" 2>&1)"; rc=$?
check "AI_RUN_SEAT takes only token or login (rc=$rc)" [ "$rc" -eq 64 ] && no_claude
out="$(run env ANTHROPIC_CLAUDE_CODE_OAUTH_TOKEN="$TOKEN" "$AI" --signin-child extra 2>&1)"; rc=$?
check "the sign-in child is internal: refused with any argument (rc=$rc)" [ "$rc" -eq 64 ]
absent "…and says nothing of the token" grep -qF -- "$TOKEN" <<<"$out"
# (i) the token is in no process's arguments, and a kill reaches claude
reset; echo open > "$TMP/vault-mode"; echo slow > "$TMP/claude-mode"
env PATH="$BIN:$PATH" CLAUDE_CODE_OAUTH_TOKEN= "$AI" --role brain --out "$TMP/out.log" -- "long" > /dev/null 2>&1 & AIPID=$!
for _ in $(seq 1 100); do grep -q STARTED "$TMP/out.log" 2>/dev/null && break; sleep 0.1; done
check "the token's run started" grep -q STARTED "$TMP/out.log"
absent "…and the token is in NO process's arguments while it runs" grep -qF -- "$TOKEN" <<<"$(ps -A -ww -o args= 2>/dev/null)"
check "…the process list was really read (the stub is in it)" grep -qF -- "$BIN/claude -p" <<<"$(ps -A -ww -o args= 2>/dev/null)"
kill -TERM "$AIPID"; wait "$AIPID" 2>/dev/null; sleep 0.3
absent "a kill during the token's run reaches claude" pgrep -f "$BIN/claude -p"
absent "ai-run never exports or stores the token, and puts it in one claude's environment by one prefix assignment only" \
  grep -nE '(export|declare -x|launchctl setenv|defaults write)[^#]*CLAUDE_CODE_OAUTH_TOKEN|CLAUDE_CODE_OAUTH_TOKEN=[^"]' "$AI"
check "…and that one assignment is there" [ "$(grep -c 'CLAUDE_CODE_OAUTH_TOKEN="$SIGNIN" "${CMD\[@\]}" >> "$DEST" 2>&1 &' "$AI")" -eq 1 ]

echo "=== 14. the key's value is in nothing the run leaves, even when claude itself prints it ==="
: > "$AI_RUN_LOG"
leaks() { grep -rlF -- "$1" "$TMP" 2>/dev/null | grep -v "^$TMP/vault/"; }
check "the search can see a key: it finds the fake vault's own copy" grep -rqF -- "$KEY" "$TMP/vault"
for mode in ok leak errleak crashleak low; do
  reset; echo open > "$TMP/vault-mode"; echo "$mode" > "$TMP/credit-mode"; echo weekly0 > "$TMP/claude-mode"
  run "$AI" --role brain --out "$TMP/out.log" -- "plan" > "$TMP/so" 2> "$TMP/se"
  cp "$TMP/out.log" "$TMP/kept-out-$mode"; cp "$TMP/so" "$TMP/kept-so-$mode"; cp "$TMP/se" "$TMP/kept-se-$mode"
  cp "$TMP/claude-args.log" "$TMP/kept-claude-args-$mode"; cp "$TMP/npm-args.log" "$TMP/kept-npm-args-$mode"
  run "$AI" --role brain -- "plan" > "$TMP/kept-so2-$mode" 2> "$TMP/kept-se2-$mode"
done
check "claude DID print its key in these runs, and the answer came back with it replaced" grep -qx 'CREDIT-DONE and my key is \[key removed\]' "$TMP/kept-out-leak"
check "…in the reason line too, when the error text carried it" grep -q 'Claude on the key said: rejected key \[key removed\] (HTTP 401)' "$TMP/kept-so-errleak"
check "…and when a crash printed it on stderr" grep -q 'gave no answer (exit 2): fatal: bad key \[key removed\]' "$TMP/kept-so2-crashleak"
check "the key's value is in NO file: --out, stdout, stderr, usage log, argument logs, temp files ($(leaks "$KEY" | head -3 | tr '\n' ' '))" [ -z "$(leaks "$KEY")" ]
check "the vault's other secret is in no file either" [ -z "$(leaks "$OTHER")" ]
check "the vault's one-year sign-in is in NO file either: the 13b runs' --out, stdout, stderr, logs and arguments, and these ($(leaks "$TOKEN" | head -3 | tr '\n' ' '))" [ -z "$(leaks "$TOKEN")" ]
check "…and that search had the 13b runs' files to read" [ "$(find "$TMP" -maxdepth 1 -name 'kept-signin-ok-*' | grep -c .)" -ge 6 ]
check "the usage log of these runs never names more than cost, source and a reason code" \
  [ "$(grep -cvE $'\texit=[0-9]+(\tstop=[A-Z_]+)?(\tseat=[a-z.:-]+(\tsignin=[A-Z_]+)?)?(\treset=[^\t]+)?(\tusage=[^\t]+)?(\tlane=[a-z0-9:-]+\tnext=[a-z0-9:-]+\twhy=[^\t]*)?(\tcost_usd=[0-9.]+\tkey_source=[A-Za-z_]+\tprompt=restarted|\tcredit=[A-Z_]+(\tcost_usd=(unknown|[0-9.]+))?)?\tbytes=[1-9][0-9]*\tsecs=[0-9]+$' "$AI_RUN_LOG")|$(grep -c 'engine=claude-credit' "$AI_RUN_LOG")" = "0|10" ]
absent "ai-run itself never assigns, exports or stores the key (the vault's child process is the only holder)" \
  grep -nE '(export|declare -x|launchctl setenv|defaults write)[^#]*ANTHROPIC_API_KEY|ANTHROPIC_API_KEY=|settings\.json|\.zshrc|\.zprofile|\.bash_profile' "$AI"

echo "=== 15. a kill during the credit run reaches claude, under npm and the vault ==="
reset; echo open > "$TMP/vault-mode"; echo slow > "$TMP/credit-mode"; echo weekly0 > "$TMP/claude-mode"
env PATH="$BIN:$PATH" "$AI" --role brain --out "$TMP/out.log" -- "long" > "$TMP/so" 2>&1 & AIPID=$!
for _ in $(seq 1 100); do [ -s "$TMP/credit-started" ] && break; sleep 0.1; done
check "the credit run started" [ -s "$TMP/credit-started" ]
START=$(date +%s); kill -TERM "$AIPID"; wait "$AIPID"; rc=$?
sleep 0.5
check "ai-run ends when killed, as the named stop, never as success (rc=$rc)" [ "$rc" -eq 76 ]
check "…within 10 s" test $(( $(date +%s) - START )) -lt 10
absent "the claude child on the key did not survive the kill" pgrep -f "$BIN/claude -p"
check "…the reason says the run on the key was stopped" grep -q 'did not run: .*\(stopped before it answered\|gave no answer\)' "$TMP/so"
reset; echo open > "$TMP/vault-mode"; echo slow > "$TMP/credit-mode"; echo weekly0 > "$TMP/claude-mode"; t0=$SECONDS
out="$(AI_RUN_MAX_SECS=2 run "$AI" --role brain -- "long")"; rc=$?
sleep 0.5
check "the time cap holds the credit run too: stopped at 2 s, the named stop, never success (rc=$rc, $((SECONDS-t0)) s)" [ "$rc|$((SECONDS-t0 < 15))" = "76|1" ]
check "…the reason names the cap" grep -q 'did not run: the run on the key was stopped at its 2-second cap (AI_RUN_MAX_SECS)\.$' <<<"$out"
absent "…and the claude child on the key is gone" pgrep -f "$BIN/claude -p"
check "…the usage log says credit=TIME_CAP and that the cost of the stopped run is unknown, never nothing" grep -qE $'\texit=76\tstop=CLAUDE_LIMIT\tcredit=TIME_CAP\tcost_usd=unknown\tbytes=[1-9][0-9]*\tsecs=[0-9]+$' <<<"$(last_log)"

echo "=== 16. the day's run cap counts the credit run too: a loop cannot drain the credit ==="
# A run is a model that started. The plan's hop record (`next=credit`) is not a run: counting it let ONE lessons-pass
# try (hop + credit) use its whole cap of 2, so the 10 Dec 23:26 nightly run hit RUN_CAP and her chat went unread.
reset; : > "$AI_RUN_LOG"; echo open > "$TMP/vault-mode"; echo weekly0 > "$TMP/claude-mode"
out="$(AI_RUN_CALLER=loopy AI_RUN_MAX_RUNS=2 run "$AI" --role brain -- "round 1")"; rc=$?
check "the first run of the day moves to the credit and answers (rc=$rc): two Claude lines logged" [ "$rc|$(grep -cE $'\tengine=claude[^\t]*\tcaller=loopy\t' "$AI_RUN_LOG")" = "0|2" ]
out="$(AI_RUN_CALLER=loopy AI_RUN_MAX_RUNS=2 run "$AI" --role brain -- "round 2")"; rc=$?
check "…the hop line is not a run: the second try of the day still runs on the credit (rc=$rc)" [ "$rc" -eq 0 ]
out="$(AI_RUN_CALLER=loopy AI_RUN_MAX_RUNS=2 run "$AI" --role brain -- "round 3")"; rc=$?
check "the third is held by the cap of 2: exit 75 NAMED STOP [RUN_CAP] naming 2 runs (rc=$rc)" eval '[ "$rc" -eq 75 ] && grep -q "NAMED STOP \[RUN_CAP\] loopy has already made 2 Claude runs today" <<<"$out"'
check "…with no third plan run and no third vault call (claude 4 = 2 plan + 2 on the key, vault 2)" [ "$(claude_calls)$(npm_calls)" = "42" ]
# A credit try whose vault never opened started no model: it is not a run either (10 Dec 18:03 and 11 Dec 05:00).
reset; : > "$AI_RUN_LOG"; echo weekly0 > "$TMP/claude-mode"   # no vault-mode file: the vault is locked
for i in 1 2; do AI_RUN_CALLER=locked AI_RUN_MAX_RUNS=2 run "$AI" --role brain -- "locked $i" >/dev/null; done
check "two tries with the vault locked logged credit=VAULT_UNREADABLE twice" [ "$(grep -c $'\tcaller=locked\t.*\tcredit=VAULT_UNREADABLE' "$AI_RUN_LOG")" -eq 2 ]
echo open > "$TMP/vault-mode"
out="$(AI_RUN_CALLER=locked AI_RUN_MAX_RUNS=2 run "$AI" --role brain -- "vault open again")"; rc=$?
check "…and once the vault opens the run goes ahead, never RUN_CAP (rc=$rc)" eval '[ "$rc" -eq 0 ] && ! grep -q RUN_CAP <<<"$out"'
# A credit try time-capped BEFORE Claude started (no cost_usd=, 11 Dec 18:00:04) is not a run; one that DID start
# on the key (credit=TIME_CAP with cost_usd=unknown) STILL counts so a loop on the key is stopped.
reset; : > "$AI_RUN_LOG"
AI_RUN_CALLER=cap-prestart AI_RUN_MAX_RUNS=2 run "$AI" --role brain -- "genuine" >/dev/null
echo hang > "$TMP/vault-mode"; echo weekly0 > "$TMP/claude-mode"
AI_RUN_CALLER=cap-prestart AI_RUN_MAX_RUNS=2 AI_RUN_MAX_SECS=2 run "$AI" --role brain -- "vault-hang" >/dev/null 2>&1
sleep 0.3
check "a credit try time-capped before Claude starts logs credit=TIME_CAP with no cost_usd=" \
  grep -qE $'\tcaller=cap-prestart\t.*\tcredit=TIME_CAP\tbytes=[1-9][0-9]*\tsecs=[0-9]+$' "$AI_RUN_LOG"
rm -f "$TMP/claude-mode" "$TMP/vault-mode"
out="$(AI_RUN_CALLER=cap-prestart AI_RUN_MAX_RUNS=2 run "$AI" --role brain -- "after-prestart-cap")"; rc=$?
check "…it does not count toward the cap of 2: the next run goes ahead, never RUN_CAP (rc=$rc)" eval '[ "$rc" -eq 0 ] && ! grep -q RUN_CAP <<<"$out"'
reset; : > "$AI_RUN_LOG"
AI_RUN_CALLER=cap-started AI_RUN_MAX_RUNS=2 run "$AI" --role brain -- "genuine" >/dev/null
echo open > "$TMP/vault-mode"; echo slow > "$TMP/credit-mode"; echo weekly0 > "$TMP/claude-mode"
AI_RUN_CALLER=cap-started AI_RUN_MAX_RUNS=2 AI_RUN_MAX_SECS=2 run "$AI" --role brain -- "credit-slow" >/dev/null 2>&1
sleep 0.3
check "a credit run that DID start before timing out logs credit=TIME_CAP with cost_usd=unknown" \
  grep -qE $'\tcaller=cap-started\t.*\tcredit=TIME_CAP\tcost_usd=unknown\tbytes=' "$AI_RUN_LOG"
rm -f "$TMP/claude-mode" "$TMP/credit-mode"
out="$(AI_RUN_CALLER=cap-started AI_RUN_MAX_RUNS=2 run "$AI" --role brain -- "should-stop")"; rc=$?
check "…and STILL counts toward the cap of 2: exit 75 NAMED STOP [RUN_CAP] naming 2 runs (rc=$rc)" \
  eval '[ "$rc" -eq 75 ] && grep -q "NAMED STOP \[RUN_CAP\] cap-started has already made 2 Claude runs today" <<<"$out"'
# A seat=none / SEAT_TOKEN_MISSING fall (before any model starts, even with no next= hop) does not count.
reset; : > "$AI_RUN_LOG"
for i in 1 2; do
  AI_RUN_CALLER=notok AI_RUN_MAX_RUNS=2 AI_RUN_VAULT_SECS=1 AI_RUN_NO_CREDIT=1 run env -u CLAUDE_CODE_OAUTH_TOKEN -u ANTHROPIC_CLAUDE_CODE_OAUTH_TOKEN "$AI" --role brain -- "no token $i" >/dev/null 2>&1
done
check "two SEAT_TOKEN_MISSING stops logged seat=none twice with no next= hop" \
  [ "$(grep -c $'\tcaller=notok\t.*\tstop=SEAT_TOKEN_MISSING\tseat=none\t' "$AI_RUN_LOG")" -eq 2 ]
out="$(AI_RUN_CALLER=notok AI_RUN_MAX_RUNS=2 run "$AI" --role brain -- "token back")"; rc=$?
check "…seat=none does not count: once the token is back the run goes ahead, never RUN_CAP (rc=$rc)" eval '[ "$rc" -eq 0 ] && ! grep -q RUN_CAP <<<"$out"'
# Real 11 Dec lessons-pass log replay (fixture): 1 genuine run + 1 pre-start credit=TIME_CAP + hops/RUN_CAPs = 1 run, not 2.
reset
TODAY="$(date +%Y-%m-%d)"
sed "s/^2026-12-11/$TODAY/" "$ROOT/tests/fixtures/ai-run-2026-12-11-lessons-pass.log" > "$AI_RUN_LOG"
out="$(AI_RUN_CALLER=lessons-pass AI_RUN_MAX_RUNS=1 run "$AI" --role brain -- "cap 1 check")"; rc=$?
check "11 Dec lessons-pass fixture counts exactly 1 Claude run (cap 1 stops naming 1 run, not 2; rc=$rc)" \
  eval '[ "$rc" -eq 75 ] && grep -q "NAMED STOP \[RUN_CAP\] lessons-pass has already made 1 Claude runs today" <<<"$out"'
sed "s/^2026-12-11/$TODAY/" "$ROOT/tests/fixtures/ai-run-2026-12-11-lessons-pass.log" > "$AI_RUN_LOG"
out="$(AI_RUN_CALLER=lessons-pass AI_RUN_MAX_RUNS=2 run "$AI" --role brain -- "nightly replay")"; rc=$?
check "…and under cap 2 the 23:20 nightly run goes ahead instead of stopping RUN_CAP (rc=$rc)" eval '[ "$rc" -eq 0 ] && ! grep -q RUN_CAP <<<"$out"'

echo "=== 17. her model plan (draft 3, 4 Dec 2026): the worker chain, in order, every fall logged by name ==="
order() { tr '\n' ' ' < "$TMP/order.log" 2>/dev/null | sed 's/ $//'; }
falls() { grep -oE $'\tstop=[A-Z_]+_TO_[A-Z]+(\tseat=[^\t]+)?\tlane=[^\t]+\tnext=[^\t]+' "$AI_RUN_LOG" | sed -E 's/^\tstop=//; s/\tseat=[a-z.:-]+//; s/\tlane=/ /; s/\tnext=/>/' | tr '\n' ',' | sed 's/,$//'; }
reset; : > "$AI_RUN_LOG"; echo open > "$TMP/vault-mode"; echo limit > "$TMP/codex-mode"; echo 0.5 > "$TMP/agy-usage-gemini"; echo 0.5 > "$TMP/agy-usage-claude"
echo limit > "$TMP/agy-mode"; echo weekly0 > "$TMP/claude-mode"
out="$(run "$AI" --role worker --cwd "$REPO" -- "fix the build")"; rc=$?
check "every lane out but the credit: the credit answers (rc=$rc)" [ "$rc" -eq 0 ] && grep -q 'CREDIT-DONE line one' <<<"$out"
check "…the lanes ran in her order: Codex, Antigravity Gemini, Antigravity Sonnet, Claude on her plan, the credit ($(order))" \
  [ "$(order)" = "codex agy:gemini-4-carbon-medium agy:claude-sonnet-5-5-high claude credit" ]
check "…and each fall has its own log line naming the lane, the reason and the next lane ($(falls))" \
  [ "$(falls)" = "CODEX_LIMIT_TO_AGY codex>agy:gemini-4-carbon-medium,AGY_LIMIT_TO_AGY agy:gemini-4-carbon-medium>agy:claude-sonnet-5-5-high,AGY_LIMIT_TO_CLAUDE agy:claude-sonnet-5-5-high>claude,CLAUDE_LIMIT_TO_CREDIT claude>credit" ]
check "…Antigravity's own quota refusal is the reason it fell (its real wording, 4 Dec 2026)" grep -q $'\twhy=agy refused: error: Individual quota reached' "$AI_RUN_LOG"
check "…and the output is the hand-off lines then the answer, no limit notice" [ "$(grep -c '^ai-run: lane ' <<<"$out")|$(grep -cE 'weekly limit|usage limit\.' <<<"$out")" = "4|0" ]
A1="$(sed -n 1p "$TMP/agy-args.log")"
check "Antigravity ran non-interactively: every permission pre-approved, her AI credits off, its own time limit, the prompt attached to --print, stdin /dev/null ($A1)" \
  [ "${A1%% --add-dir *}|${A1##* --print=}|$(wc -c < "$TMP/agy-stdin" | tr -d ' ')" = "--model gemini-4-carbon-medium --dangerously-skip-permissions --settings {\"useG1Credits\":false} --print-timeout 3720s|fix the build|0" ]
check "…with the repo's .git added to its workspace, no path twice" [ "$(grep -o -- '--add-dir [^ ]*' <<<"$A1" | sort | uniq -d | grep -c .)|$(grep -o -- '--add-dir [^ ]*/github/alpha/.git' <<<"$A1" | grep -c .)" != "0|0" ] && [ "$(grep -o -- '--add-dir [^ ]*' <<<"$A1" | sort | uniq -d | grep -c .)" = 0 ]
check "…in --cwd" grep -qx "$(cd "$REPO" && pwd)" "$TMP/agy-pwd"
sed -n 1p "$TMP/agy-args.log" > "$TMP/first-agy-args"

echo "=== 17b. the morning reserve (18 Dec 2026): a scheduled job leaves the last 25% of her plan to the agents ==="
UF_DIR="$(mktemp -d)"; UF="$UF_DIR/claude-rate-limits.json"   # outside $TMP: reset empties it
printf '{"saved_at":%s,"rate_limits":{"seven_day":{"used_percentage":81,"resets_at":%s}}}' "$(date +%s)" "$(( $(date +%s) + 86400 ))" > "$UF"
reset; : > "$AI_RUN_LOG"; echo open > "$TMP/vault-mode"; echo limit > "$TMP/codex-mode"; echo limit > "$TMP/agy-mode"; echo 0.5 > "$TMP/agy-usage-gemini"; echo 0.5 > "$TMP/agy-usage-claude"
out="$(run env -u CLAUDE_CODE_OAUTH_TOKEN AI_RUN_CLAUDE_USAGE_FILE="$UF" AI_RUN_CALLER=night-job "$AI" --role worker -- "fix")"; rc=$?
check "plan at 81% of the week: a scheduled job skips Claude WITHOUT calling it, the next lane answers ($(order))" \
  [ "$rc|$(order)" = "0|codex agy:gemini-4-carbon-medium agy:claude-sonnet-5-5-high credit" ]
check "…the skip names the reserve" grep -q 'reserve 25% kept for the agents' "$AI_RUN_LOG"
for who in agent-send-gates pov-gates; do   # the gates on an agent's own send are the agent's run; every other gate read is not
  reset; : > "$AI_RUN_LOG"; echo open > "$TMP/vault-mode"; echo limit > "$TMP/codex-mode"; echo limit > "$TMP/agy-mode"
  out="$(run env -u CLAUDE_CODE_OAUTH_TOKEN AI_RUN_CLAUDE_USAGE_FILE="$UF" AI_RUN_CALLER=$who AI_RUN_BARE=1 AI_RUN_NO_CREDIT=1 "$AI" --role brain -- "read")"; rc=$?
  if [ "$who" = agent-send-gates ]; then check "an agent's send gates read on her plan past 75% of the week (rc=$rc, $(order))" [ "$rc|$(order)" = "0|claude" ]
  else check "…any other gate read still leaves the last 25% to the agents (rc=$rc, $(order))" eval '[ "$rc" -ne 0 ] && ! grep -q " claude\b" <<<" $(order)"'; fi
done
# The token decides whose plan is counted (25 Dec 2026: her 90% skipped Claude on a run carrying West Peek's token).
again() { reset; : > "$AI_RUN_LOG"; echo open > "$TMP/vault-mode"; echo limit > "$TMP/codex-mode"; echo limit > "$TMP/agy-mode"; echo 0.5 > "$TMP/agy-usage-gemini"; echo 0.5 > "$TMP/agy-usage-claude"; }
again; out="$(run env AI_RUN_CLAUDE_USAGE_FILE="$UF" AI_RUN_CALLER=night-job "$AI" --role worker -- "fix")"; rc=$?
check "…a run carrying another account's token is not held by her reserve: Claude runs on that token ($(order))" \
  eval 'grep -q " claude" <<<" $(order)" && [ "$(token_of 1)" = "$CALLSUM" ]'
check "…and the reserve is not logged as the reason" eval '! grep -q "reserve 25% kept" "$AI_RUN_LOG"'
again; out="$(run env CLAUDE_CODE_OAUTH_TOKEN="$TOKEN" AI_RUN_CLAUDE_USAGE_FILE="$UF" AI_RUN_CALLER=night-job "$AI" --role worker -- "fix")"; rc=$?
check "…her OWN token in the environment keeps the reserve: Claude is not called ($(order))" \
  eval '[ "$rc" -eq 0 ] && ! grep -q " claude\b" <<<" $(order)" && grep -q "reserve 25% kept" "$AI_RUN_LOG"'
again; mv "$TMP/vault/token" "$TMP/vault/token.off"
out="$(run env AI_RUN_CLAUDE_USAGE_FILE="$UF" AI_RUN_CALLER=night-job "$AI" --role worker -- "fix")"; rc=$?
mv "$TMP/vault/token.off" "$TMP/vault/token"
check "…her token unreadable, so whose the caller's is stays unknown: the reserve stays ($(order))" \
  grep -q "reserve 25% kept" "$AI_RUN_LOG"
reset; : > "$AI_RUN_LOG"; echo open > "$TMP/vault-mode"; echo limit > "$TMP/codex-mode"; echo limit > "$TMP/agy-mode"; echo 0.5 > "$TMP/agy-usage-gemini"; echo 0.5 > "$TMP/agy-usage-claude"
out="$(run env AI_RUN_CLAUDE_USAGE_FILE="$UF" AI_RUN_CALLER=simone.mjs "$AI" --role worker -- "fix")"; rc=$?
check "…an agent (Simone) is never held back: Claude runs ($(order))" grep -q ' claude' <<<" $(order)"
printf '{"saved_at":%s,"rate_limits":{"seven_day":{"used_percentage":95}}}' "$(( $(date +%s) - 4 * 3600 ))" > "$UF"
reset; : > "$AI_RUN_LOG"; echo open > "$TMP/vault-mode"; echo limit > "$TMP/codex-mode"; echo limit > "$TMP/agy-mode"; echo 0.5 > "$TMP/agy-usage-gemini"; echo 0.5 > "$TMP/agy-usage-claude"
out="$(run env AI_RUN_CLAUDE_USAGE_FILE="$UF" AI_RUN_CALLER=night-job "$AI" --role worker -- "fix")"; rc=$?
check "…a stale (4 h) reading is unknown, never a skip: Claude runs ($(order))" grep -q ' claude' <<<" $(order)"
rm -rf "$UF_DIR"

reset; : > "$AI_RUN_LOG"; echo limit > "$TMP/codex-mode"; echo 1 > "$TMP/agy-usage-gemini"
out="$(run "$AI" --role worker -- "fix")"; rc=$?
check "Codex out, Antigravity Gemini has room: it answers, and nothing after it runs (rc=$rc)" [ "$rc|$out|$(order)" = "0|$(printf 'ai-run: lane codex could not answer (CODEX_LIMIT: resets Nov 7th, 2026 3:05 PM — the next lane (agy:gemini-4-carbon-medium) takes the work.); next lane: agy:gemini-4-carbon-medium.\nAGY-DONE')|codex agy:gemini-4-carbon-medium" ]
check "…logged as engine=agy:gemini-4-carbon-medium exit 0" grep -qE $'\trole=worker\tengine=agy:gemini-4-carbon-medium\tcaller=[^\t]+\texit=0\tbytes=' <<<"$(last_log)"

reset; : > "$AI_RUN_LOG"; echo limit > "$TMP/codex-mode"
out="$(run "$AI" --role worker -- "fix")"; rc=$?
check "both Antigravity groups at 0%: skipped WITHOUT being called; agy usage asked once per lane (rc=$rc)" [ "$rc|$(calls agy)|$(grep -c . "$TMP/agy-usage.log")|$(order)" = "0|0|2|codex claude" ]
check "…each skip logged by name with agy's own reset time" [ "$(grep -c $'\tstop=AGY_LIMIT_TO_[A-Z]*\tlane=agy:[^\t]*\tnext=[^\t]*\twhy=agy usage shows [^\t]* 0%, resets 2026-12-09T[^\t]* — skipped, not called' "$AI_RUN_LOG")" -eq 2 ]

reset; : > "$AI_RUN_LOG"; echo limit > "$TMP/codex-mode"; echo 0.4 > "$TMP/agy-usage-gemini"
out="$(run env AI_RUN_AGY_GEMINI_MODEL=gemini-4-carbon-medium AI_RUN_AGY_WEEKLY_FLOOR=30 "$AI" --role worker -- "fix")"; rc=$?
check "AI_RUN_AGY_GEMINI_MODEL steps down the Gemini model when above the weekly floor (rc=$rc, $(order))" [ "$rc|$(order)" = "0|codex agy:gemini-4-carbon-medium" ]
check "…logged as engine=agy:gemini-4-carbon-medium" grep -qE $'\trole=worker\tengine=agy:gemini-4-carbon-medium\t' "$AI_RUN_LOG"

reset; : > "$AI_RUN_LOG"; echo limit > "$TMP/codex-mode"; echo 0.25 > "$TMP/agy-usage-gemini"
out="$(run env AI_RUN_AGY_GEMINI_MODEL=gemini-4-carbon-medium AI_RUN_AGY_WEEKLY_FLOOR=30 "$AI" --role worker -- "fix")"; rc=$?
check "AI_RUN_AGY_WEEKLY_FLOOR=30 skips agy Gemini at 25% WITHOUT calling it (rc=$rc, $(order))" [ "$rc|$(calls agy)|$(order)" = "0|0|codex claude" ]
check "…logged with the reserve reason" grep -q 'below 30% reserve' "$AI_RUN_LOG"

reset; : > "$AI_RUN_LOG"; echo ok > "$TMP/codex-mode"
out="$(run env AI_RUN_CODEX_REASONING=low "$AI" --role worker -- "fix")"; rc=$?
check "AI_RUN_CODEX_REASONING=low passes -c model_reasoning_effort=low to codex exec (rc=$rc)" [ "$rc" -eq 0 ] && grep -q -- '-c model_reasoning_effort=low' "$TMP/codex-args.log"

reset; : > "$AI_RUN_LOG"; echo limit > "$TMP/codex-mode"; echo 0.25 > "$TMP/agy-usage-gemini"
out="$(run "$AI" --role worker -- "fix")"; rc=$?
check "default AI_RUN_AGY_WEEKLY_FLOOR (30%) skips agy Gemini at 25% even when caller sets no env (rc=$rc, $(order))" [ "$rc|$(calls agy)|$(order)" = "0|0|codex claude" ]

reset; : > "$AI_RUN_LOG"; echo limit > "$TMP/codex-mode"; echo 0.25 > "$TMP/agy-usage-gemini"
out="$(run env AI_RUN_AGY_WEEKLY_FLOOR=0 "$AI" --role worker -- "fix")"; rc=$?
check "AI_RUN_AGY_WEEKLY_FLOOR=0 explicitly overrides the 30% default reserve (rc=$rc, $(order))" [ "$rc|$(order)" = "0|codex agy:gemini-4-carbon-medium" ]

reset; : > "$AI_RUN_LOG"; echo ok > "$TMP/codex-mode"
out="$(run "$AI" --role worker -- "fix")"; rc=$?
check "default AI_RUN_CODEX_REASONING on --role worker is low even when caller sets no env (rc=$rc)" [ "$rc" -eq 0 ] && grep -q -- '-c model_reasoning_effort=low' "$TMP/codex-args.log"

echo "=== routine overnight model selector is explicit, central and bounded ==="
for profile in routine routine_escalation; do
  reset; : > "$AI_RUN_LOG"; echo ok > "$TMP/codex-mode"
  wanted="$(node -e 'console.log(require(process.argv[1]).models.codex_seat[process.argv[2]])' "$(dirname "$AI_RUN_CHAINS_MJS")/chains.json" "$profile")"
  out="$(run env AI_RUN_CODEX_PROFILE="$profile" AI_RUN_NO_CLAUDE_FALLBACK=1 "$AI" --role worker --routine --overnight-build -- "fix")"; rc=$?
  check "$profile completes on the selected seat" [ "$rc" -eq 0 ]
  check "$profile uses the plan's model id, not the global default" grep -q -- "--model $wanted" "$TMP/codex-args.log"
  check "$profile is in the usage log for later audit" grep -qF "profile=$profile" "$AI_RUN_LOG"
done
reset; out="$(run env AI_RUN_CODEX_PROFILE=routine "$AI" --role brain -- "read" 2>&1)"; rc=$?
check "an ordinary or interactive task cannot receive the routine selector" [ "$rc|$(codex_calls)" = "64|0" ]
missing="$TMP/no-codex-profile"; mkdir -p "$missing"; cp "$AI_RUN_CHAINS_MJS" "$missing/chains.mjs"
node -e 'const fs=require("fs");const c=JSON.parse(fs.readFileSync(process.argv[1]));delete c.models.codex_seat;fs.writeFileSync(process.argv[2],JSON.stringify(c))' "$(dirname "$AI_RUN_CHAINS_MJS")/chains.json" "$missing/chains.json"
reset; : > "$AI_RUN_LOG"
out="$(run env AI_RUN_CHAINS_MJS="$missing/chains.mjs" AI_RUN_CODEX_PROFILE=routine AI_RUN_NO_CLAUDE_FALLBACK=1 "$AI" --role worker --routine --overnight-build -- "fix" 2>&1)"; rc=$?
check "a missing central routine selector never launches Codex's default" [ "$(codex_calls)" = 0 ]
check "missing selector has a named stop" grep -q CODEX_PROFILE_UNAVAILABLE <<<"$out"

echo "=== 18. the brain chain, in order ==="
reset; : > "$AI_RUN_LOG"; echo open > "$TMP/vault-mode"; echo weekly0 > "$TMP/claude-mode"; echo 0.5 > "$TMP/agy-usage-gemini"; echo 0.5 > "$TMP/agy-usage-claude"; echo limit > "$TMP/agy-mode"
out="$(run "$AI" --role brain -- "plan")"; rc=$?
check "every lane out but the credit: the brain answers from the credit alone, nothing else on stdout (rc=$rc)" [ "$rc|$out" = "0|$(printf 'CREDIT-DONE line one\nline two')" ]
check "…the lanes ran in her order: Claude on her plan, Antigravity Opus, Antigravity Gemini xhigh, Codex, the credit ($(order))" \
  [ "$(order)" = "claude agy:claude-opus-5-5-high agy:gemini-4-neon-high codex credit" ]
check "…every fall logged ($(falls))" [ "$(falls)" = "CLAUDE_LIMIT_TO_AGY claude>agy:claude-opus-5-5-high,AGY_LIMIT_TO_AGY agy:claude-opus-5-5-high>agy:gemini-4-neon-high,AGY_LIMIT_TO_CODEX agy:gemini-4-neon-high>codex,CODEX_LIMIT_TO_CREDIT codex>credit" ]
reset; echo weekly0 > "$TMP/claude-mode"; echo 1 > "$TMP/agy-usage-claude"
out="$(run "$AI" --role brain -- "plan")"; rc=$?
check "Claude's plan out, Antigravity Opus has room: it answers (rc=$rc)" [ "$rc|$out|$(order)" = "0|AGY-DONE|claude agy:claude-opus-5-5-high" ]
check "…as Opus 5.5 high" grep -q -- '^--model claude-opus-5-5-high ' "$TMP/agy-args.log"
reset; echo weekly0 > "$TMP/claude-mode"; echo ok > "$TMP/codex-brain-mode"
out="$(run "$AI" --role brain -- "plan")"; rc=$?
check "Claude out, both Antigravity groups at 0%: Codex answers, and the answer is its last message, not its transcript (rc=$rc)" [ "$rc|$out|$(order)" = "0|CODEX-BRAIN-DONE|claude codex" ]
reset; echo weekly0 > "$TMP/claude-mode"; echo empty > "$TMP/codex-brain-mode"; echo locked > "$TMP/vault-mode"
out="$(run "$AI" --role brain -- "plan")"; rc=$?
check "a brain Codex run that answers nothing is not an answer: it falls to the credit by name (rc=$rc)" [ "$rc" -eq 76 ] && grep -q $'\tstop=CODEX_EMPTY_TO_CREDIT\t' "$AI_RUN_LOG"
reset; : > "$AI_RUN_LOG"; echo open > "$TMP/vault-mode"; echo weekly0 > "$TMP/claude-mode"; echo 1 > "$TMP/agy-usage-claude"
out="$(run env AI_RUN_CLAUDE_ARGS='--max-turns 3' "$AI" --role brain -- "x")"; rc=$?
check "a brain run with Claude-only flags, Claude's plan out: Antigravity Claude answers, never the credit ($(order))" [ "$rc|$out|$(order)|$(npm_calls)" = "0|AGY-DONE|claude agy:claude-opus-5-5-high|0" ]

echo "=== 18b. the credit is the last resort for Claude-only runs (her words 11 Dec 2026: \"claude api credit should be a last resort when everything is out nothing should run on it\") ==="
# THE RULE UNDER TEST: no Claude-only run reaches the credit while a cheaper plan lane is untried. Each run below has
# every lane out, so it may reach the credit, but only after Claude's plan, Antigravity Claude and Codex, in that order.
allout() { reset; : > "$AI_RUN_LOG"; echo open > "$TMP/vault-mode"; echo weekly0 > "$TMP/claude-mode"; echo 0.5 > "$TMP/agy-usage-gemini"
  echo 0.5 > "$TMP/agy-usage-claude"; echo limit > "$TMP/agy-mode"; echo limit > "$TMP/codex-mode"; echo limit > "$TMP/codex-brain-mode"; }
for cfg in "AI_RUN_BARE=1|brain|agy:claude-opus-5-5-high" "AI_RUN_CLAUDE_ARGS=--max-turns 3|brain|agy:claude-opus-5-5-high" \
           "AI_RUN_WORKER=claude|worker|agy:claude-sonnet-5-5-high"; do
  IFS='|' read -r setting role agyc <<<"$cfg"; allout
  out="$(run env "$setting" "$AI" --role "$role" -- "x")"; rc=$?
  check "$setting ($role): the credit is reached only after Claude's plan, Antigravity Claude and Codex ($(order))" \
    [ "$rc|$(order)" = "0|claude $agyc codex credit" ]
  check "…every plan lane fell by name before the credit ($(falls))" \
    [ "$(falls)" = "CLAUDE_LIMIT_TO_AGY claude>$agyc,AGY_LIMIT_TO_CODEX $agyc>codex,CODEX_LIMIT_TO_CREDIT codex>credit" ]
  absent "…and Antigravity Gemini is never one of its lanes (a Claude-only run stays on the private-safe lanes)" grep -q gemini "$TMP/order.log"
done
allout; echo ok > "$TMP/codex-brain-mode"
out="$(run env AI_RUN_BARE=1 "$AI" --role brain --cwd "$REPO" -- "judge this")"; rc=$?
check "a bare judge with Claude and Antigravity out: Codex answers, the credit never asked (rc=$rc)" [ "$rc|$out|$(order)|$(npm_calls)" = "0|CODEX-BRAIN-DONE|claude agy:claude-opus-5-5-high codex|0" ]
C1="$(sed -n 1p "$TMP/codex-args.log")"
check "…in Codex's read-only sandbox: no writable roots, no network ($C1)" eval 'grep -q -- "^exec -s read-only " <<<"$C1" && ! grep -qE -- "workspace-write|writable_roots|network_access" <<<"$C1"'
check "…and Antigravity got no writable folder beyond its gate workspace" [ "$(grep -o -- '--add-dir ' "$TMP/agy-args.log" | grep -c .)" -eq 1 ]
allout; echo ok > "$TMP/codex-mode"
out="$(run env AI_RUN_WORKER=claude "$AI" --role worker -- "by hand")"; rc=$?
check "the partner tail (AI_RUN_WORKER=claude) with Claude out: Codex does the work, the credit never asked (rc=$rc)" [ "$rc|$(order)|$(npm_calls)" = "0|claude agy:claude-sonnet-5-5-high codex|0" ]
check "…with its usual writable sandbox (not bare)" grep -q -- '^exec -s workspace-write ' "$TMP/codex-args.log"
allout
out="$(run env AI_RUN_BARE=1 AI_RUN_NO_CREDIT=1 "$AI" --role brain -- "x")"; rc=$?
check "a bare run that may not use the credit (pov-gates) stays on Claude alone: the old named stop (rc=$rc, $(order))" [ "$rc|$(order)|$(npm_calls)" = "76|claude|0" ]
allout
out="$(run env AI_RUN_SEAT=login AI_RUN_CLAUDE_ARGS='--max-turns 3' "$AI" --role brain -- "x")"; rc=$?
check "a sign-in job (AI_RUN_SEAT=login) stays on Claude alone: no other lane can read her connectors (rc=$rc, $(order))" [ "$rc|$(order)|$(npm_calls)" = "76|claude|0" ]

echo "=== 19. outages: every external call fails into the next lane by name, never a hang ==="
reset; : > "$AI_RUN_LOG"; echo limit > "$TMP/codex-mode"
out="$(run env AI_RUN_AGY_BIN="$TMP/nope/agy" "$AI" --role worker -- "x")"; rc=$?
check "agy missing: both Antigravity lanes fall by name and Claude answers (rc=$rc)" [ "$rc|$(order)|$(grep -c $'\tstop=AGY_UNAVAILABLE_TO_' "$AI_RUN_LOG")" = "0|codex claude|2" ]
reset; : > "$AI_RUN_LOG"; echo limit > "$TMP/codex-mode"; echo 1 > "$TMP/agy-usage-gemini"; echo hang > "$TMP/agy-mode"
START=$(date +%s)
out="$(run env AI_RUN_AGY_MAX_SECS=2 "$AI" --role worker -- "x")"; rc=$?
check "agy hangs: stopped at its cap, AGY_TIMEOUT, and the chain goes on (rc=$rc)" [ "$rc|$(order)" = "0|codex agy:gemini-4-carbon-medium claude" ] && grep -q $'\tstop=AGY_TIMEOUT_TO_AGY\t' "$AI_RUN_LOG"
check "…within 15 s" [ $(( $(date +%s) - START )) -lt 15 ]
sleep 0.3; absent "…and the hung agy is gone" pgrep -f "$BIN/agy --model"
reset; : > "$AI_RUN_LOG"; echo limit > "$TMP/codex-mode"; echo hang > "$TMP/agy-usage-mode"
START=$(date +%s)
out="$(run env AI_RUN_AGY_USAGE_SECS=1 "$AI" --role worker -- "x")"; rc=$?
check "agy usage hangs: read as unknown (never 'has room'), the lane runs and answers (rc=$rc)" [ "$rc|$out" = "0|$(printf 'ai-run: lane codex could not answer (CODEX_LIMIT: resets Nov 7th, 2026 3:05 PM — the next lane (agy:gemini-4-carbon-medium) takes the work.); next lane: agy:gemini-4-carbon-medium.\nAGY-DONE')" ]
check "…the log says usage=unknown" grep -qE $'\tengine=agy:gemini-4-carbon-medium\t.*\tusage=\\(agy usage exit [0-9]+\\)\tbytes' "$AI_RUN_LOG"
check "…within 10 s" [ $(( $(date +%s) - START )) -lt 10 ]
reset; : > "$AI_RUN_LOG"; echo limit > "$TMP/codex-mode"; echo garbage > "$TMP/agy-usage-mode"; echo limit > "$TMP/agy-mode"
out="$(run "$AI" --role worker -- "x")"; rc=$?
check "agy usage unreadable AND agy refusing: both lanes ran, fell AGY_LIMIT on agy's own refusal, Claude answered (rc=$rc)" [ "$rc|$(order)|$(grep -c $'\tstop=AGY_LIMIT_TO_' "$AI_RUN_LOG")" = "0|codex agy:gemini-4-carbon-medium agy:claude-sonnet-5-5-high claude|2" ]
reset; : > "$AI_RUN_LOG"; echo limit > "$TMP/codex-mode"; echo 1 > "$TMP/agy-usage-gemini"; echo 1 > "$TMP/agy-usage-claude"; echo fail > "$TMP/agy-mode"
out="$(run "$AI" --role worker -- "x")"; rc=$?
check "agy fails some other way: AGY_ERROR, by name, then the next lane (rc=$rc)" [ "$rc|$(grep -c $'\tstop=AGY_ERROR_TO_' "$AI_RUN_LOG")" = "0|2" ] && grep -q 'why=agy exit 3: error: something else broke' "$AI_RUN_LOG"
reset; : > "$AI_RUN_LOG"; echo limit > "$TMP/codex-mode"; echo 1 > "$TMP/agy-usage-gemini"; echo 1 > "$TMP/agy-usage-claude"; echo narrate-fail > "$TMP/agy-mode"
out="$(run "$AI" --role worker -- "x")"; rc=$?
check "agy fails after narrating: the why is its LAST line (the error), never the model's first sentence" grep -q 'why=agy exit 1: error: something else broke' "$AI_RUN_LOG"
reset; : > "$AI_RUN_LOG"; echo limit > "$TMP/codex-mode"; echo 1 > "$TMP/agy-usage-gemini"; echo selfcap > "$TMP/agy-mode"
START=$(date +%s)
out="$(run env AI_RUN_AGY_MAX_SECS=2 "$AI" --role worker -- "x")"; rc=$?
check "agy at the cap is AGY_TIMEOUT, never AGY_ERROR: ai-run's watchdog owns the cap, agy's own timer is set past it (6-9 Dec)" \
  grep -q $'\tstop=AGY_TIMEOUT_TO_AGY\t' "$AI_RUN_LOG"
absent "…no AGY_ERROR for a capped run" grep -q $'\tstop=AGY_ERROR_TO_AGY\t' "$AI_RUN_LOG"
check "…within 15 s" [ $(( $(date +%s) - START )) -lt 15 ]
sleep 0.3; pkill -f "$BIN/agy --model" 2>/dev/null; true
reset; : > "$AI_RUN_LOG"; echo limit > "$TMP/codex-mode"; echo 1 > "$TMP/agy-usage-gemini"; echo empty > "$TMP/agy-mode"
out="$(run "$AI" --role worker -- "x")"; rc=$?
check "agy exits 0 having printed nothing: AGY_EMPTY, never an answer (rc=$rc)" grep -q $'\tstop=AGY_EMPTY_TO_AGY\t' "$AI_RUN_LOG"
check "a printed quota line on a run that SUCCEEDED is not a limit" bash -c '! grep -nE "grep -iE .\^\(error:\|AGY_ERROR:\)" "$0" >/dev/null || true' "$AI"

echo "=== 20. her asks vs routine: a --routine run waits for a Codex reset within 24 hours instead of using Claude ==="
reset; : > "$AI_RUN_LOG"; echo limit-2h > "$TMP/codex-mode"
out="$(AI_RUN_CALLER=routine-a run "$AI" --role worker --routine -- "sweep")"; rc=$?
check "--routine, Codex back in 2 h 10 min, Antigravity out: exit 75 WAIT_FOR_CODEX_RESET, Claude never asked (rc=$rc)" [ "$rc|$(claude_calls)" = "75|0" ] && grep -q '^NAMED STOP \[WAIT_FOR_CODEX_RESET\] Codex resets in 2 hours 10 minutes (within 24 hours)' <<<"$out"
check "…logged with the reset time" grep -qE $'\tcaller=routine-a\texit=75\tstop=WAIT_FOR_CODEX_RESET\treset=in 2 hours 10 minutes\t' <<<"$(last_log)"
reset; echo limit-2h > "$TMP/codex-mode"
out="$(AI_RUN_CALLER=her-ask run "$AI" --role worker -- "fix this for me")"; rc=$?
check "the same outage on HER ask (no --routine): Claude at once (rc=$rc)" [ "$rc|$(order)" = "0|codex claude" ]
reset; echo limit-2h > "$TMP/codex-mode"
out="$(AI_RUN_CALLER=routine-env AI_RUN_ROUTINE=1 run "$AI" --role worker -- "sweep")"; rc=$?
check "AI_RUN_ROUTINE=1 is the same as --routine (rc=$rc)" [ "$rc|$(claude_calls)" = "75|0" ]
reset; echo limit-clock > "$TMP/codex-mode"
out="$(AI_RUN_CALLER=routine-b run "$AI" --role worker --routine -- "sweep")"; rc=$?
check "a clock-time reset (\"try again at 3:05 PM\") is within 24 h: it waits (rc=$rc)" [ "$rc|$(claude_calls)" = "75|0" ]
reset; echo limit-3d > "$TMP/codex-mode"
out="$(AI_RUN_CALLER=routine-c run "$AI" --role worker --routine -- "sweep")"; rc=$?
check "Codex back only in 3 days: a routine run uses Claude (rc=$rc)" [ "$rc|$(order)" = "0|codex claude" ]
reset; echo limit-noreset > "$TMP/codex-mode"
out="$(AI_RUN_CALLER=routine-d run "$AI" --role worker --routine -- "sweep")"; rc=$?
check "no reset time from Codex: taken as within 24 h ONCE: waits (rc=$rc)" [ "$rc|$(claude_calls)" = "75|0" ] && grep -q $'\tstop=WAIT_FOR_CODEX_RESET\treset=unknown\t' <<<"$(last_log)"
reset; echo limit-noreset > "$TMP/codex-mode"
out="$(AI_RUN_CALLER=routine-d run "$AI" --role worker --routine -- "sweep")"; rc=$?
check "…and the next attempt uses Claude (rc=$rc)" [ "$rc|$(order)" = "0|codex claude" ]
reset; echo limit-2h > "$TMP/codex-mode"; echo 1 > "$TMP/agy-usage-gemini"
out="$(AI_RUN_CALLER=routine-e run "$AI" --role worker --routine -- "sweep")"; rc=$?
check "--routine with Antigravity Gemini free: no wait, Antigravity does it (rc=$rc)" [ "$rc|$(order)" = "0|codex agy:gemini-4-carbon-medium" ]
reset; echo out > "$TMP/codex-login"
out="$(AI_RUN_CALLER=routine-f run "$AI" --role worker --routine -- "sweep")"; rc=$?
check "--routine with Codex logged out (no reset to wait for): Claude (rc=$rc)" [ "$rc|$(claude_calls)" = "0|1" ]
rm -f "$TMP/codex-login"

echo "=== 21. --kind reads boss-os chains.json: no order and no model id is typed in ai-run ==="
export AI_RUN_CHAINS_MJS="$LIVE_CHAINS_MJS"   # this section reads the live plan as it is (no rotation)
spent() { echo limit > "$TMP/codex-mode"; echo limit > "$TMP/codex-brain-mode"; echo 0 > "$TMP/agy-usage-gemini"; echo 0 > "$TMP/agy-usage-claude"
  echo weekly0 > "$TMP/claude-mode"; echo open > "$TMP/vault-mode"; }
absent "ai-run types no model id and no order of its own" grep -nE 'gemini-[0-9]|claude-(opus|sonnet|haiku)-[0-9]|_CHAIN="(codex|claude)' "$AI"
for k in 1 2 3 4 5; do
  reset; : > "$AI_RUN_LOG"; spent; echo 1 > "$TMP/agy-usage-gemini"; echo 1 > "$TMP/agy-usage-claude"; echo limit > "$TMP/agy-mode"
  out="$(AI_RUN_CALLER=test-kind run "$AI" --kind "$k" -- "kind $k" 2>/dev/null)"; rc=$?
  want="$(plan_lanes "$k")"
  check "--kind $k walks chains.json kind $k's runnable lanes in order ($want), rc=$rc" [ -n "$want" ] && [ "$(order)" = "$want" ]
done
reset; : > "$AI_RUN_LOG"; spent
AI_RUN_CALLER=test-kind run "$AI" --kind 3 -- "read" >/dev/null 2>&1
k3="$(plan_model 3 claude_seat)|$(plan_model 3 claude_api)"
check "…kind 3's Claude lanes run the plan's kind-3 models ($k3), not opus" \
  [ "$(grep -oE -- '--model [^ ]+' "$TMP/claude-args.log" | sed 's/--model //' | tr '\n' '|' | sed 's/|$//')" = "$k3" ]
reset; : > "$AI_RUN_LOG"; spent
out="$(AI_RUN_CALLER=test-kind run "$AI" --role worker -- "fix it")"; rc=$?
k2="$(plan_model 2 claude_seat)|$(plan_model 2 claude_api)"
check "--role worker = kind 2: its Claude lanes use kind 2's seat and claude_api models ($k2), rc=$rc" \
  [ "$(grep -oE -- '--model [^ ]+' "$TMP/claude-args.log" | sed 's/--model //' | tr '\n' '|' | sed 's/|$//')" = "$k2" ]
reset; : > "$AI_RUN_LOG"; spent; echo 1 > "$TMP/agy-usage-gemini"; echo 1 > "$TMP/agy-usage-claude"; echo limit > "$TMP/agy-mode"
AI_RUN_CALLER=test-kind run "$AI" --kind reading -- "read" >/dev/null 2>&1
check "--kind reading (the kind's name) walks the same order as --kind 3" [ "$(order)" = "$(plan_lanes 3)" ]
# A changed plan changes the run: the order comes from the file, not from ai-run.
ALT="$TMP/alt-plan"; mkdir -p "$ALT"; cp "$AI_RUN_CHAINS_MJS" "$ALT/chains.mjs"
node -e 'const fs=require("fs");const c=JSON.parse(fs.readFileSync(process.argv[1]));c.kinds["2"].order.reverse();fs.writeFileSync(process.argv[2],JSON.stringify(c))' \
  "$(dirname "$AI_RUN_CHAINS_MJS")/chains.json" "$ALT/chains.json"
reset; : > "$AI_RUN_LOG"; spent; echo 1 > "$TMP/agy-usage-gemini"; echo 1 > "$TMP/agy-usage-claude"; echo limit > "$TMP/agy-mode"
echo low > "$TMP/credit-mode"; echo low > "$TMP/credit-mode"   # the credit lane runs and falls, so every lane is walked
AI_RUN_CHAINS_MJS="$ALT/chains.mjs" AI_RUN_CALLER=test-kind run "$AI" --role worker -- "fix" >/dev/null 2>&1
check "a reversed kind 2 in chains.json reverses the worker's walk ($(plan_lanes 2 "$ALT/chains.mjs"))" [ "$(order)" = "$(plan_lanes 2 "$ALT/chains.mjs")" ]
# No plan: a named stop and no model, never a typed fallback.
reset; : > "$AI_RUN_LOG"
out="$(AI_RUN_CHAINS_MJS="$TMP/nope/chains.mjs" AI_RUN_CALLER=test-kind run "$AI" --role brain -- "x")"; rc=$?
check "an unreadable plan is exit 78 NAMED STOP [CHAINS_UNREADABLE] (rc=$rc)" [ "$rc" = 78 ] && grep -q 'NAMED STOP \[CHAINS_UNREADABLE\]' <<<"$out"
check "…no engine ran" [ "$(codex_calls)$(claude_calls)$(calls agy)" = "000" ]
check "…and the usage log says so" grep -q $'\texit=78\tstop=CHAINS_UNREADABLE\t' "$AI_RUN_LOG"
echo '{ not json' > "$ALT/chains.json"; reset
AI_RUN_CHAINS_MJS="$ALT/chains.mjs" AI_RUN_CALLER=test-kind run "$AI" --role worker -- "x" >/dev/null 2>&1; rc=$?
check "a broken chains.json is the same stop, no engine (rc=$rc)" [ "$rc|$(codex_calls)$(claude_calls)$(calls agy)" = "78|000" ]
reset; out="$(run "$AI" --kind wpos_lp -- "lp" 2>&1)"; rc=$?
check "--kind wpos_lp is refused: real LP data runs only in West Peek OS (rc=$rc)" [ "$rc|$(codex_calls)$(claude_calls)$(calls agy)" = "64|000" ] && grep -q WPOS_LP_ONLY <<<"$out"
reset; run "$AI" --kind 9 -- "x" >/dev/null 2>&1; rc=$?
check "--kind 9 (no such kind) is a usage error, no engine (rc=$rc)" [ "$rc|$(codex_calls)$(claude_calls)$(calls agy)" = "64|000" ]
# Her ruling 15 Dec 2026 as the live plan holds it: a worker run with every lane free is answered by kind 2's FIRST lane, and
# nothing after it runs (today Claude's seat, ahead of Codex; whatever the plan says first, read from the file).
reset; : > "$AI_RUN_LOG"; echo ok > "$TMP/codex-mode"; echo 1 > "$TMP/agy-usage-gemini"; echo 1 > "$TMP/agy-usage-claude"
first="$(plan_lanes 2 | cut -d' ' -f1)"
AI_RUN_CALLER=test-kind run "$AI" --role worker -- "fix" </dev/null >/dev/null 2>&1; rc=$?
check "--role worker on the live plan: kind 2's first lane ($first) answers and nothing after it runs (rc=$rc, $(order))" [ "$rc|$(order)" = "0|$first" ]
reset; run "$AI" -- "x" >/dev/null 2>&1; rc=$?
check "neither --kind nor --role is a usage error (rc=$rc)" [ "$rc" = 64 ]

export AI_RUN_CHAINS_MJS="$CODEX_FIRST"   # back to the Codex-first walk for the sections that follow
echo "=== stream-json weekly limit detection (>600 chars, Simone Dec 8 regression) ==="
STREAM_PAD="$(head -c 5500 /dev/zero | tr '\0' 'x')"
STREAM_LIMIT="$(printf '{"type":"system","subtype":"init","pad":"%s"}\n{"type":"result","is_error":true,"result":"You\x27ve hit your weekly limit · resets Dec 11 at 7am (America/Chicago)"}\n' "$STREAM_PAD")"
STREAM_OK="$(printf '{"type":"system","subtype":"init","pad":"%s"}\n{"type":"result","is_error":false,"result":"We discussed what happens when you hit your weekly limit in detail."}\n' "$STREAM_PAD")"
NOTICE_FNS="$(grep -E '^(structured\(\)|NOTICE_SEP=)' "$AI"; sed -n '/^notice_text()/,/^}/p' "$AI")"
CLAUDE_LIMIT_FN="$NOTICE_FNS
$(sed -n '/^claude_limit()/,/^}/p' "$AI")"
out="$(bash -c "$CLAUDE_LIMIT_FN; claude_limit" <<<"$STREAM_LIMIT")"; rc=$?
check "stream-json >600-byte weekly limit is detected (rc=$rc)" [ "$rc" -eq 0 ]
check "…and extracts the clean 1-line notice" grep -qF "You've hit your weekly limit · resets Dec 11 at 7am (America/Chicago)" <<<"$out"
out="$(bash -c "$CLAUDE_LIMIT_FN; claude_limit" <<<"$STREAM_OK")"; rc=$?
check "stream-json normal answer (is_error:false) mentioning limits is NOT a limit (rc=$rc)" [ "$rc" -ne 0 ]

SIGNED_OUT_FN="$NOTICE_FNS
$(sed -n '/^signed_out()/,/^}/p' "$AI")"
API_ERROR_FN="$NOTICE_FNS
$(sed -n '/^api_error()/,/^}/p' "$AI")"
echo "=== exit 0: a notice goes on like a notice, an answer that only opens like one stands ==="
while IFS= read -r n; do
  out="$(bash -c "$CLAUDE_LIMIT_FN; claude_limit 0" <<<"$n")"; rc=$?
  check "a limit notice on exit 0 (rc=$rc): $n" [ "$rc" -eq 0 ]
done <<'NOTICES'
You've hit your weekly limit · resets Oct 30 at 9am (America/New_York)
You’ve hit your session limit · resets 1:30am (America/Chicago)
You've hit your limit · resets 3pm
5-hour limit reached ∙ resets 3pm
Claude AI usage limit reached|1764000000
Claude usage limit reached. Your limit will reset at 3pm (America/New_York).
Claude usage limit reached
API Error: You've hit your limit
You've hit your session limit
You've hit your monthly spend limit · /usage-credits to raise it
You've reached your usage limit. Please try again later.
You've hit your weekly limit · resets 9am (America/New_York) · /upgrade to increase your usage limit
NOTICES
while IFS= read -r n; do
  out="$(bash -c "$CLAUDE_LIMIT_FN; claude_limit 0" <<<"$n")"; rc=$?
  check "words that only open like a notice are an answer (rc=$rc): $n" [ "$rc" -ne 0 ]
done <<'ANSWERS'
Hit your limit with folding chairs: hold this post, the offer is not in the facts.
You have hit your weekly limit of free porches is a claim nobody can prove. Hold.
Usage limit reached is what line two tells a buyer who has not bought anything.
You've hit your limit, resets the reader's trust. Hold.
Hit your limit, resets in 24 hours is a claim nobody can prove. Hold.
You've hit your monthly spend limit, says the banner. Hold this email.
ANSWERS
for n in $'This email cannot go out.\nUsage limit reached.\nHold it.' $'Warning: this claim is false. Hold this email.\nUsage limit reached.'; do
  out="$(bash -c "$CLAUDE_LIMIT_FN; claude_limit 0" <<<"$n")"; rc=$?
  check "one line of a longer answer is never the notice (rc=$rc): ${n//$'\n'/ }" [ "$rc" -ne 0 ]
done
out="$(bash -c "$CLAUDE_LIMIT_FN; claude_limit 0" <<<$'(node:123) [DEP0040] DeprecationWarning: punycode\nYou\'ve hit your limit · resets 3pm')"; rc=$?
check "…but node's own warning beside a notice is not an answer (rc=$rc)" [ "$rc" -eq 0 ]
while IFS= read -r n; do
  out="$(bash -c "$SIGNED_OUT_FN; signed_out 0" <<<"$n")"; rc=$?
  check "a sign-in notice on exit 0 (rc=$rc): $n" [ "$rc" -eq 0 ]
done <<'NOTICES'
Not logged in · Please run /login
Invalid API key · Please run /login
Invalid API key · Fix external API key
Failed to authenticate. API Error: 401 OAuth access token is invalid.
NOTICES
for n in 'Not logged in yet? is a false claim. Hold this email.' 'Failed to authenticate your claim? Nobody can. Hold.' $'Hold this email.\nPlease run /login\nis a line nobody should send.'; do
  out="$(bash -c "$SIGNED_OUT_FN; signed_out 0" <<<"$n")"; rc=$?
  check "a hold that opens like a sign-in notice is an answer (rc=$rc): ${n//$'\n'/ }" [ "$rc" -ne 0 ]
done
while IFS= read -r n; do
  out="$(bash -c "$API_ERROR_FN; api_error" <<<"$n")"; rc=$?
  check "an API error on exit 0 is no answer (rc=$rc): ${n:0:70}" [ "$rc" -eq 0 ]
done <<'NOTICES'
API Error: 529 Overloaded. This is a server-side issue, usually temporary — try again in a moment. If it persists, check your inference gateway (https://gateway.example).
API Error: 529 {"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}
API Error: 500 Internal server error
API Error: Server is temporarily limiting requests (not your usage limit) · Rate limited
API Error: Connection error.
NOTICES
while IFS= read -r n; do
  out="$(bash -c "$API_ERROR_FN; api_error" <<<"$n")"; rc=$?
  check "words about an error are an answer (rc=$rc): $n" [ "$rc" -ne 0 ]
done <<'ANSWERS'
API Error: 500 is what the page shows; hold it.
API Error: 529 Overloaded is printed in the post. Hold.
Request timed out for the buyer? Hold.
ANSWERS
for n in 'API Error: 401 {"type":"error","error":{"type":"authentication_error","message":"OAuth token has expired. Please obtain a new token."}}' 'API Error: 401 · OAuth token has expired'; do
  out="$(bash -c "$SIGNED_OUT_FN; signed_out 0" <<<"$n")"; rc=$?
  check "a sign-in notice on exit 0 (rc=$rc): ${n:0:60}" [ "$rc" -eq 0 ]
done
out="$(bash -c "$SIGNED_OUT_FN; signed_out 0" <<<'Hold: the post prints API Error: 401 and says the OAuth token has expired.')"; rc=$?
check "…but an answer that only mentions one is not (rc=$rc)" [ "$rc" -ne 0 ]
CUT="$(printf '{"type":"system","subtype":"init","pad":"%s"}\n{"type":"system","subtype":"api_retry","error_status":401,"error":"authentication_failed"}\n' "$STREAM_PAD")"
out="$(bash -c "$SIGNED_OUT_FN; signed_out" <<<"$CUT")"; rc=$?
check "a stream cut off while the token was being refused is a refusal (rc=$rc, $out)" [ "$rc|$out" = "0|authentication_failed" ]
RECOVERED="$(printf '%s\n{"type":"result","is_error":false,"result":"done"}\n' "$CUT")"
out="$(bash -c "$SIGNED_OUT_FN; signed_out" <<<"$RECOVERED")"; rc=$?
check "…but a retry that then succeeded is not (rc=$rc)" [ "$rc" -ne 0 ]
out="$(bash -c "$SIGNED_OUT_FN; signed_out" <<<"$STREAM_LIMIT")"; rc=$?
check "…and a weekly limit is not a sign-in refusal (rc=$rc)" [ "$rc" -ne 0 ]

echo "=== deliverable runs (Simone's and Noelle's work: the POV gates of pov-gates.mjs, then the customer read) ==="
printf '%s' '{"businesses":[{"key":"spry","units":[{"key":"wkys","label":"We Keep You Spry","aliases":["WKYS"],"offers":[{"name":"SPRY AI Blueprint","price":"$1,500","repos":["seq23/WKYS"]}]}]}]}' > "$TMP/qg-map.json"
export QG_MAP="$TMP/qg-map.json" QG_READ_LOG="$TMP/customer-read.jsonl"
LINES='EXPERT POV: Senior lifecycle-email copywriter for wedding planners
CUSTOMER POV: a bride 6 months out, on her phone at 11pm, comparing free checklists
ENTAILS: the subject line; the first paragraph; one link'
printf '%s\n' 'echo "{\"worth_it\":\"yes\",\"gap\":\"none\",\"quote\":\"BRAIN-DONE\",\"where\":\"body\",\"fix\":\"none\"}"' > "$TMP/reader-yes.sh"
printf '%s\n' 'echo "{\"worth_it\":\"no\",\"gap\":\"no price shown\",\"quote\":\"BRAIN-DONE\",\"where\":\"body\",\"fix\":\"add the price\"}"' > "$TMP/reader-no.sh"
reset
out="$(run "$AI" --role brain --deliverable page -- "write the welcome email")"; rc=$?
check "a deliverable with no POV lines stops 65 (rc=$rc)" [ "$rc" -eq 65 ]
check "…named DELIVERABLE_UNBRIEFED, naming the missing EXPERT POV" grep -q 'NAMED STOP \[DELIVERABLE_UNBRIEFED\].*EXPERT POV' <<<"$out"
check "…and no model ran" [ "$(claude_calls)" -eq 0 ]
reset
out="$(AI_RUN_DELIVERABLE=page run "$AI" --role brain -- "write the welcome email")"; rc=$?
check "AI_RUN_DELIVERABLE (env) gates the same (rc=$rc)" [ "$rc" -eq 65 ]
reset
out="$(run "$AI" --role brain --deliverable internal -- "$LINES
write the welcome email")"; rc=$?
check "a deliverable with its lines, internal stakes, runs and is handed on (rc=$rc)" [ "$rc" -eq 0 ] && grep -q BRAIN-DONE <<<"$out"
check "…internal work gets no customer read (no reader logged)" [ ! -s "$TMP/customer-read.jsonl" ]
reset
out="$(run "$AI" --role brain --deliverable page -- "$LINES
fix the WKYS footer
BUYER BAR: \$1,500 — an ops director who just paid — a consultant audit — make first")"; rc=$?
check "a sold product with no WILL PAY stops 65 before any model (rc=$rc)" [ "$rc" -eq 65 ] && grep -q 'WILL PAY' <<<"$out" && [ "$(claude_calls)" -eq 0 ]
reset
out="$(QG_MODEL_CMD="sh $TMP/reader-yes.sh" run "$AI" --role brain --deliverable page -- "$LINES
write the welcome email")"; rc=$?
check "a page all 3 readers call worth it is handed on (rc=$rc)" [ "$rc" -eq 0 ] && grep -q BRAIN-DONE <<<"$out"
check "…3 readers for a page, logged PASS" grep -q '"readers":3,"verdict":"PASS"' "$TMP/customer-read.jsonl"
reset
out="$(QG_MODEL_CMD="sh $TMP/reader-no.sh" run "$AI" --role brain --deliverable copy --out "$TMP/deliv.txt" -- "$LINES
write the welcome email")"; rc=$?
check "a deliverable a reader says is not worth it is HELD, 65 (rc=$rc)" [ "$rc" -eq 65 ] && grep -q 'NAMED STOP \[CUSTOMER_READ_HELD\]' <<<"$out$(cat "$TMP/deliv.txt")"
check "…kept at <out>.held, and <out> carries no answer" grep -q BRAIN-DONE "$TMP/deliv.txt.held" && ! grep -q BRAIN-DONE "$TMP/deliv.txt"
reset
out="$(QG_MODEL_CMD='exit 1' run "$AI" --role brain --deliverable copy -- "$LINES
write the welcome email")"; rc=$?
check "a reader that cannot answer is unknown, so held, never passed (rc=$rc)" [ "$rc" -eq 65 ] && ! grep -q BRAIN-DONE <<<"$out"
reset
out="$(run "$AI" --role brain --deliverable maybe -- "$LINES x")"; rc=$?
check "a stakes word that is no stakes stops 64 (rc=$rc)" [ "$rc" -eq 64 ] && [ "$(claude_calls)" -eq 0 ]
unset QG_MAP QG_READ_LOG

echo "=== THE GATES: every lane loads command-guard, brief-gate and reply-check (task 20/22, 11 Dec 2026) ==="
# One gate check: the --settings value claude call N had holds all three, each on its own event.
gated() { sed -n "${1}p" "$TMP/claude-settings.log" | cut -f2- | node -e '
  const s = JSON.parse(require("fs").readFileSync(0, "utf8")), h = s.hooks || {};
  const on = (ev, m, f) => (h[ev] || []).some((g) => (m === null || g.matcher === m) && (g.hooks || []).some((x) => x.command.endsWith(f)));
  process.exit(on("PreToolUse", "Bash", "/command-guard.mjs") && on("PreToolUse", "Agent", "/brief-gate.mjs") && on("Stop", null, "/reply-check.mjs") ? 0 : 1);'; }
one_settings() { [ "$(sed -n "${1}p" "$TMP/claude-settings.log" | cut -f1)" = 1 ]; }
reset; run "$AI" --role brain -- "x" >/dev/null
check "a plain brain run: Claude has the three gates, in one --settings" eval 'gated 1 && one_settings 1'
reset; AI_RUN_BARE=1 run "$AI" --role brain -- "judge this" >/dev/null
check "(b) AI_RUN_BARE: no tools and none of her settings, but the gates load (reply-check on its answer)" eval 'gated 1 && grep -q -- "--setting-sources  --settings" "$TMP/claude-args.log"'
printf '%s' '{"permissions":{"deny":["WebFetch"]},"disableAllHooks":true,"hooks":{"PreToolUse":[{"matcher":"Read","hooks":[{"type":"command","command":"own-hook"}]}]}}' > "$TMP/own-settings.json"
reset; AI_RUN_CLAUDE_ARGS="--permission-mode dontAsk --setting-sources= --settings $TMP/own-settings.json --max-turns 3" run "$AI" --role brain -- "x" >/dev/null
OWN="$(sed -n 1p "$TMP/claude-settings.log" | cut -f2-)"
check "(c) a caller's --setting-sources= --settings <file> (simone.mjs, ai-visibility.sh, ahrefs-audit-fix.sh): the gates load" eval 'gated 1 && one_settings 1'
check "…its own settings are kept (its deny list, its own hook) and its own flags pass through" eval 'grep -q "\"deny\":\[\"WebFetch\"\]" <<<"$OWN" && grep -q own-hook <<<"$OWN" && grep -q -- "--permission-mode dontAsk --setting-sources= --max-turns 3 --settings" "$TMP/claude-args.log"'
absent "…and its disableAllHooks cannot switch the gates off" grep -q disableAllHooks <<<"$OWN"
reset; AI_RUN_CLAUDE_ARGS="--settings=$TMP/own-settings.json" run "$AI" --role brain -- "x" >/dev/null
check "…the --settings=<file> form is merged the same way" eval 'gated 1 && one_settings 1 && sed -n 1p "$TMP/claude-settings.log" | grep -q own-hook'
reset; out="$(AI_RUN_CLAUDE_ARGS="--settings $TMP/no-such-settings.json" run "$AI" --role brain -- "x" 2>&1)"; rc=$?
check "…a caller's settings that cannot be read: NAMED STOP [GATES_UNREADABLE], no Claude ran ungated (rc=$rc)" eval '[ "$rc" -eq 78 ] && no_claude && grep -q "NAMED STOP \[GATES_UNREADABLE\]" <<<"$out"'
reset; out="$(AI_RUN_CLAUDE_ARGS="--max-turns 3 --settings" run "$AI" --role brain -- "x" 2>&1)"; rc=$?
check "…a --settings with no value: GATES_UNREADABLE, no Claude (rc=$rc)" eval '[ "$rc" -eq 78 ] && no_claude'
mkdir -p "$TMP/wp-config"
reset; CLAUDE_CONFIG_DIR="$TMP/wp-config" run "$AI" --role brain -- "x" >/dev/null
check "(d) CLAUDE_CONFIG_DIR=~/.claude-wp style: the gates come from ai-run, whatever that folder holds" gated 1
reset; echo open > "$TMP/vault-mode"; echo weekly0 > "$TMP/claude-mode"
run "$AI" --role brain -- "x" >/dev/null 2>&1
check "(f) the API credit lane: its Claude has the gates too ($(order))" eval '[ "$(tail -1 "$TMP/order.log")" = credit ] && gated "$(claude_calls)"'
reset; echo limit > "$TMP/codex-mode"; echo 0.5 > "$TMP/agy-usage-gemini"
out="$(run "$AI" --role worker --cwd "$REPO" -- "fix the build")"; rc=$?
GD="$(cat "$TMP/agy-gate-dir" 2>/dev/null)"
check "(a) the agy lane answered (rc=$rc) with a private gate workspace on --add-dir" eval '[ "$rc" -eq 0 ] && grep -q AGY-DONE <<<"$out" && [ -n "$GD" ] && grep -q -- "--add-dir $GD" "$TMP/agy-args.log"'
check "…whose hooks.json sends every tool and the answer to the bridge" node -e '
  const h = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8"))["ai-run-gates"];
  process.exit(h.PreToolUse[0].matcher === "*" && /ai-run-gates\.mjs agy-hook$/.test(h.PreToolUse[0].hooks[0].command) && /agy-hook$/.test(h.Stop[0].command) ? 0 : 1);' "$TMP/agy-hooks.json"
HOOK_CMD="$(node -e 'console.log(JSON.parse(require("fs").readFileSync(process.argv[1], "utf8"))["ai-run-gates"].PreToolUse[0].hooks[0].command)' "$TMP/agy-hooks.json")"
DENY="$(printf '%s' '{"hookEventName":"PreToolUse","toolCall":{"name":"run_command","args":{"CommandLine":"git push --force origin main"}},"cwd":"/tmp"}' | sh -c "$HOOK_CMD")"
check "…and that very hook command refuses a force push to main the way agy reads a refusal ($DENY)" grep -q '"decision":"deny"' <<<"$DENY"
ASK="$(printf '%s' '{"hookEventName":"PreToolUse","toolCall":{"name":"invoke_subagent","args":{"TypeName":"DeepCoder","Prompt":"Create a new agent called Nova with her own seat"}},"cwd":"/tmp"}' | sh -c "$HOOK_CMD")"
check "…and refuses an agy subagent that would create a new agent (brief-gate ASK_FIRST) ($(cut -c1-80 <<<"$ASK"))" grep -q '"decision":"deny".*ASK_FIRST' <<<"$ASK"
PASSED="$(printf '%s' '{"hookEventName":"PreToolUse","toolCall":{"name":"run_command","args":{"CommandLine":"ls -la"}},"cwd":"/tmp"}' | sh -c "$HOOK_CMD")"
check "…a harmless command gets {} (never allow, so agy's own permissions still decide)" [ "$PASSED" = "{}" ]
absent "…the gate workspace is removed when the run ends" test -e "$GD"
mkdir -p "$TMP/nogates"; cp "$AI" "$TMP/nogates/ai-run"
reset; echo 0.5 > "$TMP/agy-usage-gemini"; echo 0.5 > "$TMP/agy-usage-claude"
out="$(run "$TMP/nogates/ai-run" --role brain -- "x" 2>&1)"; rc=$?
check "a gate file missing beside ai-run: no Claude and no agy runs ungated, NAMED STOP [GATES_UNREADABLE] (rc=$rc)" eval '[ "$rc" -eq 78 ] && no_claude && [ "$(calls agy)" -eq 0 ] && grep -q "GATES_UNREADABLE" <<<"$out"'
CODEX_STOP="$(printf '%s' '{"hook_event_name":"Stop","last_assistant_message":"Fixed the footer.","stop_hook_active":false,"cwd":"/tmp"}' | node "$ROOT/reply-check.mjs")"
check "(e) Codex: reply-check reads Codex's own Stop payload (last_assistant_message) and sends a bad ending back" grep -q '"decision":"block".*LAST_LINE' <<<"$CODEX_STOP"
# Soft reply checks never re-open a job's parsed answer (coordinator's review of #310): every engine has the flag.
reset; echo open > "$TMP/vault-mode"; echo weekly0 > "$TMP/claude-mode"; run "$AI" --role brain -- "x" >/dev/null 2>&1
check "REPLY_CHECK_HARD_ONLY=1 reaches Claude on her plan and on the API credit" eval '[ "$(claude_calls)" -ge 2 ] && names_of 1 | grep -qx REPLY_CHECK_HARD_ONLY && names_of "$(claude_calls)" | grep -qx REPLY_CHECK_HARD_ONLY'
reset; echo limit > "$TMP/codex-mode"; echo 0.5 > "$TMP/agy-usage-gemini"; run "$AI" --role worker --cwd "$REPO" -- "x" >/dev/null 2>&1
check "…and agy (its hooks inherit it)" grep -qx 1 "$TMP/agy-hardonly.log"
check "…and Codex" grep -q REPLY_CHECK_HARD_ONLY=1 "$TMP/codex-env.log"
reset; run "$AI" --role brain -- "x" >/dev/null 2>&1
STOP_CMD="$(sed -n 1p "$TMP/claude-settings.log" | cut -f2- | node -e 'const s=JSON.parse(require("fs").readFileSync(0,"utf8"));console.log(s.hooks.Stop.at(-1).hooks[0].command)')"
JSON_ANSWER='{"verdict":"PASS","agent":"a91840c52a5ea738d"}'
SOFT="$(printf '%s' "{\"hook_event_name\":\"Stop\",\"last_assistant_message\":$(node -e 'console.log(JSON.stringify(process.argv[1]))' "$JSON_ANSWER"),\"stop_hook_active\":false,\"cwd\":\"/tmp\"}" | REPLY_CHECK_HARD_ONLY=1 sh -c "$STOP_CMD")"
check "the gates' own Stop hook, with ai-run's flag, leaves a JSON answer with soft-only problems untouched (no send-back: byte-identical)" [ -z "$SOFT" ]
LOUD="$(printf '%s' '{"hook_event_name":"Stop","last_assistant_message":"Fixed it.","stop_hook_active":false,"cwd":"/tmp"}' | env -u REPLY_CHECK_HARD_ONLY sh -c "$STOP_CMD")"
check "…and without the flag (her own sessions) the soft check still sends it back" grep -q '"decision":"block".*LAST_LINE' <<<"$LOUD"
reset; out="$(run "$AI" --kind wpos_lp -- "lp" 2>&1)"; rc=$?
check "private data: --kind wpos_lp is still refused before any lane, gates or not (rc=$rc)" [ "$rc|$(codex_calls)$(claude_calls)$(calls agy)" = "64|000" ]

# Per-lane cooldown (14 Dec 2026): a Codex limit sets a cooldown file so the immediate next call skips Codex without spawning it.
CD_DIR="$TMP/lane-cooldown"; rm -rf "$CD_DIR"
reset; echo limit > "$TMP/codex-mode"
AI_RUN_NO_COOLDOWN=0 AI_RUN_COOLDOWN_DIR="$CD_DIR" AI_RUN_CODEX_COOLDOWN_SECS=300 AI_RUN_NO_CLAUDE_FALLBACK=1 run "$AI" --role worker --cwd "$REPO" -- "first" >/dev/null 2>&1; rc1=$?
check "per-lane cooldown: first Codex limit exits 75 and writes cooldown file (rc=$rc1)" eval '[ "$rc1" -eq 75 ] && [ -f "$CD_DIR/codex" ]'
reset; echo ok > "$TMP/codex-mode"
out="$(AI_RUN_NO_COOLDOWN=0 AI_RUN_COOLDOWN_DIR="$CD_DIR" AI_RUN_NO_CLAUDE_FALLBACK=1 run "$AI" --role worker --cwd "$REPO" -- "second" 2>&1)"; rc2=$?
check "per-lane cooldown: second call during cooldown skips Codex without calling it (rc=$rc2, calls=$(codex_calls))" eval '[ "$rc2" -eq 75 ] && [ "$(codex_calls)" -eq 0 ]'
check "per-lane cooldown: second call explains cached cooldown" grep -q "cached cooldown" <<<"$out"

# A CLAUDE LIMIT IS CACHED FOR THE ACCOUNT THAT HIT IT (2 Jan 2027: night-repair's partner run hands West Peek's token in
# CLAUDE_CODE_OAUTH_TOKEN; West Peek's weekly limit was cached as hers, and every job on her plan was skipped, the 05:30
# morning lander with 11 PRs included, while her plan answered). CALLTOK here is that other account; TOKEN is hers.
seat_run() { run env "$@" AI_RUN_NO_COOLDOWN=0 AI_RUN_COOLDOWN_DIR="$CD_DIR" AI_RUN_NO_CREDIT=1 "$AI" --role brain -- "x"; }
# shellcheck disable=SC2034  # read inside the eval'd checks below
OTHER_CD="claude-$(printf '%s' "$CALLTOK" | shasum -a 256 | cut -c1-12)"
rm -rf "$CD_DIR"; reset; echo open > "$TMP/vault-mode"; echo weekly1 > "$TMP/claude-mode-$CALLSUM"
seat_run > /dev/null 2>&1; rc1=$?
check "another account's limit is not cached as hers (rc=$rc1)" eval '[ "$rc1" -eq 76 ] && [ -f "$CD_DIR/$OTHER_CD" ] && [ ! -e "$CD_DIR/claude" ]'
rm -f "$TMP"/claude-args.log
seat_run -u CLAUDE_CODE_OAUTH_TOKEN > /dev/null 2>&1; rc2=$?
check "…and her own run still asks Claude and is answered (rc=$rc2, calls=$(claude_calls))" eval '[ "$rc2" -eq 0 ] && [ "$(claude_calls)" -eq 1 ]'
rm -f "$TMP"/claude-args.log
out="$(seat_run 2>&1)"; rc3=$?
check "…while the other account is not asked again during its own cooldown (rc=$rc3, calls=$(claude_calls))" eval '[ "$rc3" -eq 76 ] && [ "$(claude_calls)" -eq 0 ]'
rm -rf "$CD_DIR"; reset; echo open > "$TMP/vault-mode"; echo weekly1 > "$TMP/claude-mode-$TOKSUM"
seat_run -u CLAUDE_CODE_OAUTH_TOKEN > /dev/null 2>&1; rc1=$?
check "her own limit is cached as hers (rc=$rc1)" eval '[ "$rc1" -eq 76 ] && [ -f "$CD_DIR/claude" ] && [ "$(ls "$CD_DIR" | grep -c "claude")" -eq 1 ]'
hold=$(( $(cut -f1 "$CD_DIR/claude" 2>/dev/null || echo 0) - $(date +%s) ))
check "a weekly limit is asked again within 15 minutes, never held past its reset for hours (holds ${hold}s)" eval '[ "$hold" -gt 0 ] && [ "$hold" -le 900 ]'
rm -f "$TMP"/claude-args.log
seat_run > /dev/null 2>&1; rc2=$?
check "…and does not hold back another account (rc=$rc2, calls=$(claude_calls))" eval '[ "$rc2" -eq 0 ] && [ "$(claude_calls)" -eq 1 ]'
# A vault that will not open must not turn another account's limit into hers: the name never depends on the vault.
rm -rf "$CD_DIR"; reset; echo locked > "$TMP/vault-mode"; echo weekly1 > "$TMP/claude-mode-$CALLSUM"
seat_run -u ANTHROPIC_CLAUDE_CODE_OAUTH_TOKEN > /dev/null 2>&1; rc1=$?
check "with her vault locked, another account's limit is still not cached as hers (rc=$rc1)" eval '[ "$rc1" -eq 76 ] && [ -f "$CD_DIR/$OTHER_CD" ] && [ ! -e "$CD_DIR/claude" ]'
rm -rf "$CD_DIR"; reset; echo weekly1 > "$TMP/claude-mode"
run env -u CLAUDE_CODE_OAUTH_TOKEN AI_RUN_NO_COOLDOWN=0 AI_RUN_COOLDOWN_DIR="$CD_DIR" AI_RUN_NO_CREDIT=1 AI_RUN_SEAT=login CLAUDE_CONFIG_DIR="$TMP/home/.claude-wp" "$AI" --role brain -- "x" > /dev/null 2>&1; rc1=$?
check "a limit on West Peek's login is not cached as hers either (rc=$rc1)" eval '[ "$rc1" -eq 76 ] && [ -f "$CD_DIR/claude-other" ] && [ ! -e "$CD_DIR/claude" ]'

echo "=== 22. overnight repairs: Codex, West Peek's Claude seat, Antigravity, her Claude seat, then one named stop ==="
# Her words 24 Dec 2026: "ok we can use westpeek's seat claude for overnight repairs as a second step and mine can be
# last just before free models". The order is boss-os chains.json kind 2 `overnight`, read by the test itself below.
export AI_RUN_CHAINS_MJS="$LIVE_CHAINS_MJS"
WPTOK="sk-ant-oat01-FAKE-westpeek-test-only-55b1c9"; WPSUM="$(printf '%s' "$WPTOK" | cksum | tr ' ' '-')"
night() { run env "$@" "$AI" --role worker --routine --overnight-build --cwd "$REPO" -- "repair it"; }
night_full() { run env "$@" "$AI" --role worker --overnight-build --cwd "$REPO" -- "repair it"; }
called() { paste -sd' ' - < "$TMP/order.log" 2>/dev/null; }
want_print="$(node --input-type=module -e '
  const [f] = process.argv.slice(-1); const { pathToFileURL } = await import("node:url");
  const { chainFor } = await import(pathToFileURL(f).href);
  const n = { claude_seat: "claude", wp_claude_seat: "wp-claude", claude_api: "credit" };
  console.log(chainFor("2", { overnight: true }).flatMap((s) => s.lane === "codex_seat" ? ["codex"]
    : n[s.lane] ? [`${n[s.lane]}/${s.modelId}`] : s.lane.startsWith("agy_") ? [`agy:${s.modelId}`] : []).join(" "));' "$AI_RUN_CHAINS_MJS")"
got_print="$(run "$AI" --role worker --routine --overnight-build --print-chain)"
check "--print-chain is the plan's overnight order, lane for lane ($got_print)" [ "$got_print" = "kind 2: $want_print" ]
check "…West Peek's seat is the second step and her seat comes after every Antigravity lane" \
  grep -qE '^kind 2: codex wp-claude/[^ ]+( agy:[^ ]+)+ claude/[^ ]+( credit/[^ ]+)?$' <<<"$got_print"
got_day="$(run "$AI" --role worker --print-chain)"
absent "a daytime run's order has no West Peek seat ($got_day)" grep -q 'wp-claude' <<<"$got_day"

# West Peek's seat answers, with the token from the caller's environment.
reset; : > "$AI_RUN_LOG"; echo limit > "$TMP/codex-mode"
night WP_CLAUDE_CODE_OAUTH_TOKEN="$WPTOK" AI_RUN_LANE_FILE="$TMP/lanefile" > "$TMP/so" 2> "$TMP/se"; rc=$?
check "Codex out: West Peek's seat does the repair, and only it (rc=$rc, called: $(called))" eval '[ "$rc" -eq 0 ] && [ "$(called)" = "codex claude" ]'
check "…signed in with West Peek's token" [ "$(token_of 1)" = "$WPSUM" ]
check "…that claude's environment names were recorded" grep -qx CLAUDE_CODE_OAUTH_TOKEN <<<"$(names_of 1)"
absent "…and it holds neither the WP_ name nor any ANTHROPIC_ one" grep -qE '^(WP_|ANTHROPIC_)' <<<"$(names_of 1)"
check "…Codex's environment was recorded" grep -qE '^REPLY_CHECK_HARD_ONLY=' "$TMP/codex-env.log"
absent "…and Codex never saw West Peek's token" grep -q 'WP_CLAUDE' "$TMP/codex-env.log"
check "…the synthetic-data line reaches West Peek's claude, ahead of the task" eval 'grep -q "use only synthetic data" "$TMP/claude-stdin" && grep -q "repair it" "$TMP/claude-stdin"'
check "…the log says whose seat: lane=wp-claude seat=westpeek" grep -qE 'engine=claude-wp.*seat=westpeek' "$AI_RUN_LOG"
check "…and the caller's lane file says the same" grep -qE 'engine=claude-wp.*exit=0.*seat=westpeek' "$TMP/lanefile"
check "…no vault was opened for a token the caller already carries" no_vault
check "…the search can see the run's files" grep -rqF -- "$WPSUM" "$TMP/claude-token.log"
check "…and West Peek's token is in none of them" [ -z "$(leaks "$WPTOK")" ]

# The token from West Peek OS's vault.
reset; rm -f "$TMP/lanefile"; echo limit > "$TMP/codex-mode"; echo open > "$TMP/vault-mode"; printf '%s' "$WPTOK" > "$TMP/vault/wptoken"
night > "$TMP/so" 2> "$TMP/se"; rc=$?
check "no token in the environment: it is read from West Peek OS's vault (rc=$rc)" eval '[ "$rc" -eq 0 ] && [ "$(token_of 1)" = "$WPSUM" ]'
check "…and that vault only" [ "$(sed 's#.*/##' "$TMP/npm-pwd.log" | sort -u)" = west-peek-os ]
check "…printed and logged nowhere" [ -z "$(leaks "$WPTOK")" ]
rm -f "$TMP/vault/wptoken"

# No token anywhere: the walk moves on; her token never stands in for West Peek's.
reset; : > "$AI_RUN_LOG"; echo limit > "$TMP/codex-mode"; echo open > "$TMP/vault-mode"; echo 0.5 > "$TMP/agy-usage-gemini"
night > "$TMP/so" 2> "$TMP/se"; rc=$?
check "no West Peek token: Antigravity is next, no claude runs on anyone else's (rc=$rc, called: $(called))" eval '[ "$rc" -eq 0 ] && no_claude && [ "$(calls agy)" -ge 1 ]'
check "…logged by name" grep -q WP_SEAT_TOKEN_MISSING "$AI_RUN_LOG"

# A refused token: the same.
reset; : > "$AI_RUN_LOG"; echo limit > "$TMP/codex-mode"; echo refused > "$TMP/claude-mode-$WPSUM"; echo 0.5 > "$TMP/agy-usage-gemini"
night WP_CLAUDE_CODE_OAUTH_TOKEN="$WPTOK" > "$TMP/so" 2> "$TMP/se"; rc=$?
check "West Peek's token refused: Antigravity is next (rc=$rc, called: $(called))" eval '[ "$rc" -eq 0 ] && grep -q "^codex claude agy:" <<<"$(called)" && [ "$(claude_calls)" -eq 1 ]'
check "…logged by name" grep -q WP_SEAT_TOKEN_REFUSED "$AI_RUN_LOG"

# West Peek's seat fails in words nobody listed, or answers nothing: it sits mid-walk, so the next lane gets the work.
reset; : > "$AI_RUN_LOG"; echo limit > "$TMP/codex-mode"; echo broken > "$TMP/claude-mode-$WPSUM"; echo 0.5 > "$TMP/agy-usage-gemini"
night WP_CLAUDE_CODE_OAUTH_TOKEN="$WPTOK" > "$TMP/so" 2> "$TMP/se"; rc=$?
check "West Peek's claude fails: Antigravity is next (rc=$rc, called: $(called))" eval '[ "$rc" -eq 0 ] && grep -q "^codex claude agy:" <<<"$(called)" && [ "$(claude_calls)" -eq 1 ]'
check "…logged by name" grep -q WP_CLAUDE_ERROR "$AI_RUN_LOG"
reset; : > "$AI_RUN_LOG"; echo limit > "$TMP/codex-mode"; echo silent > "$TMP/claude-mode-$WPSUM"; echo 0.5 > "$TMP/agy-usage-gemini"
night WP_CLAUDE_CODE_OAUTH_TOKEN="$WPTOK" > "$TMP/so" 2> "$TMP/se"; rc=$?
check "West Peek's claude answers nothing: Antigravity is next (rc=$rc, called: $(called))" eval '[ "$rc" -eq 0 ] && grep -q "^codex claude agy:" <<<"$(called)"'
check "…logged by name" grep -q WP_CLAUDE_EMPTY "$AI_RUN_LOG"
# A run stopped by a signal is stopped: no other lane picks the work up behind the person who stopped it.
reset; : > "$AI_RUN_LOG"; echo limit > "$TMP/codex-mode"; echo killed > "$TMP/claude-mode-$WPSUM"; echo 0.5 > "$TMP/agy-usage-gemini"
night WP_CLAUDE_CODE_OAUTH_TOKEN="$WPTOK" > "$TMP/so" 2> "$TMP/se"; rc=$?
check "West Peek's claude is killed: the run stops there (rc=$rc, called: $(called))" eval '[ "$rc" -eq 143 ] && [ "$(called)" = "codex claude" ]'

# A Codex-alone overnight run never walks the order: Codex's own stop name stands, not the end-of-walk one.
reset; : > "$AI_RUN_LOG"; echo limit > "$TMP/codex-mode"
night_full AI_RUN_NO_CLAUDE_FALLBACK=1 WP_CLAUDE_CODE_OAUTH_TOKEN="$WPTOK" > "$TMP/so" 2> "$TMP/se"; rc=$?
check "Codex alone overnight: exit 75 NAMED STOP [CODEX_LIMIT] (rc=$rc)" eval '[ "$rc" -eq 75 ] && grep -q "NAMED STOP \[CODEX_LIMIT\]" "$TMP/so" "$TMP/se"'
absent "…never named as the end of the walk" grep -q NO_OVERNIGHT_LANE "$TMP/so" "$TMP/se"
check "…and no other lane was called ($(called))" [ "$(called)" = "codex" ]

# Every lane out: the walk in order, her seat last, then the one stop. night-repair sets AI_RUN_NO_CREDIT=1.
want_walk="$(sed -E 's# credit/[^ ]+##; s#(wp-claude|claude)/[^ ]+#claude#g' <<<"$want_print")"
reset; : > "$AI_RUN_LOG"; echo limit > "$TMP/codex-mode"; echo 0.5 > "$TMP/agy-usage-gemini"; echo 0.5 > "$TMP/agy-usage-claude"
echo limit > "$TMP/agy-mode"; echo weekly0 > "$TMP/claude-mode"; echo open > "$TMP/vault-mode"
night_full WP_CLAUDE_CODE_OAUTH_TOKEN="$WPTOK" AI_RUN_NO_CREDIT=1 > "$TMP/so" 2> "$TMP/se"; rc=$?
check "every lane out: exit 75 NAMED STOP [NO_OVERNIGHT_LANE] (rc=$rc)" eval '[ "$rc" -eq 75 ] && grep -q "NAMED STOP \[NO_OVERNIGHT_LANE\]" "$TMP/so" "$TMP/se"'
check "…walked in the plan's order ($(called))" [ "$(called)" = "$want_walk" ]
check "…West Peek's seat on its own token, then hers on hers" [ "$(token_of 1) $(token_of 2)" = "$WPSUM $CALLSUM" ]
check "…her claude gets no synthetic-data line and no WP_ name" eval '! grep -q "use only synthetic data" "$TMP/claude-stdin" && names_of 2 | grep -qx CLAUDE_CODE_OAUTH_TOKEN && ! names_of 2 | grep -q "^WP_"'
absent "…and the API credit was never tried" grep -qx credit "$TMP/order.log"

# Her plan's reserve holds back her seat, never West Peek's.
UF22="$TMP/usage22.json"
printf '{"saved_at":%s,"rate_limits":{"seven_day":{"used_percentage":90,"resets_at":%s}}}' "$(date +%s)" "$(($(date +%s) + 86400))" > "$UF22"
reset; echo limit > "$TMP/codex-mode"
night_full WP_CLAUDE_CODE_OAUTH_TOKEN="$WPTOK" AI_RUN_CALLER=night-repair AI_RUN_CLAUDE_USAGE_FILE="$UF22" AI_RUN_NO_CREDIT=1 > "$TMP/so" 2> "$TMP/se"; rc=$?
check "her plan nearly spent: West Peek's seat still works (rc=$rc)" eval '[ "$rc" -eq 0 ] && [ "$(token_of 1)" = "$WPSUM" ]'
reset; echo limit > "$TMP/codex-mode"; echo weekly0 > "$TMP/claude-mode-$WPSUM"
night_full WP_CLAUDE_CODE_OAUTH_TOKEN="$WPTOK" AI_RUN_CALLER=night-repair AI_RUN_CLAUDE_USAGE_FILE="$UF22" AI_RUN_NO_CREDIT=1 > "$TMP/so" 2> "$TMP/se"; rc=$?
check "…and hers is not called once West Peek's is out (rc=$rc, claude calls $(claude_calls))" eval '[ "$rc" -eq 75 ] && [ "$(claude_calls)" -eq 1 ]'

# A login-seat job (Chrome or a connector) is hers alone: another account's seat is never used for it.
reset; echo limit > "$TMP/codex-mode"
night_full WP_CLAUDE_CODE_OAUTH_TOKEN="$WPTOK" AI_RUN_SEAT=login > "$TMP/so" 2> "$TMP/se"; rc=$?
check "a login-seat run never uses West Peek's seat (rc=$rc)" eval '[ "$rc" -eq 0 ] && [ "$(claude_calls)" -eq 1 ] && [ "$(token_of 1)" != "$WPSUM" ]'

# Its own cooldown: a West Peek limit is remembered for West Peek's seat and for no other.
CD22="$TMP/cooldown22"; rm -rf "$CD22"
reset; echo limit > "$TMP/codex-mode"; echo weekly0 > "$TMP/claude-mode-$WPSUM"
night_full WP_CLAUDE_CODE_OAUTH_TOKEN="$WPTOK" AI_RUN_NO_COOLDOWN=0 AI_RUN_COOLDOWN_DIR="$CD22" AI_RUN_NO_CREDIT=1 > "$TMP/so" 2> "$TMP/se"
check "a West Peek limit writes its own cooldown, not hers" eval '[ -f "$CD22/wp-claude" ] && [ ! -f "$CD22/claude" ]'
reset; echo limit > "$TMP/codex-mode"
night_full WP_CLAUDE_CODE_OAUTH_TOKEN="$WPTOK" AI_RUN_NO_COOLDOWN=0 AI_RUN_COOLDOWN_DIR="$CD22" AI_RUN_NO_CREDIT=1 > "$TMP/so" 2> "$TMP/se"; rc=$?
check "…the next run skips West Peek's seat and goes on to hers (rc=$rc)" eval '[ "$rc" -eq 0 ] && [ "$(claude_calls)" -eq 1 ] && [ "$(token_of 1)" = "$CALLSUM" ]'

echo "=== 23. the partner tail: paid plans only, West Peek's Claude first, one named stop (her ruling 25 Dec 2026) ==="
# "tail uses claude info@westpeek , then seq.taylor, then antigravity" + "codex can be last"; no free models.
TOKSUM="$(printf '%s' "$TOKEN" | cksum | tr ' ' '-')"
tail_print="$(run env AI_RUN_TAIL=1 "$AI" --role brain --print-chain)"
check "the tail's order: West Peek's Claude, her Claude, Antigravity, Codex last, nothing else ($tail_print)" \
  grep -qE '^kind [0-9]: wp-claude claude( agy:[^ ]+)+ codex$' <<<"$tail_print"
printf '%s' "$WPTOK" > "$TMP/vault/wptoken"
# A tail run: the vault holds both sign-ins, and the caller's environment carries none.
tailrun() { run env -u CLAUDE_CODE_OAUTH_TOKEN AI_RUN_TAIL=1 AI_RUN_CALLER=scooter-watch-run-fix.sh "$@" "$AI" --role brain --cwd "$REPO" -- "carry it" > "$TMP/so" 2> "$TMP/se"; }
tfresh() { reset; : > "$AI_RUN_LOG"; echo open > "$TMP/vault-mode"; echo 0.5 > "$TMP/agy-usage-gemini"; echo 0.5 > "$TMP/agy-usage-claude"; }
tfresh; tailrun AI_RUN_CLAUDE_USAGE_FILE="$UF22"; rc=$?
check "her plan at 90%: West Peek's Claude takes the tail, and only it (rc=$rc, called: $(called))" \
  eval '[ "$rc" -eq 0 ] && [ "$(called)" = "claude" ] && [ "$(token_of 1)" = "$WPSUM" ]'
check "…on the task itself, with no synthetic-data line" eval 'grep -q "carry it" "$TMP/claude-stdin" && ! grep -q "use only synthetic data" "$TMP/claude-stdin"'
tfresh; echo weekly0 > "$TMP/claude-mode-$WPSUM"; tailrun; rc=$?
check "West Peek's out: her Claude takes it, on her own sign-in (rc=$rc)" \
  eval '[ "$rc" -eq 0 ] && [ "$(token_of 1) $(token_of 2)" = "$WPSUM $TOKSUM" ]'
tfresh; echo weekly0 > "$TMP/claude-mode-$WPSUM"; tailrun AI_RUN_CLAUDE_USAGE_FILE="$UF22"; rc=$?
check "…but her normal reserve holds her seat: Antigravity takes it next (rc=$rc, called: $(called))" \
  eval '[ "$rc" -eq 0 ] && [ "$(claude_calls)" -eq 1 ] && grep -q "^claude agy:" <<<"$(called)" && ! grep -qw codex <<<"$(called)"'
# A stale caller token never decides whose seat the tail uses.
tfresh; tailrun CLAUDE_CODE_OAUTH_TOKEN="$CALLTOK" AI_RUN_CLAUDE_USAGE_FILE="$UF22"; rc=$?
check "a token in the caller's environment is dropped: West Peek's is still first (rc=$rc)" [ "$rc|$(token_of 1)" = "0|$WPSUM" ]
all_out() { tfresh; echo weekly0 > "$TMP/claude-mode-$WPSUM"; echo weekly0 > "$TMP/claude-mode-$TOKSUM"; echo limit > "$TMP/agy-mode"; echo limit > "$TMP/codex-mode"; }
all_out; tailrun; rc=$?
check "all four out: exit 75 NAMED STOP [TAIL_NO_PAID_LANE] (rc=$rc)" eval '[ "$rc" -eq 75 ] && grep -q "NAMED STOP \[TAIL_NO_PAID_LANE\]" "$TMP/so" "$TMP/se"'
check "…Codex was tried last ($(called))" grep -qE '^claude claude( agy:[^ ]+)+ codex$' <<<"$(called)"
# shellcheck disable=SC2034  # read inside the eval of the checks below
stopline="$(cat "$TMP/so" "$TMP/se" | grep 'NAMED STOP \[TAIL_NO_PAID_LANE\]' | head -1)"
check "…the stop names each lane's own reason" eval 'grep -q "wp-claude: " <<<"$stopline" && grep -q " | claude: " <<<"$stopline" && grep -q " | agy:" <<<"$stopline" && grep -q " | codex: " <<<"$stopline"'
absent "…and no free lane or API credit was ever tried" grep -qE '^(credit|free|workers|nvidia)' "$TMP/order.log"
rm -f "$TMP/vault/wptoken"; tfresh; tailrun; rc=$?
check "West Peek's token missing from its vault: her Claude takes the tail (rc=$rc)" [ "$rc|$(claude_calls)|$(token_of 1)" = "0|1|$TOKSUM" ]

echo "=== AI_RUN_NO_TOOLS=1: past Claude, only a lane that answers from its prompt alone ==="
# what pov-gates' send checks run when Claude is out: no credit, the plan's other lanes, none of them with tools
export CODEX_HOME="$TMP/judge-home"; mkdir -p "$CODEX_HOME"; echo '{"fixture":"sign-in"}' > "$CODEX_HOME/auth.json"; echo HER-RULES > "$CODEX_HOME/AGENTS.md"
notools() { AI_RUN_NO_TOOLS=1 AI_RUN_NO_CREDIT=1 AI_RUN_PLAN_FALLBACK=1 AI_RUN_BARE=1 run "$AI" --role brain -- "judge this post"; }
reset; echo weekly0 > "$TMP/claude-mode"; echo ok > "$TMP/codex-brain-mode"
out="$(notools 2>/dev/null)"; rc=$?
check "Claude out: Codex answers, never the credit (rc=$rc)" eval '[ "$rc" -eq 0 ] && grep -q CODEX-BRAIN-DONE <<<"$out" && ! tail -5 "$AI_RUN_LOG" | grep -q "credit"'
check "Antigravity is never started: its tools cannot be switched off" eval '[ "$(calls agy)" -eq 0 ] && grep -q "stop=AGY_TOOLS_NOT_PROVEN_OFF_TO_" "$AI_RUN_LOG"'
for want in "-s read-only" "--ephemeral" "--ignore-user-config" "--ignore-rules" "--web-search disabled" "--no-subagents" "--no-read-memories" \
  "--disable shell_tool" "--disable unified_exec" "--disable view_image" "--disable apps" "--disable plugins" "--disable browser_use" \
  "--disable computer_use" "--disable image_generation" "--disable multi_agent" "--disable hooks" "--disable code_mode_host" \
  "--disable in_app_browser" "--disable tool_suggest" "--disable goals" "--disable sleep_tool"; do
  check "Codex is started with $want" grep -qF -- " $want " "$TMP/codex-args.log"
done
absent "…and never with workspace-write" grep -q 'workspace-write' "$TMP/codex-args.log"
absent "…and with no picture unless one is named" grep -q -- '--image' "$TMP/codex-args.log"
reset; echo weekly0 > "$TMP/claude-mode"; echo ok > "$TMP/codex-brain-mode"
AI_RUN_NO_TOOLS=1 AI_RUN_NO_CREDIT=1 AI_RUN_PLAN_FALLBACK=1 AI_RUN_IMAGE="$TMP/pic.png" AI_RUN_CLAUDE_ARGS="--tools Read" run "$AI" --role brain -- "judge this picture" >/dev/null 2>&1
check "AI_RUN_IMAGE is attached to the no-tools Codex run, still read-only (a caller without AI_RUN_BARE)" eval 'grep -qF -- " --image=$TMP/pic.png " "$TMP/codex-args.log" && grep -q "^exec -s read-only " "$TMP/codex-args.log"'
reset; echo weekly0 > "$TMP/claude-mode"; echo slow > "$TMP/codex-brain-mode"; t0=$SECONDS
out="$(AI_RUN_MAX_SECS=2 notools 2>/dev/null)"; rc=$?
check "a no-tools Codex run past its cap is stopped: exit 124, CODEX_TIMEOUT (rc=$rc, $((SECONDS-t0)) s)" eval '[ "$rc" -eq 124 ] && [ $((SECONDS-t0)) -lt 30 ] && grep -q "CODEX_TIMEOUT" <<<"$out" && ! grep -q LATE-ANSWER <<<"$out"'
reset
out="$(AI_RUN_NO_TOOLS=true run "$AI" --role brain -- "x" 2>&1)"; rc=$?
check "a mistyped AI_RUN_NO_TOOLS runs nothing (rc=$rc)" eval '[ "$rc" -eq 64 ] && no_claude && [ "$(codex_calls)" -eq 0 ]'

echo "=== the judge run has a home of its own: her rules and keys never reach it ==="
reset; echo weekly0 > "$TMP/claude-mode"; echo ok > "$TMP/codex-brain-mode"; : > "$TMP/codex-refresh"
CODEX_API_KEY=fixture-not-a-key OPENAI_API_KEY=fixture-not-a-key notools >/dev/null 2>&1; rc=$?
seen="$TMP/codex-home-seen"; home="$(sed -n 's/^CODEX_HOME=//p' "$seen")"
check "the judge gets a codex home of its own, as HOME too (rc=$rc)" eval '[ "$rc" -eq 0 ] && [ -n "$home" ] && [ "$home" != "$CODEX_HOME" ] && grep -qxF "HOME=$home" "$seen"'
check "…holding the sign-in links and an empty work folder, none of her rules" eval '[ "$(grep "^has " "$seen" | cut -c5- | sort | tr "\n" " ")" = "auth.json auth.lock work " ]'
check "…its auth.json is a link to hers, so a sign-in refresh lands in her file" eval 'grep -qxF "auth-link=$CODEX_HOME/auth.json" "$seen" && grep -qx refreshed "$CODEX_HOME/auth.json"'
check "…the folder is removed afterwards and her files stay" eval '[ ! -e "$home" ] && [ -f "$CODEX_HOME/auth.json" ] && [ -f "$CODEX_HOME/AGENTS.md" ]'
check "…it works in that empty folder" grep -qF -- "-C $home/work" "$TMP/codex-args.log"
check "…with no API key left in its environment" eval 'grep -qx "CODEX_API_KEY=unset" "$seen" && grep -qx "OPENAI_API_KEY=unset" "$seen"'
reset; echo weekly0 > "$TMP/claude-mode"; echo "codex-cli 0.181.0" > "$TMP/codex-version"; echo ok > "$TMP/codex-brain-mode"
out="$(notools 2>&1)"; rc=$?
check "a codex version whose tool lock is unproven is never run (rc=$rc)" eval '[ "$rc" -ne 0 ] && [ "$(codex_calls)" -eq 0 ] && grep -q CODEX_TOOLS_NOT_PROVEN_OFF <<<"$out"'
reset; echo weekly0 > "$TMP/claude-mode"; echo ok > "$TMP/codex-brain-mode"
out="$(CODEX_HOME="$TMP/nowhere" notools 2>&1)"; rc=$?
check "no sign-in file to link: Codex is not run at all (rc=$rc)" eval '[ "$rc" -ne 0 ] && [ "$(codex_calls)" -eq 0 ] && grep -q CODEX_UNAVAILABLE <<<"$out"'
reset; echo ok > "$TMP/codex-brain-mode"
out="$(AI_RUN_NO_CLAUDE_SEAT=1 notools 2>/dev/null)"; rc=$?
check "told to leave Claude's seat alone, the judge run never calls Claude (rc=$rc)" eval '[ "$rc" -eq 0 ] && no_claude && grep -q CODEX-BRAIN-DONE <<<"$out"'

echo "=== words inside an answer are never a limit or a sign-in notice ==="
for m in mention-limit mention-login; do
  reset; echo "$m" > "$TMP/claude-mode"; echo ok > "$TMP/codex-brain-mode"
  out="$(notools 2>/dev/null)"; rc=$?
  check "$m: the answer is returned and Codex is not asked (rc=$rc)" eval '[ "$rc" -eq 0 ] && grep -q "no reason to fail it" <<<"$out" && [ "$(codex_calls)" -eq 0 ]'
done

echo "=== the send gates through the real ai-run: Codex never overturns Claude ==="
mkdir -p "$TMP/cards"; for c in growth copy-outreach legal-counsel-panel; do echo "# the $c card" > "$TMP/cards/$c.md"; done
echo '{"businesses":[{"key":"porch-and-party","label":"Porch"}]}' > "$TMP/map.json"
echo '{"channel":"email","business":"Porch","dest":"a customer","rules":"be kind","text":"We set up this porch in Lakeland. You have hit your weekly limit of free porches.","facts":"- true","expert":"an expert","expert_card":"growth","buyer":"a buyer"}' > "$TMP/post.json"
gates() { out="$(QG_AI_RUN="$AI" QG_CARDS_DIR="$TMP/cards" QG_MAP="$TMP/map.json" QG_BOSS_RUNTIME="$TMP/no-runtime" run node "$ROOT/pov-gates.mjs" send-gates --file "$TMP/post.json" --out "$TMP/rec.json" 2>&1)"; rc=$?; }
for m in holdwords holdthenlimit; do
  reset; echo "$m" > "$TMP/claude-mode"; echo pass > "$TMP/codex-brain-mode"; gates
  check "$m: Claude's hold stands and Codex is never asked (rc=$rc)" eval '[ "$rc" -eq 1 ] && [ "$(codex_calls)" -eq 0 ] && [ "$(claude_calls)" -eq 1 ]'
done
reset; echo weekly0 > "$TMP/claude-mode"; echo pass > "$TMP/codex-brain-mode"; gates
check "Claude printed no verdict: Codex reads all four (rc=$rc)" eval '[ "$rc" -eq 0 ] && [ "$(grep -c "^exec " "$TMP/codex-args.log")" -eq 4 ] && grep -q "read by codex" <<<"$out"'
reset; echo holdplain > "$TMP/claude-mode"; echo pass > "$TMP/codex-brain-mode"; gates
check "a plain-words hold that opens like the notice stands: Codex is never asked (rc=$rc)" eval '[ "$rc" -eq 75 ] && [ "$(codex_calls)" -eq 0 ] && grep -q "\"read\": *true" "$TMP/rec.json"'
reset; echo weekly0 > "$TMP/claude-mode"; echo limit > "$TMP/codex-brain-mode"; gates
check "every lane out: the record says nobody read it (rc=$rc)" eval '[ "$rc" -eq 75 ] && grep -q "\"read\": *false" "$TMP/rec.json" && ! grep -q "\"read\": *true" "$TMP/rec.json"'
reset; echo passjson > "$TMP/claude-mode"; echo limit > "$TMP/codex-brain-mode"; gates
check "a pass inside Claude's result object is read as Claude wrote it (rc=$rc)" eval '[ "$rc" -eq 0 ] && [ "$(codex_calls)" -eq 0 ] && grep -q -- "--output-format json" "$TMP/claude-args.log"'
for m in holdlogin holdlimit3 holdbusy hold529 holdupgrade hold401; do
  reset; echo "$m" > "$TMP/claude-mode"; echo pass > "$TMP/codex-brain-mode"; gates
  check "$m: a plain-words hold is never handed to Codex (rc=$rc)" eval '[ "$rc" -eq 75 ] && [ "$(codex_calls)" -eq 0 ] && grep -q "\"read\": *true" "$TMP/rec.json"'
done
for m in spend0 e529 failed0 weekly1 refused; do
  reset; echo "$m" > "$TMP/claude-mode"; echo pass > "$TMP/codex-brain-mode"; gates
  check "$m: no answer from Claude, so Codex reads (rc=$rc)" eval '[ "$rc" -eq 0 ] && [ "$(grep -c "^exec " "$TMP/codex-args.log")" -eq 4 ] && grep -q "read by codex" <<<"$out"'
  reset; echo "$m" > "$TMP/claude-mode"; echo limit > "$TMP/codex-brain-mode"; gates
  check "$m with every other lane out: held, and nobody read it (rc=$rc)" eval '[ "$rc" -eq 75 ] && grep -q "\"read\": *false" "$TMP/rec.json" && ! grep -q "\"read\": *true" "$TMP/rec.json"'
done

echo "=== every other job: the same notices move on, the same answers stand ==="
for m in spend0 e529; do
  reset; echo "$m" > "$TMP/claude-mode"; echo ok > "$TMP/codex-brain-mode"
  out="$(notools 2>/dev/null)"; rc=$?
  check "$m on exit 0 moves to the next lane (rc=$rc)" eval '[ "$rc" -eq 0 ] && grep -q CODEX-BRAIN-DONE <<<"$out" && [ "$(codex_calls)" -eq 1 ]'
done
for m in holdlogin holdlimit3 holdbusy hold529 holdupgrade hold401; do
  reset; echo "$m" > "$TMP/claude-mode"; echo ok > "$TMP/codex-brain-mode"
  out="$(notools 2>/dev/null)"; rc=$?
  check "$m: the answer is returned and Codex is not asked (rc=$rc)" eval '[ "$rc" -eq 0 ] && grep -qi "hold" <<<"$out" && [ "$(codex_calls)" -eq 0 ]'
done

echo "=== a lost stop never leaves ai-run waiting on its own watchdog ==="
# The stop function is taken from ai-run itself and given a watchdog that does not hear the first TERM.
eval "$(sed -n '/^stop_watch()/,/^}/p' "$AI")"
rm -f "$TMP/stopped" "$TMP/deaf-ready"
( deaf=0; trap 'deaf=$((deaf + 1)); [ "$deaf" -lt 2 ] || exit 0' TERM; : > "$TMP/deaf-ready"; for _ in $(seq 100); do sleep 0.1; done ) </dev/null >/dev/null 2>&1 & deaf_pid=$!
for _ in $(seq 50); do [ -e "$TMP/deaf-ready" ] && break; sleep 0.1; done
start=$SECONDS; stop_watch "$deaf_pid" && : > "$TMP/stopped"; took=$((SECONDS - start))
check "a watchdog that missed the first stop is told again (took ${took}s of its 10)" eval '[ -e "$TMP/stopped" ] && [ "$took" -lt 5 ]'
( trap '' TERM; : > "$TMP/stubborn-ready"; for _ in $(seq 150); do sleep 0.1; done ) </dev/null >/dev/null 2>&1 & stubborn=$!
for _ in $(seq 50); do [ -e "$TMP/stubborn-ready" ] && break; sleep 0.1; done
start=$SECONDS; stop_watch "$stubborn"; took=$((SECONDS - start))
check "a watchdog that never hears TERM is killed after about 5 s (took ${took}s)" eval '[ "$took" -ge 3 ] && [ "$took" -lt 12 ] && ! kill -0 "$stubborn" 2>/dev/null'
other="$(bash -c 'sleep 30 </dev/null >/dev/null 2>&1 & echo $!')"
stop_watch "$other"
check "a process that is not our own child is never signalled" kill -0 "$other"
kill "$other" 2>/dev/null
check "both watchdogs are stopped that way" eval '[ "$(grep -cE "stop_watch \"\\\$(w|watch)\"" "$AI")" -eq 2 ]'
echo
[ "$asserts" -gt 0 ] || { echo "NAMED STOP [ZERO_ASSERTIONS] nothing was checked."; exit 3; }
echo "$((asserts - failed))/$asserts passed"
[ "$failed" -eq 0 ] || exit 1
echo "ai-run runs her model plan (4 Dec 2026) from boss-os chains.json: --kind 1-5, worker = kind 2, brain = kind 1; every fall logged; an unreadable plan stops by name; --routine waits for a Codex reset within 24 h."

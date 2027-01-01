#!/bin/bash
# default-check writes a landing's live check from what the repo itself names. gh and curl are stubs; no network.
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
fails=0
check() { local d="$1"; shift; if "$@"; then printf 'ok  %s\n' "$d"; else printf 'FAIL %s\n' "$d"; fails=$((fails + 1)); fi; }

mkdir -p "$W/bin" "$W/app"
printf '#!/bin/bash\ncase "$*" in\n  *contents/*) [ -z "${GH_DOWN:-}${CONTENTS_DOWN:-}" ] || { echo "HTTP 502" >&2; exit 1; }; echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;\n  *homepage*) [ -z "${GH_DOWN:-}" ] || exit 1; echo "${HOME_URL:-}" ;;\nesac\n' > "$W/bin/gh"
printf '#!/bin/bash\n[ -z "${CURL_DOWN:-}" ] || exit 22\ncat "%s/page"\n' "$W" > "$W/bin/curl"
chmod +x "$W/bin/gh" "$W/bin/curl"
export PATH="$W/bin:$PATH" DEFAULT_CHECK_CHECKOUT="$W/app" DEFAULT_CHECK_LIVE="$W/live.json" DEFAULT_CHECK_SITES="$W/sites.json"
printf '{"live":["o/mapped","o/lost","o/resting","seq23/seq-bin"]}\n' > "$W/live.json"
printf '{"rows":[{"repo":"mapped","url":"https://old.example.com","status":"parked"},{"repo":"mapped","url":"https://os.example.com","status":"live"},{"repo":"resting","url":"https://r.example.com","status":"parked"}]}\n' > "$W/sites.json"
printf '<html><head><title>Acme App | Home</title></head></html>\n' > "$W/page"

g() { git -C "$W/app" -c user.email=t@example.com -c user.name=t "$@" >/dev/null 2>&1; }
g init
commit() { rm -f "$W/app/journeys.json" "$W/app/wrangler.toml" "$W/app/search-loop.config.json" "$W/app/robots.txt"; [ -z "${1:-}" ] || printf '%s\n' "$2" > "$W/app/$1"; g add -A; g commit --allow-empty -m c; git -C "$W/app" rev-parse HEAD; }
dc() { "$ROOT/default-check" o/app "$1" 2> "$W/err"; }
is() { [ "$1" = "$2" ] || { printf '  got: %s\n  want: %s\n' "$1" "$2"; return 1; }; }
TAB="$(printf '\t')"

sha="$(commit journeys.json '{"sites":{"main":"https://acme.example.com"}}')"
check "journeys.json's site is the page, and the check is a count of the title's words" \
  is "$(dc "$sha")" "1${TAB}https://acme.example.com loads and says \"Acme App\"${TAB}curl -fsSL https://acme.example.com | grep -cF 'Acme App'"

sha="$(commit journeys.json '{"sites":{"main":"http://localhost:8787"}}')"
check "a local or plain-http site is never a live page" is "$(DEFAULT_CHECK_URL='' HOME_URL='' dc "$sha")" "none${TAB}app names no live web page, so there is nothing to read"
check "the land route's smoke URL comes next" is "$(DEFAULT_CHECK_URL=https://smoke.example.com dc "$sha" | cut -f3)" "curl -fsSL https://smoke.example.com | grep -cF 'Acme App'"

sha="$(commit wrangler.toml 'routes = [{ pattern = "w.example.com", custom_domain = true }]')"
check "a wrangler custom domain comes next" is "$(HOME_URL=https://gh.example.com dc "$sha" | cut -f3)" "curl -fsSL https://w.example.com | grep -cF 'Acme App'"

sha="$(commit search-loop.config.json '{"base_url":"https://sl.example.com"}')"
check "a static site's search config names the page" is "$(HOME_URL=https://gh.example.com dc "$sha" | cut -f3)" "curl -fsSL https://sl.example.com | grep -cF 'Acme App'"
sha="$(commit robots.txt 'Sitemap: https://rb.example.com/sitemap.xml')"
check "else its robots.txt Sitemap line does" is "$(HOME_URL=https://gh.example.com dc "$sha" | cut -f3)" "curl -fsSL https://rb.example.com | grep -cF 'Acme App'"

sha="$(commit)"
check "the GitHub homepage is last" is "$(HOME_URL=https://gh.example.com dc "$sha" | cut -f3)" "curl -fsSL https://gh.example.com | grep -cF 'Acme App'"
check "no page named: none, exit 0" eval '[ "$(HOME_URL= dc "$sha" | cut -f1)" = none ]'

printf '{"ok":true,"service":"x"}\n' > "$W/page"
check "a health answer is checked for ok" is "$(HOME_URL=https://api.example.com dc "$sha" | cut -f3)" "curl -fsSL https://api.example.com | grep -cF '\"ok\":true'"
printf '<html><title>it'\''s $(x)</title></html>\n' > "$W/page"
check "a title with no safe words never reaches the command" is "$(HOME_URL=https://q.example.com dc "$sha" | cut -f3)" "curl -fsSL https://q.example.com | grep -c ."
check "a page that cannot be read still gets a load check, never none" is "$(CURL_DOWN=1 HOME_URL=https://d.example.com dc "$sha" | cut -f3)" "curl -fsSL https://d.example.com | grep -c ."

# a launched repo that names no address itself: the sites map knows it, or it is said out loud (1 Jan 2027: West Peek OS
# and joinwestpeek.com read as "no live web page", so their landings closed with nothing checked)
dr() { HOME_URL='' "$ROOT/default-check" "$1" "$sha" 2>/dev/null; }
check "the sites map's live address is used when the repo names none" is "$(dr o/mapped | cut -f3)" "curl -fsSL https://os.example.com | grep -c ."
check "a launched repo with no address anywhere is lost, never none" is "$(dr o/lost)" "lost${TAB}no address was found for lost, in its own files or on the sites map"
check "a parked site has nothing to read" is "$(dr o/resting | cut -f1)" none
check "a tool with no page has nothing to read" is "$(dr seq23/seq-bin | cut -f1)" none
# shellcheck disable=SC2034  # read inside the quoted eval below
out="$(DEFAULT_CHECK_SITES="$W/gone" dr o/mapped)"; rc=$?
check "an unread sites map: exit 75, nothing printed" eval '[ "$rc" = 75 ] && [ -z "$out" ]'
REALGIT="$(PATH="${PATH#*:}" command -v git)"
printf '#!/bin/bash\nfor a in "$@"; do [ "$a" = show ] && exec sleep 60; done\nexec "%s" "$@"\n' "$REALGIT" > "$W/bin/git"; chmod +x "$W/bin/git"
# shellcheck disable=SC2034  # read inside the quoted eval below
out="$(DEFAULT_CHECK_READ_SECS=2 dr o/mapped)"; rc=$?
rm -f "$W/bin/git"
check "a checkout that does not answer: exit 75, never none" eval '[ "$rc" = 75 ] && [ -z "$out" ]'

# a repo nobody can read is "owed", never "none": exit 75 and nothing on stdout
# shellcheck disable=SC2034  # read inside the quoted eval below
out="$(GH_DOWN=1 dc "$sha")"; rc=$?
check "GitHub down: exit 75, nothing printed" eval '[ "$rc" = 75 ] && [ -z "$out" ]'
# shellcheck disable=SC2034  # read inside the quoted eval below
out="$(CONTENTS_DOWN=1 HOME_URL=https://gh.example.com DEFAULT_CHECK_CHECKOUT="$W/none" dc "$sha")"; rc=$?
check "an unread repo file is never 'no such file', even when the homepage answers" eval '[ "$rc" = 75 ] && [ -z "$out" ]'
"$ROOT/default-check" o/app not-a-sha >/dev/null 2>&1; rc=$?
check "bad arguments: exit 2" [ "$rc" = 2 ]

# land's side: her bypass (no Outcome declared) puts the written check on the DUE line, due today
NOTE="$(sed -n '/^note_outcome_check() {/,/^}/p' "$ROOT/land")"
[ -n "$NOTE" ] || { echo "FAIL no note_outcome_check in land"; exit 1; }
eval "$NOTE"
# shellcheck disable=SC2034  # NOTED_BEFORE is read by the function taken from land
note_eng_check() { printf '%s\n' "$LAND_ENG_LINE" > "$W/line"; NOTED_BEFORE=""; }
writer() { printf '#!/bin/bash\n%s\n' "$1" > "$W/bin/writer"; chmod +x "$W/bin/writer"; }
note() { : > "$W/line"; REMOTE_URL=git@github.com:o/app.git NAME=app PR=7 MERGESHA=abc SMOKE="" LAND_TODAY=2027-01-01 LAND_TASK=j \
  LAND_DEFAULT_CHECK="$W/bin/writer" LAND_POST_CHECK="$W/none" note_outcome_check "2027-01-02	infer	UNDECLARED (owner bypass)	infer" >/dev/null; cat "$W/line"; }
writer 'printf "1\tthe page loads\tcurl -fsS https://x.example | grep -c hi\n"'
check "land: no Outcome declared gets the written check, due today" \
  is "$(note)" "OUTCOME-CHECK DUE o/app#7 abc — task:j by:2027-01-01 expect:>=1 — outcome: the page loads (default check) — check: curl -fsS https://x.example | grep -c hi"
writer 'printf "none\tapp names no live web page\n"'
check "land: no live page is said as none, never a made-up check" \
  is "$(note)" "OUTCOME-CHECK DUE o/app#7 abc — task:j by:2027-01-01 expect:none — outcome: none — app names no live web page — check: none"
writer 'printf "lost\tno address was found for app\n"'
check "land: a launched repo with no address stays owed for the nightly run, never none" \
  is "$(note)" "OUTCOME-CHECK DUE o/app#7 abc — task:j by:2027-01-02 expect:infer — outcome: UNDECLARED (owner bypass) — check: infer"
writer 'exit 75'
check "land: a repo that could not be read leaves the line owed as infer" \
  is "$(note)" "OUTCOME-CHECK DUE o/app#7 abc — task:j by:2027-01-02 expect:infer — outcome: UNDECLARED (owner bypass) — check: infer"

[ "$fails" = 0 ] || { echo "$fails failed"; exit 1; }
echo "default-check: all passed"

#!/bin/bash
# default-check writes a landing's live check from what the repo itself names. gh and curl are stubs; no network.
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
fails=0
check() { local d="$1"; shift; if "$@"; then printf 'ok  %s\n' "$d"; else printf 'FAIL %s\n' "$d"; fails=$((fails + 1)); fi; }

mkdir -p "$W/bin" "$W/app"
printf '#!/bin/bash\ncase "$*" in\n  *contents/*) [ -z "${GH_DOWN:-}" ] || { echo "HTTP 502" >&2; exit 1; }; echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;\n  *homepage*) [ -z "${GH_DOWN:-}" ] || exit 1; echo "${HOME_URL:-}" ;;\nesac\n' > "$W/bin/gh"
printf '#!/bin/bash\n[ -z "${CURL_DOWN:-}" ] || exit 22\ncat "%s/page"\n' "$W" > "$W/bin/curl"
chmod +x "$W/bin/gh" "$W/bin/curl"
export PATH="$W/bin:$PATH" DEFAULT_CHECK_CHECKOUT="$W/app"
printf '<html><head><title>Acme App | Home</title></head></html>\n' > "$W/page"

g() { git -C "$W/app" -c user.email=t@example.com -c user.name=t "$@" >/dev/null 2>&1; }
g init
commit() { rm -f "$W/app/journeys.json" "$W/app/wrangler.toml"; [ -z "${1:-}" ] || printf '%s\n' "$2" > "$W/app/$1"; g add -A; g commit --allow-empty -m c; git -C "$W/app" rev-parse HEAD; }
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

sha="$(commit)"
check "the GitHub homepage is last" is "$(HOME_URL=https://gh.example.com dc "$sha" | cut -f3)" "curl -fsSL https://gh.example.com | grep -cF 'Acme App'"
check "no page named: none, exit 0" eval '[ "$(HOME_URL= dc "$sha" | cut -f1)" = none ]'

printf '{"ok":true,"service":"x"}\n' > "$W/page"
check "a health answer is checked for ok" is "$(HOME_URL=https://api.example.com dc "$sha" | cut -f3)" "curl -fsSL https://api.example.com | grep -cF '\"ok\":true'"
printf '<html><title>it'\''s $(x)</title></html>\n' > "$W/page"
check "a title with no safe words never reaches the command" is "$(HOME_URL=https://q.example.com dc "$sha" | cut -f3)" "curl -fsSL https://q.example.com | grep -c ."
check "a page that cannot be read still gets a load check, never none" is "$(CURL_DOWN=1 HOME_URL=https://d.example.com dc "$sha" | cut -f3)" "curl -fsSL https://d.example.com | grep -c ."

# a repo nobody can read is "owed", never "none": exit 75 and nothing on stdout
out="$(GH_DOWN=1 dc "$sha")"; rc=$?
check "GitHub down: exit 75, nothing printed" eval '[ "$rc" = 75 ] && [ -z "$out" ]'
"$ROOT/default-check" o/app not-a-sha >/dev/null 2>&1; rc=$?
check "bad arguments: exit 2" [ "$rc" = 2 ]

[ "$fails" = 0 ] || { echo "$fails failed"; exit 1; }
echo "default-check: all passed"

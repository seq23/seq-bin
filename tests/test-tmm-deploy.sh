#!/usr/bin/env bash
# tmm-deploy: every refusal deploys nothing, and a good run deploys once and reads the checkout. No network: npx and
# curl are stand-ins, git is a real throwaway repo.
set -uo pipefail
T="$(cd "$(dirname "$0")/.." && pwd)/tmm-deploy"
W=$(mktemp -d "${TMPDIR:-/tmp}/tmm-deploy.XXXXXX"); trap 'rm -rf "$W"' EXIT
fail=0; ok() { echo "  ok: $1"; }; bad() { echo "  FAIL: $1"; fail=1; }
mkdir -p "$W/bin" "$W/cf"; export PATH="$W/bin:$PATH" TMM_CF_HOME="$W/cf" TMM_HEALTH_WAIT=0 CALLS="$W/calls" WHO="$W/who" HEALTH_BODY="$W/health"
cat > "$W/bin/npx" <<'S'
#!/bin/sh
echo "$* HOME=$HOME TOKEN=${CLOUDFLARE_API_TOKEN:-none}" >> "$CALLS"
case "$*" in *whoami*) [ -s "$WHO" ] || exit 1; cat "$WHO" ;; esac
S
printf '#!/bin/sh\ncat "$HEALTH_BODY"\n' > "$W/bin/curl"; chmod +x "$W/bin/npx" "$W/bin/curl"
g() { git -c user.name=t -c user.email=t@example.com -c init.defaultBranch=main "$@"; }
g init -q --bare "$W/origin.git"; g clone -q "$W/origin.git" "$W/repo" 2>/dev/null; cd "$W/repo" || exit 1
echo a > a; g add a; g commit -qm a; g push -q origin HEAD:main; git fetch -q
export CLOUDFLARE_API_TOKEN=someone-elses
run() { : > "$CALLS"; out=$("$T" "$@" 2>&1); rc=$?; deploys=$(grep -c 'wrangler@4 deploy' "$CALLS"); }
want() { [ "$rc" = "$2" ] && [ "$deploys" = "$3" ] && case "$out" in *"$4"*) true ;; *) false ;; esac && ok "$1" || bad "$1 (rc=$rc deploys=$deploys: $out)"; }

run;                                               want "no login saved: stops, nothing deployed" 7 0 NO_LOGIN
echo acct-hers > "$W/cf/account"; echo '{"ok":true}' > "$HEALTH_BODY"
run;                                               want "not signed in: stops" 9 0 NOT_SIGNED_IN
echo "| Someone Else | acct-other |" > "$WHO"; run; want "signed in to another account: stops" 9 0 NOT_HER_ACCOUNT
echo "| Hers | acct-hers |" > "$WHO"; run --check;  want "--check says ok and deploys nothing" 0 0 "login ok"
run;                                               want "clean main: deploys once, checkout read" 0 1 "checkout-health ok"
grep -q "deploy HOME=$W/cf TOKEN=none" "$CALLS" && ok "uses her saved login, never a token from the shell" || bad "wrong login used: $(cat "$CALLS")"
echo b >> a; run;                                  want "unsaved change: stops" 6 0 DIRTY
g commit -qam b; run;                              want "a commit not on main: stops" 6 0 NOT_MAIN
g push -q origin HEAD:main; echo '{"ok":false}' > "$HEALTH_BODY"
run;                                               want "checkout not ok after the deploy: says so, fails" 8 1 CHECKOUT_HEALTH_FAILED
exit $fail

#!/bin/bash
# trap-scan.sh: read-only scan of origin/main (and bounded history) of every repo under a root folder.
# One line per hit: "<trap> <repo> <path>:<line> - <why it was flagged>". A secret's VALUE is never printed.
# Traps are in methods/ship-ready/security-traps.md:
#   T1 source maps on in a build config      T2 live-key shapes or secret names with a public prefix in tracked code
#   T2b live-key shapes added in git history (bounded) and gone from main: a deleted key is still public
#   T3 tracked .env with non-public names    T4 paid endpoint (AI, email, payments) with no rate limit / auth / cap in its file
#   T5 admin route with no auth check in its file
# T4 and T5 are file-level heuristics: they say "look here", never "broken".
# A hit is cleared only by a line in the allowlist (repo, path, reason), never by editing the regex.
# Exit 0 clean, 1 hits, 3 read nothing or less than the floor, or the allowlist is unreadable (Rule 0: never a pass).
# Usage: trap-scan.sh [--root DIR] [--allowlist FILE] [--min-repos N] [--no-fetch] [--history-commits N] [--repo NAME] [--detail]
# Default output is COUNTS per kind only: this repo is public, so a CI summary naming a repo, path or line would be a map for attackers.
# --detail prints each hit (repo, path, line) and is refused when CI=true or GITHUB_ACTIONS=true (exit 3).
set -u
here=$(cd "$(dirname "$0")" && pwd)
root="$HOME/GitHub"; allow="$here/allowlist.tsv"; minrepos=20; dofetch=1; histn=2000; only=""; detail=0
while [ $# -gt 0 ]; do
  case "$1" in
    --root) root="${2:-}"; shift 2 ;;
    --allowlist) allow="${2:-}"; shift 2 ;;
    --min-repos) minrepos="${2:-}"; shift 2 ;;
    --no-fetch) dofetch=0; shift ;;
    --history-commits) histn="${2:-}"; shift 2 ;;
    --repo) only="${2:-}"; shift 2 ;;
    --detail) detail=1; shift ;;
    *) echo "NAMED STOP [BAD_ARG] trap-scan: unknown argument $1"; exit 3 ;;
  esac
done
if [ "$detail" -eq 1 ] && { [ "${CI:-}" = "true" ] || [ "${GITHUB_ACTIONS:-}" = "true" ]; }; then echo "NAMED STOP [DETAIL_REFUSED_IN_CI] trap-scan: --detail names repos and paths and this repo is public, so it never runs in CI"; exit 3; fi
[ -d "$root" ] || { echo "NAMED STOP [NO_ROOT] trap-scan: $root is not a folder"; exit 3; }

# ---- allowlist: repo <TAB> path-or-glob <TAB> reason. A line without all three is a stop, never skipped.
a_repo=(); a_path=(); a_used=()
if [ ! -f "$allow" ]; then echo "NAMED STOP [ALLOWLIST_MISSING] trap-scan: $allow not found, so a cleared hit cannot be told from a hit"; exit 3; fi
n=0
while IFS= read -r line || [ -n "$line" ]; do
  n=$((n+1))
  case "$line" in ''|'#'*) continue ;; esac
  IFS=$'\t' read -r ar ap arsn <<<"$line"
  if [ -z "${ar:-}" ] || [ -z "${ap:-}" ] || [ -z "${arsn:-}" ]; then
    echo "NAMED STOP [ALLOWLIST_BAD] trap-scan: $allow line $n needs repo, path and a reason, split by tabs"; exit 3
  fi
  a_repo+=("$ar"); a_path+=("$ap"); a_used+=(0)
done <"$allow"

hits=0; cleared=0; read_n=0; kinds=""
# hit TRAP REPO PATH LINE REASON: print unless the allowlist clears it
hit() {
  local i
  for ((i=0; i<${#a_repo[@]}; i++)); do
    # shellcheck disable=SC2053
    if [ "${a_repo[$i]}" = "$2" ] && [[ "$3" == ${a_path[$i]} ]]; then a_used[$i]=1; cleared=$((cleared+1)); return 0; fi
  done
  hits=$((hits+1)); kinds="$kinds $1"
  if [ "$detail" -eq 1 ]; then echo "$1 $2 $3:$4 - $5"; fi
}

SECRET_RE='(sk_live_[A-Za-z0-9]{10,}|rk_live_[A-Za-z0-9]{10,}|sk-ant-[A-Za-z0-9_-]{20,}|sk-proj-[A-Za-z0-9_-]{20,}|AIza[0-9A-Za-z_-]{30,}|-----BEGIN (RSA |EC |OPENSSH )?PRIVATE KEY-----|whsec_[A-Za-z0-9]{20,}|ghp_[A-Za-z0-9]{30,}|(^|[^A-Za-z0-9])re_[A-Za-z0-9]{6,12}_[A-Za-z]{0,8}[0-9][A-Za-z0-9]{14,})'
# History skips AIza: browser keys for Maps or Firebase are public by design; T2 still reports one in code today.
HIST_RE='(sk_live_[A-Za-z0-9]{10,}|rk_live_[A-Za-z0-9]{10,}|sk-ant-[A-Za-z0-9_-]{20,}|sk-proj-[A-Za-z0-9_-]{20,}|-----BEGIN (RSA |EC |OPENSSH )?PRIVATE KEY-----|whsec_[A-Za-z0-9]{20,}|ghp_[A-Za-z0-9]{30,}|(^|[^A-Za-z0-9])re_[A-Za-z0-9]{6,12}_[A-Za-z]{0,8}[0-9][A-Za-z0-9]{14,})'
# lines that name a key only as a test fixture, a planted trap or a pattern
# The last part is a lock file's checksum line and nothing else on it: base64 can spell a key's first letters by chance
# (25 Dec 2026: a Cloudflare package's sha512 read as a Google key in two repos).
NOISE='planted|fixture|example\.invalid|[Pp]attern *= */|match\(/|new RegExp|:[[:space:]]*"integrity": "sha(256|384|512)-[A-Za-z0-9+/]{43,86}={0,2}",?$'
# the NAME of the shape a line matched, never its value
shape() {
  case "$1" in
    *sk_live_*) echo "sk_live_ (Stripe live secret key)" ;;
    *rk_live_*) echo "rk_live_ (Stripe live restricted key)" ;;
    *sk-ant-*) echo "sk-ant- (Anthropic key)" ;;
    *sk-proj-*) echo "sk-proj- (OpenAI key)" ;;
    *AIza*) echo "AIza (Google API key)" ;;
    *whsec_*) echo "whsec_ (Stripe webhook secret)" ;;
    *ghp_*) echo "ghp_ (GitHub token)" ;;
    *PRIVATE\ KEY*) echo "private key block" ;;
    *re_*) echo "re_ (Resend key)" ;;
    *) echo "key shape" ;;
  esac
}
EXC=(':!*node_modules*' ':!*.md' ':!*test*' ':!*fixture*' ':!*package-lock.json' ':!*.lock' ':!*dist/*' ':!*.min.js')

PAID_RE='api\.anthropic\.com|api\.openai\.com|generativelanguage\.googleapis\.com|api\.resend\.com|api\.stripe\.com|api\.elevenlabs\.io|api\.groq\.com|@anthropic-ai/sdk|from .openai.|new Stripe\(|new Resend\(|resend\.emails\.send|env\.AI\.run|\.ai\.run\('
# something that checks WHO is calling or HOW OFTEN, in the same file
GUARD_RE='rate.?limit|ratelimit|turnstile|daily.?(cap|limit|ceil)|quota|spend.?cap|budget|requireAuth|require_auth|requireAdmin|isAdmin|verifyAdmin|checkAdmin|checkAuth|isAuthed|authorize|auth\.getUser|getUser\(|verifySession|verifyToken|verifyJwt|jwtVerify|stripe-signature|constructEvent|timingSafeEqual|headers(\.get\(|\[|\.)[[:space:]]*.?(authorization|x-[a-z-]*(token|admin|key|secret|passcode))|request\.headers\.get\(.cookie|session|passcode|cron.?secret|INTERNAL_|only_from_|x-internal'
AUTH_RE='auth|session|passcode|password|token|bearer|jwt|cookie|isAdmin|requireAdmin|[^0-9]401[^0-9]|[^0-9]403[^0-9]|unauthori|forbidden|basic |hmac|timingSafeEqual|signature'
ROUTE_RE='(^|/)(functions|api|pages/api|app/api|src/pages/api|src/worker|worker|workers|netlify/functions|supabase/functions|routes|server)/|(^|/)route\.(js|ts)$|(^|/)_worker\.js$'
NOTROUTE_RE='(^|/)(test|tests|spec|e2e|scripts|docs|node_modules|fixtures?|__tests__)/|\.d\.ts$|\.test\.|\.spec\.|-test\.|_test\.'
# T4 only looks at files that ARE a request handler, not helpers a handler imports (the caller's guard cannot be seen from here)
NOTHELPER_RE='(^|/)(_shared|shared|services|service|lib|libs|utils|util|helpers|clients)/'
HANDLER_RE='onRequest[A-Za-z]*|export (async )?function (GET|POST|PUT|PATCH|DELETE)|export const (GET|POST|PUT|PATCH|DELETE)|export default|addEventListener\((.|")fetch|Deno\.serve|[^A-Za-z]serve\(|(^|[^A-Za-z])(app|router|api)\.(get|post|put|patch|delete|all|use)\(|new Hono|module\.exports|exports\.handler'

# resolve_rel DIR SPEC: the repo path a relative import points at (DIR/SPEC with . and .. folded)
resolve_rel() {
  local parts=() stk=() x
  IFS=/ read -ra parts <<<"$1/$2"
  for x in "${parts[@]}"; do
    case "$x" in
      ''|.) ;;
      ..) [ "${#stk[@]}" -gt 0 ] && unset 'stk[${#stk[@]}-1]' ;;
      *) stk+=("$x") ;;
    esac
  done
  local IFS=/
  echo "${stk[*]}"
}

for d in "$root"/*/; do
  [ -d "$d/.git" ] || [ -f "$d/.git" ] || continue
  r=$(basename "$d")
  [ -z "$only" ] || [ "$only" = "$r" ] || continue
  [ "$dofetch" -eq 1 ] && git -C "$d" fetch -q origin 2>/dev/null
  ref=""
  for c in origin/main origin/master HEAD; do git -C "$d" rev-parse -q --verify "$c" >/dev/null 2>&1 && { ref=$c; break; }; done
  [ -n "$ref" ] || continue
  read_n=$((read_n+1))
  # g REGEX PATHSPEC...: git grep on the ref; prints "path:line:content", noise lines dropped
  g() { git -C "$d" grep -nIE "$1" "$ref" -- "${@:2}" ':!*node_modules*' ':!*.md' ':!*test*' ':!*fixture*' 2>/dev/null | sed "s#^$ref:##" | grep -vE "$NOISE" | head -5; }

  # T1 source maps
  out=$({ g 'productionBrowserSourceMaps:[[:space:]]*true' '*.js' '*.mjs' '*.ts'; g '^[[:space:]]*sourcemap:[[:space:]]*true' 'vite.config.*' 'astro.config.*' 'svelte.config.*'; })
  while IFS= read -r l; do
    [ -n "$l" ] || continue
    p=${l%%:*}; rest=${l#*:}; hit T1 "$r" "$p" "${rest%%:*}" "production source maps are switched on, so anyone can read the original code in devtools"
  done <<<"$out"

  # T2 key shapes, then secret names behind a public prefix
  out=$(g "$SECRET_RE" .)
  while IFS= read -r l; do
    [ -n "$l" ] || continue
    p=${l%%:*}; rest=${l#*:}; body=${rest#*:}
    hit T2 "$r" "$p" "${rest%%:*}" "tracked file holds a $(shape "$body"); rotate it if it is real"
  done <<<"$out"
  out=$(g '(NEXT_PUBLIC|PUBLIC|VITE)_[A-Z_]*(SECRET|PRIVATE|SERVICE_ROLE|API_KEY)([^A-Za-z0-9]|$)' .)
  while IFS= read -r l; do
    [ -n "$l" ] || continue
    p=${l%%:*}; rest=${l#*:}
    hit T2 "$r" "$p" "${rest%%:*}" "a secret-looking name behind a public prefix (shipped to every browser)"
  done <<<"$out"

  # T2b: key shapes added in history (newest N commits) that are no longer on main
  seen=" "
  for s in $(git -C "$d" log "$ref" -n "$histn" -G"$HIST_RE" --format=%h -- . "${EXC[@]}" 2>/dev/null | head -40); do
    cur=""
    while IFS= read -r l; do
      case "$l" in
        "+++ b/"*) cur=${l#+++ b/} ;;
        *) case "$l" in *planted*|*fixture*|*example.invalid*) continue ;; esac
           [ -n "$cur" ] || continue
           sh=$(shape "$l"); k="$cur|$sh"
           case "$seen" in *" $k "*) continue ;; esac
           seen="$seen$k "
           if git -C "$d" grep -qIE "$HIST_RE" "$ref" -- "$cur" 2>/dev/null; then continue; fi
           hit T2b "$r" "$cur" "$s" "commit $s added a $sh; it is gone from main but still public in history, so rotate it" ;;
      esac
    done < <(git -C "$d" show --format= -U0 "$s" -- . "${EXC[@]}" 2>/dev/null | grep -E "^\+\+\+ b/|^\+[^+].*$HIST_RE")
  done

  # T3 tracked .env files holding non-public names (names only)
  for e in $(git -C "$d" ls-tree -r --name-only "$ref" 2>/dev/null | grep -E '(^|/)\.env(\.[a-z]+)?$' | grep -vE '\.(example|sample|template)$' | head -2); do
    priv=$(git -C "$d" show "$ref:$e" 2>/dev/null | grep -E '^[A-Z_]+=' | grep -vE '^(NEXT_PUBLIC|PUBLIC|VITE)_[A-Z_]*(URL|PROJECT_ID|PUBLISHABLE_KEY|ANON_KEY)=' | cut -d= -f1 | tr '\n' ' ')
    [ -n "$priv" ] && hit T3 "$r" "$e" 1 "tracked .env holds non-public names: $priv"
  done

  # T4: a route file that calls a paid API and shows no caller check, rate limit or cap anywhere in the file
  for f in $(git -C "$d" grep -lIE "$PAID_RE" "$ref" -- '*.js' '*.mjs' '*.ts' '*.tsx' 2>/dev/null | sed "s#^$ref:##"); do
    echo "$f" | grep -qE "$ROUTE_RE" || continue
    echo "$f" | grep -qE "$NOTROUTE_RE" && continue
    echo "$f" | grep -qE "$NOTHELPER_RE" && continue
    body=$(git -C "$d" show "$ref:$f" 2>/dev/null) || continue
    echo "$body" | grep -qE "$HANDLER_RE" || continue
    echo "$body" | grep -qiE "$GUARD_RE" && continue
    ln=$(echo "$body" | grep -nE "$PAID_RE" | head -1 | cut -d: -f1)
    hit T4 "$r" "$f" "${ln:-1}" "route calls a paid API (AI, email or payments) and the file shows no auth, rate limit or daily cap"
  done

  # T5: an admin route (named admin, or serving a /admin path) whose file shows no auth check at all
  # A middleware file with an auth check in the route's folder or any folder above it is the wall (Cloudflare Pages
  # _middleware.js, Astro/Next middleware.ts); the middleware file itself is the wall, never a route to flag.
  alltree=$(git -C "$d" ls-tree -r --name-only "$ref" 2>/dev/null)
  walls=""
  for w in $(echo "$alltree" | grep -E '(^|/)_?middleware\.(js|mjs|ts)$'); do
    wbody=$(git -C "$d" show "$ref:$w" 2>/dev/null)
    # a middleware that only hands over to a local guard module counts when that module checks something
    for spec in $(echo "$wbody" | grep -oE "from ['\"]\.[^'\"]*['\"]" | sed -E "s/from ['\"]//; s/['\"]$//"); do
      wbody="$wbody
$(git -C "$d" show "$ref:$(resolve_rel "$(dirname "$w")" "$spec")" 2>/dev/null)"
    done
    echo "$wbody" | grep -qiE "$AUTH_RE" && walls="$walls $w"
  done
  for f in $(echo "$alltree" | grep -E '\.(js|mjs|ts|tsx)$' | grep -E "$ROUTE_RE" | grep -vE "$NOTROUTE_RE"); do
    echo "$f" | grep -qE '(^|/)_?middleware\.(js|mjs|ts)$' && continue
    echo "$f" | grep -qE "$NOTHELPER_RE|(^|/)_lib/" && continue
    walled=0; fd=$(dirname "$f")
    for w in $walls; do
      wd=$(dirname "$w")
      [ "$wd" = "." ] && walled=1
      case "$fd/" in "$wd"/*) walled=1 ;; esac
    done
    [ "$walled" -eq 1 ] && continue
    isadmin=0
    echo "$f" | grep -qi 'admin' && isadmin=1
    body=$(git -C "$d" show "$ref:$f" 2>/dev/null) || continue
    [ "$isadmin" -eq 1 ] || echo "$body" | grep -qE "(get|post|put|delete|all|route|use)\(['\"\`]/(api/)?admin[/'\"\`]" || continue
    echo "$body" | grep -qiE "$AUTH_RE" && continue
    ln=$(echo "$body" | grep -niE 'admin' | head -1 | cut -d: -f1)
    hit T5 "$r" "$f" "${ln:-1}" "admin route and the file shows no auth, session, passcode or token check"
  done
done

unused=0
if [ -z "$only" ]; then
  for ((i=0; i<${#a_repo[@]}; i++)); do
    [ "${a_used[$i]}" -eq 1 ] || { [ "$detail" -eq 1 ] && echo "note: allowlist entry ${a_repo[$i]} ${a_path[$i]} matched nothing this run (remove it if the file is gone)"; unused=$((unused+1)); }
  done
fi
echo "trap-scan: $read_n repos read (floor $minrepos), $hits hits, $cleared cleared by the allowlist, $unused unused allowlist entries"
for k in $(printf '%s\n' $kinds | sort -u); do echo "  kind $k: $(printf '%s\n' $kinds | grep -cx "$k") hit(s)"; done
if [ "$read_n" -eq 0 ]; then echo "NAMED STOP [READ_NOTHING] trap-scan: no repo was read, so this is not a clean result"; exit 3; fi
if [ -z "$only" ] && [ "$read_n" -lt "$minrepos" ]; then echo "NAMED STOP [BELOW_FLOOR] trap-scan: read $read_n repos, the floor is $minrepos; a scan that saw too little is not clean"; exit 3; fi
[ "$hits" -gt 0 ] && exit 1
exit 0

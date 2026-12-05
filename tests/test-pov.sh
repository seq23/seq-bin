#!/bin/bash
# pov prints the expert's card (expert-pov skill, her ask 4 Dec 2026) and --check refuses a card missing any of the
# five parts. Runs on fixture cards in a temp folder (CI has no ~/.claude), and, when present, on the real cards.
# Proves: a kind and an alias print the right card; an unknown kind is exit 2; no cards is NAMED STOP exit 69, never
# an empty exit 0; --check passes a whole card and names each missing part (9 checks, 2 references, no Hers line,
# no Red flags, an empty Decides alone) with exit 1.
set -u
POV="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/pov"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fail=0; n=0; ok(){ n=$((n+1)); echo "  ok   $1"; }; bad(){ echo "  FAIL $1"; fail=1; }

card() { # $1 file, then flags: nine | tworefs | nohers | noflags | emptyalone
  local f="$1"; shift; local o=" $* "
  { echo "# Pricing"; echo; echo "## Expert and market bar"; echo "Pricing lead with a founder's lens. Bar: rivals."; echo
    echo "## Study first"; echo "1. Rival pricing pages."; echo "2. Our numbers."
    [[ "$o" == *" tworefs "* ]] || echo "3. Store tiers."; echo
    echo "## Top 10 checks"; local m=10; [[ "$o" == *" nine "* ]] && m=9
    for i in $(seq 1 $m); do echo "$i. Check $i."; done; echo
    [[ "$o" == *" noflags "* ]] || { echo "## Red flags (never ships)"; echo "- A \$397/month plan pre-revenue."; echo; }
    echo "## Decides alone vs hers"; echo "### Decides alone"; [[ "$o" == *" emptyalone "* ]] || echo "Tier names."
    [[ "$o" == *" nohers "* ]] || { echo "### Hers (ask first)"; echo "Live prices."; }; echo
    echo "## Real misses"; echo "- 4 Dec 2026: a plan."; } > "$f"
}

mkdir "$T/good"; card "$T/good/pricing.md"; card "$T/good/legal-ip.md"; sed -i.b 's/^# Pricing/# Legal/' "$T/good/legal-ip.md"; rm "$T/good/"*.b
out="$(POV_DIR="$T/good" "$POV" pricing)"; rc=$?
[ $rc -eq 0 ] && grep -q '^# Pricing' <<<"$out" && grep -q '^10\. Check 10' <<<"$out" && ok "a kind prints its whole card" || bad "pov pricing (rc $rc)"
out="$(POV_DIR="$T/good" "$POV" LEGAL)"; [ $? -eq 0 ] && grep -q '^# Legal' <<<"$out" && ok "an alias (LEGAL) prints legal-ip" || bad "alias legal"
POV_DIR="$T/good" "$POV" nonsense >/dev/null 2>"$T/e"; rc=$?
[ $rc -eq 2 ] && grep -q 'Kinds: legal-ip pricing' "$T/e" && ok "an unknown kind is exit 2 and lists the kinds" || bad "unknown kind rc $rc"
echo SECRET > "$T/secret.md"; out="$(POV_DIR="$T/good" "$POV" ../secret 2>/dev/null)"; rc=$?
[ $rc -eq 2 ] && [ -z "$out" ] && ok "a kind with a path (../secret) is refused, exit 2, nothing printed" || bad "traversal rc $rc: $out"
out="$(POV_DIR="$T/good" "$POV" ../good/pricing 2>/dev/null)"; rc=$?
[ $rc -eq 2 ] && [ -z "$out" ] && ok "../good/pricing is refused too" || bad "traversal2 rc $rc"
POV_DIR="$T/good" "$POV" >/dev/null 2>&1; [ $? -eq 2 ] && ok "no argument is usage, exit 2" || bad "no-arg"
out="$(POV_DIR="$T/good" "$POV" --list)"; [ "$(wc -l <<<"$out")" -eq 2 ] && grep -q '^pricing  *Pricing lead' <<<"$out" && ok "--list gives one line per kind with its expert" || bad "--list: $out"
mkdir "$T/none"; out="$(POV_DIR="$T/none" "$POV" pricing 2>&1)"; rc=$?
[ $rc -eq 69 ] && grep -q 'NAMED STOP \[NO_CARDS\]' <<<"$out" && ok "no cards is NAMED STOP exit 69" || bad "no cards rc $rc"
out="$(POV_DIR="$T/none" "$POV" --check 2>&1)"; [ $? -eq 69 ] && ok "--check on no cards is exit 69, never a pass" || bad "--check empty: $out"
out="$(POV_DIR="$T/good" "$POV" --check)"; [ $? -eq 0 ] && grep -q '^PASS 2 cards' <<<"$out" && ok "--check passes whole cards" || bad "--check good: $out"

for flaw in nine tworefs nohers noflags emptyalone; do
  mkdir "$T/$flaw"; cp "$T/good/legal-ip.md" "$T/$flaw/"; card "$T/$flaw/pricing.md" "$flaw"
  out="$(POV_DIR="$T/$flaw" "$POV" --check)"; rc=$?
  case $flaw in nine) want='Top 10 checks needs exactly 10 (has 9)';; tworefs) want='Study first needs 3 references (has 2)';;
    nohers) want='no Hers (ask first)';; noflags) want='no Red flags';; emptyalone) want='no Decides alone';; esac
  [ $rc -eq 1 ] && grep -qF "FAIL pricing: $want" <<<"$out" && ! grep -q 'FAIL legal-ip' <<<"$out" && grep -q '^1 of 2 cards incomplete' <<<"$out" \
    && ok "--check names a card with $flaw: $want" || bad "--check $flaw (rc $rc): $out"
done

if [ -d "$HOME/.claude/skills/expert-pov/cards" ] && [ -z "${CI:-}" ]; then
  out="$("$POV" --check)"; [ $? -eq 0 ] && ok "the real cards: $out" || bad "real cards: $out"
fi
echo "test-pov: $n passed$([ $fail -eq 0 ] || echo ', FAILURES above')"; exit $fail

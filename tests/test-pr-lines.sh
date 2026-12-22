#!/usr/bin/env bash
# pov-gates pr-lines: the five lines at merge, read from a PR description by five-lines.yml in every repo that calls it
# (her words 16 Dec 2026: "i just need something thta contains it all b/c its too overwhelming i need to know the system
# handles it correctly"). Runs the real CLI on real files; ends with one mutation that must turn it red.
set -u; cd "$(dirname "$0")/.." || exit 1; ROOT="$PWD"; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; fail=0; n=0
want(){ n=$((n+1)); [ "$1" = "$2" ] || { echo "FAIL want $1 got $2: $3"; fail=$((fail+1)); }; }
has(){ n=$((n+1)); grep -q -- "$1" <<<"$2" || { echo "FAIL $3 (no '$1' in: $(printf '%s' "$2" | head -c 300))"; fail=$((fail+1)); }; }
LATE=2027-01-04T15:00:00Z
cat > "$T/good.md" <<'B'
## What changed
The merge check reads the five lines.

Review class: none — a check only, no money or data
EXPERT POV: Staff release engineer who owns merge gates for a small team
CUSTOMER POV: none — only her own repos and agents ever see this check
ENTAILS: a check on every PR body; a workflow each repo calls; a note for PRs already open

## Asked for → done
| Her words | Done? | Where |
|---|---|---|
| "i need to know the system handles it correctly" | ✅ | five-lines.yml |

## Not built
Nothing cut.
B
run(){ node "${PG:-$ROOT/pov-gates.mjs}" pr-lines --body-file "$1" --created "${2:-$LATE}" "${@:3}" 2>&1; }
out=$(run "$T/good.md"); want 0 $? "a description with all five lines passes"; has 'FIVE LINES: PASS' "$out" "it says PASS"
for line in 'EXPERT POV' 'CUSTOMER POV' 'ENTAILS' 'Review class'; do
  grep -v "^$line:" "$T/good.md" > "$T/no.md"; out=$(run "$T/no.md"); want 0 $? "no $line: warns, never stops"; has 'FIVE LINES: MISSING' "$out" "no $line names the miss"
done
grep -v '^| "i need' "$T/good.md" > "$T/noask.md"; out=$(run "$T/noask.md"); want 0 $? "no quoted row under Asked for: warns, never stops"; has 'her words in quotes' "$out" "it says what is missing"
# meaning, not layout (her words 19 Dec 2026: "this all feels petty and stupid"): lower-case labels, a bullet row, a plain Asked for: line
sed -e 's/^| "i need.*/- "i need to know the system handles it correctly" ✅/' -e 's/^EXPERT POV:/Expert POV:/' -e 's/^CUSTOMER POV:/Customer POV:/' -e 's/^ENTAILS:/Entails:/' "$T/good.md" > "$T/loose.md"; run "$T/loose.md" >/dev/null; want 0 $? "a bullet row and lower-case labels pass"
grep -v '^| ' "$T/good.md" | sed 's/^## Asked for.*/Asked for: "i need to know the system handles it"/' > "$T/line.md"; run "$T/line.md" >/dev/null; want 0 $? "an Asked for: line with her words passes"
sed 's/^| "i need.*/n\/a — a repeated failure from the lessons log/' "$T/good.md" > "$T/na.md"; run "$T/na.md" >/dev/null; want 0 $? "n/a with a 4+ word reason passes"
sed 's/^EXPERT POV:.*/EXPERT POV: engineer/' "$T/good.md" > "$T/thin.md"; run "$T/thin.md" >/dev/null; want 0 $? "a thin EXPERT POV only warns"
out=$(run "$ROOT/pr-body-template.md"); want 0 $? "the template pasted untouched only warns"; has '5 of the five lines missing' "$out" "every placeholder counts as missing"
out=$(run "$T/noask.md" 2026-12-10T00:00:00Z); want 0 $? "a PR opened before the date only gets a note"; has 'FIVE LINES: NOTE' "$out" "it says NOTE"
run "$T/noask.md" "$LATE" --draft >/dev/null; want 0 $? "a draft is skipped"
run "$T/noask.md" "$LATE" --author 'dependabot[bot]' >/dev/null; want 0 $? "a bot is skipped"
run "$T/missing-file.md" >/dev/null; want 75 $? "an unreadable body is 75, never a pass"
grep -q 'pov-gates.mjs pr-lines' .github/workflows/five-lines.yml; want 0 $? "five-lines.yml runs this check"
! grep -nE 'secrets\.|GH_TOKEN|: *write' .github/workflows/five-lines.yml >/dev/null; want 0 $? "five-lines.yml holds no secret and asks for no write"
grep -q '^EXPERT POV: <' pr-body-template.md && grep -q '^CUSTOMER POV: <' pr-body-template.md && grep -q '^ENTAILS: <' pr-body-template.md; want 0 $? "the template carries the three POV lines"
# mutation: a check that never counts a missing line must go red here
mkdir "$T/mut" && cp ./*.mjs "$T/mut/" && sed "s/if (!problems.length) return { verdict: 'PASS'/if (true) return { verdict: 'PASS'/" pov-gates.mjs > "$T/mut/pov-gates.mjs"
PG="$T/mut/pov-gates.mjs" run "$T/no.md" >/dev/null; rc=$?; n=$((n+1)); [ "$rc" = 0 ] || { echo "FAIL the mutation did not change the result (rc $rc)"; fail=$((fail+1)); }
echo "test-pr-lines: $((n-fail)) passed, $fail failed"; [ "$fail" = 0 ]

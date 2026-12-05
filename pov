#!/bin/bash
# pov <kind> — prints the expert's card for a kind of work, so a brief can paste its EXPERT POV, Study first, Top 10
# checks and Red flags (the expert-pov skill, ~/.claude/skills/expert-pov; her ask 4 Dec 2026: "we need to make sure we
# have a system for instilling POVs when u do work to make sure it is good the first time").
#   pov <kind>     print the card (aliases: ui, seo, aso, copy, outreach, stripe, legal, release, sre, privacy, ...)
#   pov --list     the kinds, one per line, with each card's expert line
#   pov --check    every card has the five parts (3 references, 10 checks, red flags, decides-alone and hers);
#                  exit 1 naming each card that does not
# Exit: 0 printed or all cards pass · 1 a card failed --check · 2 unknown kind or usage · 69 NAMED STOP [NO_CARDS].
#   POV_DIR   the cards folder (default ~/.claude/skills/expert-pov/cards)
set -uo pipefail
DIR="${POV_DIR:-$HOME/.claude/skills/expert-pov/cards}"

kinds() { find "$DIR" -maxdepth 1 -name '*.md' -exec basename {} .md \; 2>/dev/null | sort; }
[ -n "$(kinds)" ] || { echo "NAMED STOP [NO_CARDS] no cards in $DIR (the expert-pov skill is missing); nothing printed" >&2; exit 69; }

alias_of() {
  case "$1" in
    ui|ux|design|product|screen|app-ui) echo product-ui ;;
    seo|aeo|geo|web|page|pages|website) echo web-seo ;;
    aso|store|listing|screenshots|app-store) echo store-aso ;;
    copy|outreach|email|cold-email|post) echo copy-outreach ;;
    price|prices|offer|offers|money) echo pricing ;;
    legal|ip|disclaimer|disclaimers|trademark) echo legal-ip ;;
    stripe|payments|payment|billing|checkout) echo payments-stripe ;;
    release|mobile|ios|android|submission) echo mobile-release ;;
    engineering|api|worker|workers|server) echo backend ;;
    sre|job|jobs|cron|schedule|pipeline) echo sre-jobs ;;
    privacy|data|pii) echo data-privacy ;;
    ai|prompt|prompts|agent|agents|rules) echo ai-prompts ;;
    video|image|images|thumbnail|youtube) echo video-image ;;
    marketing|social) echo growth ;;
    *) echo "$1" ;;
  esac
}

check_card() { # $1 file -> prints the parts missing, nothing when whole
  awk '
    /^## /{sec=$0}
    /^## Expert and market bar$/{e=1} /^## Study first$/{s=1} /^## Top 10 checks$/{t=1}
    /^## Red flags \(never ships\)$/{r=1} /^### Decides alone$/{da=1} /^### Hers \(ask first\)$/{h=1}
    sec=="## Study first" && /^[0-9]+\. [^ ]/{sn++}
    sec=="## Top 10 checks" && /^[0-9]+\. [^ ]/{tn++}
    sec=="## Red flags (never ships)" && /^- [^ ]/{rn++}
    sec=="## Decides alone vs hers" && /^[^#[:space:]]/{if(last=="### Decides alone")dt=1; if(last=="### Hers (ask first)")ht=1}
    /^### /{last=$0}
    END{
      if(!e)print "no Expert and market bar"; if(!s||sn<3)print "Study first needs 3 references (has " sn+0 ")"
      if(!t||tn!=10)print "Top 10 checks needs exactly 10 (has " tn+0 ")"; if(!r||rn<1)print "no Red flags"
      if(!da||!dt)print "no Decides alone"; if(!h||!ht)print "no Hers (ask first)"
    }' "$1"
}

case "${1:-}" in
  --list)
    for k in $(kinds); do printf '%-16s %s\n' "$k" "$(awk '/^## Expert and market bar$/{getline; print; exit}' "$DIR/$k.md" | cut -d. -f1)"; done ;;
  --check)
    bad=0 n=0
    for k in $(kinds); do
      n=$((n + 1)); miss="$(check_card "$DIR/$k.md")"
      [ -z "$miss" ] || { bad=$((bad + 1)); echo "FAIL $k: $(tr '\n' ';' <<<"$miss" | sed 's/;$//; s/;/; /g')"; }
    done
    [ "$bad" -eq 0 ] && echo "PASS $n cards, each with all five parts" || { echo "$bad of $n cards incomplete"; exit 1; } ;;
  ''|-h|--help)
    echo "usage: pov <kind> | pov --list | pov --check   (kinds: $(kinds | tr '\n' ' '))" >&2; exit 2 ;;
  *)
    k="$(alias_of "$(tr '[:upper:]' '[:lower:]' <<<"$1")")"
    # Only a listed kind: a name with a path in it ("../Brains/x") never reads outside the cards folder.
    kinds | grep -qxF -- "$k" || { echo "pov: no card for '$1'. Kinds: $(kinds | tr '\n' ' ')" >&2; exit 2; }
    [ -f "$DIR/$k.md" ] || { echo "pov: no card for '$1'. Kinds: $(kinds | tr '\n' ' ')" >&2; exit 2; }
    cat "$DIR/$k.md" ;;
esac

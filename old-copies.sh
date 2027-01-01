#!/bin/bash
# Old Pages branch copies redirect to the live site (launchd com.seq.old-copies, daily 04:00 Central).
# Her ask 29 Dec 2026, after a visitor signed up on a merged branch's copy that could not save it.
# The work is old-copies/sweep.mjs; this wrapper injects the Cloudflare keys and the Open Loops token
# from the Boss OS vault at run time and puts a failed run on Open Loops (a clean one closes the row).
#
#   ~/bin/old-copies.sh                        # the nightly run
#   OLD_COPIES_DRY_RUN=1 ~/bin/old-copies.sh   # read only: publishes and posts nothing
#
# Log: ~/Library/Logs/old-copies.log (launchd).
set -u
BIN="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
echo "=== old-copies $(date '+%Y-%m-%d %H:%M %Z') ==="
REPO="${BOSS_OS_REPO:-$HOME/.boss-os/runtime}"
[ -f "$REPO/scripts/vault/vault.mjs" ] || REPO="$HOME/GitHub/boss-os"
if [ ! -f "$REPO/scripts/vault/vault.mjs" ]; then
  echo "NAMED STOP [NO_VAULT_RUNNER] the Boss OS vault runner was not found in ~/.boss-os/runtime or ~/GitHub/boss-os; nothing was read or published." >&2
  exit 3
fi
vaulted() { (cd "$REPO" && npm run -s vault:run -- "$@"); }

if [ "${OLD_COPIES_DRY_RUN:-}" = 1 ]; then
  vaulted node "$BIN/old-copies/sweep.mjs"
  exit $?
fi
# Fetch wrangler once so a first publish never spends its time limit installing it.
npx --yes wrangler@4 --version >/dev/null || echo "old-copies: wrangler did not start; the publishes below say why." >&2
said="$(mktemp -t old-copies.XXXXXX)" || said=/dev/null
[ "$said" = /dev/null ] || trap 'rm -f "$said"' EXIT
vaulted node "$BIN/old-copies/sweep.mjs" --apply --minutes="${OLD_COPIES_MINUTES:-100}" | tee "$said"
rc=${PIPESTATUS[0]}
# Then the frozen copies nothing can redirect are deleted (her words 29 Dec 2026: "delete them"; old-copies/clear.mjs).
vaulted node "$BIN/old-copies/clear.mjs" --apply --minutes="${OLD_COPIES_CLEAR_MINUTES:-40}" | tee -a "$said"
cleared=${PIPESTATUS[0]}
[ "$rc" -ne 0 ] || rc=$cleared
# What the night owed (Boss OS reads it beside the OUTPUT line): a run that did not say is unknown, never 0.
needed="$(sed -n 's/^NEEDED \([0-9][0-9]*\) .*/\1/p' "$said" | tail -1)"
echo "OWED ${needed:-unknown} old copies needing a redirect"
held="$(sed -n 's/^HELD \([0-9][0-9]*\) .*/\1/p' "$said" | tail -1)"
why="no closed branch had a copy left to redirect"
[ "${held:-0}" = 0 ] || why="the $held old copies left are held: publishing over them would push out older deployments Cloudflare still keeps"
[ "$needed" = 0 ] && echo "NOTHING OWED because $why"
ROW='"repo":"seq23/seq-bin","owner":"claude","business":"personal","stop":"OLD_COPIES_INCOMPLETE"'
if [ "$rc" -eq 0 ]; then
  vaulted node "$BIN/open-loops.mjs" "{$ROW,\"cleared\":true}" || echo "NAMED STOP [OPEN_LOOPS_POST_FAILED] the run was clean; an earlier row may still be open." >&2
else
  echo "NAMED STOP [OLD_COPIES_INCOMPLETE] exit $rc; the lines above name what could not be read or published." >&2
  # A run that read everything else but not these finished its work: the row says which, not "did not finish".
  names="$(sed -n -e 's/^unread \([A-Za-z0-9._-]*\):.*/\1/p' -e 's/^unknown \([A-Za-z0-9._-]*\) .*/\1/p' "$said" | sort -u | paste -sd, - | sed 's/,/, /g')"
  title="Old site copies: last night's redirect run did not finish"
  [ -z "$names" ] || title="Old site copies: last night's run could not read $names"
  vaulted node "$BIN/open-loops.mjs" "{$ROW,\"title\":\"$title\",\"finish_line\":\"A run of ~/bin/old-copies.sh ends with exit 0\",\"next_step\":\"Read ~/Library/Logs/old-copies.log for the unknown and failed lines, fix them, run it again\"}" ||
    echo "NAMED STOP [OPEN_LOOPS_POST_FAILED] the failed run is only in this log." >&2
fi
exit "$rc"

# methods/: the shared methods library

One place for skills that more than one system uses (her ask, 16 Dec 2026: "i likle the idea of a shared methods
repo but cgant we use the bin repo?"). West Peek OS and Boss OS each keep their own skills folder and copy in only
the methods they list. Nothing flows back out of either OS, so a West Peek skill never reaches Boss OS and a Boss
skill never reaches West Peek OS.

## What lives here

- `methods/<name>/SKILL.md`, plus more `.md` files in that folder: plain method text. How to do a kind of work,
  never who it is for.
- `allowed-hosts.txt`, `allowed-paths.txt`: the allow lists `methods-check` reads.

This repo is public. `methods-check` (CI on every PR) allows only plain method text and fails everything else:
a real name (a person, client, LP, fund or company, or one of her businesses or agents, checked against a list kept
off this repo and its CI: `~/.boss-os/methods-names.txt` on the Mac, built by `./methods-names`; CI runs every
other rule with `--no-names` and says so, and `methods-import` runs the names rule before it copies), a link to a host that is not public docs, a home path outside the listed prefixes, an email, a phone number, a money amount, a
key, or any file that is not `.md`. Facts, names, clients, data and voice go in each OS's own add-on instead.

## How a method gets here

Edit `methods/<name>/` here, by PR. Since 18 Dec 2026 the Mac's copies in `~/.claude/skills/<name>` are built FROM
the library (through Boss OS's copy, which adds Boss OS's add-on), never the other way: `skills-mac --update` writes
them, the nightly post-land-check runs it, and `skills-mac --check` names any hand edit. Private Mac-only facts go in
`~/.claude/skills-private/<name>.md`, which skills-mac puts at the end of SKILL.md. The hand-made Mac copies from
before are kept in `~/.claude/skills-archive/2026-12-18/`.

A brand-new method can still start on the Mac as a skill of its own: `methods-import <skill>` copies it in, keeping
only what passes the check (it copies and never moves). Then list it in each OS's `skills/methods.json`.

## How each OS takes it

Each OS repo has `skills/methods.json`, listing the methods it uses and the seq-bin commit it copied them from,
and `skills/addons/`, holding its own facts and voice. Its `scripts/skills/methods-sync.mjs --update` copies the
listed methods into that repo's `.claude/skills/`, each followed by its add-on, and `--check` (in that repo's CI)
fails if a copy drifts from the library or holds a method nobody listed.

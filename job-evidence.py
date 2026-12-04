#!/usr/bin/env python3
"""Compact, local evidence for three model jobs. Source material stays with each caller."""

from collections import Counter, defaultdict
from html.parser import HTMLParser
import json
from pathlib import Path
import re
import sys


class OfferPage(HTMLParser):
    BLOCKS = {"article", "section", "div", "p", "h1", "h2", "h3", "h4", "li", "dt", "dd", "br", "tr"}
    OMIT = {"script", "style", "svg", "template", "noscript", "nav", "footer"}
    VOID = {"area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "param", "source", "track", "wbr"}

    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.elements = []
        self.output = []

    def visible(self):
        return any(tag == "main" for tag, _ in self.elements) and not any(hide for _, hide in self.elements)

    def handle_starttag(self, tag, attrs):
        attributes = dict(attrs)
        hidden = tag in self.OMIT or "hidden" in attributes or attributes.get("aria-hidden") == "true"
        if tag not in self.VOID:
            self.elements.append((tag, hidden))
        if self.visible() and tag in self.BLOCKS:
            self.output.append("\n")

    def handle_endtag(self, tag):
        if self.visible() and tag in self.BLOCKS:
            self.output.append("\n")
        for index in reversed(range(len(self.elements))):
            if self.elements[index][0] == tag:
                del self.elements[index:]
                break

    def handle_data(self, data):
        if self.visible():
            self.output.append(re.sub(r"\s+", " ", data))


def listings(paths):
    rentals, services = paths
    digest = []
    for source, path in (("rentals", rentals), ("services", services)):
        page = OfferPage()
        page.feed(Path(path).read_text())
        lines = [" ".join(row.split()) for row in "".join(page.output).splitlines() if row.strip()]
        plain = "\n".join(lines)
        if len(plain) < 200 or not re.search(r"\$\s*\d", plain):
            raise ValueError("the live page needs a browser read")
        digest.append(f"{source.upper()} (https://porchandparty901.com/{source}/)\n{plain}")
    return "\n\n".join(digest)


def tail_issues(data):
    rows = json.loads(data)
    if not isinstance(rows, list) or len(rows) >= 1000:
        raise ValueError("issue index is incomplete")
    entries = {}
    for issue in rows:
        number, title = issue["number"], issue["title"]
        if not isinstance(number, int) or number < 1 or not isinstance(title, str):
            raise ValueError("issue row is unreadable")
        title = re.sub(r"[\w.%+-]+@[\w.-]+\.[A-Za-z]{2,}", "[email]", " ".join(title.split()))
        entries[number] = title
    return "\n".join(f"#{number} {title}" for number, title in entries.items()) or "(no open issues found)"


def probe(path):
    rows = []
    for line in Path(path).read_text().splitlines():
        if not line.strip():
            continue
        state, repo, workflow, signature, detail = line.split("\t", 4)
        if not re.fullmatch(r"[A-Z_]+", state) or not repo or not workflow or not detail:
            raise ValueError("probe row is unreadable")
        rows.append(((repo, workflow), (state, signature, detail)))
    if not rows:
        raise ValueError("probe had no rows")
    return rows


def probe_comparison(before, after):
    old, new = probe(before), probe(after)
    new_lanes = defaultdict(list)
    for key, row in new:
        new_lanes[key].append(row)
    old_lanes = Counter(key for key, _ in old)
    counts = Counter(row[0] for _, row in old)
    lines = ["Previous probe totals: " + ", ".join(f"{state}={n}" for state, n in sorted(counts.items()))]
    for (repo, workflow), previous in old:
        key = (repo, workflow)
        candidates = new_lanes[key]
        current = candidates[0] if len(candidates) == old_lanes[key] == 1 else None
        if previous[0] in {"GREEN", "NOCI", "QUIET"} and current and current[0] in {"GREEN", "NOCI", "QUIET"}:
            continue
        digest = f"{repo} / {workflow}: {previous[0]} — {previous[2]}"
        if current and (a := re.search(r"run #\d+", previous[2])) and (b := re.search(r"run #\d+", current[2])):
            digest += f" → {current[0]} — {b[0]}"
            if a[0] == b[0]:
                digest += " (same run)"
        lines.append(digest)
    return "\n".join(lines)


def round_results(path):
    markers = []
    with Path(path).open(errors="replace") as source:
        for line in source:
            if re.match(r"^(?:CI-SWEEP-|SWEEP_ROUND_|NAMED STOP \[)", line):
                markers.append(line.rstrip())
    return "\n".join(dict.fromkeys(markers)) or "(no round markers; check the saved log)"


if __name__ == "__main__":
    try:
        command, *args = sys.argv[1:]
        if command == "listings" and len(args) == 2:
            result = listings(args)
        elif command == "tail-issues" and not args:
            result = tail_issues(sys.stdin.read())
        elif command == "probe-comparison" and len(args) == 2:
            result = probe_comparison(*args)
        elif command == "round-results" and len(args) == 1:
            result = round_results(args[0])
        else:
            raise ValueError("unrecognized evidence input")
        print(result)
    except (OSError, TypeError, ValueError, KeyError):
        raise SystemExit("NAMED STOP [JOB_EVIDENCE_UNREAD] the compact evidence could not be built")

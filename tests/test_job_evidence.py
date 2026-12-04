import json
from pathlib import Path
import runpy
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest


evidence = runpy.run_path(str(Path(__file__).resolve().parents[1] / "job-evidence.py"))


class JobEvidenceTest(unittest.TestCase):
    def setUp(self):
        self.temp = TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)

    def file(self, name, contents):
        path = self.root / name
        path.write_text(contents)
        return path

    def test_listings_keep_conditions_prices_and_hidden_metadata_out(self):
        raw = (
            "<nav>Navigation only</nav><main><h2>Rental bundle</h2>"
            "<p>Bookable for $<span>50</span> on weekends only.</p>"
            "<p>Reserve in advance. Delivery depends on location.</p>"
            "<p>One extra set can be requested on the same form. Storage is included.</p>"
            "<p>Price covers your selected date and one delivery trip.</p>"
            "<span hidden>Old price $10</span><script>scriptData()</script></main>"
        )
        page = self.file("offer.html", raw)
        compact = evidence["listings"]([page, page])
        self.assertIn("$50 on weekends only", compact)
        self.assertIn("Delivery depends on location.", compact)
        self.assertNotIn("Old price", compact)
        self.assertNotIn("scriptData", compact)
        self.assertNotIn("Navigation only", compact)
        self.assertLess(len(compact), len(raw) * 2 + 100)
        incomplete = self.file("price-missing.html", "<main>No rates yet</main>")
        with self.assertRaises(ValueError):
            evidence["listings"]([page, incomplete])
        no_price = self.file("no-price.html", "<main>" + "<p>Call us for a quote on this rental bundle.</p>" * 10 + "</main>")
        with self.assertRaises(ValueError):
            evidence["listings"]([page, no_price])

    def test_tail_index_preserves_references_without_bulk_issue_bodies(self):
        rows = [{"number": 11, "title": "Queue skipped", "body": "Large body " * 1000},
                {"number": 27, "title": "Approval stalled"}]
        compact = evidence["tail_issues"](json.dumps(rows))
        self.assertEqual(compact, "#11 Queue skipped\n#27 Approval stalled")
        self.assertEqual(evidence["tail_issues"]("[]"), "(no open issues found)")
        with self.assertRaises(ValueError):
            evidence["tail_issues"](json.dumps(rows * 500))

    def test_sweep_summary_keeps_failed_pending_and_duplicate_observations(self):
        old = self.file("old.tsv",
                        "RED\to/repo\tcheck\tfirst\trun #5 concluded failure\n"
                        "PENDING\to/repo\tother\tqueued\trun #6 is queued\n"
                        "SILENT\to/repo\tschedule\tquiet\ttoo old\n"
                        "RED\to/other\tcheck\tduplicate-a\trun #7 first failure\n"
                        "RED\to/other\tcheck\tduplicate-b\trun #8 second failure\n"
                        "GREEN\to/green\tcheck\tok\trun #1\n")
        new = self.file("new.tsv",
                        "RED\to/repo\tcheck\tfirst\trun #5 concluded failure\n"
                        "GREEN\to/green\tcheck\tok\trun #2\n")
        compact = evidence["probe_comparison"](old, new)
        for signal in ("(same run)", "run #6 is queued", "too old", "#7 first failure", "#8 second failure"):
            self.assertIn(signal, compact)
        self.assertNotIn("o/green / check", compact)
        malformed = self.file("bad.tsv", "truncated")
        with self.assertRaises(ValueError):
            evidence["probe_comparison"](old, malformed)

    def test_round_keeps_actions_and_named_stops_and_distinguishes_no_verdict(self):
        log = self.file("round.log", "raw trace\n    CI-SWEEP-COMPLETE: fixed\n"
                        "    CI-SWEEP-WORKED: older/repo\nCI-SWEEP-WORKED: o/repo\n"
                        "NAMED STOP [RUNNER_UNAVAILABLE]\nCI-SWEEP-WORKED: o/repo\n")
        self.assertEqual(evidence["round_results"](log),
                         "CI-SWEEP-WORKED: o/repo\nNAMED STOP [RUNNER_UNAVAILABLE]")
        self.assertIn("no round markers", evidence["round_results"](self.file("empty", "")))

    def test_unreadable_evidence_exits_nonzero_with_nothing_on_stdout_so_callers_fall_back(self):
        # ci-sweep.sh, pnp-listings.sh and scooter-watch.sh fall back to the full source only when the
        # helper exits non-zero; a half-built digest on stdout with exit 0 would be read as the evidence.
        script = str(Path(__file__).resolve().parents[1] / "job-evidence.py")
        good = self.file("good.tsv", "RED\to/repo\tcheck\tfirst\trun #5 concluded failure\n")
        cases = (
            (["listings", str(self.file("a.html", "<main>No rates yet</main>")), str(good)], ""),
            (["tail-issues"], "not json"),
            (["probe-comparison", str(good), str(self.file("bad.tsv", "truncated"))], ""),
            (["round-results", str(self.root / "missing.log")], ""),
            (["unknown-command"], ""),
        )
        for argv, stdin in cases:
            run = subprocess.run([sys.executable, "-B", script, *argv], input=stdin, capture_output=True, text=True)
            self.assertNotEqual(run.returncode, 0, argv)
            self.assertEqual(run.stdout, "", argv)
            self.assertIn("JOB_EVIDENCE_UNREAD", run.stderr, argv)

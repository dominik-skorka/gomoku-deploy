#!/usr/bin/env python3
"""Tests test_report.py on a small release of its own: each rule of the result
(docs/adr/0008-test-report.md), and that the numbers are those of the files.

    scripts/test_test_report.py
"""

import json
import os
import re
import subprocess
import sys
import tempfile
import unittest
import xml.etree.ElementTree as ET
import zipfile
from pathlib import Path
from typing import Any

sys.dont_write_bytecode = True
import test_report  # noqa: E402

SCRIPT = Path(test_report.__file__).resolve()
ISSUE = "https://github.com/dominik-skorka/gomoku-web/issues/71"
SCAN = "ok: an image: 30 packages, 2 known vulnerabilities, 0 to repair\n"
FILES = "https://github.com/dominik-skorka/gomoku-deploy/releases/download/v0.8.0/test-report-0.8.0"
LINK = f"Test report: [{{}}]({FILES}.md), [PDF]({FILES}.pdf)."


def junit(passed: int, failed: int = 0, skipped: int = 0) -> str:
    cases = "<testcase name='a'/>" * passed + "<testcase name='b'><failure/></testcase>" * failed
    return (
        f"<testsuites><testsuite>{cases}{'<testcase name="c"><skipped/></testcase>' * skipped}</testsuite></testsuites>"
    )


class Release(unittest.TestCase):
    """A release with which nothing is wrong; each test changes one thing."""

    def setUp(self) -> None:
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        components = {"gomoku-rs": {"version": "0.3.0"}, "gomoku-web": {"version": "0.6.0"}}
        self.write("config/release.json", {"version": "0.8.0", "components": components})
        self.write("config/changelog.json", {"versions": [{"version": "0.8.0", "changes": {"en": ["News | more."]}}]})
        self.statement: dict[str, Any] = {
            "version": "0.8.0",
            "manual": [{"change": "News | more.", "result": "passed", "who": "Dominik", "date": "2027-01-10"}],
            "known_problems": [],
            "irrelevant": [],
            "not_tested": ["Safari"],
        }
        self.write(
            str(test_report.EXCEPTIONS), '[[IgnoredVulns]]\nid = "GO-1"\neffectiveUntil = 9999-01-31\nreason = "r"\n'
        )
        self.changelog(test_report.ACCEPTED)
        self.component("gomoku-rs", {"rust.xml": junit(5, skipped=1)})
        browsers = {"browser.xml": junit(4, skipped=2), "desktop-webkit.xml": junit(7), "iphone.xml": junit(6)}
        self.component("gomoku-web", {"unit.xml": junit(3), **browsers})
        for name in test_report.WEBSITE:
            self.write(
                f"results/website/{name}.log",
                "noise\nok    it starts\nok    a game: won after 9 moves (2.8 s)\nok    2 deployments\n",
            )
        for name in test_report.scans(components):
            self.write(f"results/scans/{name}.log", SCAN)
        for repository in ("gomoku-rs", "gomoku-web", "gomoku-deploy"):
            self.write(f"results/issues/{repository}.json", [])

    def write(self, path: str, content: object) -> None:
        (self.root / path).parent.mkdir(parents=True, exist_ok=True)
        (self.root / path).write_text(content if isinstance(content, str) else json.dumps(content), encoding="utf-8")

    def changelog(self, result: str) -> None:
        self.write(
            "CHANGELOG.md",
            f"# Changelog\n\n## 0.8.0 - 2027-01-10\n\nNews.\n\n{LINK.format(result)}\n\n## 0.7.0 - 2026-12-31\n\nOld.\n",
        )

    def component(self, name: str, files: dict[str, str]) -> None:
        path = self.root / f"results/components/{name}.zip"
        path.parent.mkdir(parents=True, exist_ok=True)
        with zipfile.ZipFile(path, "w") as archive:
            for file, content in files.items():
                archive.writestr(file, content)

    def make(self, status: int, *says: str, options: tuple[str, ...] = ("--issues", "--preview")) -> str:
        """Runs the script, checks its exit status and what it says; returns the report."""
        self.write("config/test-report.json", self.statement)
        command = [sys.executable, str(SCRIPT), "--results", "results", "--output", "report"]
        command += ["--commit", "c" * 40, "--run", "https://example.com/run", *options]
        done = subprocess.run(command, cwd=self.root, capture_output=True, text=True, check=False)
        output = done.stdout + done.stderr
        self.assertEqual(done.returncode, status, output)
        for text in says:
            self.assertIn(text, output)
        report = self.root / "report/test-report-0.8.0.md"
        return report.read_text(encoding="utf-8") if report.exists() else ""

    def rejected(self, *says: str) -> None:
        self.assertIn("**Result: rejected.**", self.make(1, *says))

    def broken(self, *says: str) -> None:
        self.assertEqual(self.make(2, *says), "")

    # Accepted.

    def test_accepted(self) -> None:
        report = self.make(0, "the test report says: accepted")
        self.assertIn("**Result: accepted.**", report)
        self.assertIn("| News \\| more. | passed | Dominik, 2027-01-10 |", report)
        self.assertIn("Accepted exceptions until 9999-01-31: GO-1.", report)
        self.assertIn("> Preview.", report)
        self.assertIn("Chromium and WebKit |", report)
        self.assertIn("WebKit as on a computer | 7 | 0 | 0 |", report)
        self.assertIn("WebKit as on an iPhone | 6 | 0 | 0 |", report)

    def test_numbers_are_those_of_the_files(self) -> None:
        report = self.make(0)
        rows = [tuple(map(int, row)) for row in re.findall(r"^\|.*\| (\d+) \| (\d+) \| (\d+) \|", report, re.MULTILINE)]
        counted = []
        with zipfile.ZipFile(self.root / "report/test-results-0.8.0.zip") as archive:
            for name in archive.namelist():
                cases = list(ET.fromstring(archive.read(name)).iter("testcase"))
                failed, skipped = (
                    sum(case.find(kind) is not None for case in cases) for kind in ("failure", "skipped")
                )
                counted.append((len(cases) - failed - skipped, failed, skipped))
        self.assertEqual(rows, counted)
        self.assertEqual(rows[:5], [(5, 0, 1), (3, 0, 0), (4, 0, 2), (7, 0, 0), (6, 0, 0)])
        self.assertEqual(rows[5:], [(2, 0, 0)] * len(test_report.WEBSITE))

    def test_same_files_after_a_rerun(self) -> None:
        self.make(0)
        before = [
            (self.root / "report" / name).read_bytes() for name in ("test-report-0.8.0.md", "test-results-0.8.0.zip")
        ]
        self.make(0)
        self.assertEqual(
            before,
            [(self.root / "report" / name).read_bytes() for name in ("test-report-0.8.0.md", "test-results-0.8.0.zip")],
        )

    def test_time_of_a_check(self) -> None:
        self.make(0)
        with zipfile.ZipFile(self.root / "report/test-results-0.8.0.zip") as archive:
            case = list(ET.fromstring(archive.read("website/play.xml")).iter("testcase"))[1]
        self.assertEqual((case.get("name"), case.get("time")), ("a game: won after 9 moves", "2.8"))

    def test_no_accepted_exceptions(self) -> None:
        self.write(str(test_report.EXCEPTIONS), "# nothing\n")
        self.assertNotIn("Accepted exceptions", self.make(0))

    def test_manual_test_not_needed(self) -> None:
        self.statement["manual"] = [{"change": "News | more.", "result": "not needed", "reason": "Only for hosts"}]
        self.assertIn("| not needed | Only for hosts |", self.make(0))

    # Accepted with known problems.

    def test_known_problem(self) -> None:
        self.statement["known_problems"] = [{"issue": ISSUE, "effect": "e", "plan": "0.9.0", "p1": False}]
        self.write("results/issues/gomoku-web.json", [{"html_url": ISSUE, "title": "t"}])
        self.changelog(test_report.KNOWN)
        report = self.make(0, "accepted with known problems")
        self.assertIn(f"| [gomoku-web#71]({ISSUE}) | e | 0.9.0 |", report)

    def test_manual_test_missing(self) -> None:
        self.statement["manual"] = [{"change": "News | more.", "result": "not tested", "reason": "No phone"}]
        self.changelog(test_report.KNOWN)
        self.assertIn("- Not tested by hand: News | more.", self.make(0, "accepted with known problems"))

    # Rejected.

    def test_failed_test_of_a_component(self) -> None:
        self.component("gomoku-rs", {"rust.xml": junit(5, failed=1)})
        self.rejected("Rust server and engines: 1 failed")

    def test_failed_check_of_the_website(self) -> None:
        for line in ("FAILED: api-rust has no container", "FAIL  a game: Error: no move (3.0 s)"):
            with self.subTest(line):
                self.write("results/website/play.log", f"ok    it starts\n{line}\n")
                self.rejected("Website: games on every level in the browser, settings, limits: 1 failed")

    def test_results_missing(self) -> None:
        (self.root / "results/components/gomoku-rs.zip").unlink()
        self.component("gomoku-web", {"unit.xml": junit(3)})
        (self.root / "results/website/deploy.log").unlink()
        self.write("results/website/source.log", "nothing\n")
        self.rejected(
            "The results of gomoku-rs 0.3.0 are missing: rust.xml",
            "The results of gomoku-web 0.6.0 are missing: browser.xml",
            "The results of gomoku-web 0.6.0 are missing: desktop-webkit.xml",
            "The results of gomoku-web 0.6.0 are missing: iphone.xml",
            "Deployments forwards and back: the results are missing",
            "Built from source: the results are missing",
        )

    def test_results_without_a_test(self) -> None:
        self.component("gomoku-rs", {"rust.xml": junit(0, skipped=3)})
        self.rejected("Rust server and engines: the results are missing")

    def test_results_that_cannot_be_read(self) -> None:
        self.component("gomoku-rs", {"rust.xml": "<testsuites>"})
        self.rejected("The results of gomoku-rs 0.3.0 cannot be read")

    def test_vulnerability(self) -> None:
        self.write(
            "results/scans/image-gomoku-web.log",
            "repair  CVE-1  9.8  musl 1.2  source: OSV  fixed in: 1.3\nFAILED: an image: 30 packages, 1 known vulnerabilities, 1 to repair\n",
        )
        self.rejected("Image of gomoku-web has a known vulnerability to repair: CVE-1")

    def test_scan_missing_or_broken(self) -> None:
        (self.root / "results/scans/image-gomoku-edge.log").unlink()
        self.write("results/scans/crates-gomoku-rs.log", "FAILED: the scanner ended with 127\n")
        self.rejected("Image of gomoku-edge: the scan", "Crates of gomoku-rs: the scan")

    def test_problem_of_priority_p1(self) -> None:
        self.statement["known_problems"] = [{"issue": ISSUE, "effect": "e", "plan": "0.9.0", "p1": True}]
        self.rejected("priority P1: [gomoku-web#71]")

    def test_failed_by_hand(self) -> None:
        self.statement["manual"][0]["result"] = "failed"
        self.rejected("Failed by hand: News | more.")

    def test_forgotten_bug(self) -> None:
        self.write(
            "results/issues/gomoku-web.json",
            [{"html_url": ISSUE, "title": "t"}, {"html_url": "x", "title": "t", "pull_request": {}}],
        )
        self.rejected("The open bug [gomoku-web#71]")
        # After Dominik accepted the preview it changes nothing.
        self.assertNotIn("Preview", self.make(0, options=()))
        self.statement["irrelevant"] = [{"issue": ISSUE, "reason": "Only on Windows"}]
        self.assertIn("Only on Windows", self.make(0))

    def test_line_in_the_changelog(self) -> None:
        self.changelog(test_report.KNOWN)
        self.rejected("CHANGELOG.md needs this line: `" + LINK.format("accepted"))
        self.write(
            "CHANGELOG.md", f"## 0.8.0 - 2027-01-10\n\nNews.\n\n## 0.7.0 - 2026-12-31\n\n{LINK.format('accepted')}\n"
        )
        self.rejected("CHANGELOG.md needs this line")

    # No report.

    def test_statement_of_another_version(self) -> None:
        self.statement["version"] = "0.7.0"
        self.broken("is about 0.7.0, not 0.8.0")

    def test_change_without_an_entry(self) -> None:
        self.statement["manual"] = []
        self.broken("needs one entry with this change")

    def test_wrong_statements(self) -> None:
        test = self.statement["manual"][0]
        for name, value, says in (
            ("manual", [test | {"date": "10.01.2027"}], "is not a day"),
            ("manual", [test | {"result": "ok"}], "the result of a manual test is one of"),
            ("manual", [test | {"who": " "}], "is empty"),
            ("known_problems", [{"issue": ISSUE}], "needs exactly issue, effect, plan, p1"),
            ("known_problems", [{"issue": ISSUE, "effect": "e", "plan": "p", "p1": "no"}], "of the wrong type"),
            ("irrelevant", [{"issue": "#71", "reason": "r"}], "is not the address of an issue"),
            ("not_tested", [], "needs at least one text"),
            ("other", [], "needs exactly version"),
        ):
            with self.subTest(says):
                before = dict(self.statement)
                self.statement[name] = value
                self.broken(says)
                self.statement = before

    def test_issues_not_read(self) -> None:
        (self.root / "results/issues/gomoku-web.json").unlink()
        self.broken("cannot be read")

    def test_version_for_tests(self) -> None:
        self.write("config/release.json", {"version": "0.8.0-beta.1", "components": {}})
        self.broken("is not a full version")


class Preview(unittest.TestCase):
    """check_preview.sh, with a `gh` that answers from files."""

    def check(
        self, status: int, says: str, *, artifact: str = "head", conclusions: tuple[str | None, ...] = ("success",)
    ) -> None:
        pull = {"merge_commit_sha": "merge", "merged_at": "2027-01-10", "head": {"sha": "head"}}
        answers = {
            "commits/merge/pulls": [pull, pull | {"merged_at": None}],
            "actions/artifacts": {"artifacts": [{"workflow_run": {"head_sha": artifact}}]},
            "commits/head/check-runs": {
                "check_runs": [{"status": "in_progress", "conclusion": c} for c in conclusions]
            },
        }
        with tempfile.TemporaryDirectory() as directory:
            gh = Path(directory) / "gh"
            gh.write_text(
                f"#!{sys.executable}\nimport json, sys\npath = sys.argv[2].removeprefix('repos/o/r/').split('?')[0]\n"
                f"print(json.dumps(json.loads({json.dumps(answers)!r})[path]))\n"
            )
            gh.chmod(0o755)
            environment = {"PATH": f"{directory}:{os.environ['PATH']}", "GITHUB_REPOSITORY": "o/r"}
            command = [str(SCRIPT.with_name("check_preview.sh")), "merge"]
            done = subprocess.run(command, env=environment, capture_output=True, text=True, check=False)
        self.assertEqual(done.returncode, status, done.stdout + done.stderr)
        self.assertIn(says, done.stdout + done.stderr)

    def test_passed(self) -> None:
        self.check(0, "passed the job report at head")

    def test_rejected(self) -> None:
        self.check(1, "failure, success", conclusions=("success", "failure"))

    def test_skipped_running_or_missing(self) -> None:
        self.check(1, "skipped", conclusions=("skipped",))
        self.check(1, "in_progress", conclusions=(None,))
        self.check(1, "did not run", conclusions=())

    def test_passed_under_another_title(self) -> None:
        self.check(1, "had no test report", artifact="another")


if __name__ == "__main__":
    unittest.main()

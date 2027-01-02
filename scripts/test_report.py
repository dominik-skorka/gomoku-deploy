#!/usr/bin/env python3
"""Makes the test report of a full release of the website.

    test_report.py --results DIR --output DIR --commit SHA --run URL [--issues] [--preview]

Writes `test-report-VERSION.md` and `test-results-VERSION.zip` (JUnit XML) to the output
directory.  Exit status: 0 accepted, 1 rejected, 2 the report cannot be made.
Rules of the result: docs/adr/0008-test-report.md.

Reads from this repository config/release.json, config/changelog.json,
config/test-report.json (what a person states), CHANGELOG.md and the accepted
exceptions for vulnerabilities, and from DIR:

- `components/COMPONENT.zip`: test-results.zip of the component's release;
- `website/NAME.log`: what the checks of the website printed (`WEBSITE`);
- `scans/NAME.log`: what actions/known-vulnerabilities printed (`scans`);
- `issues/REPOSITORY.json`, with --issues: the open issues labelled `bug`.

A check that failed ends its CI job, and then there is no release.  What is
missing here is never shown as passed: it rejects the release.
"""

import argparse
import datetime
import json
import re
import sys
import tomllib
import xml.etree.ElementTree as ET
import zipfile
from collections.abc import Iterable
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

OWNER = "https://github.com/dominik-skorka"
HERE = "gomoku-deploy"
EXCEPTIONS = Path("actions/known-vulnerabilities/osv-scanner.toml")
# The files that each component has in its test-results.zip.
COMPONENTS = {
    "gomoku-rs": {"rust.xml": "Rust server and engines"},
    "gomoku-web": {
        "unit.xml": "Page: unit tests",
        "browser.xml": "Page: in the browser, with a stubbed server, Chromium",
        "desktop-webkit.xml": "Page: in the browser, with a stubbed server, WebKit as on a computer",
        "iphone.xml": "Page: in the browser, with a stubbed server, WebKit as on an iPhone",
    },
}
# The logs of the jobs in ci.yml.
WEBSITE = {
    "site": "Website: starts, right versions, answers a move",
    "changed-config": "Website: a changed configuration without a restart",
    "contract": "Website: the server has the API that the page needs",
    "play": "Website: games on every level in the browser, settings, limits",
    "hosted": "Hosted form behind a proxy, and the games there",
    "one-file": "Started from one file",
    "certificate": "One machine with its own certificate",
    "source": "Built from source",
    "deploy": "Deployments forwards and back",
}
MANUAL = {"passed": "passed", "failed": "**failed**", "not tested": "**not tested**", "not needed": "not needed"}
REJECTED, KNOWN, ACCEPTED = "rejected", "accepted with known problems", "accepted"


class Broken(Exception):
    """The report cannot be made."""


@dataclass
class Suite:
    label: str
    file: str
    link: str
    passed: int = 0
    failed: int = 0
    skipped: int = 0
    xml: bytes = b""


@dataclass
class Report:
    rejections: list[str] = field(default_factory=list)
    problems: list[str] = field(default_factory=list)

    @property
    def result(self) -> str:
        return REJECTED if self.rejections else KNOWN if self.problems else ACCEPTED


def read_json(path: Path) -> Any:
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError) as error:
        raise Broken(f"{path} cannot be read: {error}") from error


# What a person states.


def entries(statement: dict[str, Any], name: str, fields: dict[str, type]) -> list[dict[str, Any]]:
    """The entries of a list whose fields are all there, of the right type and not empty."""
    found = statement.get(name)
    if not isinstance(found, list):
        raise Broken(f"config/test-report.json: `{name}` is not a list")
    for entry in found:
        if not isinstance(entry, dict) or set(entry) != set(fields):
            raise Broken(f"config/test-report.json: an entry of `{name}` needs exactly {', '.join(fields)}: {entry}")
        for key, kind in fields.items():
            if type(entry[key]) is not kind or (kind is str and not entry[key].strip()):
                raise Broken(f"config/test-report.json: `{key}` in `{name}` is empty or of the wrong type: {entry}")
            if key == "issue" and not re.fullmatch(rf"{OWNER}/[\w.-]+/issues/\d+", entry[key]):
                raise Broken(f"config/test-report.json: '{entry[key]}' is not the address of an issue")
    return found


def manual_tests(statement: dict[str, Any], changes: list[str]) -> list[dict[str, str]]:
    tests = statement.get("manual")
    if not isinstance(tests, list) or not all(isinstance(test, dict) for test in tests):
        raise Broken("config/test-report.json: `manual` is not a list of tests")
    for test in tests:
        done = test.get("result") in ("passed", "failed")
        fields = ["change", "result", "who", "date"] if done else ["change", "result", "reason"]
        if test.get("result") not in MANUAL:
            raise Broken(f"config/test-report.json: the result of a manual test is one of {', '.join(MANUAL)}: {test}")
        entries({"manual": [test]}, "manual", dict.fromkeys(fields, str))
        if done:
            try:
                datetime.datetime.strptime(test["date"], "%Y-%m-%d")
            except ValueError as error:
                raise Broken(f"config/test-report.json: '{test['date']}' is not a day (YYYY-MM-DD)") from error
    named = [test["change"] for test in tests]
    for change in changes:
        if named.count(change) != 1:
            raise Broken(
                f"config/test-report.json: `manual` needs one entry with this change of config/changelog.json: {change}"
            )
    return tests


# Results of the tests.


def count(suite: Suite) -> None:
    for case in ET.fromstring(suite.xml).iter("testcase"):
        if case.find("failure") is not None or case.find("error") is not None:
            suite.failed += 1
        elif case.find("skipped") is not None:
            suite.skipped += 1
        else:
            suite.passed += 1


def from_component(component: str, version: str, archive: Path) -> tuple[list[Suite], list[str]]:
    link = f"[release {version}]({OWNER}/{component}/releases/tag/v{version})"
    suites, missing = [], []
    files: dict[str, bytes] = {}
    if archive.exists():
        try:
            with zipfile.ZipFile(archive) as opened:
                files = {name: opened.read(name) for name in opened.namelist()}
        except zipfile.BadZipFile as error:
            raise Broken(f"{archive} cannot be read: {error}") from error
    for name in COMPONENTS[component]:
        if name not in files:
            missing.append(f"The results of {component} {version} are missing: {name}")
    for name in sorted(files, key=[*COMPONENTS[component], *files].index):
        suite = Suite(
            COMPONENTS[component].get(name, f"{component}: {name}"), f"{component}/{name}", link, xml=files[name]
        )
        try:
            count(suite)
        except ET.ParseError as error:
            missing.append(f"The results of {component} {version} cannot be read: {name}: {error}")
            continue
        suites.append(suite)
    return suites, missing


def from_log(name: str, log: Path, run: str) -> Suite:
    """The lines `ok    TEXT`, `FAILED: TEXT` and `FAIL  TEXT` of a check as JUnit XML."""
    cases = []
    for line in log.read_text(encoding="utf-8", errors="replace").splitlines() if log.exists() else []:
        # A sum at the end is no test of its own.
        if not (match := re.match(r"(ok   |FAILED:|FAIL ) +(.+)", line)) or re.fullmatch(r"\d+ \w+", match[2]):
            continue
        text = re.sub(r"[^\t -\ud7ff\ue000-\ufffd\U00010000-\U0010ffff]", "?", match[2])
        timed = re.fullmatch(r"(.+) \(([\d.]+) s\)", text)
        case = ET.Element("testcase", classname=name, name=timed[1] if timed else text, time=timed[2] if timed else "0")
        if match[1] != "ok   ":
            ET.SubElement(case, "failure", message=text)
        cases.append(case)
    failures = str(sum(len(case) for case in cases))
    totals = {"name": name, "tests": str(len(cases)), "failures": failures}
    root = ET.Element("testsuites", totals)
    ET.SubElement(root, "testsuite", totals).extend(cases)
    ET.indent(root)
    suite = Suite(
        WEBSITE[name],
        f"website/{name}.xml",
        f"[CI]({run})",
        xml=ET.tostring(root, encoding="utf-8", xml_declaration=True),
    )
    count(suite)
    return suite


# Security.


def scans(components: Iterable[str]) -> dict[str, str]:
    """The name of each log, and what was scanned."""
    images = {f"image-{name}": f"Image of {name}" for name in [*components, "gomoku-edge"]}
    return images | {"crates-gomoku-rs": "Crates of gomoku-rs"}


def scanned(label: str, log: Path) -> tuple[str, str | None]:
    """A line for the report, and why this rejects the release."""
    lines = log.read_text(encoding="utf-8", errors="replace").splitlines() if log.exists() else []
    last = r"(ok|FAILED): .+: (\d+) packages, (\d+) known vulnerabilities, (\d+) to repair"
    match = re.fullmatch(last, lines[-1]) if lines else None
    if not match:
        return f"{label}: **not scanned**", f"{label}: the scan for known vulnerabilities did not work"
    text = f"{label}: {match[2]} packages, {match[4]} vulnerabilities to repair"
    if match[3] != match[4]:
        text += f"; {int(match[3]) - int(match[4])} more are not serious or have no fix yet"
    if match[1] == "ok" and match[4] == "0":
        return text, None
    ids = [parts[1] for line in lines if (parts := line.split("  "))[0] == "repair" and len(parts) > 1]
    return text, f"{label} has a known vulnerability to repair: {', '.join(ids) or 'see the log'}"


def exceptions(path: Path, today: datetime.date) -> list[str]:
    try:
        ignored = tomllib.loads(path.read_text(encoding="utf-8")).get("IgnoredVulns", [])
        days: dict[datetime.date, list[str]] = {}
        for entry in ignored:
            if entry["effectiveUntil"] > today:
                days.setdefault(entry["effectiveUntil"], []).append(entry["id"])
    except (OSError, ValueError, KeyError, TypeError) as error:
        raise Broken(f"{path} cannot be read: {error}") from error
    return [f"until {day}: {', '.join(sorted(ids))}" for day, ids in sorted(days.items())]


# The report.


def name_of(issue: str) -> str:
    repository, number = re.fullmatch(rf"{OWNER}/(.+)/issues/(\d+)", issue).groups()  # type: ignore[union-attr]
    return f"[{repository}#{number}]({issue})"


def forgotten(directory: Path, repositories: Iterable[str], stated: set[str]) -> list[str]:
    found = []
    for repository in repositories:
        issues = read_json(directory / f"{repository}.json")
        if not isinstance(issues, list) or len(issues) >= 100:
            raise Broken(f"the open bugs of {repository} are not a list of fewer than 100")
        for issue in issues:
            if "pull_request" not in issue and issue["html_url"] not in stated:
                found.append(
                    f"The open bug {name_of(issue['html_url'])} is in config/test-report.json neither a known problem nor irrelevant: {issue['title']}"
                )
    return found


def table(head: list[str], rows: Iterable[Iterable[object]]) -> list[str]:
    def line(cells: Iterable[object]) -> str:
        return "| " + " | ".join(" ".join(str(cell).split()).replace("|", "\\|") for cell in cells) + " |"

    return [line(head), "|" + "---|" * len(head), *(line(row) for row in rows), ""]


def section(changelog: str, version: str) -> str:
    match = re.search(rf"^## {re.escape(version)} - .*?\n(.*?)(?=^## |\Z)", changelog, re.MULTILINE | re.DOTALL)
    return match[1] if match else ""


def make(arguments: argparse.Namespace) -> Report:
    manifest = read_json(Path("config/release.json"))
    version, components = manifest["version"], manifest["components"]
    if not re.fullmatch(r"\d+\.\d+\.\d+", version):
        raise Broken(f"{version} is not a full version X.Y.Z")
    if unknown := set(components) - set(COMPONENTS):
        raise Broken(f"this script does not know which results {', '.join(sorted(unknown))} has")
    statement = read_json(Path("config/test-report.json"))
    if not isinstance(statement, dict) or set(statement) != {
        "version",
        "manual",
        "known_problems",
        "irrelevant",
        "not_tested",
    }:
        raise Broken("config/test-report.json needs exactly version, manual, known_problems, irrelevant, not_tested")
    if statement["version"] != version:
        raise Broken(
            f"config/test-report.json is about {statement['version']}, not {version}: write what was tested now"
        )
    written = [entry for entry in read_json(Path("config/changelog.json"))["versions"] if entry["version"] == version]
    if not written:
        raise Broken(f"config/changelog.json has no changes of {version}")
    manual = manual_tests(statement, written[0]["changes"]["en"])
    known = entries(statement, "known_problems", {"issue": str, "effect": str, "plan": str, "p1": bool})
    irrelevant = entries(statement, "irrelevant", {"issue": str, "reason": str})
    untested = statement["not_tested"]
    if (
        not isinstance(untested, list)
        or not untested
        or not all(isinstance(text, str) and text.strip() for text in untested)
    ):
        raise Broken("config/test-report.json: `not_tested` needs at least one text: nobody tests everything")

    report = Report()
    suites: list[Suite] = []
    for component, pinned in components.items():
        found, missing = from_component(
            component, pinned["version"], arguments.results / "components" / f"{component}.zip"
        )
        suites += found
        report.rejections += missing
    suites += [from_log(name, arguments.results / "website" / f"{name}.log", arguments.run) for name in WEBSITE]
    for suite in suites:
        if suite.failed:
            report.rejections.append(f"{suite.label}: {suite.failed} failed")
        if not suite.passed + suite.failed:
            report.rejections.append(f"{suite.label}: the results are missing")

    security = []
    for name, label in scans(components).items():
        line, reason = scanned(label, arguments.results / "scans" / f"{name}.log")
        security.append(line)
        if reason:
            report.rejections.append(reason)

    report.rejections += [f"Failed by hand: {test['change']}" for test in manual if test["result"] == "failed"]
    report.problems += [f"Not tested by hand: {test['change']}" for test in manual if test["result"] == "not tested"]
    report.rejections += [
        f"Open problem of priority P1: {name_of(problem['issue'])}" for problem in known if problem["p1"]
    ]
    report.problems += [name_of(problem["issue"]) for problem in known]
    if arguments.issues:
        stated = {entry["issue"] for entry in [*known, *irrelevant]}
        report.rejections += forgotten(arguments.results / "issues", [*components, HERE], stated)

    # tools/e2e/report_pdf.mjs makes the PDF.
    files = f"{OWNER}/{HERE}/releases/download/v{version}/test-report-{version}"
    link = f"Test report: [{report.result}]({files}.md), [PDF]({files}.pdf)."
    if (
        report.result != REJECTED
        and link not in section(Path("CHANGELOG.md").read_text(encoding="utf-8"), version).splitlines()
    ):
        report.rejections.append(f"The section of {version} in CHANGELOG.md needs this line: `{link}`")

    text = [f"# Test report: Gomoku {version}", ""]
    if arguments.preview:
        text += ["> Preview. The files of the release are made again from the merged commit.", ""]
    text += [f"**Result: {report.result}.**", ""]
    if reasons := report.rejections + report.problems:
        text += [*(f"- {reason}" for reason in reasons), ""]
    text += table(
        ["", ""],
        [
            [
                "Tested commit",
                f"[`{arguments.commit[:7]}`]({OWNER}/{HERE}/commit/{arguments.commit}), [CI run]({arguments.run})",
            ],
            [
                "Components",
                ", ".join(
                    f"[{name} {pinned['version']}]({OWNER}/{name}/releases/tag/v{pinned['version']})"
                    for name, pinned in components.items()
                ),
            ],
            ["Environment", "GitHub runners `ubuntu-latest`, `linux/amd64`; Chromium and WebKit"],
        ],
    )
    text += ["## Changes and their tests by hand", ""]
    text += table(
        ["Change", "Result", "Who and when, or why not"],
        (
            [test["change"], MANUAL[test["result"]], test.get("reason") or f"{test['who']}, {test['date']}"]
            for test in manual
        ),
    )
    text += [
        "## Automated tests",
        "",
        f"Every single test is in `test-results-{version}.zip`, attached to the release.",
        "",
    ]
    text += table(
        ["Suite", "Passed", "Failed", "Skipped", "From"],
        ([s.label, s.passed, s.failed, s.skipped, s.link] for s in suites),
    )
    text += ["## Security", "", *(f"- {line}." for line in security)]
    text += [
        f"- Accepted exceptions {line}." for line in exceptions(EXCEPTIONS, datetime.datetime.now(datetime.UTC).date())
    ]
    text += [f"- Why each is accepted: [osv-scanner.toml]({OWNER}/{HERE}/blob/{arguments.commit}/{EXCEPTIONS}).", ""]
    text += ["## Known problems", ""]
    text += (
        table(["Problem", "Effect", "Plan"], ([name_of(p["issue"]), p["effect"], p["plan"]] for p in known))
        if known
        else ["None.", ""]
    )
    if irrelevant:
        text += ["Other open bugs, which do not concern this version:", ""]
        text += [*(f"- {name_of(entry['issue'])}: {entry['reason']}" for entry in irrelevant), ""]
    text += ["## Not tested", "", *(f"- {line}" for line in untested)]

    arguments.output.mkdir(parents=True, exist_ok=True)
    (arguments.output / f"test-report-{version}.md").write_text("\n".join(text) + "\n", encoding="utf-8")
    # The same bytes from the same results: a rerun must not make another file.
    with zipfile.ZipFile(arguments.output / f"test-results-{version}.zip", "w", zipfile.ZIP_DEFLATED) as archive:
        for suite in suites:
            archive.writestr(zipfile.ZipInfo(suite.file), suite.xml, zipfile.ZIP_DEFLATED)
    return report


def main() -> int:
    parser = argparse.ArgumentParser(description="Makes the test report of a full release of the website.")
    parser.add_argument("--results", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--commit", required=True)
    parser.add_argument("--run", required=True)
    parser.add_argument("--issues", action="store_true", help="compare the open bugs with config/test-report.json")
    parser.add_argument("--preview", action="store_true")
    try:
        report = make(parser.parse_args())
    except Broken as error:
        print(f"FAILED: {error}", file=sys.stderr)
        return 2
    for reason in report.rejections:
        print(f"FAILED: {reason}", file=sys.stderr)
    print(f"{'FAILED' if report.rejections else 'ok   '} the test report says: {report.result}")
    return 1 if report.rejections else 0


if __name__ == "__main__":
    sys.exit(main())

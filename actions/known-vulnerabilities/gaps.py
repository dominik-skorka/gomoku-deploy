#!/usr/bin/env python3
"""Fills two gaps that osv-scanner leaves in its result.

    gaps.py RESULT AUTHORS [PYTHON]

RESULT is the JSON of osv-scanner, AUTHORS that of authors.py, PYTHON the version
of the interpreter in an image.  Prints JSON:

- `ratings`: for each vulnerability without a score, the highest one that its
  author or GitHub's advisory database gives.  OSV has none for Go.
- `findings`: the vulnerabilities of PYTHON itself, which the scanner does not
  look at when the interpreter is no package of the system.

Ends with an error when a service does not answer: then nothing is known.
"""

import json
import re
import sys

from authors import GITHUB, OSV, Broken, get, score

CPYTHON = "https://github.com/python/cpython"
WORDS = {"low": 1, "medium": 4, "high": 7, "critical": 9}


def rating(numbers, authors):
    """The highest rating of a vulnerability under all its numbers; {} if there is none."""
    found = [authors[number] for number in numbers if number in authors]
    for number in numbers:
        if number.startswith("CVE-"):
            # Without the type GitHub may answer only with what it has reviewed.
            for kind in ("reviewed", "unreviewed"):
                page = get(f"{GITHUB}/advisories?cve_id={number}&type={kind}")[0]
                if not isinstance(page, list):
                    raise Broken(f"{GITHUB}/advisories: an unknown form of answer")
                found += page
        elif number.startswith("GHSA-"):
            found.append(get(f"{GITHUB}/advisories/{number}")[0] or {})
    rated = [
        {"score": score(entry) or entry.get("score"), "severity": entry.get("severity")}
        for entry in found
        if not entry.get("withdrawn_at") and (score(entry) or entry.get("severity") in WORDS)
    ]
    return max(rated, key=lambda entry: entry["score"] or WORDS[entry["severity"]], default={})


def vulnerabilities(tag):
    """What OSV knows about a release of CPython, by id."""
    found, page = {}, ""
    while page is not None:
        query = {"package": {"name": CPYTHON, "ecosystem": "GIT"}, "version": tag}
        answer = get(f"{OSV}/v1/query", {**query, "page_token": page} if page else query)[0]
        if not isinstance(answer, dict):
            raise Broken(f"{OSV}/v1/query: no answer for {tag}")
        found.update({entry["id"]: entry for entry in answer.get("vulns") or [] if not entry.get("withdrawn")})
        page = answer.get("next_page_token")
    return found


def python(version, authors):
    """The findings for the interpreter, in the form of authors.py."""
    line = re.match(r"\d+\.\d+\.", version)
    if not line:
        raise Broken(f"Python {version}: an unknown form of version")
    refs = get(f"{GITHUB}/repos/python/cpython/git/matching-refs/tags/v{line[0]}")[0] or []
    tags = {ref["ref"].removeprefix("refs/tags/v") for ref in refs}
    # OSV answers "nothing" for a version that it does not know.
    if version not in tags:
        raise Broken(f"Python {version}: {CPYTHON} has no such release")
    releases = sorted((tag for tag in tags if re.fullmatch(r"[\d.]+", tag)), key=lambda tag: int(tag.split(".")[2]))
    ours = int(re.match(r"\d+", version[line.end() :])[0])
    final = re.fullmatch(r"[\d.]+", version)
    later = [tag for tag in releases if int(tag.split(".")[2]) >= ours + bool(final)]

    findings = {}
    for number, entry in vulnerabilities(f"v{version}").items():
        aliases = entry.get("aliases") or []
        findings[number] = {
            "id": number,
            "aliases": aliases,
            "package": "python",
            "version": version,
            "score": None,
            "severity": None,
            **rating([number, *aliases], authors),
            "fixed": [],
            "source": "OSV",
            "url": f"https://osv.dev/vulnerability/{number}",
        }
    for tag in later:
        still = vulnerabilities(f"v{tag}") if any(not finding["fixed"] for finding in findings.values()) else {}
        for number, finding in findings.items():
            if not finding["fixed"] and number not in still:
                finding["fixed"] = [tag]
    return list(findings.values())


def main(result, authors, version=None):
    with open(result, encoding="utf-8") as file:
        packages = [package for source in json.load(file)["results"] for package in source["packages"]]
    with open(authors, encoding="utf-8") as file:
        rated = json.load(file)["ratings"]
    open_ones = {
        group["ids"][0]: sorted({*group["ids"], *(group.get("aliases") or [])})
        for package in packages
        for group in package.get("groups") or []
        if not group.get("max_severity")
    }
    ratings = {number: rating(numbers, rated) for number, numbers in open_ones.items()}
    findings = python(version, rated) if version else []
    json.dump({"ratings": ratings, "findings": findings}, sys.stdout)


if __name__ == "__main__":
    try:
        main(*sys.argv[1:])
    except Broken as problem:
        sys.exit(str(problem))
